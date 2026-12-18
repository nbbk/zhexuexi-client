// 0.1.100 定向测试：关闭系统代理/退出后无网修复。
// 原设置是已死的回环代理（已退出的其它客户端/自家旧端口
// 残留被存成备份原值）时，disable 不得原样恢复到死端口，
// 按无代理恢复直连；还活着的其它客户端照常还它；无备份
// 死回环残留与 healResidual 同口径。Windows/Mac 两端。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeRegistry implements SystemProxyApplier {
  final Map<String, WinRegistryValue> values = {};
  @override
  Future<WinRegistryValue?> read(String name) async => values[name];
  @override
  Future<void> write(String name, WinRegistryValue value) async =>
      values[name] = value;
  @override
  Future<void> delete(String name) async => values.remove(name);
  @override
  Future<void> notify() async {}
}

WinRegistryValue _sz(String v) =>
    WinRegistryValue(WinRegistryValue.typeString, v);
WinRegistryValue _dword(int v) =>
    WinRegistryValue(WinRegistryValue.typeDword, v);

Future<bool> _noneAlive(int port) async => false;
Future<bool> _clashAlive(int port) async => port == 7890;

class _FakeMac {
  bool webEnabled = false;
  String webServer = '';
  int webPort = 0;
  String pacUrl = '';
  bool pacEnabled = false;

  Future<ProcessResult> run(String exe, List<String> args) async {
    ProcessResult ok(String out) => ProcessResult(0, 0, out, '');
    if (exe == '/usr/bin/id') return ok('501\n');
    if (exe == '/usr/bin/osascript') return ok('');
    final cmd = args.first;
    switch (cmd) {
      case '-listallnetworkservices':
        return ok(
          'An asterisk (*) denotes that a network service is disabled.\n'
          'Wi-Fi\n',
        );
      case '-getwebproxy':
      case '-getsecurewebproxy':
      case '-getsocksfirewallproxy':
        return ok(
          'Enabled: ${webEnabled ? 'Yes' : 'No'}\nServer: $webServer\n'
          'Port: $webPort\nAuthenticated Proxy Enabled: 0\n',
        );
      case '-getautoproxyurl':
        return ok(
          'URL: ${pacUrl.isEmpty ? '(null)' : pacUrl}\n'
          'Enabled: ${pacEnabled ? 'Yes' : 'No'}\n',
        );
      case '-getproxybypassdomains':
        return ok("There aren't any bypass domains set on Wi-Fi.\n");
      case '-setwebproxy':
      case '-setsecurewebproxy':
      case '-setsocksfirewallproxy':
        webServer = args[2];
        webPort = int.parse(args[3]);
        return ok('');
      case '-setwebproxystate':
      case '-setsecurewebproxystate':
      case '-setsocksfirewallproxystate':
        webEnabled = args[2] == 'on';
        return ok('');
      case '-setautoproxyurl':
        pacUrl = args[2];
        return ok('');
      case '-setautoproxystate':
        pacEnabled = args[2] == 'on';
        return ok('');
      case '-setproxybypassdomains':
        return ok('');
    }
    return ProcessResult(0, 1, '', '** Error: $cmd is not a valid command');
  }
}

void main() {
  late Directory dir;
  setUp(() async {
    CsSettingsStorage.mockInit();
    CsSettingsStorage().clear();
    CsSettingsStorage().mixedPort = 2080;
    dir = await Directory.systemTemp.createTemp('proxy100');
  });
  tearDown(() async => dir.delete(recursive: true));

  group('Windows 死回环不恢复', () {
    test('备份原值是死回环：disable 清回直连不还原死端口', () async {
      final reg = _FakeRegistry();
      // 原代理是已退出的其它客户端 7890（无人监听）。
      reg.values['ProxyEnable'] = _dword(1);
      reg.values['ProxyServer'] = _sz('127.0.0.1:7890');
      final svc = SystemProxyService(applier: reg, portAlive: _noneAlive);
      expect(await svc.enable(2080), isTrue);
      expect(reg.values['ProxyServer'], _sz('127.0.0.1:2080'));
      expect(await svc.disable(port: 2080), isTrue);
      expect(reg.values['ProxyEnable'], _dword(0));
      expect(reg.values.containsKey('ProxyServer'), isFalse);
    });

    test('备份已被污染（原值自家旧端口）：disable 不还原', () async {
      final reg = _FakeRegistry();
      reg.values['ProxyEnable'] = _dword(1);
      reg.values['ProxyServer'] = _sz('127.0.0.1:2080');
      CsSettingsStorage().systemProxyBackup = jsonEncode({
        'ProxyEnable': _dword(1).toJson(),
        'ProxyServer': _sz('127.0.0.1:49914').toJson(),
        'ProxyOverride': null,
        'AutoConfigURL': _sz('http://127.0.0.1:49914/pac').toJson(),
      });
      final svc = SystemProxyService(applier: reg, portAlive: _noneAlive);
      expect(await svc.disable(port: 2080), isTrue);
      expect(reg.values['ProxyEnable'], _dword(0));
      expect(reg.values.containsKey('ProxyServer'), isFalse);
      expect(reg.values.containsKey('AutoConfigURL'), isFalse);
    });

    test('原代理还活着：disable 照常还它', () async {
      final reg = _FakeRegistry();
      reg.values['ProxyEnable'] = _dword(1);
      reg.values['ProxyServer'] = _sz('127.0.0.1:7890');
      final svc = SystemProxyService(applier: reg, portAlive: _clashAlive);
      expect(await svc.enable(2080), isTrue);
      expect(await svc.disable(port: 2080), isTrue);
      expect(reg.values['ProxyEnable'], _dword(1));
      expect(reg.values['ProxyServer'], _sz('127.0.0.1:7890'));
    });

    test('无备份死回环残留（旧端口）：disable/heal 清回直连', () async {
      final reg = _FakeRegistry();
      reg.values['ProxyEnable'] = _dword(1);
      reg.values['ProxyServer'] = _sz('127.0.0.1:49914');
      final svc = SystemProxyService(applier: reg, portAlive: _noneAlive);
      // 标志/备份都丢，healResidual 也要认死回环。
      expect(await svc.healResidual(2080), isTrue);
      expect(reg.values['ProxyEnable'], _dword(0));

      reg.values['ProxyEnable'] = _dword(1);
      reg.values['ProxyServer'] = _sz(
        'http=127.0.0.1:49914;https=127.0.0.1:49914',
      );
      expect(await svc.disable(port: 2080), isTrue);
      expect(reg.values['ProxyEnable'], _dword(0));
    });

    test('无备份活回环（Clash 在跑）：disable/heal 不动', () async {
      final reg = _FakeRegistry();
      reg.values['ProxyEnable'] = _dword(1);
      reg.values['ProxyServer'] = _sz('127.0.0.1:7890');
      final svc = SystemProxyService(applier: reg, portAlive: _clashAlive);
      expect(await svc.healResidual(2080), isTrue);
      expect(reg.values['ProxyEnable'], _dword(1));
      expect(await svc.disable(port: 2080), isTrue);
      expect(reg.values['ProxyEnable'], _dword(1));
      expect(reg.values['ProxyServer'], _sz('127.0.0.1:7890'));
    });
  });

  group('macOS 死回环不恢复', () {
    MacosSystemProxyService macSvc(
      _FakeMac fake,
      Future<bool> Function(int) alive,
    ) => MacosSystemProxyService(
      storageDir: dir.path,
      runner: fake.run,
      helperDataDir: '${dir.path}/no-helper',
      portAlive: alive,
    );

    test('备份原值是死回环：disable 关回直连', () async {
      final fake = _FakeMac()
        ..webEnabled = true
        ..webServer = '127.0.0.1'
        ..webPort = 7890;
      final svc = macSvc(fake, _noneAlive);
      expect(await svc.enable(port: 2080), MacosProxyResult.ok);
      expect(fake.webPort, 2080);
      expect(await svc.disable(port: 2080), MacosProxyResult.ok);
      expect(fake.webEnabled, isFalse);
    });

    test('原代理还活着：disable 照常还它', () async {
      final fake = _FakeMac()
        ..webEnabled = true
        ..webServer = '127.0.0.1'
        ..webPort = 7890;
      final svc = macSvc(fake, _clashAlive);
      expect(await svc.enable(port: 2080), MacosProxyResult.ok);
      expect(await svc.disable(port: 2080), MacosProxyResult.ok);
      expect(fake.webEnabled, isTrue);
      expect(fake.webPort, 7890);
    });

    test('无备份死回环残留：heal 清回直连；活回环不动', () async {
      final fake = _FakeMac()
        ..webEnabled = true
        ..webServer = '127.0.0.1'
        ..webPort = 49914;
      expect(
        await macSvc(fake, _noneAlive).healResidual(port: 2080),
        MacosProxyResult.ok,
      );
      expect(fake.webEnabled, isFalse);

      fake
        ..webEnabled = true
        ..webPort = 7890;
      expect(
        await macSvc(fake, _clashAlive).healResidual(port: 2080),
        MacosProxyResult.ok,
      );
      expect(fake.webEnabled, isTrue);
      expect(fake.webPort, 7890);
    });
  });
}
