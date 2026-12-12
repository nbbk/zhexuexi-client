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

/// 命令执行器签名（便于单测注入，默认真跑 networksetup）。
typedef MacosCommandRunner = Future<io.ProcessResult> Function(
  String executable,
  List<String> arguments,
);

/// macOS 系统代理（networksetup）：开启前备份每个网络服务的原设置，
/// 关闭时逐项恢复；崩溃遗留靠备份文件＋[CsSettingsStorage.systemProxyActive]
/// 标志在下次启动自愈（见 FlutterSingBoxMacOS.init）。
///
/// 只处理启用的网络服务（`-listallnetworkservices` 里不带 `*` 前缀的）；
/// web / secureweb / socks 三种一起设到本机 mixed 入站（HTTP+SOCKS 合一，
/// 同一个端口两种协议都认）。原设置带密码的条目恢复不了密码
/// （networksetup 读不出密码），恢复时只还原开关/地址/端口/用户名，
/// 这是系统工具本身的限制，记录在案。
class MacosSystemProxyService {
  MacosSystemProxyService({
    required this.storageDir,
    MacosCommandRunner? runner,
  }) : _runner = runner ?? io.Process.run;

  /// 备份文件所在目录（插件存储目录）。
  final String storageDir;
  final MacosCommandRunner _runner;

  static const _kinds = ['web', 'secureweb', 'socks'];

  io.File get _backupFile =>
      io.File(p.join(storageDir, MacosConstants.systemProxyBackupFileName));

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
    final args = ['-set${kind}proxy', service, host, '$port'];
    if (username != null && username.isNotEmpty) {
      args.addAll(['on', username, password ?? '']);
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
      final args = ['-set${kind}proxy', service, entry.server, '${entry.port}'];
      if (entry.authenticated && entry.username.isNotEmpty) {
        // 密码读不回来，只能占位空密码；用户原代理若带密码需手动重填。
        args.addAll(['on', entry.username, '']);
      }
      cmds.add(args);
    }
    cmds.add(['-set${kind}proxystate', service, entry.enabled ? 'on' : 'off']);
    return cmds;
  }

  Future<List<String>> _services() async {
    final r = await _ns(['-listallnetworkservices']);
    if (r.exitCode != 0) return const [];
    return parseNetworkServices(r.stdout as String);
  }

  /// 开启系统代理指向 127.0.0.1:[port]（mixed 入站）。
  /// 先备份原设置落盘，再逐服务设置；任一步失败 best-effort 继续，
  /// 标志位照样置位交崩溃自愈兜底（与 Windows 口径一致）。
  Future<void> enable({
    required int port,
    String? username,
    String? password,
  }) async {
    try {
      final services = await _services();
      final backup = <String, Map<String, dynamic>>{};
      for (final service in services) {
        final perKind = <String, dynamic>{};
        for (final kind in _kinds) {
          final r = await _ns(['-get${kind}proxy', service]);
          perKind[kind] = parseProxyEntry(r.stdout as String).toJson();
        }
        backup[service] = perKind;
      }
      await io.Directory(storageDir).create(recursive: true);
      await _backupFile.writeAsString(jsonEncode(backup));
      for (final service in services) {
        for (final kind in _kinds) {
          await _ns(setProxyArgs(kind, service, '127.0.0.1', port,
              username: username, password: password));
          await _ns(['-set${kind}proxystate', service, 'on']);
        }
      }
    } catch (e) {
      debugPrint('macOS 启用系统代理失败: $e');
    }
    CsSettingsStorage().systemProxyActive = true;
  }

  /// 关闭系统代理：有备份按备份恢复，没有就把三种代理全关。
  Future<void> disable() async {
    try {
      Map<String, dynamic>? backup;
      if (await _backupFile.exists()) {
        try {
          backup = jsonDecode(await _backupFile.readAsString())
              as Map<String, dynamic>;
        } catch (_) {
          backup = null;
        }
      }
      final services = await _services();
      for (final service in services) {
        final perKind = backup?[service] as Map<String, dynamic>?;
        for (final kind in _kinds) {
          final raw = perKind?[kind] as Map<String, dynamic>?;
          if (raw != null) {
            for (final args in restoreProxyArgs(
                kind, service, MacosProxyEntry.fromJson(raw))) {
              await _ns(args);
            }
          } else {
            await _ns(['-set${kind}proxystate', service, 'off']);
          }
        }
      }
      if (await _backupFile.exists()) await _backupFile.delete();
    } catch (e) {
      debugPrint('macOS 清除系统代理失败: $e');
    }
    CsSettingsStorage().systemProxyActive = false;
  }
}
