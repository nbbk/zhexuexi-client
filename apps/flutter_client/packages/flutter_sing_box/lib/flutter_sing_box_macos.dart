import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;

import 'package:flutter/foundation.dart';
import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:flutter_sing_box/flutter_sing_box_platform_interface.dart';
import 'package:flutter_sing_box/src/macos/macos_constants.dart';
import 'package:flutter_sing_box/src/macos/macos_system_proxy.dart';
import 'package:flutter_sing_box/src/windows/clash_http_client.dart';
import 'package:path/path.dart' as p;

/// macOS 平台的 [FlutterSingBoxPlatform] 纯 Dart 实现（0.1.77 第一批）。
///
/// 系统代理模式：sing-box 以子进程直跑（打补丁版 darwin 二进制，
/// CI 按架构打进资产），mixed 入站当本地代理，networksetup 把系统
/// 代理指向它。不做 TUN、不做 Network Extension、不要付费账号；
/// TUN helper 是第二批。代理生命周期状态集中在 [proxyStateStream]，
/// 启动失败不抛出、经该流下发（与 Windows 口径一致）。
class FlutterSingBoxMacOS extends FlutterSingBoxPlatform {
  /// 注册本实现为平台默认实例（由 dart_plugin_registrant 调用）。
  static void registerWith() {
    FlutterSingBoxPlatform.instance = FlutterSingBoxMacOS();
  }

  io.Process? _core;
  bool _stopping = false;

  /// 系统代理服务：失败原始错误（命令名＋exit 码＋stderr 摘要，
  /// 已脱敏）经日志流进日志页（0.1.86），enable/disable/自愈/
  /// stop 全路径都接，不再只剩一句通用失败。
  MacosSystemProxyService _proxyService(String dirPath) =>
      MacosSystemProxyService(
        storageDir: dirPath,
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
    // 标志在、或备份文件在（0.1.88：崩溃落在写备份与置标志
    // 之间时标志为 false，但系统代理已指向死端口）都恢复。
    if (CsSettingsStorage().systemProxyActive ||
        await _proxyService(dir.path).hasBackup()) {
      await _proxyService(dir.path).disable();
    }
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
    if (_core != null) return;
    emitProxyState(ProxyState.starting);
    _stopping = false;
    _logTail.clear();
    final dir = await ProfileStorage().getStorageDirectory();
    final exe = p.join(dir.path, MacosConstants.singBoxFileName);
    final configPath = (await ProfileStorage().getUsingConfig()).path;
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

    // 等 Clash API 就绪再报 started（核心进程活着但 API 没起时
    // 界面拨测全失败，与 Windows helper 的 started 口径对齐）。
    final ready = await _waitClashApiReady(proc);
    if (!ready) {
      if (_core == proc) {
        // 进程没退但 API 迟迟不就绪：杀掉按启动失败报。
        proc.kill(io.ProcessSignal.sigterm);
        emitProxyState(ProxyStopped(errMessage: '代理核心启动超时。${_tailText()}'));
      }
      return;
    }
    if (_core != proc) return; // 等待期间已被停/重启
    // 系统代理模式：核心已起，把系统代理指到 mixed 入站。设置失败
    // 绝不报 started 假运行：停核心报错，原因按授权结果分型
    // （取消/授权失败/其他），手动设置只作最后兜底并写全端口。
    var proxyResult = MacosProxyResult.failed;
    var mixedPort = 2080;
    try {
      final mixed = parseMixedInbound(await io.File(configPath).readAsString());
      mixedPort = mixed.port;
      proxyResult = await _proxyService(dir.path).enable(
        port: mixed.port,
        username: mixed.username,
        password: mixed.password,
      );
    } catch (e) {
      debugPrint('macOS 设置系统代理失败: $e');
      emitLogs([ClientLog(level: 2, message: '[系统代理] 设置异常: $e')]);
    }
    if (proxyResult != MacosProxyResult.ok) {
      if (_core == proc) {
        _stopping = true;
        proc.kill(io.ProcessSignal.sigterm);
        emitProxyState(
          ProxyStopped(
            errMessage: switch (proxyResult) {
              MacosProxyResult.cancelled => '已取消管理员授权，系统代理未设置，连接已停止。',
              MacosProxyResult.authFailed =>
                '管理员授权失败，系统代理未设置。请确认管理员密码后重试，'
                    '或在系统设置里手动把代理设为 127.0.0.1:$mixedPort。',
              MacosProxyResult.denied =>
                '系统拒绝了自动化授权，系统代理未设置。请到「系统设置 → '
                    '隐私与安全性 → 自动化」检查本应用的权限后重试，'
                    '或在系统设置里手动把代理设为 127.0.0.1:$mixedPort。',
              MacosProxyResult.helperFailed =>
                '特权助手安装失败，系统代理未设置。请重试；仍失败可在'
                    '系统设置里手动把代理设为 127.0.0.1:$mixedPort，'
                    '并在日志页查看原始错误。',
              _ =>
                '设置系统代理失败。请重试，'
                    '或在系统设置里手动把代理设为 127.0.0.1:$mixedPort。'
                    '原始错误已记在日志页。',
            },
          ),
        );
      }
      return;
    }
    emitProxyState(ProxyState.started);
  }

  String _tailText() => _logTail.isEmpty
      ? ''
      : '\n${_logTail.skip(_logTail.length > 5 ? _logTail.length - 5 : 0).join('\n')}';

  Future<bool> _waitClashApiReady(io.Process proc) async {
    for (var i = 0; i < 50; i++) {
      if (_core != proc) return false;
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
    // 意外退出（启动失败/崩溃）：先恢复系统代理再报状态，
    // 不留指向死端口的系统代理。
    unawaited(
      _proxyService(dir.path).disable().then((_) {
        emitProxyState(
          ProxyStopped(errMessage: '代理核心已停止运行（退出码 $code）。${_tailText()}'),
        );
      }),
    );
  }

  @override
  Future<void> stopVpn() async {
    final proc = _core;
    if (proc == null) {
      // 核心已不在也要恢复系统代理（崩溃恢复失败后的重试入口）；
      // disable 无备份时只清本机回环残留，不动用户原设置。
      final dir = await ProfileStorage().getStorageDirectory();
      await _proxyService(dir.path).disable();
      emitProxyState(ProxyState.stopped);
      return;
    }
    emitProxyState(ProxyState.stopping);
    _stopping = true;
    final dir = await ProfileStorage().getStorageDirectory();
    // 先恢复系统代理再停核心，流量不撞死端口。
    await _proxyService(dir.path).disable();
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
