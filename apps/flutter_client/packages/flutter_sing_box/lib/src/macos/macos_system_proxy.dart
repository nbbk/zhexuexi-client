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
    String? coreBinaryPath,
    String? coreConfigPath,
    this._helperTimeout = const Duration(seconds: 8),
  }) : _runner = runner ?? io.Process.run,
       _helperDataDir = helperDataDir ?? defaultHelperDataDir,
       _coreBinaryPath =
           coreBinaryPath ?? p.join(storageDir, MacosConstants.singBoxFileName),
       _coreConfigPath =
           coreConfigPath ?? p.join(storageDir, 'using_config.json'),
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

  /// TUN 模式 root 核心的来源路径（0.1.89）：核心二进制与配置
  /// 都在应用存储目录（用户可写），授权安装时把二进制复制到
  /// root 属主的固定位置并记录 SHA-256，助手只执行那一份；
  /// 配置每次启动由助手复制到 root 目录（600）再跑，请求里
  /// 不接受任何路径参数（见 buildHelperScript）。
  final String _coreBinaryPath;
  final String _coreConfigPath;

  /// 特权助手标识与安装路径（launchd daemon，root 运行）。
  static const helperLabel = 'com.zhexuexi.client.proxy-helper';
  static const helperPath =
      '/Library/PrivilegedHelperTools/com.zhexuexi.client.proxy-helper';
  static const helperPlistPath =
      '/Library/LaunchDaemons/com.zhexuexi.client.proxy-helper.plist';

  /// 助手数据目录（0.1.89 换新路径）：目录本身 root 属主 755，
  /// 请求/响应子目录绑安装 uid 700，core 子目录 root 属主放
  /// root 核心二进制/配置/日志。旧路径（0.1.85–0.1.88）整个
  /// 目录是用户属主，root 二进制放进去可被同用户替换，不能用；
  /// 授权重装时删掉旧目录。
  static const defaultHelperDataDir =
      '/Library/Application Support/com.zhexuexi.client.helper';
  static const legacyHelperDataDir =
      '/Library/Application Support/com.zhexuexi.client.proxy-helper';

  /// root 核心固定路径（助手脚本与安装脚本同口径写死，
  /// 请求参数里不出现路径）。
  static const coreDirName = 'core';
  static const coreBinaryName = 'sing-box';
  static const coreConfigName = 'config.json';
  static const corePidName = 'core.pid';
  static const coreLogName = 'core.log';
  static const coreShaName = 'sing-box.sha256';

  /// 助手脚本版本：不一致视为失效，下次需要时授权重装。
  /// 0.1.86 升 '2'：旧助手白名单里 SOCKS 命令名是错的
  /// （-setsocksproxy），须授权重装换新白名单。
  /// 0.1.89 升 '3'：数据目录换 root 属主结构、白名单加
  /// bypass/DNS、助手能以 root 启停核心（TUN）。
  static const helperVersion = '3';

  /// 系统代理默认绕过清单（0.1.89）：本机/私网/本地域名直连，
  /// 不进核心。形态按 networksetup -setproxybypassdomains
  /// 接受的写法（通配 *.local、`<local>`、CIDR 段）。
  static const defaultBypassDomains = <String>[
    '127.0.0.1',
    'localhost',
    '*.local',
    '<local>',
    '10.0.0.0/8',
    '172.16.0.0/12',
    '192.168.0.0/16',
    '169.254.0.0/16',
    '::1',
    'fe80::/10',
  ];

  /// TUN 模式系统 DNS 指向的地址（0.1.89）：TUN 入站地址
  /// 172.19.0.1/30 的接口地址，DNS 查询进隧道后由配置里的
  /// hijack-dns 规则接进核心 DNS（见 SingboxConfigBuilder
  /// 的 tunDnsHijack）。与配置生成口径必须一致，改一处改两处。
  static const tunDnsServer = '172.19.0.1';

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

  /// 解析 `-getproxybypassdomains` 输出：每行一个域名/段；
  /// 无绕过时系统打印 "There aren't any bypass domains set
  /// on `<服务>`." 一行，按空清单处理。
  @visibleForTesting
  static List<String> parseBypassDomains(String output) {
    final domains = <String>[];
    for (final raw in output.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.contains("aren't any bypass domains")) continue;
      domains.add(line);
    }
    return domains;
  }

  /// 解析 `-getdnsservers` 输出：每行一个 IP；未手动设置时
  /// 系统打印 "There aren't any DNS Servers set on `<服务>`."
  /// 一行（走 DHCP 下发），按空清单处理——恢复时写 `empty`
  /// 清掉手动值、回到 DHCP 口径。
  @visibleForTesting
  static List<String> parseDnsServers(String output) {
    final servers = <String>[];
    for (final raw in output.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.contains("aren't any DNS Servers")) continue;
      servers.add(line);
    }
    return servers;
  }

  /// 写绕过清单的命令参数：空清单写单个空字符串清掉
  /// （networksetup 不接受零个域名参数）。
  @visibleForTesting
  static List<String> bypassArgs(String service, List<String> domains) => [
    '-setproxybypassdomains',
    service,
    if (domains.isEmpty) '' else ...domains,
  ];

  /// 写 DNS 服务器的命令参数：空清单写 `empty` 回到 DHCP。
  @visibleForTesting
  static List<String> dnsArgs(String service, List<String> servers) => [
    '-setdnsservers',
    service,
    if (servers.isEmpty) 'empty' else ...servers,
  ];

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
          ? buildInstallOsascript(
              commands,
              prompt,
              uid,
              coreBinaryPath: _coreBinaryPath,
              configSourcePath: _coreConfigPath,
            )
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

  /// 经特权助手执行一批 networksetup 命令（见 [_helperRequest]）。
  Future<MacosProxyResult?> _tryHelper(List<List<String>> commands) async {
    final text = await _helperRequest(commands);
    if (text == null) return null;
    if (text != 'ok') _log('特权助手执行失败（响应 $text）');
    return text == 'ok' ? MacosProxyResult.ok : MacosProxyResult.failed;
  }

  /// 经特权助手执行一批命令：请求文件写进助手请求目录（launchd
  /// WatchPaths 唤醒助手），等响应文件，返回响应文本
  /// （networksetup 批为 ok/fail，核心命令为 ok:<pid> /
  /// stopped / fail:<原因码>）。助手未装/版本不符/目录不可写/
  /// 超时返回 null，调用方走授权（重）装；助手回了结果就按
  /// 结果返回，不重复弹窗。命令先过白名单（networksetup 固定
  /// 集或核心三动词），不在白名单直接返回 null 不发请求。
  Future<String?> _helperRequest(List<List<String>> commands) async {
    if (!commands.every(
      (args) =>
          isHelperCommandAllowed(args) || isHelperCoreCommandAllowed(args),
    )) {
      return null;
    }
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
          return text;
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
      case '-setproxybypassdomains':
        // 绕过清单（0.1.89）：域名/通配/CIDR/<local> 形态，
        // 单个空字符串是清空写法；条数与长度设上限。
        if (args.length < 3 || args.length > 66 || !serviceOk(args[1])) {
          return false;
        }
        if (args.length == 3 && args[2].isEmpty) return true;
        final domainPattern = RegExp(r'^[A-Za-z0-9._*<>:/-]+$');
        return args
            .skip(2)
            .every((d) => d.length <= 253 && domainPattern.hasMatch(d));
      case '-setdnsservers':
        // DNS 服务器（0.1.89，TUN 备份恢复）：IP 形态或
        // 单个 `empty`（回到 DHCP）；条数设上限。
        if (args.length < 3 || args.length > 10 || !serviceOk(args[1])) {
          return false;
        }
        if (args.length == 3 && args[2] == 'empty') return true;
        final ipPattern = RegExp(r'^[0-9A-Fa-f.:]+$');
        return args
            .skip(2)
            .every((d) => d.length <= 45 && ipPattern.hasMatch(d));
      default:
        return false;
    }
  }

  /// 助手核心命令白名单（0.1.89，纯函数单测钉死）：只有三个
  /// 固定动词、零参数——核心路径、配置路径、日志路径全部
  /// 写死在助手脚本里，请求方给不出任何路径或额外参数，
  /// 不接受任意命令。
  @visibleForTesting
  static bool isHelperCoreCommandAllowed(List<String> args) =>
      args.length == 1 &&
      (args.first == 'core-start' ||
          args.first == 'core-stop' ||
          args.first == 'core-status');

  /// 特权助手脚本（root 运行，launchd WatchPaths 唤醒，0.1.89
  /// v3）：只处理请求目录里属主为安装用户 uid 的请求文件，
  /// 逐条按白名单校验后执行，结果写响应文件。
  ///
  /// 两类命令，形态都写死：
  /// ① networksetup 固定集（设/恢复系统代理、bypass、DNS），
  ///    argv 形式执行不经 shell 再解析；
  /// ② 核心三动词 core-start / core-stop / core-status（零
  ///    参数）：以 root 拉起 sing-box 建 utun（TUN 模式）。
  ///    核心二进制只认安装时复制进 root 目录的那一份，启动
  ///    前核 SHA-256 与安装记录一致才执行（应用升级换了
  ///    二进制、或文件被动过，都拒绝并回 fail:hash，应用层
  ///    走授权重装）；配置只认安装时写死的来源路径
  ///    （[configSourcePath]，应用存储目录的 using_config），
  ///    复制到 root 目录 600 后先 grep 拒危险字段、再
  ///    `sing-box check` 校验，通过才 run；工作目录、日志、
  ///    pid 全在 root 目录。请求方给不出路径/参数，不接受
  ///    任意命令。残余面（记录在案）：配置内容本身是用户
  ///    可写的，字段白名单校验在应用层做
  ///    （validateConfigForRootRun）、助手侧 grep 兜底；同
  ///    用户进程能写请求文件就能启停核心——与 Verge 式特权
  ///    服务同级，未签名应用无法做代码签名校验调用方，这是
  ///    当前上限。
  /// 请求/响应目录属主为安装用户且 700，其他本机用户进不来。
  @visibleForTesting
  static String buildHelperScript(
    int ownerUid, {
    String configSourcePath = '',
  }) =>
      '''#!/bin/sh
REQ_DIR=${shellQuote('$defaultHelperDataDir/requests')}
RES_DIR=${shellQuote('$defaultHelperDataDir/responses')}
CORE_DIR=${shellQuote('$defaultHelperDataDir/$coreDirName')}
CORE_BIN=${shellQuote('$defaultHelperDataDir/$coreDirName/$coreBinaryName')}
CORE_SHA=${shellQuote('$defaultHelperDataDir/$coreDirName/$coreShaName')}
CORE_CONFIG=${shellQuote('$defaultHelperDataDir/$coreDirName/$coreConfigName')}
CORE_PID=${shellQuote('$defaultHelperDataDir/$coreDirName/$corePidName')}
CORE_LOG=${shellQuote('$defaultHelperDataDir/$coreDirName/$coreLogName')}
CONFIG_SRC=${shellQuote(configSourcePath)}
OWNER_UID=$ownerUid
NS=/usr/sbin/networksetup
core_running_pid() {
  [ -f "\$CORE_PID" ] || return 1
  pid=\$(cat "\$CORE_PID" 2>/dev/null)
  case "\$pid" in *[!0-9]*|'') return 1;; esac
  kill -0 "\$pid" 2>/dev/null || return 1
  cmd=\$(/bin/ps -p "\$pid" -o command= 2>/dev/null)
  case "\$cmd" in *"\$CORE_BIN"*) printf %s "\$pid"; return 0;; esac
  return 1
}
core_start() {
  if pid=\$(core_running_pid); then printf 'ok:%s' "\$pid"; return; fi
  [ -x "\$CORE_BIN" ] || { printf 'fail:no-core'; return; }
  recorded=\$(cat "\$CORE_SHA" 2>/dev/null)
  actual=\$(/usr/bin/shasum -a 256 "\$CORE_BIN" 2>/dev/null | /usr/bin/awk '{print \$1}')
  if [ -z "\$recorded" ] || [ "\$recorded" != "\$actual" ]; then printf 'fail:hash'; return; fi
  [ -n "\$CONFIG_SRC" ] && [ -f "\$CONFIG_SRC" ] || { printf 'fail:no-config'; return; }
  cp "\$CONFIG_SRC" "\$CORE_CONFIG.tmp" 2>/dev/null || { printf 'fail:no-config'; return; }
  chmod 600 "\$CORE_CONFIG.tmp"
  mv "\$CORE_CONFIG.tmp" "\$CORE_CONFIG"
  if grep -Eq '"(cache_file|external_ui|external_ui_download_url|output)"[[:space:]]*:' "\$CORE_CONFIG"; then printf 'fail:config'; return; fi
  : >> "\$CORE_LOG"; chmod 644 "\$CORE_LOG"
  logsize=\$(stat -f %z "\$CORE_LOG" 2>/dev/null || printf 0)
  if [ "\$logsize" -gt 5242880 ]; then : > "\$CORE_LOG"; fi
  "\$CORE_BIN" check -c "\$CORE_CONFIG" >>"\$CORE_LOG" 2>&1 || { printf 'fail:check'; return; }
  nohup "\$CORE_BIN" run -c "\$CORE_CONFIG" -D "\$CORE_DIR" >>"\$CORE_LOG" 2>&1 &
  pid=\$!
  printf %s "\$pid" > "\$CORE_PID"; chmod 644 "\$CORE_PID"
  sleep 1
  if kill -0 "\$pid" 2>/dev/null; then printf 'ok:%s' "\$pid"; else printf 'fail:exec'; fi
}
core_stop() {
  if pid=\$(core_running_pid); then
    kill -TERM "\$pid" 2>/dev/null
    n=0
    while [ \$n -lt 50 ] && kill -0 "\$pid" 2>/dev/null; do sleep 0.1; n=\$((n+1)); done
    if kill -0 "\$pid" 2>/dev/null; then kill -KILL "\$pid" 2>/dev/null; fi
  fi
  rm -f "\$CORE_PID"
  printf ok
}
for req in "\$REQ_DIR"/*.req; do
  [ -e "\$req" ] || continue
  id=\$(basename "\$req" .req)
  case "\$id" in *[!A-Za-z0-9_-]*|'') rm -f "\$req"; continue;; esac
  owner=\$(stat -f %u "\$req" 2>/dev/null)
  if [ "\$owner" != "\$OWNER_UID" ]; then rm -f "\$req"; continue; fi
  fail=0
  resp=
  while IFS= read -r line || [ -n "\$line" ]; do
    [ -n "\$line" ] || continue
    set --
    for enc in \$line; do
      arg=\$(printf %s "\$enc" | /usr/bin/base64 -D 2>/dev/null) || fail=1
      set -- "\$@" "\$arg"
    done
    valid=1
    case "\$1" in
      core-start)
        [ \$# -eq 1 ] || valid=0
        if [ \$valid -eq 1 ]; then resp=\$(core_start); fi
        continue
        ;;
      core-stop)
        [ \$# -eq 1 ] || valid=0
        if [ \$valid -eq 1 ]; then resp=\$(core_stop); fi
        continue
        ;;
      core-status)
        [ \$# -eq 1 ] || valid=0
        if [ \$valid -eq 1 ]; then
          if pid=\$(core_running_pid); then resp="ok:\$pid"; else resp=stopped; fi
        fi
        continue
        ;;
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
      -setproxybypassdomains)
        if [ \$# -lt 3 ] || [ \$# -gt 66 ]; then valid=0; fi
        svc="\$2"
        shift 2
        if [ \$# -eq 1 ] && [ -z "\$1" ]; then :; else
          for d in "\$@"; do
            if [ \${#d} -gt 253 ]; then valid=0; fi
            case "\$d" in *[!A-Za-z0-9._*\\<\\>:/-]*|'') valid=0;; esac
          done
        fi
        set -- -setproxybypassdomains "\$svc" "\$@"
        ;;
      -setdnsservers)
        if [ \$# -lt 3 ] || [ \$# -gt 10 ]; then valid=0; fi
        if [ \$# -eq 3 ] && [ "\$3" = empty ]; then :; else
          svc="\$2"
          shift 2
          for d in "\$@"; do
            if [ \${#d} -gt 45 ]; then valid=0; fi
            case "\$d" in *[!0-9A-Fa-f.:]*|'') valid=0;; esac
          done
          set -- -setdnsservers "\$svc" "\$@"
        fi
        ;;
      *) valid=0;;
    esac
    case "\$2" in '' ) valid=0;; esac
    if [ \${#2} -gt 256 ]; then valid=0; fi
    if [ \$valid -eq 1 ]; then "\$NS" "\$@" || fail=1; else fail=1; fi
  done < "\$req"
  rm -f "\$req"
  if [ \$fail -ne 0 ]; then printf fail > "\$RES_DIR/\$id.res";
  elif [ -n "\$resp" ]; then printf %s "\$resp" > "\$RES_DIR/\$id.res";
  else printf ok > "\$RES_DIR/\$id.res"; fi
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
  /// root 属主、请求/响应目录绑定当前用户 uid 700、core 目录
  /// root 属主并复制核心二进制记哈希，0.1.89），再执行本批
  /// 命令。助手安装与命令执行分开计失败（0.1.86）：安装失败打
  /// IH_HELPER_INSTALL_FAIL、命令失败打 IH_PROXY_CMD_FAIL 到
  /// stderr 供分型；只有命令失败才非零退出——助手没装上但命令
  /// 落地时本次连接可用，下次开关再弹窗重装，不报失败。
  @visibleForTesting
  static String buildInstallScript(
    List<List<String>> commands,
    int uid, {
    String coreBinaryPath = '',
    String configSourcePath = '',
  }) {
    final helperB64 = base64Encode(
      utf8.encode(buildHelperScript(uid, configSourcePath: configSourcePath)),
    );
    final plistB64 = base64Encode(utf8.encode(buildHelperPlist()));
    final coreDir = '$defaultHelperDataDir/$coreDirName';
    final lines = <String>[
      'installFail=0',
      'cmdFail=0',
      'mkdir -p ${shellQuote('$defaultHelperDataDir/requests')} '
          '${shellQuote('$defaultHelperDataDir/responses')} '
          '${shellQuote(coreDir)} '
          '/Library/PrivilegedHelperTools || installFail=1',
      "printf %s '$helperB64' | /usr/bin/base64 -D > ${shellQuote(helperPath)} || installFail=1",
      'chown root:wheel ${shellQuote(helperPath)} || installFail=1; '
          'chmod 755 ${shellQuote(helperPath)} || installFail=1',
      "printf %s '$plistB64' | /usr/bin/base64 -D > ${shellQuote(helperPlistPath)} || installFail=1",
      'chown root:wheel ${shellQuote(helperPlistPath)} || installFail=1; '
          'chmod 644 ${shellQuote(helperPlistPath)} || installFail=1',
      // 数据目录与 core 目录 root 属主（0.1.89）：root 核心
      // 二进制/配置不放在用户可替换的目录里；只有请求/响应
      // 子目录绑安装 uid 700。
      'chown root:wheel ${shellQuote(defaultHelperDataDir)} '
          '${shellQuote(coreDir)} || installFail=1; '
          'chmod 755 ${shellQuote(defaultHelperDataDir)} '
          '${shellQuote(coreDir)} || installFail=1',
      'chown $uid ${shellQuote('$defaultHelperDataDir/requests')} '
          '${shellQuote('$defaultHelperDataDir/responses')} || installFail=1; '
          'chmod 700 ${shellQuote('$defaultHelperDataDir/requests')} '
          '${shellQuote('$defaultHelperDataDir/responses')} || installFail=1',
      "printf %s '$helperVersion' > ${shellQuote('$defaultHelperDataDir/version')} || installFail=1; "
          'chown root:wheel ${shellQuote('$defaultHelperDataDir/version')} || installFail=1; '
          'chmod 644 ${shellQuote('$defaultHelperDataDir/version')} || installFail=1',
      // 旧数据目录（0.1.85–0.1.88，用户属主）整删，不留
      // 第二份请求通道。
      'rm -rf ${shellQuote(legacyHelperDataDir)}',
    ];
    if (coreBinaryPath.isNotEmpty) {
      // TUN root 核心二进制（0.1.89）：授权时把应用存储目录
      // 的 sing-box 复制到 root 目录并记录 SHA-256，助手
      // 启动前核哈希才执行；应用升级换二进制后哈希不符，
      // 下次开 TUN 走授权重装刷新这一份。源文件不在时只记
      // installFail（系统代理本批命令照常执行）。
      final tmpBin = '$coreDir/$coreBinaryName.tmp';
      final rootBin = '$coreDir/$coreBinaryName';
      final shaFile = '$coreDir/$coreShaName';
      lines.add(
        'if [ -f ${shellQuote(coreBinaryPath)} ]; then '
        'cp ${shellQuote(coreBinaryPath)} ${shellQuote(tmpBin)} && '
        'chown root:wheel ${shellQuote(tmpBin)} && '
        'chmod 755 ${shellQuote(tmpBin)} && '
        'mv ${shellQuote(tmpBin)} ${shellQuote(rootBin)} && '
        '/usr/bin/shasum -a 256 ${shellQuote(rootBin)} | '
        "/usr/bin/awk '{print \$1}' > ${shellQuote(shaFile)} && "
        'chown root:wheel ${shellQuote(shaFile)} && '
        'chmod 644 ${shellQuote(shaFile)} || installFail=1; '
        'else installFail=1; fi',
      );
    }
    lines.addAll([
      'launchctl bootout system/$helperLabel 2>/dev/null',
      'launchctl bootstrap system ${shellQuote(helperPlistPath)} || '
          'launchctl kickstart system/$helperLabel || installFail=1',
    ]);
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
    int uid, {
    String coreBinaryPath = '',
    String configSourcePath = '',
  }) {
    final encoded = base64Encode(
      utf8.encode(
        buildInstallScript(
          commands,
          uid,
          coreBinaryPath: coreBinaryPath,
          configSourcePath: configSourcePath,
        ),
      ),
    );
    final safePrompt = prompt.replaceAll('\\', '\\\\').replaceAll('"', '\\"');
    return 'do shell script "printf \'%s\' \'$encoded\' | '
        '/usr/bin/base64 -D | /bin/sh" '
        'with prompt "$safePrompt" with administrator privileges';
  }

  /// 卸载特权助手的授权脚本（0.1.89）：先停 root 核心
  /// （pid 文件＋进程命令核对，不误杀），再 bootout 并删
  /// plist、助手脚本、数据目录（含旧目录）。调用方须先
  /// 恢复系统代理/DNS、停核心；这里停核心只是兜底。
  /// 任一步删除失败打 IH_HELPER_UNINSTALL_FAIL 并非零退出。
  @visibleForTesting
  static String buildUninstallScript() {
    final coreDir = '$defaultHelperDataDir/$coreDirName';
    final lines = <String>[
      'fail=0',
      'pid=\$(cat ${shellQuote('$coreDir/$corePidName')} 2>/dev/null)',
      'case "\$pid" in *[!0-9]*|\'\') pid=;; esac',
      'if [ -n "\$pid" ]; then '
          'cmd=\$(/bin/ps -p "\$pid" -o command= 2>/dev/null); '
          'case "\$cmd" in *${shellQuote('$coreDir/$coreBinaryName')}*) '
          'kill -TERM "\$pid" 2>/dev/null; sleep 1; '
          'kill -KILL "\$pid" 2>/dev/null;; esac; fi',
      'launchctl bootout system/$helperLabel 2>/dev/null',
      'rm -f ${shellQuote(helperPlistPath)} ${shellQuote(helperPath)} || fail=1',
      'rm -rf ${shellQuote(defaultHelperDataDir)} '
          '${shellQuote(legacyHelperDataDir)} || fail=1',
      'if [ \$fail -ne 0 ]; then echo IH_HELPER_UNINSTALL_FAIL >&2; fi',
      'exit \$fail',
    ];
    return lines.join('\n');
  }

  /// 卸载的授权 AppleScript（脚本 base64 传递）。
  @visibleForTesting
  static String buildUninstallOsascript(String prompt) {
    final encoded = base64Encode(utf8.encode(buildUninstallScript()));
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
        // bypass 原清单一并备份（0.1.89）：enable 写默认私网
        // 绕过清单，disable 按备份恢复；旧备份没有这一键时
        // disable 不动 bypass（兼容 0.1.88 及以前的备份）。
        final bypass = await _ns(['-getproxybypassdomains', service]);
        if (bypass.exitCode == 0) {
          perKind['bypass'] = parseBypassDomains(bypass.stdout as String);
        }
        backup[service] = perKind;
      }
      await io.Directory(storageDir).create(recursive: true);
      await _backupFile.writeAsString(jsonEncode(backup));
    }
    final commands = _enableCommands(
      services,
      port: port,
      username: username,
      password: password,
    );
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
      // bypass 恢复（0.1.89）：备份里有这一键才恢复（含空
      // 清单写空字符串清掉）；旧备份没有这一键就不动，
      // 不把用户原有绕过清单误清。
      final bypassRaw = perKind?['bypass'];
      if (bypassRaw is List) {
        commands.add(
          bypassArgs(service, [
            for (final d in bypassRaw)
              if (d is String) d,
          ]),
        );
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

  /// enable 的整批写命令（enable 与守卫修复共用）：关 PAC、
  /// 三种代理指向本机 mixed、写默认 bypass 清单。
  List<List<String>> _enableCommands(
    List<String> services, {
    required int port,
    String? username,
    String? password,
  }) {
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
      // 默认私网/本地绕过清单（0.1.89）：LAN 与本地域名
      // 直连不进核心；原清单已备份，disable 时恢复。
      commands.add(bypassArgs(service, defaultBypassDomains));
    }
    return commands;
  }

  /// 读一个服务的全部原设置（三种代理＋PAC＋bypass）成
  /// 备份 JSON 片段；任一代理条目读失败返回 null。
  Future<Map<String, dynamic>?> _readServiceBackup(String service) async {
    final perKind = <String, dynamic>{};
    for (final kind in _kinds) {
      final r = await _ns(['-get${commandInfix(kind)}proxy', service]);
      if (r.exitCode != 0) {
        _logCommandFailure(
          'networksetup -get${commandInfix(kind)}proxy（备份读取）',
          r,
        );
        return null;
      }
      perKind[kind] = parseProxyEntry(r.stdout as String).toJson();
    }
    final pac = await _ns(['-getautoproxyurl', service]);
    if (pac.exitCode == 0) {
      final parsed = parseAutoProxy(pac.stdout as String);
      perKind['autoproxy'] = {'url': parsed.url, 'enabled': parsed.enabled};
    }
    final bypass = await _ns(['-getproxybypassdomains', service]);
    if (bypass.exitCode == 0) {
      perKind['bypass'] = parseBypassDomains(bypass.stdout as String);
    }
    return perKind;
  }

  /// 守卫判定（0.1.89，纯函数单测钉死）：一个服务的系统
  /// 代理是否偏离接管状态——web 代理没指向本机 mixed 端口、
  /// 或 bypass 缺默认清单任一项，都要重写。
  @visibleForTesting
  static bool serviceNeedsRepair(
    MacosProxyEntry web,
    List<String> bypass,
    int port,
  ) =>
      !(web.enabled && web.server == '127.0.0.1' && web.port == port) ||
      !defaultBypassDomains.every(bypass.contains);

  /// 网络切换/睡眠唤醒守卫修复（0.1.89）：回读全部网络
  /// 服务，偏离接管状态（新服务没被设、设置被改、bypass
  /// 丢了）就整批重写；新出现的服务先把它的原设置并进
  /// 备份再覆盖，disable 时能恢复。没偏离返回
  /// repaired=false 不写任何命令（不打扰、不弹窗）。
  Future<({MacosProxyResult result, bool repaired})> repairSystemProxy({
    required int port,
    String? username,
    String? password,
  }) async {
    late ({MacosProxyResult result, bool repaired}) out;
    await _serialized(() async {
      final services = await _services();
      if (services.isEmpty) {
        out = (result: MacosProxyResult.failed, repaired: false);
        return MacosProxyResult.failed;
      }
      var needs = false;
      for (final service in services) {
        final web = await _ns(['-getwebproxy', service]);
        final bypass = await _ns(['-getproxybypassdomains', service]);
        if (web.exitCode != 0 || bypass.exitCode != 0) {
          needs = true;
          break;
        }
        if (serviceNeedsRepair(
          parseProxyEntry(web.stdout as String),
          parseBypassDomains(bypass.stdout as String),
          port,
        )) {
          needs = true;
          break;
        }
      }
      if (!needs) {
        out = (result: MacosProxyResult.ok, repaired: false);
        return MacosProxyResult.ok;
      }
      // 备份合并：已有备份的服务保留原备份（不把接管状态
      // 备份成原设置）；新服务先备份它当前设置再覆盖。
      Map<String, dynamic> backup = {};
      if (await _backupFile.exists()) {
        try {
          backup =
              jsonDecode(await _backupFile.readAsString())
                  as Map<String, dynamic>;
        } catch (_) {
          backup = {};
        }
      }
      for (final service in services) {
        if (backup.containsKey(service)) continue;
        final perKind = await _readServiceBackup(service);
        if (perKind == null) {
          out = (result: MacosProxyResult.failed, repaired: false);
          return MacosProxyResult.failed;
        }
        backup[service] = perKind;
      }
      await io.Directory(storageDir).create(recursive: true);
      await _backupFile.writeAsString(jsonEncode(backup));
      final batch = await _runBatch(
        _enableCommands(
          services,
          port: port,
          username: username,
          password: password,
        ),
        '设置系统代理需要管理员授权',
      );
      if (batch.result == MacosProxyResult.ok) {
        CsSettingsStorage().systemProxyActive = true;
      }
      out = (
        result: batch.result,
        repaired: batch.result == MacosProxyResult.ok,
      );
      return batch.result;
    });
    return out;
  }

  io.File get _dnsBackupFile =>
      io.File(p.join(storageDir, MacosConstants.dnsBackupFileName));

  /// TUN 的 DNS 原设置备份是否还在（崩溃自愈判定）。
  Future<bool> hasDnsBackup() => _dnsBackupFile.exists();

  /// TUN 开启时把全部服务的 DNS 指向隧道（0.1.89）：先
  /// 备份原 DNS（已有备份不覆盖，防把隧道地址备份成
  /// 原值），再整批写 [server]。失败返回分型，调用方停
  /// 核心不假运行。
  Future<MacosProxyResult> backupAndSetDns(String server) =>
      _serialized(() async {
        final services = await _services();
        if (services.isEmpty) return MacosProxyResult.failed;
        if (!await _dnsBackupFile.exists()) {
          final backup = <String, dynamic>{};
          for (final service in services) {
            final r = await _ns(['-getdnsservers', service]);
            if (r.exitCode != 0) {
              _logCommandFailure('networksetup -getdnsservers（备份读取）', r);
              return MacosProxyResult.failed;
            }
            backup[service] = parseDnsServers(r.stdout as String);
          }
          await io.Directory(storageDir).create(recursive: true);
          await _dnsBackupFile.writeAsString(jsonEncode(backup));
        }
        final batch = await _runBatch([
          for (final service in services) dnsArgs(service, [server]),
        ], '设置 DNS 需要管理员授权');
        return batch.result;
      });

  /// 恢复 DNS 原设置（0.1.89）：按备份逐服务写回（空清单
  /// 写 empty 回 DHCP）；无备份直接 ok 不动系统设置。
  /// 失败保留备份供下次自愈。
  Future<MacosProxyResult> restoreDns() => _serialized(() async {
    if (!await _dnsBackupFile.exists()) return MacosProxyResult.ok;
    Map<String, dynamic> backup;
    try {
      backup =
          jsonDecode(await _dnsBackupFile.readAsString())
              as Map<String, dynamic>;
    } catch (_) {
      return MacosProxyResult.failed;
    }
    final services = await _services();
    if (services.isEmpty) return MacosProxyResult.failed;
    final commands = <List<String>>[];
    for (final service in services) {
      final raw = backup[service];
      if (raw is List) {
        commands.add(
          dnsArgs(service, [
            for (final d in raw)
              if (d is String) d,
          ]),
        );
      }
    }
    final batch = await _runBatch(commands, '恢复 DNS 需要管理员授权');
    if (batch.result == MacosProxyResult.ok) {
      try {
        await _dnsBackupFile.delete();
      } catch (_) {}
    }
    return batch.result;
  });

  /// 系统代理是否正指向本机 mixed 端口（托盘勾选回读用，
  /// 0.1.89）：看第一个网络服务的 web 代理真实状态，
  /// 不看偏好/标志。
  Future<bool> isApplied(int port) async {
    final services = await _services();
    if (services.isEmpty) return false;
    final r = await _ns(['-getwebproxy', services.first]);
    if (r.exitCode != 0) return false;
    final entry = parseProxyEntry(r.stdout as String);
    return entry.enabled && entry.server == '127.0.0.1' && entry.port == port;
  }

  /// 第一个网络服务的 DNS 是否正指向 [server]（守卫校验
  /// 用，0.1.89）：读不到按没指向处理，守卫会重写。
  Future<bool> dnsPointsTo(String server) async {
    final services = await _services();
    if (services.isEmpty) return false;
    final r = await _ns(['-getdnsservers', services.first]);
    if (r.exitCode != 0) return false;
    return parseDnsServers(r.stdout as String).contains(server);
  }

  /// root 核心运行前配置字段白名单校验（0.1.89，纯函数
  /// 单测钉死）：配置内容用户可写、核心以 root 运行，能
  /// 让 root 写任意文件/下任意内容的字段一律拒——顶层键
  /// 只许生成器写的那六个；log 不许 output 路径；
  /// experimental 只许 clash_api 且控制器必须回环；
  /// inbounds 只许 mixed/tun；rule_set 只许本地文件且路径
  /// 必须在应用存储目录内（远程 rule_set 会下载落盘）。
  /// 返回 null 表示通过，否则是拒绝原因。
  @visibleForTesting
  static String? validateConfigForRootRun(
    String configJson, {
    required String storageDir,
  }) {
    Object? decoded;
    try {
      decoded = jsonDecode(configJson);
    } catch (_) {
      return '配置不是合法 JSON';
    }
    if (decoded is! Map<String, dynamic>) return '配置根节点不是对象';
    const topKeys = {
      'log',
      'dns',
      'inbounds',
      'outbounds',
      'route',
      'experimental',
    };
    for (final key in decoded.keys) {
      if (!topKeys.contains(key)) return '配置含不允许的顶层字段 $key';
    }
    final log = decoded['log'];
    if (log is Map) {
      for (final key in log.keys) {
        if (key != 'level' && key != 'disabled' && key != 'timestamp') {
          return '配置 log 含不允许的字段 $key';
        }
      }
    }
    final experimental = decoded['experimental'];
    if (experimental is Map) {
      for (final key in experimental.keys) {
        if (key != 'clash_api') return '配置 experimental 含不允许的字段 $key';
      }
      final clashApi = experimental['clash_api'];
      if (clashApi is Map) {
        for (final key in clashApi.keys) {
          if (key != 'external_controller' &&
              key != 'secret' &&
              key != 'default_mode') {
            return '配置 clash_api 含不允许的字段 $key';
          }
        }
        final controller = clashApi['external_controller'];
        if (controller is String &&
            !controller.startsWith('127.0.0.1:') &&
            !controller.startsWith('localhost:')) {
          return '配置 clash_api 控制器不在回环地址';
        }
      }
    }
    final inbounds = decoded['inbounds'];
    if (inbounds is List) {
      for (final raw in inbounds) {
        if (raw is Map && raw['type'] != 'mixed' && raw['type'] != 'tun') {
          return '配置含不允许的入站类型 ${raw['type']}';
        }
      }
    }
    final route = decoded['route'];
    if (route is Map) {
      final ruleSets = route['rule_set'];
      if (ruleSets is List) {
        final normalizedDir = p.normalize(storageDir);
        for (final raw in ruleSets) {
          if (raw is! Map) continue;
          if (raw['type'] != 'local') {
            return '配置 rule_set 只允许本地文件';
          }
          final path = raw['path'];
          if (path is! String ||
              !p.normalize(path).startsWith('$normalizedDir/')) {
            return '配置 rule_set 路径不在应用存储目录内';
          }
        }
      }
    }
    return null;
  }

  /// 授权（重）装助手（不带 networksetup 命令）：TUN 核心
  /// 启停在助手缺失/版本不符/核心二进制哈希不符时走这条，
  /// 一次弹窗装好后调用方再发核心请求。结果分型同
  /// [_runBatch] 的 osascript 路径。
  Future<MacosProxyResult> _installHelper(String prompt) async {
    try {
      final uid = await _currentUid();
      if (uid <= 0) return MacosProxyResult.failed;
      final script = buildInstallOsascript(
        const [],
        prompt,
        uid,
        coreBinaryPath: _coreBinaryPath,
        configSourcePath: _coreConfigPath,
      );
      final r = await _runner('/usr/bin/osascript', ['-e', script]);
      var result = classifyOsascriptResult(r.exitCode, '${r.stderr}');
      if (result == MacosProxyResult.ok &&
          '${r.stderr}'.contains('IH_HELPER_INSTALL_FAIL')) {
        result = MacosProxyResult.helperFailed;
      }
      if (result != MacosProxyResult.ok) {
        _logCommandFailure('osascript 授权安装助手（结果 $result）', r);
      }
      return result;
    } catch (e) {
      _log('osascript 授权安装助手异常: $e');
      return MacosProxyResult.failed;
    }
  }

  /// 本地核心二进制与 root 副本哈希是否一致（应用升级换
  /// 二进制后不一致，要授权重装刷新 root 副本）。任一侧
  /// 读不到返回 null（交给助手请求结果判定）。
  Future<bool?> _coreBinaryHashMatches() async {
    try {
      final shaFile = io.File(p.join(_helperDataDir, coreDirName, coreShaName));
      if (!await shaFile.exists()) return null;
      final recorded = (await shaFile.readAsString()).trim();
      final r = await _runner('/usr/bin/shasum', [
        '-a',
        '256',
        _coreBinaryPath,
      ]);
      if (r.exitCode != 0) return null;
      final actual = '${r.stdout}'.trim().split(RegExp(r'\s+')).first;
      return recorded.isNotEmpty && recorded == actual;
    } catch (_) {
      return null;
    }
  }

  /// 经助手以 root 启动核心（TUN，0.1.89）：先做配置字段
  /// 白名单校验（不过直接失败不弹窗）；助手在位且哈希
  /// 一致直接发 core-start 免弹；助手缺失/版本不符/哈希
  /// 不符/回 fail:no-core|hash 时一次授权重装再重试一次。
  /// 核心本身起不来（check/exec/config）不重装不连弹，
  /// 以 failCode 区分，调用方按核心启动失败提示。
  Future<({MacosProxyResult result, int? pid, String? failCode})>
  startCoreViaHelper() async {
    try {
      final configText = await io.File(_coreConfigPath).readAsString();
      final invalid = validateConfigForRootRun(
        configText,
        storageDir: storageDir,
      );
      if (invalid != null) {
        _log('root 核心配置校验拒绝: $invalid');
        return (
          result: MacosProxyResult.failed,
          pid: null,
          failCode: 'config-invalid',
        );
      }
    } catch (e) {
      _log('root 核心配置读取失败: $e');
      return (
        result: MacosProxyResult.failed,
        pid: null,
        failCode: 'no-config',
      );
    }
    if (await _coreBinaryHashMatches() == false) {
      final installed = await _installHelper('开启 TUN 需要管理员授权');
      if (installed != MacosProxyResult.ok) {
        return (result: installed, pid: null, failCode: 'install');
      }
    }
    var resp = await _helperRequest(const [
      ['core-start'],
    ]);
    if (resp == null || resp == 'fail:no-core' || resp == 'fail:hash') {
      final installed = await _installHelper('开启 TUN 需要管理员授权');
      if (installed != MacosProxyResult.ok) {
        return (result: installed, pid: null, failCode: 'install');
      }
      resp = await _helperRequest(const [
        ['core-start'],
      ]);
    }
    if (resp != null && resp.startsWith('ok:')) {
      return (
        result: MacosProxyResult.ok,
        pid: int.tryParse(resp.substring(3)),
        failCode: null,
      );
    }
    final code = (resp != null && resp.startsWith('fail:'))
        ? resp.substring(5)
        : 'helper';
    _log('root 核心启动失败（响应 $resp）');
    return (result: MacosProxyResult.failed, pid: null, failCode: code);
  }

  /// 经助手停 root 核心（0.1.89）：助手在位免弹；助手
  /// 不可用时授权重装再停（核心以 root 跑着、助手被删的
  /// 残留场景，不卡死）。幂等：没在跑也回 ok。
  Future<MacosProxyResult> stopCoreViaHelper() async {
    var resp = await _helperRequest(const [
      ['core-stop'],
    ]);
    if (resp == 'ok') return MacosProxyResult.ok;
    if (resp == null) {
      final installed = await _installHelper('停止 TUN 需要管理员授权');
      if (installed != MacosProxyResult.ok) return installed;
      resp = await _helperRequest(const [
        ['core-stop'],
      ]);
      if (resp == 'ok') return MacosProxyResult.ok;
    }
    _log('root 核心停止失败（响应 $resp）');
    return MacosProxyResult.failed;
  }

  /// 查 root 核心状态（不弹窗）：running 为 null 表示
  /// 助手不可用查不到（不等于没在跑）。
  Future<({bool? running, int? pid})> coreStatusViaHelper() async {
    final resp = await _helperRequest(const [
      ['core-status'],
    ]);
    if (resp == null) return (running: null, pid: null);
    if (resp.startsWith('ok:')) {
      return (running: true, pid: int.tryParse(resp.substring(3)));
    }
    if (resp == 'stopped') return (running: false, pid: null);
    return (running: null, pid: null);
  }

  /// root 核心日志文件路径（应用层 tail 读进日志页；
  /// 文件 root 属主 644 可读）。
  String get coreLogPath => p.join(_helperDataDir, coreDirName, coreLogName);

  /// 卸载特权助手（0.1.89）：一次授权删 plist/脚本/数据
  /// 目录。调用方须先停核心、恢复系统代理与 DNS；卸载后
  /// 下次开关会重新弹窗安装。结果分型同授权路径。
  Future<MacosProxyResult> uninstallHelper() async {
    try {
      final script = buildUninstallOsascript('卸载特权助手需要管理员授权');
      final r = await _runner('/usr/bin/osascript', ['-e', script]);
      var result = classifyOsascriptResult(r.exitCode, '${r.stderr}');
      if (result == MacosProxyResult.ok &&
          '${r.stderr}'.contains('IH_HELPER_UNINSTALL_FAIL')) {
        result = MacosProxyResult.helperFailed;
      }
      if (result != MacosProxyResult.ok) {
        _logCommandFailure('osascript 卸载助手（结果 $result）', r);
      }
      return result;
    } catch (e) {
      _log('osascript 卸载助手异常: $e');
      return MacosProxyResult.failed;
    }
  }
}
