// 0.1.84 macOS 全面排查修复的定向测试：系统代理失败不假运行、
// 无备份不抹用户原代理、PAC 备份恢复。
import 'dart:io';

import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:flutter_test/flutter_test.dart';

/// 假 networksetup：内存里维护一个服务的代理状态。
class FakeNetworkSetup {
  FakeNetworkSetup({this.failSet = false});

  final bool failSet;
  final Map<String, ({bool enabled, String server, int port})> state = {
    'web': (enabled: true, server: 'proxy.example.com', port: 8080),
    'secureweb': (enabled: false, server: '', port: 0),
    'socks': (enabled: false, server: '', port: 0),
  };
  bool pacEnabled = true;
  List<String> bypass = [];
  List<String> dns = [];
  String pacUrl = 'https://example.com/proxy.pac';

  Future<ProcessResult> run(String exe, List<String> args) async {
    // 0.1.85：直调无权限后走 osascript 授权，假执行器模拟用户取消。
    if (exe == '/usr/bin/id') return ProcessResult(0, 0, '501\n', '');
    if (exe == '/usr/bin/osascript') {
      return ProcessResult(0, 1, '', 'execution error: User canceled. (-128)');
    }
    final cmd = args.first;
    ProcessResult ok(String out) => ProcessResult(0, 0, out, '');
    if (cmd == '-listallnetworkservices') {
      return ok(
        'An asterisk (*) denotes that a network service is disabled.\nWi-Fi\n',
      );
    }
    if (cmd == '-getautoproxyurl') {
      return ok('URL: $pacUrl\nEnabled: ${pacEnabled ? 'Yes' : 'No'}\n');
    }
    // 0.1.89：bypass/DNS 读写（内存清单）。
    if (cmd == '-getproxybypassdomains') {
      return ok(
        bypass.isEmpty
            ? "There aren't any bypass domains set on Wi-Fi.\n"
            : '${bypass.join('\n')}\n',
      );
    }
    if (cmd == '-setproxybypassdomains') {
      if (failSet) return ProcessResult(0, 14, '', 'no permission');
      bypass = args.skip(2).where((d) => d.isNotEmpty).toList();
      return ok('');
    }
    if (cmd == '-getdnsservers') {
      return ok(
        dns.isEmpty
            ? "There aren't any DNS Servers set on Wi-Fi.\n"
            : '${dns.join('\n')}\n',
      );
    }
    if (cmd == '-setdnsservers') {
      if (failSet) return ProcessResult(0, 14, '', 'no permission');
      dns = args[2] == 'empty' ? [] : args.skip(2).toList();
      return ok('');
    }
    if (cmd == '-setautoproxyurl') {
      if (failSet) return ProcessResult(0, 14, '', 'no permission');
      pacUrl = args[2];
      return ok('');
    }
    if (cmd == '-setautoproxystate') {
      if (failSet) return ProcessResult(0, 14, '', 'no permission');
      pacEnabled = args[2] == 'on';
      return ok('');
    }
    // 0.1.86：SOCKS 命令中缀是 socksfirewall；未知命令落到末尾非零。
    for (final kind in ['web', 'secureweb', 'socks']) {
      final infix = kind == 'socks' ? 'socksfirewall' : kind;
      if (cmd == '-get${infix}proxy') {
        final e = state[kind]!;
        return ok(
          'Enabled: ${e.enabled ? 'Yes' : 'No'}\n'
          'Server: ${e.server}\nPort: ${e.port}\n'
          'Authenticated Proxy Enabled: 0\n',
        );
      }
      if (cmd == '-set${infix}proxy') {
        if (failSet) return ProcessResult(0, 14, '', 'no permission');
        state[kind] = (
          enabled: state[kind]!.enabled,
          server: args[2],
          port: int.parse(args[3]),
        );
        return ok('');
      }
      if (cmd == '-set${infix}proxystate') {
        if (failSet) return ProcessResult(0, 14, '', 'no permission');
        final e = state[kind]!;
        state[kind] = (
          enabled: args[2] == 'on',
          server: e.server,
          port: e.port,
        );
        return ok('');
      }
    }
    return ProcessResult(0, 1, '', 'unknown $cmd');
  }
}

void main() {
  late Directory dir;

  setUp(() async {
    CsSettingsStorage.mockInit();
    dir = await Directory.systemTemp.createTemp('macos084');
  });
  tearDown(() async {
    await dir.delete(recursive: true);
  });

  test('enable 成功：三项指向本机、PAC 关、标志置位；disable 恢复原设置与 PAC', () async {
    final fake = FakeNetworkSetup();
    final svc = MacosSystemProxyService(storageDir: dir.path, runner: fake.run);
    expect(await svc.enable(port: 2080), MacosProxyResult.ok);
    expect(fake.state['web']!.server, '127.0.0.1');
    expect(fake.state['web']!.enabled, isTrue);
    expect(fake.pacEnabled, isFalse);
    expect(CsSettingsStorage().systemProxyActive, isTrue);

    expect(await svc.disable(), MacosProxyResult.ok);
    expect(fake.state['web']!.server, 'proxy.example.com');
    expect(fake.state['web']!.port, 8080);
    expect(fake.state['web']!.enabled, isTrue);
    expect(fake.pacEnabled, isTrue);
    expect(CsSettingsStorage().systemProxyActive, isFalse);
  });

  test('enable 无权限且取消授权：返回 cancelled，不置标志、不动原设置', () async {
    final fake = FakeNetworkSetup(failSet: true);
    final svc = MacosSystemProxyService(storageDir: dir.path, runner: fake.run);
    expect(await svc.enable(port: 2080), MacosProxyResult.cancelled);
    expect(CsSettingsStorage().systemProxyActive, isFalse);
    expect(fake.state['web']!.server, 'proxy.example.com');
  });

  test('disable 无备份：不动用户原代理，只清回环残留', () async {
    final fake = FakeNetworkSetup();
    fake.state['socks'] = (enabled: true, server: '127.0.0.1', port: 2080);
    final svc = MacosSystemProxyService(storageDir: dir.path, runner: fake.run);
    // 0.1.95 共存口径：只清自家端口的回环残留（2080 为本次
    // mixed 端口），其余回环端口视为 Clash 等其它应用、不动。
    expect(await svc.disable(port: 2080), MacosProxyResult.ok);
    // 用户原 web 代理原样保留
    expect(fake.state['web']!.enabled, isTrue);
    expect(fake.state['web']!.server, 'proxy.example.com');
    // 本机残留被关
    expect(fake.state['socks']!.enabled, isFalse);
    expect(fake.pacEnabled, isTrue);
  });

  test('PAC 解析', () {
    final p = MacosSystemProxyService.parseAutoProxy(
      'URL: https://example.com/a.pac\nEnabled: Yes\n',
    );
    expect(p.url, 'https://example.com/a.pac');
    expect(p.enabled, isTrue);
    final p2 = MacosSystemProxyService.parseAutoProxy(
      'URL: (null)\nEnabled: No\n',
    );
    expect(p2.url, '');
    expect(p2.enabled, isFalse);
  });
}
