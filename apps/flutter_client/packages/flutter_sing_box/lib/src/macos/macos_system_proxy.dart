import 'dart:convert';
import 'dart:io' as io;

import 'package:flutter/foundation.dart';
import 'package:flutter_sing_box/src/storage/cs_settings_storage.dart';
import 'package:path/path.dart' as p;

import 'macos_constants.dart';

/// 一条网络服务上一种代理（web / secureweb / socks）的原设置。
class MacosProxyEntry {
  const MacosProxyEntry({
    required this.enabled,
    this.server = '',
    this.port = 0,
    this.authenticated = false,
    this.username = '',
  });

  final bool enabled;
  final String server;
  final int port;
  final bool authenticated;
  final String username;

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'server': server,
    'port': port,
    'authenticated': authenticated,
    'username': username,
  };

  factory MacosProxyEntry.fromJson(Map<String, dynamic> json) =>
      MacosProxyEntry(
        enabled: json['enabled'] == true,
        server: json['server'] as String? ?? '',
        port: (json['port'] as num?)?.toInt() ?? 0,
        authenticated: json['authenticated'] == true,
        username: json['username'] as String? ?? '',
      );
}

/// 命令执行器签名（便于单测注入，默认真跑 networksetup / osascript）。
typedef MacosCommandRunner =
    Future<io.ProcessResult> Function(
      String executable,
      List<String> arguments,
    );

/// 系统代理设置/恢复的结果分型（0.1.85，0.1.86 补 denied/helperFailed）：调用方按型给提示，
/// 取消授权与授权失败不再和普通失败混成一句「手动设置」。
enum MacosProxyResult {
  /// 全部命令成功（直调或授权后）。
  ok,

  /// 用户在管理员授权弹窗点了取消，授权脚本没有执行。
  cancelled,

  /// 管理员授权本身失败（密码不对被拒、授权服务报错等）。
  authFailed,

  /// 自动化被系统拒绝（osascript -1743）：系统设置隐私与安全性
  /// 里本应用的自动化权限被关，授权弹窗根本弹不出来（0.1.86）。
  denied,

  /// 特权助手安装失败且本批命令也没落地（安装脚本 stderr 标记
  /// IH_HELPER_INSTALL_FAIL，0.1.86）。
  helperFailed,

  /// 其他失败（无网络服务、命令在授权后仍失败、回读核对不过等）。
  failed,
}

/// macOS 系统代理（networksetup）：开启前备份每个网络服务的原设置，
/// 关闭时逐项恢复；崩溃遗留靠备份文件＋[CsSettingsStorage.systemProxyActive]
/// 标志在下次启动自愈（见 FlutterSingBoxMacOS.init）。
///
/// 只处理启用的网络服务（`-listallnetworkservices` 里不带 `*` 前缀的）；
/// web / secureweb / socks 三种一起设到本机 mixed 入站（注意 SOCKS
/// 的 networksetup 命令中缀是 socksfirewall，不是 socks——0.1.86
/// 修：此前拼出不存在的 -getsocksproxy 等，备份读 SOCKS 直接失败，
/// 根本走不到授权路径，真机不弹窗只报通用失败）。mixed 入站
/// HTTP+SOCKS 合一，同一个端口两种协议都认。原设置带密码的条目恢复不了密码
/// （networksetup 读不出密码），恢复时只还原开关/地址/端口/用户名，
/// 这是系统工具本身的限制，记录在案。
///
/// 权限口径（0.1.85）：改系统网络偏好需要管理员权限，标准账号直调
/// networksetup 会失败。一轮开关的全部写命令依次走三条路：
/// ①直调（管理员账号通常直接成功、不弹窗，授权仍有效时也不弹）；
/// ②特权助手（launchd daemon，首次授权时安装，之后开关免弹）；
/// ③osascript 管理员授权：一次弹窗同时（重）装助手并执行本批命令，
/// 助手被删/失效时自动走这条恢复，不卡死。不缓存「已授权」状态
/// 跳过直调校验，也不无条件每次都弹。SMAppService 要求应用签名，
/// 未签名 DMG 用不了，所以助手走 launchd 手工安装路径。
/// networksetup 的权限错误文案随系统版本/语言变化，按文案判
/// 「是不是权限问题」不可靠，所以直调失败一律往下兜底；命令都是
/// 幂等赋值，整批重跑无副作用。读命令（-get*）不需要权限，始终直调。

/// 系统代理失败日志回调（0.1.86）：每条失败命令记一行
/// （命令名＋exit 码＋stderr 摘要，已脱敏不含密码参数），
/// 平台类接到日志页，用户能看到原始错误；默认 debugPrint。
typedef MacosProxyLog = void Function(String message);

class MacosSystemProxyService {
  MacosSystemProxyService({
    required this.storageDir,
    MacosCommandRunner? runner,
    String? helperDataDir,
    MacosProxyLog? onLog,
    this._helperTimeout = const Duration(seconds: 8),
  }) : _runner = runner ?? io.Process.run,
       _helperDataDir = helperDataDir ?? defaultHelperDataDir,
       _onLog = onLog ?? debugPrint;

  final MacosProxyLog _onLog;

  void _log(String message) {
    try {
      _onLog(message);
    } catch (_) {
      // 日志回调失败不影响代理设置本身。
    }
  }

  /// stderr/stdout 摘要：压成一行、截断，[secrets]（密码等）
  /// 出现处抹掉，日志里不落凭据。
  @visibleForTesting
  static String summarizeOutput(
    String text, {
    List<String> secrets = const [],
  }) {
    var out = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    for (final secret in secrets) {
      if (secret.isNotEmpty) out = out.replaceAll(secret, '***');
    }
    if (out.length > 300) out = '${out.substring(0, 300)}…';
    return out;
  }

  /// 一条命令失败的日志行：只记命令名不记参数（参数里可能有
  /// 代理密码）；stderr 为空时用 stdout 摘要（networksetup 有些
  /// 错误打在 stdout）。
  void _logCommandFailure(
    String what,
    io.ProcessResult r, {
    List<String> secrets = const [],
  }) {
    final err = summarizeOutput('${r.stderr}', secrets: secrets);
    final detail = err.isNotEmpty
        ? 'stderr=$err'
        : 'stdout=${summarizeOutput('${r.stdout}', secrets: secrets)}';
    _log('$what 失败 exit=${r.exitCode} $detail');
  }

  /// 命令参数里的密码（带鉴权的 set 命令第 7 个参数），供日志脱敏。
  static List<String> _secretsOf(List<List<String>> commands) => [
    for (final args in commands)
      if (args.length == 7 && args[4] == 'on') args[6],
  ];

  /// 备份文件所在目录（插件存储目录）。
  final String storageDir;
  final MacosCommandRunner _runner;
  final String _helperDataDir;
  final Duration _helperTimeout;

  /// 特权助手标识与安装路径（launchd daemon，root 运行）。
  static const helperLabel = 'com.zhexuexi.client.proxy-helper';
  static const helperPath =
      '/Library/PrivilegedHelperTools/com.zhexuexi.client.proxy-helper';
  static const helperPlistPath =
      '/Library/LaunchDaemons/com.zhexuexi.client.proxy-helper.plist';
  static const defaultHelperDataDir =
      '/Library/Application Support/com.zhexuexi.client.proxy-helper';

  /// 助手脚本版本：不一致视为失效，下次需要时授权重装。
  /// 0.1.86 升 '2'：旧助手白名单里 SOCKS 命令名是错的
  /// （-setsocksproxy），须授权重装换新白名单。
  static const helperVersion = '2';

  static const _kinds = ['web', 'secureweb', 'socks'];

  /// kind → networksetup 命令中缀。备份 JSON 键保持 kind 本身
  /// （'socks'）不变，兼容已落盘备份；只有命令名用中缀。
  @visibleForTesting
  static String commandInfix(String kind) => switch (kind) {
    'socks' => 'socksfirewall',
    _ => kind,
  };

  io.File get _backupFile =>
      io.File(p.join(storageDir, MacosConstants.systemProxyBackupFileName));

  /// 原设置备份文件是否还在（0.1.88 自愈判定）：enable 写备份
  /// 在前、置 systemProxyActive 标志在后，崩溃落在两者之间时
  /// 标志是 false 但系统代理已指向本机——init 自愈不能只看
  /// 标志，备份在也要恢复。
  Future<bool> hasBackup() => _backupFile.exists();

  Future<io.ProcessResult> _ns(List<String> args) =>
      _runner('/usr/sbin/networksetup', args);

  /// 解析 `-listallnetworkservices` 输出：首行是说明，`*` 前缀是停用服务。
  @visibleForTesting
  static List<String> parseNetworkServices(String output) {
    final lines = output.split('\n');
    final services = <String>[];
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty) continue;
      if (i == 0 && line.contains('denotes')) continue;
      if (line.startsWith('*')) continue;
      services.add(line);
    }
    return services;
  }

  /// 解析 `-getwebproxy` 等输出（Enabled/Server/Port/Authenticated Proxy Enabled）。
  @visibleForTesting
  static MacosProxyEntry parseProxyEntry(String output) {
    var enabled = false;
    var server = '';
    var port = 0;
    var authenticated = false;
    var username = '';
    for (final raw in output.split('\n')) {
      final idx = raw.indexOf(':');
      if (idx < 0) continue;
      final key = raw.substring(0, idx).trim();
      final value = raw.substring(idx + 1).trim();
      switch (key) {
        case 'Enabled':
          enabled = value == 'Yes';
        case 'Server':
          server = value;
        case 'Port':
          port = int.tryParse(value) ?? 0;
        case 'Authenticated Proxy Enabled':
          authenticated = value == '1';
        case 'Username':
          username = value;
      }
    }
    return MacosProxyEntry(
      enabled: enabled,
      server: server,
      port: port,
      authenticated: authenticated,
      username: username,
    );
  }

  /// 设一种代理的命令参数（纯函数，单测钉死）。
  @visibleForTesting
  static List<String> setProxyArgs(
    String kind,
    String service,
    String host,
    int port, {
    String? username,
    String? password,
  }) {
    final args = ['-set${commandInfix(kind)}proxy', service, host, '$port'];
    if (username != null && username.isNotEmpty) {
      args.addAll(['on', username, password ?? '']);
    } else {
      // 显式关鉴权：不写会继承原代理的 authenticated 标志与用户名，
      // 浏览器拿旧凭据向本机 mixed 鉴权反复弹密码框。
      args.add('off');
    }
    return args;
  }

  /// 恢复一种代理的命令参数组（先写地址再定开关；原设置没地址时只关）。
  @visibleForTesting
  static List<List<String>> restoreProxyArgs(
    String kind,
    String service,
    MacosProxyEntry entry,
  ) {
    final cmds = <List<String>>[];
    if (entry.server.isNotEmpty && entry.port > 0) {
      final args = [
        '-set${commandInfix(kind)}proxy',
        service,
        entry.server,
        '${entry.port}',
      ];
      if (entry.authenticated && entry.username.isNotEmpty) {
        // 密码读不回来，只能占位空密码；用户原代理若带密码需手动重填。
        args.addAll(['on', entry.username, '']);
      } else {
        args.add('off');
      }
      cmds.add(args);
    }
    cmds.add([
      '-set${commandInfix(kind)}proxystate',
      service,
      entry.enabled ? 'on' : 'off',
    ]);
    return cmds;
  }

  /// shell 单引号转义：值里的单引号、空格、$、反引号、分号等
  /// 一律按字面量传给 networksetup（服务名带空格是常态，
  /// 密码/用户名是用户可控值，防注入）。
  @visibleForTesting
  static String shellQuote(String value) =>
      "'${value.replaceAll("'", "'\\''")}'";

  /// 一批 networksetup 写命令拼成 shell 脚本：逐条执行、任一条失败
  /// 记 fail 但继续跑完其余（与直调的尽力而为口径一致），
  /// 退出码汇总成败。
  @visibleForTesting
  static String buildShellScript(List<List<String>> commands) {
    final lines = <String>['fail=0'];
    for (final args in commands) {
      final quoted = args.map(shellQuote).join(' ');
      lines.add('/usr/sbin/networksetup $quoted || fail=1');
    }
    // 失败标记打 stderr，osascript 错误信息里带出来供分型（0.1.86）。
    lines.add('if [ \$fail -ne 0 ]; then echo IH_PROXY_CMD_FAIL >&2; fi');
    lines.add('exit \$fail');
    return lines.join('\n');
  }

  /// 授权执行的 AppleScript：shell 脚本 base64 后传递，服务名/密码里
  /// 的引号、反斜杠、换行都不用再过 AppleScript 字符串转义这一层。
  /// [prompt] 显示在系统授权弹窗里，说明为什么要管理员密码。
  @visibleForTesting
  static String buildOsascript(List<List<String>> commands, String prompt) {
    final encoded = base64Encode(utf8.encode(buildShellScript(commands)));
    final safePrompt = prompt.replaceAll('\\', '\\\\').replaceAll('"', '\\"');
    return 'do shell script "printf \'%s\' \'$encoded\' | '
        '/usr/bin/base64 -D | /bin/sh" '
        'with prompt "$safePrompt" with administrator privileges';
  }

  /// osascript 结果分型：-128 是用户取消；-1743 是自动化被系统
  /// 拒绝（denied）；安装脚本标记 IH_HELPER_INSTALL_FAIL 是助手
  /// 安装失败（helperFailed）；-60007 等授权类错误归 authFailed；
  /// IH_PROXY_CMD_FAIL 与其余（脚本里命令失败等）归 failed。
  @visibleForTesting
  static MacosProxyResult classifyOsascriptResult(int exitCode, String stderr) {
    if (exitCode == 0) return MacosProxyResult.ok;
    final text = stderr.toLowerCase();
    if (text.contains('-128') ||
        text.contains('user canceled') ||
        text.contains('user cancelled')) {
      return MacosProxyResult.cancelled;
    }
    if (text.contains('-1743') ||
        text.contains('not authorized to send apple events') ||
        text.contains('apple events')) {
      return MacosProxyResult.denied;
    }
    if (stderr.contains('IH_HELPER_INSTALL_FAIL')) {
      return MacosProxyResult.helperFailed;
    }
    if (text.contains('-60007') ||
        text.contains('authorization') ||
        text.contains('administrator')) {
      return MacosProxyResult.authFailed;
    }
    return MacosProxyResult.failed;
  }

  Future<List<String>> _services() async {
    final r = await _ns(['-listallnetworkservices']);
    if (r.exitCode != 0) {
      _logCommandFailure('networksetup -listallnetworkservices', r);
      return const [];
    }
    return parseNetworkServices(r.stdout as String);
  }

  // enable/disable 串行锁：崩溃恢复与新一轮 enable 不交错，
  // 防把本应用自己的设置备份成“原设置”。
  Future<void> _chain = Future.value();
  Future<MacosProxyResult> _serialized(Future<MacosProxyResult> Function() op) {
    final run = _chain.then((_) => op());
    _chain = run.then((_) {}, onError: (_) {});
    return run;
  }

  /// 执行一批写命令：直调 → 特权助手 → osascript 授权（装助手＋执行）。
  /// [anyApplied] 表示直调阶段已有命令落地（授权被取消时要回滚，
  /// 一条没落地则什么都没变、不用再弹一次授权去回滚）。
  Future<({MacosProxyResult result, bool anyApplied})> _runBatch(
    List<List<String>> commands,
    String prompt,
  ) async {
    if (commands.isEmpty) {
      return (result: MacosProxyResult.ok, anyApplied: false);
    }
    var anyApplied = false;
    var allOk = true;
    for (final args in commands) {
      try {
        final r = await _ns(args);
        if (r.exitCode == 0) {
          anyApplied = true;
        } else {
          allOk = false;
          _logCommandFailure(
            'networksetup ${args.first}（直调）',
            r,
            secrets: _secretsOf([args]),
          );
        }
      } catch (e) {
        allOk = false;
        _log('networksetup ${args.first}（直调）异常: $e');
      }
    }
    if (allOk) return (result: MacosProxyResult.ok, anyApplied: anyApplied);
    // 特权助手在位就经它执行，不弹窗；不可用/超时往下走授权重装。
    final helperResult = await _tryHelper(commands);
    if (helperResult != null) {
      return (result: helperResult, anyApplied: true);
    }
    try {
      final uid = await _currentUid();
      final script = uid > 0
          ? buildInstallOsascript(commands, prompt, uid)
          : buildOsascript(commands, prompt);
      final r = await _runner('/usr/bin/osascript', ['-e', script]);
      final result = classifyOsascriptResult(r.exitCode, '${r.stderr}');
      if (result != MacosProxyResult.ok) {
        _logCommandFailure(
          'osascript 授权执行（结果 $result）',
          r,
          secrets: _secretsOf(commands),
        );
      } else if ('${r.stderr}'.contains('IH_HELPER_INSTALL_FAIL')) {
        // 命令落地但助手没装上：本次连接可用，下次开关会再弹窗
        // 重装；记一行日志说明，不把成功报成失败。
        _log(
          '特权助手安装失败（本批命令已执行，下次开关将重新授权安装）: '
          '${summarizeOutput('${r.stderr}', secrets: _secretsOf(commands))}',
        );
      }
      return (result: result, anyApplied: anyApplied);
    } catch (e) {
      _log('osascript 授权执行异常: $e');
      return (result: MacosProxyResult.failed, anyApplied: anyApplied);
    }
  }

  Future<int> _currentUid() async {
    try {
      final r = await _runner('/usr/bin/id', ['-u']);
      if (r.exitCode == 0) return int.tryParse('${r.stdout}'.trim()) ?? 0;
    } catch (_) {}
    return 0;
  }

  /// 经特权助手执行一批命令：请求文件写进助手请求目录（launchd
  /// WatchPaths 唤醒助手），等响应文件。助手未装/版本不符/目录
  /// 不可写/超时返回 null，调用方走授权（重）装；助手回了结果
  /// 就按结果返回，不重复弹窗。
  Future<MacosProxyResult?> _tryHelper(List<List<String>> commands) async {
    if (!commands.every(isHelperCommandAllowed)) return null;
    try {
      final versionFile = io.File(p.join(_helperDataDir, 'version'));
      if (!await versionFile.exists()) return null;
      if ((await versionFile.readAsString()).trim() != helperVersion) {
        return null;
      }
      final reqDir = io.Directory(p.join(_helperDataDir, 'requests'));
      final resDir = io.Directory(p.join(_helperDataDir, 'responses'));
      if (!await reqDir.exists() || !await resDir.exists()) return null;
      final id = '${DateTime.now().microsecondsSinceEpoch}-${commands.length}';
      final body = commands
          .map(
            (args) => args.map((a) => base64Encode(utf8.encode(a))).join(' '),
          )
          .join('\n');
      final tmp = io.File(p.join(reqDir.path, '$id.tmp'));
      await tmp.writeAsString(body);
      await tmp.rename(p.join(reqDir.path, '$id.req'));
      final resFile = io.File(p.join(resDir.path, '$id.res'));
      final deadline = DateTime.now().add(_helperTimeout);
      while (DateTime.now().isBefore(deadline)) {
        if (await resFile.exists()) {
          final text = (await resFile.readAsString()).trim();
          try {
            await resFile.delete();
          } catch (_) {}
          if (text != 'ok') _log('特权助手执行失败（响应 $text）');
          return text == 'ok' ? MacosProxyResult.ok : MacosProxyResult.failed;
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      _log('特权助手响应超时，走授权重装');
      // 超时：助手失效，撤回请求（可能已被助手取走，删不到就算了），
      // 调用方走授权重装并执行本批，不卡死。
      try {
        await io.File(p.join(reqDir.path, '$id.req')).delete();
      } catch (_) {}
      return null;
    } catch (e) {
      _log('特权助手不可用，走授权路径: $e');
      return null;
    }
  }

  /// 助手命令白名单（与助手脚本内校验同口径，纯函数单测钉死）：
  /// 只接受设置/恢复系统代理的固定命令集，参数形态严格校验，
  /// 不接受任意命令。
  @visibleForTesting
  static bool isHelperCommandAllowed(List<String> args) {
    if (args.isEmpty) return false;
    final hostPattern = RegExp(r'^[A-Za-z0-9._-]+$');
    bool serviceOk(String v) => v.isNotEmpty && v.length <= 256;
    switch (args.first) {
      case '-setwebproxy':
      case '-setsecurewebproxy':
      case '-setsocksfirewallproxy':
        if (args.length != 5 && args.length != 7) return false;
        if (!serviceOk(args[1]) || !hostPattern.hasMatch(args[2])) {
          return false;
        }
        final port = int.tryParse(args[3]);
        if (port == null || port < 1 || port > 65535) return false;
        if (args.length == 5) return args[4] == 'off';
        return args[4] == 'on' &&
            args[5].length <= 256 &&
            args[6].length <= 256;
      case '-setwebproxystate':
      case '-setsecurewebproxystate':
      case '-setsocksfirewallproxystate':
      case '-setautoproxystate':
        return args.length == 3 &&
            serviceOk(args[1]) &&
            (args[2] == 'on' || args[2] == 'off');
      case '-setautoproxyurl':
        return args.length == 3 &&
            serviceOk(args[1]) &&
            (args[2].startsWith('http://') || args[2].startsWith('https://')) &&
            !args[2].contains(RegExp(r'\s'));
      default:
        return false;
    }
  }

  /// 特权助手脚本（root 运行，launchd WatchPaths 唤醒）：只处理
  /// 请求目录里属主为安装用户 uid 的请求文件，逐条按白名单校验
  /// 后以 argv 形式执行 networksetup（不经 shell 再解析），
  /// 结果写响应文件。请求/响应目录属主为安装用户且 700，
  /// 其他本机用户进不来；未签名应用无法做代码签名校验调用方，
  /// 这是当前上限，记录在案。
  @visibleForTesting
  static String buildHelperScript(int ownerUid) =>
      '''#!/bin/sh
REQ_DIR=${shellQuote('$defaultHelperDataDir/requests')}
RES_DIR=${shellQuote('$defaultHelperDataDir/responses')}
OWNER_UID=$ownerUid
NS=/usr/sbin/networksetup
for req in "\$REQ_DIR"/*.req; do
  [ -e "\$req" ] || continue
  id=\$(basename "\$req" .req)
  case "\$id" in *[!A-Za-z0-9_-]*|'') rm -f "\$req"; continue;; esac
  owner=\$(stat -f %u "\$req" 2>/dev/null)
  if [ "\$owner" != "\$OWNER_UID" ]; then rm -f "\$req"; continue; fi
  fail=0
  while IFS= read -r line || [ -n "\$line" ]; do
    [ -n "\$line" ] || continue
    set --
    for enc in \$line; do
      arg=\$(printf %s "\$enc" | /usr/bin/base64 -D 2>/dev/null) || fail=1
      set -- "\$@" "\$arg"
    done
    valid=1
    case "\$1" in
      -setwebproxy|-setsecurewebproxy|-setsocksfirewallproxy)
        if [ \$# -ne 5 ] && [ \$# -ne 7 ]; then valid=0; fi
        case "\$3" in *[!A-Za-z0-9._-]*|'') valid=0;; esac
        case "\$4" in *[!0-9]*|'') valid=0;; esac
        if [ "\$4" -lt 1 ] 2>/dev/null || [ "\$4" -gt 65535 ] 2>/dev/null; then valid=0; fi
        if [ \$# -eq 5 ]; then [ "\$5" = off ] || valid=0; else [ "\$5" = on ] || valid=0; fi
        ;;
      -setwebproxystate|-setsecurewebproxystate|-setsocksfirewallproxystate|-setautoproxystate)
        [ \$# -eq 3 ] || valid=0
        [ "\$3" = on ] || [ "\$3" = off ] || valid=0
        ;;
      -setautoproxyurl)
        [ \$# -eq 3 ] || valid=0
        case "\$3" in http://*|https://*) ;; *) valid=0;; esac
        case "\$3" in *[[:space:]]*) valid=0;; esac
        ;;
      *) valid=0;;
    esac
    case "\$2" in '' ) valid=0;; esac
    if [ \${#2} -gt 256 ]; then valid=0; fi
    if [ \$valid -eq 1 ]; then "\$NS" "\$@" || fail=1; else fail=1; fi
  done < "\$req"
  rm -f "\$req"
  if [ \$fail -eq 0 ]; then printf ok > "\$RES_DIR/\$id.res"; else printf fail > "\$RES_DIR/\$id.res"; fi
done
exit 0
''';

  /// 助手的 launchd 配置：WatchPaths 盯请求目录，有请求才唤醒，
  /// 不常驻进程。
  @visibleForTesting
  static String buildHelperPlist() =>
      '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$helperLabel</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/sh</string>
    <string>$helperPath</string>
  </array>
  <key>WatchPaths</key>
  <array>
    <string>$defaultHelperDataDir/requests</string>
  </array>
  <key>ProcessType</key>
  <string>Background</string>
</dict>
</plist>
''';

  /// 一次授权的安装＋执行脚本：装/重装特权助手（脚本与 plist
  /// root 属主、数据目录绑定当前用户 uid 700），再执行本批命令。
  /// 一次授权的安装＋执行脚本：装/重装特权助手（脚本与 plist
  /// root 属主、数据目录绑定当前用户 uid 700），再执行本批命令。
  /// 助手安装与命令执行分开计失败（0.1.86）：安装失败打
  /// IH_HELPER_INSTALL_FAIL、命令失败打 IH_PROXY_CMD_FAIL 到
  /// stderr 供分型；只有命令失败才非零退出——助手没装上但命令
  /// 落地时本次连接可用，下次开关再弹窗重装，不报失败。
  @visibleForTesting
  static String buildInstallScript(List<List<String>> commands, int uid) {
    final helperB64 = base64Encode(utf8.encode(buildHelperScript(uid)));
    final plistB64 = base64Encode(utf8.encode(buildHelperPlist()));
    final lines = <String>[
      'installFail=0',
      'cmdFail=0',
      'mkdir -p ${shellQuote('$defaultHelperDataDir/requests')} '
          '${shellQuote('$defaultHelperDataDir/responses')} '
          '/Library/PrivilegedHelperTools || installFail=1',
      "printf %s '$helperB64' | /usr/bin/base64 -D > ${shellQuote(helperPath)} || installFail=1",
      'chown root:wheel ${shellQuote(helperPath)} || installFail=1; '
          'chmod 755 ${shellQuote(helperPath)} || installFail=1',
      "printf %s '$plistB64' | /usr/bin/base64 -D > ${shellQuote(helperPlistPath)} || installFail=1",
      'chown root:wheel ${shellQuote(helperPlistPath)} || installFail=1; '
          'chmod 644 ${shellQuote(helperPlistPath)} || installFail=1',
      'chown $uid ${shellQuote(defaultHelperDataDir)} '
          '${shellQuote('$defaultHelperDataDir/requests')} '
          '${shellQuote('$defaultHelperDataDir/responses')} || installFail=1; '
          'chmod 700 ${shellQuote(defaultHelperDataDir)} '
          '${shellQuote('$defaultHelperDataDir/requests')} '
          '${shellQuote('$defaultHelperDataDir/responses')} || installFail=1',
      "printf %s '$helperVersion' > ${shellQuote('$defaultHelperDataDir/version')} || installFail=1; "
          'chmod 644 ${shellQuote('$defaultHelperDataDir/version')} || installFail=1',
      'launchctl bootout system/$helperLabel 2>/dev/null',
      'launchctl bootstrap system ${shellQuote(helperPlistPath)} || '
          'launchctl kickstart system/$helperLabel || installFail=1',
    ];
    for (final args in commands) {
      lines.add(
        '/usr/sbin/networksetup ${args.map(shellQuote).join(' ')} || cmdFail=1',
      );
    }
    lines.add(
      'if [ \$installFail -ne 0 ]; then echo IH_HELPER_INSTALL_FAIL >&2; fi',
    );
    lines.add('if [ \$cmdFail -ne 0 ]; then echo IH_PROXY_CMD_FAIL >&2; fi');
    lines.add('exit \$cmdFail');
    return lines.join('\n');
  }

  /// 安装＋执行的授权 AppleScript（脚本 base64 传递，同 buildOsascript）。
  @visibleForTesting
  static String buildInstallOsascript(
    List<List<String>> commands,
    String prompt,
    int uid,
  ) {
    final encoded = base64Encode(
      utf8.encode(buildInstallScript(commands, uid)),
    );
    final safePrompt = prompt.replaceAll('\\', '\\\\').replaceAll('"', '\\"');
    return 'do shell script "printf \'%s\' \'$encoded\' | '
        '/usr/bin/base64 -D | /bin/sh" '
        'with prompt "$safePrompt" with administrator privileges';
  }

  /// 解析 `-getautoproxyurl` 输出（URL/Enabled）。
  @visibleForTesting
  static ({String url, bool enabled}) parseAutoProxy(String output) {
    var url = '';
    var enabled = false;
    for (final raw in output.split('\n')) {
      final idx = raw.indexOf(':');
      if (idx < 0) continue;
      final key = raw.substring(0, idx).trim();
      final value = raw.substring(idx + 1).trim();
      if (key == 'URL') url = value == '(null)' ? '' : value;
      if (key == 'Enabled') enabled = value == 'Yes';
    }
    return (url: url, enabled: enabled);
  }

  /// 开启系统代理指向 127.0.0.1:[port]。先备份原设置（含 PAC）落盘，
  /// 再整批设置并回读核对；失败回滚并返回分型结果，调用方
  /// 不得报 started（防无权限时假运行、流量直连）。
  Future<MacosProxyResult> enable({
    required int port,
    String? username,
    String? password,
  }) => _serialized(() async {
    final services = await _services();
    if (services.isEmpty) return MacosProxyResult.failed;
    final reuseBackup =
        CsSettingsStorage().systemProxyActive && await _backupFile.exists();
    if (!reuseBackup) {
      final backup = <String, Map<String, dynamic>>{};
      for (final service in services) {
        final perKind = <String, dynamic>{};
        for (final kind in _kinds) {
          final r = await _ns(['-get${commandInfix(kind)}proxy', service]);
          if (r.exitCode != 0) {
            _logCommandFailure(
              'networksetup -get${commandInfix(kind)}proxy（备份读取）',
              r,
            );
            return MacosProxyResult.failed;
          }
          perKind[kind] = parseProxyEntry(r.stdout as String).toJson();
        }
        final pac = await _ns(['-getautoproxyurl', service]);
        if (pac.exitCode == 0) {
          final parsed = parseAutoProxy(pac.stdout as String);
          perKind['autoproxy'] = {'url': parsed.url, 'enabled': parsed.enabled};
        }
        backup[service] = perKind;
      }
      await io.Directory(storageDir).create(recursive: true);
      await _backupFile.writeAsString(jsonEncode(backup));
    }
    final commands = <List<String>>[];
    for (final service in services) {
      // PAC 开着会与手动代理抢生效：接管期间关 PAC，恢复时还原。
      commands.add(['-setautoproxystate', service, 'off']);
      for (final kind in _kinds) {
        commands.add(
          setProxyArgs(
            kind,
            service,
            '127.0.0.1',
            port,
            username: username,
            password: password,
          ),
        );
        commands.add(['-set${commandInfix(kind)}proxystate', service, 'on']);
      }
    }
    final batch = await _runBatch(commands, '设置系统代理需要管理员授权');
    var result = batch.result;
    // 回读核对第一个服务真生效（防命令成功但设置没落地的假运行）。
    if (result == MacosProxyResult.ok) {
      final r = await _ns(['-getwebproxy', services.first]);
      final entry = parseProxyEntry(r.stdout as String);
      if (!(r.exitCode == 0 &&
          entry.enabled &&
          entry.server == '127.0.0.1' &&
          entry.port == port)) {
        _log(
          '系统代理回读核对不过：enabled=${entry.enabled} '
          'server=${entry.server} port=${entry.port}，期望 127.0.0.1:$port',
        );
        result = MacosProxyResult.failed;
      }
    }
    if (result != MacosProxyResult.ok) {
      if (!batch.anyApplied &&
          (result == MacosProxyResult.cancelled ||
              result == MacosProxyResult.authFailed ||
              result == MacosProxyResult.denied)) {
        // 授权没执行、直调一条没落地：系统设置没被动过，
        // 不再弹一次授权去回滚。本轮新写的备份删掉、标志清掉；
        // 复用旧备份（此前已接管）则保留备份与标志供自愈。
        if (!reuseBackup) {
          try {
            if (await _backupFile.exists()) await _backupFile.delete();
          } catch (_) {}
          CsSettingsStorage().systemProxyActive = false;
        }
        return result;
      }
      final rollback = await _disableLocked();
      if (rollback != MacosProxyResult.ok) {
        // 回滚没成：保留备份并置标志，下次启动/停止再自愈。
        CsSettingsStorage().systemProxyActive = true;
      }
      return result;
    }
    CsSettingsStorage().systemProxyActive = true;
    return MacosProxyResult.ok;
  });

  /// 关闭系统代理：有备份按备份恢复；无备份只关指向本机回环的条目
  /// （本应用残留），不动用户原有代理。失败保留备份与标志供下次自愈。
  Future<MacosProxyResult> disable() => _serialized(_disableLocked);

  Future<MacosProxyResult> _disableLocked() async {
    Map<String, dynamic>? backup;
    if (await _backupFile.exists()) {
      try {
        backup =
            jsonDecode(await _backupFile.readAsString())
                as Map<String, dynamic>;
      } catch (_) {
        backup = null;
      }
    }
    final services = await _services();
    if (services.isEmpty) return MacosProxyResult.failed;
    final commands = <List<String>>[];
    var readFailed = false;
    for (final service in services) {
      final perKind = backup?[service] as Map<String, dynamic>?;
      for (final kind in _kinds) {
        final raw = perKind?[kind] as Map<String, dynamic>?;
        if (raw != null) {
          commands.addAll(
            restoreProxyArgs(kind, service, MacosProxyEntry.fromJson(raw)),
          );
        } else {
          // 无备份记录：只清本应用残留（指向回环），其余不动。
          final r = await _ns(['-get${commandInfix(kind)}proxy', service]);
          if (r.exitCode != 0) {
            _logCommandFailure(
              'networksetup -get${commandInfix(kind)}proxy（恢复读取）',
              r,
            );
            readFailed = true;
            continue;
          }
          final entry = parseProxyEntry(r.stdout as String);
          if (entry.enabled &&
              (entry.server == '127.0.0.1' || entry.server == 'localhost')) {
            commands.add([
              '-set${commandInfix(kind)}proxystate',
              service,
              'off',
            ]);
          }
        }
      }
      final pacRaw = perKind?['autoproxy'] as Map<String, dynamic>?;
      if (pacRaw != null) {
        final url = pacRaw['url'] as String? ?? '';
        if (url.isNotEmpty) {
          commands.add(['-setautoproxyurl', service, url]);
        }
        commands.add([
          '-setautoproxystate',
          service,
          pacRaw['enabled'] == true ? 'on' : 'off',
        ]);
      }
    }
    final batch = await _runBatch(commands, '恢复系统代理需要管理员授权');
    if (readFailed && batch.result == MacosProxyResult.ok) {
      // 有条目读不出来没核对到：保留备份与标志，下次再自愈。
      return MacosProxyResult.failed;
    }
    if (batch.result == MacosProxyResult.ok) {
      try {
        if (await _backupFile.exists()) await _backupFile.delete();
      } catch (_) {}
      CsSettingsStorage().systemProxyActive = false;
    }
    return batch.result;
  }
}
