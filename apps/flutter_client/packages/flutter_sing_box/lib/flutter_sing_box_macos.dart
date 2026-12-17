import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;

import 'package:flutter/foundation.dart';
import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:flutter_sing_box/flutter_sing_box_platform_interface.dart';
import 'package:flutter_sing_box/src/macos/macos_constants.dart';
import 'package:flutter_sing_box/src/windows/clash_http_client.dart';
import 'package:path/path.dart' as p;

/// macOS 平台的 [FlutterSingBoxPlatform] 纯 Dart 实现（0.1.77 第一批）。
///
/// 系统代理模式：sing-box 以子进程直跑（打补丁版 darwin 二进制，
/// CI 按架构打进资产），mixed 入站当本地代理，networksetup 把系统
/// 代理指向它。TUN 模式（0.1.89）：配置含 tun 入站时核心改由
/// 特权助手以 root 拉起建 utun（Verge 式免费路线，不做 Network
/// Extension、不要付费账号），系统 DNS 指到隧道并备份恢复；
/// TUN 与系统代理独立开关。代理生命周期状态集中在
/// [proxyStateStream]，启动失败不抛出、经该流下发（与 Windows
/// 口径一致）。
class FlutterSingBoxMacOS extends FlutterSingBoxPlatform {
  /// 注册本实现为平台默认实例（由 dart_plugin_registrant 调用）。
  static void registerWith() {
    FlutterSingBoxPlatform.instance = FlutterSingBoxMacOS();
  }

  io.Process? _core;

  /// TUN root 核心 pid（0.1.89）：非 null 表示核心由特权
  /// 助手以 root 运行，不是本进程子进程。
  int? _rootCorePid;
  bool _stopping = false;

  /// 本轮启动的接管状态（守卫校验用）：TUN 是否开、系统
  /// 代理偏好/是否已应用、mixed 入站信息。
  bool _tunActive = false;
  bool _systemProxyWanted = true;
  bool _systemProxyApplied = false;
  int _mixedPort = 2080;
  String? _mixedUsername;
  String? _mixedPassword;
  Timer? _logTailTimer;
  Timer? _statusTimer;
  int _logOffset = -1;

  /// 系统代理服务：失败原始错误（命令名＋exit 码＋stderr 摘要，
  /// 已脱敏）经日志流进日志页（0.1.86），enable/disable/自愈/
  /// stop 全路径都接，不再只剩一句通用失败。
  MacosSystemProxyService _proxyService(String dirPath, {String? configPath}) =>
      MacosSystemProxyService(
        storageDir: dirPath,
        coreConfigPath: configPath,
        onLog: (message) {
          debugPrint('[系统代理] $message');
          emitLogs([ClientLog(level: 2, message: '[系统代理] $message')]);
        },
      );
  final List<String> _logTail = [];

  /// 初始化：释放 sing-box 到存储目录并加执行位；清上次异常退出
  /// 遗留的核心进程与系统代理（崩溃自愈）。
  @override
  Future<void> init() async {
    final dir = await ProfileStorage().getStorageDirectory();
    // 先自愈（杀孤儿核心＋恢复系统代理）再释放二进制：不原地覆盖
    // 正在运行的旧核心文件，复制失败也不阻断自愈。
    await _healOrphanCore(dir);
    final svc = _proxyService(dir.path);
    // TUN 残留自愈（0.1.89）：上次异常退出留下的 root 核心
    // 还在跑就经助手停掉（助手能应答才停，不在启动时弹
    // 授权）；DNS 备份在就恢复原 DNS，不留隧道 DNS。
    final rootStatus = await svc.coreStatusViaHelper();
    if (rootStatus.running == true) {
      await svc.stopCoreViaHelper();
    }
    // DNS 残留自愈（0.1.95）：无备份也扫隧道 DNS 残留，
    // 只在真有残留/备份时写命令，不无故弹窗。
    await svc.restoreDns();
    // 系统代理残留自愈（0.1.95）：标志/备份在、或任一服务
    // 仍指向自家端口（标志与备份都丢了）都恢复；当前已是
    // Clash 等接管的不动。
    await svc.healResidual(port: CsSettingsStorage().mixedPort);
    final ok = await AssetUtil.copyAssetToDirectory(
      MacosConstants.singBoxAsset,
      dir.path,
    );
    if (!ok) {
      throw Exception('复制 sing-box 资源失败');
    }
    final exe = io.File(p.join(dir.path, MacosConstants.singBoxFileName));
    await io.Process.run('/bin/chmod', ['755', exe.path]);
  }

  /// 上次 app 异常退出遗留的核心：pid 文件还在且进程确是自家 sing-box
  /// 就杀掉，不留孤儿占 2080/9090。
  Future<void> _healOrphanCore(io.Directory dir) async {
    final pidFile = io.File(p.join(dir.path, MacosConstants.corePidFileName));
    if (!await pidFile.exists()) return;
    try {
      final pid = int.tryParse((await pidFile.readAsString()).trim());
      if (pid != null && pid > 0) {
        final r = await io.Process.run('/bin/ps', [
          '-p',
          '$pid',
          '-o',
          'command=',
        ]);
        final cmd = (r.stdout as String).trim();
        if (r.exitCode == 0 &&
            cmd.contains(p.join(dir.path, MacosConstants.singBoxFileName))) {
          io.Process.killPid(pid, io.ProcessSignal.sigterm);
        }
      }
    } catch (_) {
      // 自愈 best-effort，失败不阻断启动。
    }
    try {
      await pidFile.delete();
    } catch (_) {}
  }

  /// 从 using_config 里抠 mixed 入站的端口与鉴权（系统代理指向它；
  /// 局域网代理改过端口/开了鉴权时跟着走）。抠不到回落 2080 无鉴权。
  @visibleForTesting
  static ({int port, String? username, String? password}) parseMixedInbound(
    String configJson,
  ) {
    try {
      final map = jsonDecode(configJson) as Map<String, dynamic>;
      final inbounds = map['inbounds'] as List<dynamic>? ?? const [];
      for (final raw in inbounds) {
        final inbound = raw as Map<String, dynamic>;
        if (inbound['type'] != 'mixed') continue;
        final port = (inbound['listen_port'] as num?)?.toInt() ?? 2080;
        String? username;
        String? password;
        final users = inbound['users'] as List<dynamic>?;
        if (users != null && users.isNotEmpty) {
          final user = users.first as Map<String, dynamic>;
          username = user['username'] as String?;
          password = user['password'] as String?;
        }
        return (port: port, username: username, password: password);
      }
    } catch (_) {
      // 配置解析失败走回落值，核心起不来会另行报错。
    }
    return (port: 2080, username: null, password: null);
  }

  /// 配置里有没有 tun 入站（0.1.89）：TUN 开关的单一事实
  /// 源——有效偏好生成配置时写入，启动时读配置决定核心
  /// 以 root 拉起还是子进程直跑，不再另存一份状态。
  @visibleForTesting
  static bool parseHasTunInbound(String configJson) {
    try {
      final map = jsonDecode(configJson) as Map<String, dynamic>;
      final inbounds = map['inbounds'] as List<dynamic>? ?? const [];
      return inbounds.any(
        (raw) => raw is Map<String, dynamic> && raw['type'] == 'tun',
      );
    } catch (_) {
      return false;
    }
  }

  /// sing-box stdout/stderr 一行 → 日志级别（sing-box 文本日志格式
  /// `+0800 2026-12-13 01:00:00 INFO ...`，认不出按 Info）。
  @visibleForTesting
  static int parseLogLevel(String line) {
    if (line.contains(' FATAL ') || line.startsWith('FATAL')) return 1;
    if (line.contains(' ERROR ') || line.startsWith('ERROR')) return 2;
    if (line.contains(' WARN ') || line.startsWith('WARN')) return 3;
    if (line.contains(' DEBUG ') || line.startsWith('DEBUG')) return 5;
    if (line.contains(' TRACE ') || line.startsWith('TRACE')) return 6;
    return 4;
  }

  @override
  Future<void> startVpn() async {
    if (_core != null || _rootCorePid != null) return;
    emitProxyState(ProxyState.starting);
    _stopping = false;
    _logTail.clear();
    final dir = await ProfileStorage().getStorageDirectory();
    final configPath = (await ProfileStorage().getUsingConfig()).path;
    String configText;
    try {
      configText = await io.File(configPath).readAsString();
    } catch (e) {
      emitProxyState(ProxyStopped(errMessage: '读取代理配置失败：$e'));
      return;
    }
    final mixed = parseMixedInbound(configText);
    _mixedPort = mixed.port;
    _mixedUsername = mixed.username;
    _mixedPassword = mixed.password;
    // TUN 与系统代理独立开关（0.1.89）：TUN 看配置里有没有
    // tun 入站（有效偏好生成的，单一事实源）；系统代理看
    // 应用层同步进来的偏好。双开防回环：系统代理指向
    // 127.0.0.1 回环、bypass 清单含回环/私网，浏览器流量
    // 进 mixed 入站后由核心出站（auto_detect_interface 绑
    // 物理网卡），不会再被 utun 抓回；不认系统代理的应用
    // 走 TUN。两路进同一核心同一出站，无双重代理（与
    // Windows 双开口径一致）。
    _tunActive = parseHasTunInbound(configText);
    _systemProxyWanted = CsSettingsStorage().systemProxyEnabled;
    final svc = _proxyService(dir.path, configPath: configPath);

    if (_tunActive) {
      // TUN：核心由特权助手以 root 拉起建 utun（一次授权
      // 持久、助手失效自动重弹重装，见 MacosSystemProxyService
      // .startCoreViaHelper）。失败分型不假运行。
      final started = await svc.startCoreViaHelper();
      if (started.result != MacosProxyResult.ok) {
        emitProxyState(
          ProxyStopped(
            errMessage: _tunStartErrorText(started.result, started.failCode),
          ),
        );
        return;
      }
      _rootCorePid = started.pid;
      _startRootCoreWatch(svc);
    } else {
      final exe = p.join(dir.path, MacosConstants.singBoxFileName);
      io.Process proc;
      try {
        proc = await io.Process.start(exe, [
          'run',
          '-c',
          configPath,
        ], workingDirectory: dir.path);
      } catch (e) {
        emitProxyState(ProxyStopped(errMessage: '代理核心启动失败：$e'));
        return;
      }
      _core = proc;
      unawaited(
        io.File(
          p.join(dir.path, MacosConstants.corePidFileName),
        ).writeAsString('${proc.pid}').catchError((_) => io.File('')),
      );
      void onLine(String line) {
        if (line.trim().isEmpty) return;
        _logTail.add(line);
        if (_logTail.length > 30) _logTail.removeAt(0);
        emitLogs([ClientLog(level: parseLogLevel(line), message: line)]);
      }

      proc.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(onLine, onError: (_) {});
      proc.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(onLine, onError: (_) {});
      unawaited(proc.exitCode.then((code) => _onCoreExit(code, dir)));
    }

    // 等 Clash API 就绪再报 started（核心进程活着但 API 没起时
    // 界面拨测全失败，与 Windows helper 的 started 口径对齐）。
    final ready = await _waitClashApiReady();
    if (!ready) {
      if (!_stopping) {
        await _teardownCore(dir, svc);
        emitProxyState(ProxyStopped(errMessage: '代理核心启动超时。${_tailText()}'));
      }
      return;
    }
    if (_stopping) return;

    // TUN 的 DNS（0.1.89）：核心就绪后把系统 DNS 指到隧道
    // 地址（先备份原值），查询进隧道由 hijack-dns 接进核心
    // DNS。设置失败停核心报错，不留 DNS 泄漏的假运行。
    if (_tunActive) {
      final dnsResult = await svc.backupAndSetDns(
        MacosSystemProxyService.tunDnsServer,
      );
      if (dnsResult != MacosProxyResult.ok) {
        await _teardownCore(dir, svc);
        emitProxyState(
          ProxyStopped(
            errMessage: _authErrorText(
              dnsResult,
              action: '设置 DNS',
              mixedPort: mixed.port,
            ),
          ),
        );
        return;
      }
    }

    // 系统代理：偏好开着才设置；关着时若有上次残留备份
    // 顺手恢复，不留指向死端口的设置。设置失败绝不报
    // started 假运行：停核心（含 DNS 恢复）报错分型。
    if (_systemProxyWanted) {
      var proxyResult = MacosProxyResult.failed;
      try {
        proxyResult = await svc.enable(
          port: mixed.port,
          username: mixed.username,
          password: mixed.password,
        );
      } catch (e) {
        debugPrint('macOS 设置系统代理失败: $e');
        emitLogs([ClientLog(level: 2, message: '[系统代理] 设置异常: $e')]);
      }
      if (proxyResult != MacosProxyResult.ok) {
        await _teardownCore(dir, svc);
        emitProxyState(
          ProxyStopped(
            errMessage: _authErrorText(
              proxyResult,
              action: '设置系统代理',
              mixedPort: mixed.port,
            ),
          ),
        );
        return;
      }
      _systemProxyApplied = true;
    } else {
      // 偏好关：顺手清自家残留（共存口径，不动 Clash）。
      await svc.healResidual(port: mixed.port);
    }
    emitProxyState(ProxyState.started);
  }

  /// 授权类失败的人话分型（系统代理/DNS/TUN 共用）。
  String _authErrorText(
    MacosProxyResult result, {
    required String action,
    required int mixedPort,
  }) => switch (result) {
    MacosProxyResult.cancelled => '已取消管理员授权，$action未完成，连接已停止。',
    MacosProxyResult.authFailed =>
      '管理员授权失败，$action未完成。请确认管理员密码后重试，'
          '或在系统设置里手动把代理设为 127.0.0.1:$mixedPort。',
    MacosProxyResult.denied =>
      '系统拒绝了自动化授权，$action未完成。请到「系统设置 → '
          '隐私与安全性 → 自动化」检查本应用的权限后重试，'
          '或在系统设置里手动把代理设为 127.0.0.1:$mixedPort。',
    MacosProxyResult.helperFailed =>
      '特权助手安装失败，$action未完成。请重试；仍失败可在'
          '系统设置里手动把代理设为 127.0.0.1:$mixedPort，'
          '并在日志页查看原始错误。',
    _ =>
      '$action失败。请重试，'
          '或在系统设置里手动把代理设为 127.0.0.1:$mixedPort。'
          '原始错误已记在日志页。',
  };

  /// TUN root 核心启动失败分型（0.1.89）：授权类与核心类
  /// 分开说，不混成一句通用失败。
  String _tunStartErrorText(MacosProxyResult result, String? failCode) {
    if (result != MacosProxyResult.failed) {
      return _authErrorText(result, action: '开启 TUN', mixedPort: _mixedPort);
    }
    return switch (failCode) {
      'check' => 'TUN 核心配置校验未通过，连接已停止。原始错误已记在日志页。',
      'config-invalid' || 'config' => 'TUN 核心配置不合规，连接已停止。原始错误已记在日志页。',
      'no-config' => '找不到代理配置，TUN 未开启。请重新导入订阅后再试。',
      'exec' => 'TUN 核心启动后立即退出，连接已停止。${_tailText()}',
      _ => 'TUN 核心启动失败，连接已停止。原始错误已记在日志页。',
    };
  }

  /// 停核心并恢复 DNS（启动失败回滚共用；系统代理恢复由
  /// 调用方按是否已应用决定，enable 内部失败已回滚）。
  Future<void> _teardownCore(
    io.Directory dir,
    MacosSystemProxyService svc,
  ) async {
    _stopping = true;
    _stopRootCoreWatch();
    if (_tunActive || await svc.hasDnsBackup()) {
      await svc.restoreDns();
    }
    final proc = _core;
    if (proc != null) {
      proc.kill(io.ProcessSignal.sigterm);
    }
    if (_rootCorePid != null) {
      await svc.stopCoreViaHelper();
      _rootCorePid = null;
    }
    _systemProxyApplied = false;
  }

  /// root 核心日志 tail＋存活巡检（0.1.89）：核心不是本
  /// 进程子进程，日志在 root 目录文件里（644 可读），1 秒
  /// 读增量进日志页；5 秒 ps 核一次 pid，意外退出走与
  /// 用户核心相同的恢复路径。只在 TUN 核心运行时存在。
  void _startRootCoreWatch(MacosSystemProxyService svc) {
    _stopRootCoreWatch();
    _logOffset = -1;
    _logTailTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      unawaited(_drainRootCoreLog(svc));
    });
    _statusTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      unawaited(_checkRootCoreAlive(svc));
    });
  }

  void _stopRootCoreWatch() {
    _logTailTimer?.cancel();
    _logTailTimer = null;
    _statusTimer?.cancel();
    _statusTimer = null;
  }

  Future<void> _drainRootCoreLog(MacosSystemProxyService svc) async {
    try {
      final file = io.File(svc.coreLogPath);
      if (!await file.exists()) return;
      final length = await file.length();
      if (_logOffset < 0 || length < _logOffset) {
        // 首次只记位置不回放旧日志；文件被截断从头读。
        _logOffset = _logOffset < 0 ? length : 0;
        if (_logOffset == length) return;
      }
      if (length == _logOffset) return;
      final raf = await file.open();
      try {
        await raf.setPosition(_logOffset);
        final bytes = await raf.read(length - _logOffset);
        _logOffset = length;
        for (final line
            in utf8.decode(bytes, allowMalformed: true).split('\n')) {
          if (line.trim().isEmpty) continue;
          _logTail.add(line);
          if (_logTail.length > 30) _logTail.removeAt(0);
          emitLogs([ClientLog(level: parseLogLevel(line), message: line)]);
        }
      } finally {
        await raf.close();
      }
    } catch (_) {
      // 日志 tail best-effort，不影响代理本身。
    }
  }

  Future<void> _checkRootCoreAlive(MacosSystemProxyService svc) async {
    final pid = _rootCorePid;
    if (pid == null || _stopping) return;
    var alive = false;
    try {
      final r = await io.Process.run('/bin/ps', [
        '-p',
        '$pid',
        '-o',
        'command=',
      ]);
      alive = r.exitCode == 0 && (r.stdout as String).contains('sing-box');
    } catch (_) {}
    if (alive || _rootCorePid != pid || _stopping) return;
    // root 核心意外退出：恢复系统代理与 DNS 再报状态，
    // 不留指向死端口的设置与隧道 DNS。
    _rootCorePid = null;
    _stopRootCoreWatch();
    final dir = await ProfileStorage().getStorageDirectory();
    await svc.disable(port: _mixedPort);
    await svc.restoreDns();
    _systemProxyApplied = false;
    emitProxyState(ProxyStopped(errMessage: '代理核心已停止运行。${_tailText()}'));
    debugPrint('macOS root 核心意外退出，已恢复系统代理与 DNS（目录 ${dir.path}）');
  }

  /// 网络切换/睡眠唤醒守卫（0.1.89，应用层 connectivity
  /// 变化、生命周期 resumed、60 秒周期校验调这里）：核心
  /// 在跑时回读系统代理偏离就重写（新网络服务先备份再
  /// 覆盖）；TUN 时校验 DNS 仍指向隧道、root 核心还活着
  /// ——核心死了尝试经助手拉起一次（唤醒恢复），拉不起来
  /// 走意外退出恢复并报错，不假运行。没在跑直接返回。
  Future<void> handleNetworkChange() async {
    if (_lastProxyState != ProxyState.started) return;
    final dir = await ProfileStorage().getStorageDirectory();
    final svc = _proxyService(dir.path);
    if (_tunActive && _rootCorePid != null) {
      final status = await svc.coreStatusViaHelper();
      if (status.running == false) {
        emitLogs([ClientLog(level: 3, message: '[守卫] TUN 核心不在运行，尝试重新拉起')]);
        final restarted = await svc.startCoreViaHelper();
        if (restarted.result == MacosProxyResult.ok &&
            await _waitClashApiReady()) {
          _rootCorePid = restarted.pid;
          _startRootCoreWatch(svc);
          await svc.backupAndSetDns(MacosSystemProxyService.tunDnsServer);
        } else {
          _rootCorePid = null;
          _stopRootCoreWatch();
          await svc.disable(port: _mixedPort);
          await svc.restoreDns();
          _systemProxyApplied = false;
          emitProxyState(
            ProxyStopped(errMessage: 'TUN 核心已停止运行且重新拉起失败。${_tailText()}'),
          );
          return;
        }
      } else if (!await svc.dnsPointsTo(MacosSystemProxyService.tunDnsServer)) {
        final r = await svc.backupAndSetDns(
          MacosSystemProxyService.tunDnsServer,
        );
        if (r == MacosProxyResult.ok) {
          emitLogs([ClientLog(level: 3, message: '[守卫] DNS 已重新指向隧道')]);
        }
      }
    }
    if (_systemProxyWanted || _systemProxyApplied) {
      final repair = await svc.repairSystemProxy(
        port: _mixedPort,
        username: _mixedUsername,
        password: _mixedPassword,
      );
      if (repair.repaired) {
        _systemProxyApplied = true;
        emitLogs([ClientLog(level: 3, message: '[守卫] 系统代理已按新网络服务重写')]);
      } else if (repair.result != MacosProxyResult.ok) {
        emitLogs([
          ClientLog(
            level: 2,
            message: '[守卫] 系统代理重写失败（${repair.result}），原始错误见上',
          ),
        ]);
      }
    }
  }

  String _tailText() => _logTail.isEmpty
      ? ''
      : '\n${_logTail.skip(_logTail.length > 5 ? _logTail.length - 5 : 0).join('\n')}';

  Future<bool> _waitClashApiReady() async {
    for (var i = 0; i < 50; i++) {
      if (_stopping) return false;
      try {
        await ClashHttpClient().getClashMode();
        return true;
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
    return false;
  }

  void _onCoreExit(int code, io.Directory dir) {
    final wasStopping = _stopping;
    _core = null;
    _stopping = false;
    unawaited(
      io.File(
        p.join(dir.path, MacosConstants.corePidFileName),
      ).delete().catchError((_) => io.File('')),
    );
    if (wasStopping) {
      emitProxyState(ProxyState.stopped);
      return;
    }
    // 意外退出（启动失败/崩溃）：先恢复系统代理与 DNS 再
    // 报状态，不留指向死端口的系统代理与隧道 DNS。
    unawaited(
      _proxyService(dir.path).disable(port: _mixedPort).then((_) async {
        await _proxyService(dir.path).restoreDns();
        _systemProxyApplied = false;
        emitProxyState(
          ProxyStopped(errMessage: '代理核心已停止运行（退出码 $code）。${_tailText()}'),
        );
      }),
    );
  }

  @override
  Future<void> stopVpn() async {
    final dir = await ProfileStorage().getStorageDirectory();
    final svc = _proxyService(dir.path);
    if (_core == null && _rootCorePid == null) {
      // 核心已不在也要恢复系统代理与 DNS（崩溃恢复失败后
      // 的重试入口）；disable 无备份时只清本机回环残留，
      // restoreDns 无备份只扫隧道 DNS 残留。
      await svc.disable(port: _mixedPort);
      await svc.restoreDns();
      emitProxyState(ProxyState.stopped);
      return;
    }
    emitProxyState(ProxyState.stopping);
    _stopping = true;
    // 先恢复系统代理与 DNS 再停核心，流量不撞死端口、
    // 解析不撞已拆的隧道。
    await svc.disable(port: _mixedPort);
    await svc.restoreDns();
    _systemProxyApplied = false;
    _stopRootCoreWatch();
    if (_rootCorePid != null) {
      await svc.stopCoreViaHelper();
      _rootCorePid = null;
      emitProxyState(ProxyState.stopped);
      return;
    }
    final proc = _core!;
    proc.kill(io.ProcessSignal.sigterm);
    try {
      await proc.exitCode.timeout(const Duration(seconds: 5));
    } catch (_) {
      proc.kill(io.ProcessSignal.sigkill);
      try {
        await proc.exitCode.timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
  }

  /// 配置重载 = 重启核心进程（与插件 serviceReload 口径一致，
  /// 会闪断 1-2 秒）；系统代理在 stop/start 里恢复再设置。
  @override
  Future<void> serviceReload() async {
    if (_core == null) {
      await startVpn();
      return;
    }
    await stopVpn();
    await startVpn();
  }

  @override
  Future<void> setClashMode(String mode) async {
    await ClashHttpClient().setClashMode(mode);
    unawaited(_refreshClashMode());
  }

  @override
  Future<void> selectOutbound({
    required String groupTag,
    required String outboundTag,
  }) async {
    await ClashHttpClient().setOutbound(
      groupTag: groupTag,
      outboundTag: outboundTag,
    );
  }

  @override
  Future<void> setGroupExpand({
    required String groupTag,
    required bool isExpand,
  }) async {}

  @override
  Future<void> urlTest({required String groupTag}) async {
    await ClashHttpClient().testGroup(groupTag);
  }

  @override
  Future<String> getSingBoxVersion() async => '1.14.4';

  // —— 状态流（与 Windows 实现同口径：新订阅者立即拿当前状态）——

  ProxyState _lastProxyState = ProxyState.stopped;
  StreamController<ProxyState>? _proxyStateStreamController;

  StreamController<ProxyState> get _controller {
    _proxyStateStreamController ??= StreamController<ProxyState>.broadcast();
    return _proxyStateStreamController!;
  }

  void emitProxyState(ProxyState state) {
    _lastProxyState = state;
    _controller.add(state);
    if (state == ProxyState.started) {
      unawaited(_refreshClashMode());
      _startGroupRefresh();
      _startLogSubscribe();
    } else if (state is ProxyStopped) {
      _cancelGroupRefresh();
      _cancelLogSubscribe();
    }
  }

  @override
  Stream<ProxyState> get proxyStateStream async* {
    yield _lastProxyState;
    yield* _controller.stream;
  }

  Future<void> _refreshClashMode() async {
    for (var i = 0; i < 3; i++) {
      try {
        final mode = await ClashHttpClient().getClashMode();
        emitClashMode(mode);
        return;
      } catch (e) {
        if (i < 2)
          await Future<void>.delayed(const Duration(milliseconds: 800));
      }
    }
  }

  int _groupRefreshGeneration = 0;

  void _startGroupRefresh() {
    final gen = ++_groupRefreshGeneration;
    unawaited(_refreshClientGroup(gen));
  }

  void _cancelGroupRefresh() {
    _groupRefreshGeneration++;
  }

  Future<void> _refreshClientGroup(int gen) async {
    while (gen == _groupRefreshGeneration) {
      try {
        final groups = await ClashHttpClient().getGroups();
        if (gen == _groupRefreshGeneration) emitClientGroups(groups);
      } catch (e) {
        debugPrint('拉取 proxies 失败: $e');
      }
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }

  StreamController<ClientClashMode>? _clashModeStreamController;
  ClientClashMode? _lastClashMode;

  StreamController<ClientClashMode> get _clashModeController {
    _clashModeStreamController ??=
        StreamController<ClientClashMode>.broadcast();
    return _clashModeStreamController!;
  }

  void emitClashMode(ClientClashMode mode) {
    _lastClashMode = mode;
    _clashModeController.add(mode);
  }

  @override
  Stream<ClientClashMode> get clashModeStream async* {
    if (_lastClashMode != null) yield _lastClashMode!;
    yield* _clashModeController.stream;
  }

  StreamController<List<ClientGroup>>? _clientGroupStreamController;
  List<ClientGroup>? _clientGroups;

  StreamController<List<ClientGroup>> get _clientGroupController {
    _clientGroupStreamController ??=
        StreamController<List<ClientGroup>>.broadcast();
    return _clientGroupStreamController!;
  }

  void emitClientGroups(List<ClientGroup> groups) {
    _clientGroups = groups;
    _clientGroupController.add(groups);
  }

  @override
  Stream<List<ClientGroup>> get groupStream async* {
    if (_clientGroups != null) yield _clientGroups!;
    yield* _clientGroupController.stream;
  }

  StreamController<List<ClientLog>>? _logStreamController;

  StreamController<List<ClientLog>> get _logController {
    _logStreamController ??= StreamController<List<ClientLog>>.broadcast();
    return _logStreamController!;
  }

  void emitLogs(List<ClientLog> logs) {
    _logController.add(logs);
  }

  @override
  Stream<List<ClientLog>> get logStream => _logController.stream;

  StreamSubscription<List<ClientLog>>? _logSubscription;
  Timer? _logReconnectTimer;

  void _startLogSubscribe() {
    _cancelLogSubscribe();
    _logSubscription = ClashHttpClient().subscribeLogs().listen(
      emitLogs,
      onError: (Object e) => debugPrint('日志流订阅出错: $e'),
      onDone: _scheduleLogReconnect,
    );
  }

  void _cancelLogSubscribe() {
    _logReconnectTimer?.cancel();
    _logReconnectTimer = null;
    unawaited(_logSubscription?.cancel());
    _logSubscription = null;
  }

  void _scheduleLogReconnect() {
    if (_lastProxyState != ProxyState.started) return;
    _logReconnectTimer?.cancel();
    _logReconnectTimer = Timer(const Duration(seconds: 2), () {
      if (_lastProxyState == ProxyState.started) _startLogSubscribe();
    });
  }

  void dispose() {
    _stopRootCoreWatch();
    _cancelGroupRefresh();
    _cancelLogSubscribe();
    _proxyStateStreamController?.close();
    _proxyStateStreamController = null;
    _clashModeStreamController?.close();
    _clashModeStreamController = null;
    _clientGroupStreamController?.close();
    _clientGroupStreamController = null;
    _logStreamController?.close();
    _logStreamController = null;
  }
}
