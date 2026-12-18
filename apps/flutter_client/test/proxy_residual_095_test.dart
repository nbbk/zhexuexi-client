// 0.1.95 代理残留排查定向测试：Mac 多网络服务（含停用服务）
// 备份恢复、与 Clash 共存不覆盖、备份缺失/损坏清自家残留、
// 残留自愈、DNS 隧道残留、守卫不抢 Clash；Windows 注册表
// 同口径＋enable/disable 串行。假执行器维护真实状态，未知
// networksetup 命令非零（严格口径）。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeSvc {
  bool serviceEnabled = true;
  // kind -> (enabled, server, port)
  final Map<String, (bool, String, int)> proxy = {
    'web': (false, '', 0),
    'secureweb': (false, '', 0),
    'socksfirewall': (false, '', 0),
  };
  String pacUrl = '';
  bool pacEnabled = false;
  List<String> bypass = [];
  List<String> dns = [];

  void setAll(bool enabled, String server, int port) {
    for (final k in proxy.keys) {
      proxy[k] = (enabled, server, port);
    }
  }
}

class FakeMacState {
  final Map<String, FakeSvc> services = {};
  final List<List<String>> writes = [];
  int osascriptCalls = 0;

  FakeSvc add(String name, {bool enabled = true}) =>
      services[name] = FakeSvc()..serviceEnabled = enabled;

  static const _known = {
    '-listallnetworkservices',
    '-getwebproxy',
    '-getsecurewebproxy',
    '-getsocksfirewallproxy',
    '-getautoproxyurl',
    '-setwebproxy',
    '-setsecurewebproxy',
    '-setsocksfirewallproxy',
    '-setwebproxystate',
    '-setsecurewebproxystate',
    '-setsocksfirewallproxystate',
    '-setautoproxyurl',
    '-setautoproxystate',
    '-getproxybypassdomains',
    '-setproxybypassdomains',
    '-getdnsservers',
    '-setdnsservers',
  };

  Future<ProcessResult> run(String exe, List<String> args) async {
    ProcessResult ok(String out) => ProcessResult(0, 0, out, '');
    if (exe == '/usr/bin/id') return ok('501\n');
    if (exe == '/usr/bin/osascript') {
      osascriptCalls++;
      return ok('');
    }
    final cmd = args.first;
    if (!_known.contains(cmd)) {
      return ProcessResult(0, 1, '', '** Error: $cmd is not a valid command');
    }
    if (cmd == '-listallnetworkservices') {
      final lines = [
        'An asterisk (*) denotes that a network service is disabled.',
        for (final e in services.entries)
          e.value.serviceEnabled ? e.key : '*${e.key}',
      ];
      return ok('${lines.join('\n')}\n');
    }
    final svc = services[args[1]];
    if (svc == null) return ProcessResult(0, 1, '', 'no such service');
    String kindOf(String c) => c
        .replaceFirst('-get', '')
        .replaceFirst('-set', '')
        .replaceFirst('proxy', '')
        .replaceFirst('state', '');
    if (cmd.startsWith('-get') && cmd.endsWith('proxy')) {
      final (enabled, server, port) = svc.proxy[kindOf(cmd)]!;
      return ok(
        'Enabled: ${enabled ? 'Yes' : 'No'}\nServer: $server\n'
        'Port: $port\nAuthenticated Proxy Enabled: 0\n',
      );
    }
    switch (cmd) {
      case '-getautoproxyurl':
        return ok(
          'URL: ${svc.pacUrl.isEmpty ? '(null)' : svc.pacUrl}\n'
          'Enabled: ${svc.pacEnabled ? 'Yes' : 'No'}\n',
        );
      case '-getproxybypassdomains':
        return ok(
          svc.bypass.isEmpty
              ? "There aren't any bypass domains set on ${args[1]}.\n"
              : '${svc.bypass.join('\n')}\n',
        );
      case '-getdnsservers':
        return ok(
          svc.dns.isEmpty
              ? "There aren't any DNS Servers set on ${args[1]}.\n"
              : '${svc.dns.join('\n')}\n',
        );
    }
    writes.add(args);
    if (cmd == '-setautoproxyurl') {
      svc.pacUrl = args[2];
    } else if (cmd == '-setautoproxystate') {
      svc.pacEnabled = args[2] == 'on';
    } else if (cmd.endsWith('proxystate')) {
      final kind = kindOf(cmd);
      final (_, server, port) = svc.proxy[kind]!;
      svc.proxy[kind] = (args[2] == 'on', server, port);
    } else if (cmd.startsWith('-set') && cmd.endsWith('proxy')) {
      final kind = kindOf(cmd);
      final (enabled, _, _) = svc.proxy[kind]!;
      svc.proxy[kind] = (enabled, args[2], int.parse(args[3]));
    } else if (cmd == '-setproxybypassdomains') {
      svc.bypass = args.skip(2).where((d) => d.isNotEmpty).toList();
    } else if (cmd == '-setdnsservers') {
      svc.dns = args[2] == 'empty' ? [] : args.skip(2).toList();
    }
    return ok('');
  }
}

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

void main() {
  late Directory dir;
  setUp(() async {
    CsSettingsStorage.mockInit();
    CsSettingsStorage().clear();
    CsSettingsStorage().mixedPort = 2080;
    dir = await Directory.systemTemp.createTemp('proxy095');
  });
  tearDown(() async => dir.delete(recursive: true));

  // 模拟 Clash 还活着（7890/7891 有人监听，0.1.100 存活探测）。
  Future<bool> clashAlive(int port) async => port == 7890 || port == 7891;

  MacosSystemProxyService macSvc(FakeMacState fake) => MacosSystemProxyService(
    storageDir: dir.path,
    runner: fake.run,
    helperDataDir: '${dir.path}/no-helper',
    portAlive: clashAlive,
  );

  group('macOS 备份恢复与共存', () {
    test('原代理是 Clash：enable 接管、disable 原样还给 Clash', () async {
      final fake = FakeMacState();
      final wifi = fake.add('Wi-Fi')
        ..setAll(true, '127.0.0.1', 7890)
        ..pacUrl = 'http://127.0.0.1:7890/pac'
        ..pacEnabled = true
        ..bypass = ['clash.example.com'];
      final svc = macSvc(fake);
      expect(await svc.enable(port: 2080), MacosProxyResult.ok);
      expect(wifi.proxy['web'], (true, '127.0.0.1', 2080));
      expect(wifi.pacEnabled, isFalse);
      expect(await svc.disable(port: 2080), MacosProxyResult.ok);
      expect(wifi.proxy['web'], (true, '127.0.0.1', 7890));
      expect(wifi.proxy['socksfirewall'], (true, '127.0.0.1', 7890));
      expect(wifi.pacEnabled, isTrue);
      expect(wifi.pacUrl, 'http://127.0.0.1:7890/pac');
      expect(wifi.bypass, ['clash.example.com']);
      expect(CsSettingsStorage().systemProxyActive, isFalse);
    });

    test('接管后 Clash 抢回：disable 不覆盖 Clash 新设置', () async {
      final fake = FakeMacState();
      final wifi = fake.add('Wi-Fi');
      final svc = macSvc(fake);
      expect(await svc.enable(port: 2080), MacosProxyResult.ok);
      // 用户打开 Clash，Clash 把系统代理写成自己的。
      wifi
        ..setAll(true, '127.0.0.1', 7890)
        ..pacUrl = 'http://127.0.0.1:7890/pac'
        ..pacEnabled = true
        ..bypass = ['clash.example.com'];
      expect(await svc.disable(port: 2080), MacosProxyResult.ok);
      expect(wifi.proxy['web'], (true, '127.0.0.1', 7890));
      expect(wifi.pacEnabled, isTrue);
      expect(wifi.bypass, ['clash.example.com']);
      expect(await svc.hasBackup(), isFalse);
      expect(CsSettingsStorage().systemProxyActive, isFalse);
    });

    test('无备份残留：清自家端口（含停用服务），Clash 服务不动', () async {
      final fake = FakeMacState();
      final wifi = fake.add('Wi-Fi')..setAll(true, '127.0.0.1', 2080);
      final eth = fake.add('Ethernet')..setAll(true, '127.0.0.1', 7890);
      final tb = fake.add('Thunderbolt', enabled: false)
        ..setAll(true, '127.0.0.1', 2080);
      final svc = macSvc(fake);
      expect(await svc.disable(port: 2080), MacosProxyResult.ok);
      expect(wifi.proxy['web']!.$1, isFalse);
      expect(tb.proxy['web']!.$1, isFalse, reason: '停用服务残留也要清');
      expect(eth.proxy['web'], (true, '127.0.0.1', 7890));
    });

    test('备份损坏：清自家残留并删坏备份；Clash 不动', () async {
      final fake = FakeMacState();
      final wifi = fake.add('Wi-Fi')..setAll(true, '127.0.0.1', 2080);
      await File('${dir.path}/system-proxy-backup.json')
          .writeAsString('{broken');
      final svc = macSvc(fake);
      expect(await svc.disable(port: 2080), MacosProxyResult.ok);
      expect(wifi.proxy['web']!.$1, isFalse);
      expect(await svc.hasBackup(), isFalse);

      wifi.setAll(true, '127.0.0.1', 7890);
      await File('${dir.path}/system-proxy-backup.json')
          .writeAsString('{broken');
      expect(await svc.disable(port: 2080), MacosProxyResult.ok);
      expect(wifi.proxy['web'], (true, '127.0.0.1', 7890));
    });

    test('备份在标志丢：enable 复用备份，disable 还原 Clash 不还原死端口', () async {
      final fake = FakeMacState();
      final wifi = fake.add('Wi-Fi')..setAll(true, '127.0.0.1', 2080);
      // 上次崩溃：备份里原设置是 Clash，当前是自家残留，标志 false。
      Map<String, dynamic> entry(bool e, String s, int p) => {
        'enabled': e,
        'server': s,
        'port': p,
        'authenticated': false,
        'username': '',
      };
      await File('${dir.path}/system-proxy-backup.json').writeAsString(
        jsonEncode({
          'Wi-Fi': {
            'web': entry(true, '127.0.0.1', 7890),
            'secureweb': entry(true, '127.0.0.1', 7890),
            'socks': entry(true, '127.0.0.1', 7890),
            'autoproxy': {'url': '', 'enabled': false},
            'bypass': <String>[],
          },
        }),
      );
      final svc = macSvc(fake);
      expect(await svc.enable(port: 2080), MacosProxyResult.ok);
      expect(await svc.disable(port: 2080), MacosProxyResult.ok);
      expect(wifi.proxy['web'], (true, '127.0.0.1', 7890));
    });

    test('无备份当前是自家残留：enable 不把死端口备份成原设置', () async {
      final fake = FakeMacState();
      final wifi = fake.add('Wi-Fi')..setAll(true, '127.0.0.1', 2080);
      final svc = macSvc(fake);
      expect(await svc.enable(port: 2080), MacosProxyResult.ok);
      expect(await svc.disable(port: 2080), MacosProxyResult.ok);
      // 恢复为关闭状态即不影响直连；残留地址字段 networksetup
      // 无法清空（助手白名单也不接受空地址），下次 enable
      // 备份净化会认它。
      expect(wifi.proxy['web']!.$1, isFalse);
    });

    test('healResidual：标志备份都丢也清残留；只有 Clash 不写命令', () async {
      final fake = FakeMacState();
      final wifi = fake.add('Wi-Fi')..setAll(true, '127.0.0.1', 7890);
      final svc = macSvc(fake);
      expect(await svc.healResidual(port: 2080), MacosProxyResult.ok);
      expect(fake.writes, isEmpty);
      expect(wifi.proxy['web'], (true, '127.0.0.1', 7890));

      wifi.setAll(true, '127.0.0.1', 2080);
      expect(await svc.healResidual(port: 2080), MacosProxyResult.ok);
      expect(wifi.proxy['web']!.$1, isFalse);
    });

    test('isApplied 看全部服务，不只第一个', () async {
      final fake = FakeMacState();
      fake.add('Ethernet');
      fake.add('Wi-Fi').setAll(true, '127.0.0.1', 2080);
      expect(await macSvc(fake).isApplied(2080), isTrue);
    });

    test('守卫 repair 不抢 Clash，只修偏离的其它服务', () async {
      final fake = FakeMacState();
      final wifi = fake.add('Wi-Fi')..setAll(true, '127.0.0.1', 7890);
      final eth = fake.add('Ethernet');
      final svc = macSvc(fake);
      final r = await svc.repairSystemProxy(port: 2080);
      expect(r.result, MacosProxyResult.ok);
      expect(wifi.proxy['web'], (true, '127.0.0.1', 7890));
      expect(eth.proxy['web'], (true, '127.0.0.1', 2080));
      expect(
        fake.writes.where((w) => w.length > 1 && w[1] == 'Wi-Fi'),
        isEmpty,
      );
    });
  });

  group('macOS DNS 残留', () {
    test('无备份隧道 DNS 残留：restoreDns 清回 DHCP', () async {
      final fake = FakeMacState();
      final wifi = fake.add('Wi-Fi')..dns = ['172.19.0.1'];
      final svc = macSvc(fake);
      expect(await svc.restoreDns(), MacosProxyResult.ok);
      expect(wifi.dns, isEmpty);
    });

    test('备份损坏＋隧道 DNS：清残留不卡死', () async {
      final fake = FakeMacState();
      final wifi = fake.add('Wi-Fi')..dns = ['172.19.0.1'];
      await File('${dir.path}/dns-backup.json').writeAsString('{broken');
      expect(await macSvc(fake).restoreDns(), MacosProxyResult.ok);
      expect(wifi.dns, isEmpty);
    });

    test('接管后 DNS 被别人改：restoreDns 不覆盖', () async {
      final fake = FakeMacState();
      final wifi = fake.add('Wi-Fi')..dns = ['192.168.1.1'];
      final svc = macSvc(fake);
      expect(
        await svc.backupAndSetDns(MacosSystemProxyService.tunDnsServer),
        MacosProxyResult.ok,
      );
      wifi.dns = ['8.8.8.8']; // Clash/用户新设
      expect(await svc.restoreDns(), MacosProxyResult.ok);
      expect(wifi.dns, ['8.8.8.8']);
    });

    test('隧道 DNS 残留时重新接管：不把隧道地址备份成原值', () async {
      final fake = FakeMacState();
      final wifi = fake.add('Wi-Fi')..dns = ['172.19.0.1'];
      final svc = macSvc(fake);
      expect(
        await svc.backupAndSetDns(MacosSystemProxyService.tunDnsServer),
        MacosProxyResult.ok,
      );
      expect(await svc.restoreDns(), MacosProxyResult.ok);
      expect(wifi.dns, isEmpty, reason: '恢复回 DHCP，不是死隧道');
    });
  });

  group('Windows 注册表同口径', () {
    test('接管后 Clash 抢回：disable 不覆盖', () async {
      final reg = _FakeRegistry();
      reg.values['ProxyEnable'] = _dword(1);
      reg.values['ProxyServer'] = _sz('127.0.0.1:7890');
      final svc = SystemProxyService(applier: reg, portAlive: clashAlive);
      expect(await svc.enable(2080), isTrue);
      reg.values['ProxyServer'] = _sz('127.0.0.1:7891');
      reg.values['AutoConfigURL'] = _sz('http://127.0.0.1:7891/pac');
      expect(await svc.disable(port: 2080), isTrue);
      expect(reg.values['ProxyServer'], _sz('127.0.0.1:7891'));
      expect(reg.values['AutoConfigURL'], _sz('http://127.0.0.1:7891/pac'));
      expect(CsSettingsStorage().systemProxyBackup, isNull);
    });

    test('备份损坏：清自家残留；Clash 不动', () async {
      final reg = _FakeRegistry();
      reg.values['ProxyEnable'] = _dword(1);
      reg.values['ProxyServer'] = _sz('127.0.0.1:2080');
      CsSettingsStorage().systemProxyBackup = '{broken';
      final svc = SystemProxyService(applier: reg, portAlive: clashAlive);
      expect(await svc.disable(port: 2080), isTrue);
      expect(reg.values['ProxyEnable'], _dword(0));
      expect(CsSettingsStorage().systemProxyBackup, isNull);

      reg.values['ProxyEnable'] = _dword(1);
      reg.values['ProxyServer'] = _sz('127.0.0.1:7890');
      CsSettingsStorage().systemProxyBackup = '{broken';
      expect(await svc.disable(port: 2080), isTrue);
      expect(reg.values['ProxyEnable'], _dword(1));
      expect(reg.values['ProxyServer'], _sz('127.0.0.1:7890'));
    });

    test('无备份当前是自家残留：enable 净化，disable 不还原死端口', () async {
      final reg = _FakeRegistry();
      reg.values['ProxyEnable'] = _dword(1);
      reg.values['ProxyServer'] = _sz('127.0.0.1:2080');
      reg.values['ProxyOverride'] = _sz(SystemProxyService.localBypass);
      final svc = SystemProxyService(applier: reg, portAlive: clashAlive);
      expect(await svc.enable(2080), isTrue);
      expect(await svc.disable(port: 2080), isTrue);
      expect(reg.values['ProxyEnable'], _dword(0));
      expect(reg.values.containsKey('ProxyServer'), isFalse);
    });

    test('改端口后旧残留：disable 无端口参数也认已应用端口', () async {
      final reg = _FakeRegistry();
      reg.values['ProxyServer'] = _sz('10.0.0.2:8080');
      final svc = SystemProxyService(applier: reg, portAlive: clashAlive);
      expect(await svc.enable(2080), isTrue);
      CsSettingsStorage().mixedPort = 2090; // 用户改了端口
      expect(await svc.disable(), isTrue);
      expect(reg.values['ProxyServer'], _sz('10.0.0.2:8080'));
    });

    test('enable/disable 并发排队：后发 disable 最终恢复原设置', () async {
      final reg = _FakeRegistry();
      reg.values['ProxyServer'] = _sz('10.0.0.2:8080');
      final svc = SystemProxyService(applier: reg, portAlive: clashAlive);
      final f1 = svc.enable(2080);
      final f2 = svc.disable(port: 2080);
      expect(await f1, isTrue);
      expect(await f2, isTrue);
      expect(reg.values['ProxyServer'], _sz('10.0.0.2:8080'));
      expect(CsSettingsStorage().systemProxyActive, isFalse);
    });
  });
}
