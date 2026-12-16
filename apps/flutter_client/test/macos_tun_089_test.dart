// ignore_for_file: deprecated_member_use
// 0.1.89 批次 A 定向测试：macOS TUN（特权助手 root 核心）+
// 系统代理 bypass/网络守卫/睡眠唤醒/助手卸载。
// 覆盖：TUN 开关口径与配置生成（含全协议出站不丢）、助手
// 白名单校验、bypass 备份恢复（含旧备份兼容）、DNS 备份
// 恢复、守卫重写判定、root 配置字段校验、卸载脚本、托盘
// TUN 项、设置偏好默认关。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tray_manager/legacy.dart';
import 'package:window_manager/legacy.dart';
import 'package:zhexuexi_client/core/node_model.dart';
import 'package:zhexuexi_client/core/routing_mode.dart';
import 'package:zhexuexi_client/core/singbox_config.dart';
import 'package:zhexuexi_client/services/macos_system_proxy.dart';
import 'package:zhexuexi_client/services/settings_notifier.dart';
import 'package:zhexuexi_client/services/windows_tray_controller.dart';

Node _node(
  String name,
  NodeProtocol protocol, {
  String transport = 'tcp',
  String? method,
  String? flow,
  String? realityPublicKey,
}) => Node(
  name: name,
  protocol: protocol,
  address: '203.0.113.10',
  port: 443,
  source: NodeSource.direct,
  uuidOrPassword: protocol == NodeProtocol.tuic
      ? 'uuid-1:pass-1'
      : 'uuid-or-pass',
  transport: transport,
  tls: true,
  sni: 'example.com',
  method: method,
  flow: flow,
  realityPublicKey: realityPublicKey,
  realityShortId: realityPublicKey == null ? null : 'abcd',
);

/// 假 networksetup：内存维护一个服务的代理/bypass/DNS 状态，
/// 直调写命令成功（管理员账号口径），osascript 记录调用。
class FakeMac {
  bool webEnabled = false;
  String webServer = '';
  int webPort = 0;
  List<String> bypass = ['corp.example.com'];
  List<String> dns = ['192.168.1.1'];
  List<String> services = ['Wi-Fi'];
  int osascriptCalls = 0;
  String? lastOsascript;
  ProcessResult? osascriptResult;
  final List<List<String>> writes = [];

  Future<ProcessResult> run(String exe, List<String> args) async {
    ProcessResult ok(String out) => ProcessResult(0, 0, out, '');
    if (exe == '/usr/bin/id') return ok('501\n');
    if (exe == '/usr/bin/shasum') return ok('deadbeef  $args\n');
    if (exe == '/usr/bin/osascript') {
      osascriptCalls++;
      lastOsascript = args.last;
      return osascriptResult ?? ok('');
    }
    final cmd = args.first;
    switch (cmd) {
      case '-listallnetworkservices':
        return ok(
          'An asterisk (*) denotes that a network service is disabled.\n'
          '${services.join('\n')}\n',
        );
      case '-getwebproxy':
      case '-getsecurewebproxy':
      case '-getsocksfirewallproxy':
        return ok(
          'Enabled: ${webEnabled ? 'Yes' : 'No'}\nServer: $webServer\n'
          'Port: $webPort\nAuthenticated Proxy Enabled: 0\n',
        );
      case '-getautoproxyurl':
        return ok('URL: (null)\nEnabled: No\n');
      case '-getproxybypassdomains':
        return ok(
          bypass.isEmpty
              ? "There aren't any bypass domains set on Wi-Fi.\n"
              : '${bypass.join('\n')}\n',
        );
      case '-getdnsservers':
        return ok(
          dns.isEmpty
              ? "There aren't any DNS Servers set on Wi-Fi.\n"
              : '${dns.join('\n')}\n',
        );
    }
    writes.add(args);
    switch (cmd) {
      case '-setwebproxy':
        webServer = args[2];
        webPort = int.parse(args[3]);
      case '-setwebproxystate':
        webEnabled = args[2] == 'on';
      case '-setproxybypassdomains':
        bypass = args.skip(2).where((d) => d.isNotEmpty).toList();
      case '-setdnsservers':
        dns = args[2] == 'empty' ? [] : args.skip(2).toList();
    }
    return ok('');
  }
}

void main() {
  late Directory dir;
  setUp(() async {
    CsSettingsStorage.mockInit();
    dir = await Directory.systemTemp.createTemp('macos089');
  });
  tearDown(() async {
    await dir.delete(recursive: true);
  });

  group('TUN 开关口径', () {
    test('macosTun 独立偏好默认关，effectiveTunEnabled 分平台', () {
      const settings = SettingsState();
      expect(settings.macosTun, isFalse, reason: '升级不突然拉 root 核心');
      expect(settings.tun, isTrue);
      expect(effectiveTunEnabled(isMacOS: true, settings: settings), isFalse);
      expect(effectiveTunEnabled(isMacOS: false, settings: settings), isTrue);
      const macOn = SettingsState(macosTun: true, tun: false);
      expect(effectiveTunEnabled(isMacOS: true, settings: macOn), isTrue);
      expect(effectiveTunEnabled(isMacOS: false, settings: macOn), isFalse);
    });

    test('macosTun 持久化往返', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(settingsProvider).macosTun, isFalse);
      await container.read(settingsProvider.notifier).setMacosTun(true);
      expect(container.read(settingsProvider).macosTun, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('settings_macos_tun'), isTrue);
    });

    test('桌面双关判定含 macOS', () {
      expect(
        noTrafficTakeover(isDesktop: true, tun: false, systemProxy: false),
        isTrue,
      );
      expect(
        noTrafficTakeover(isDesktop: true, tun: true, systemProxy: false),
        isFalse,
      );
      expect(
        noTrafficTakeover(isDesktop: false, tun: false, systemProxy: false),
        isFalse,
      );
    });
  });

  group('配置生成（macOS TUN 变体＋全协议）', () {
    final nodes = [
      _node(
        'vless-reality',
        NodeProtocol.vless,
        flow: 'xtls-rprx-vision',
        realityPublicKey: 'pubkey',
      ),
      _node('vmess', NodeProtocol.vmess),
      _node('trojan', NodeProtocol.trojan),
      _node(
        'ss2022',
        NodeProtocol.shadowsocks,
        method: '2022-blake3-aes-128-gcm',
      ),
      _node('hy2', NodeProtocol.hysteria2),
      _node('tuic', NodeProtocol.tuic),
      _node('anytls', NodeProtocol.anytls),
    ];

    test('macosTun：tun 入站无 interface_name、hijack-dns 在最前', () {
      final result = SingboxConfigBuilder.build(
        nodes,
        tunEnabled: true,
        macosTun: true,
      );
      final inbounds = result.config['inbounds'] as List;
      final tun = inbounds.firstWhere((i) => i['type'] == 'tun') as Map;
      expect(tun.containsKey('interface_name'), isFalse);
      expect(tun['auto_route'], isTrue);
      final rules = (result.config['route'] as Map)['rules'] as List;
      expect(rules.first, {'protocol': 'dns', 'action': 'hijack-dns'});
    });

    test('非 mac TUN 不变：tun0、无 hijack-dns', () {
      final result = SingboxConfigBuilder.build(nodes, tunEnabled: true);
      final inbounds = result.config['inbounds'] as List;
      final tun = inbounds.firstWhere((i) => i['type'] == 'tun') as Map;
      expect(tun['interface_name'], 'tun0');
      final rules = (result.config['route'] as Map)['rules'] as List;
      expect(rules.any((r) => (r as Map)['action'] == 'hijack-dns'), isFalse);
    });

    test('TUN 开关不丢协议：七协议出站全在，REALITY+Vision/SS2022 原样', () {
      for (final tun in [true, false]) {
        final result = SingboxConfigBuilder.build(
          nodes,
          tunEnabled: tun,
          macosTun: tun,
        );
        final outbounds = result.config['outbounds'] as List;
        final types = outbounds.map((o) => (o as Map)['type']).toSet();
        expect(
          types,
          containsAll([
            'vless',
            'vmess',
            'trojan',
            'shadowsocks',
            'hysteria2',
            'tuic',
            'anytls',
          ]),
          reason: 'tun=$tun',
        );
        expect(result.skipped, isEmpty);
        final vless = outbounds.firstWhere((o) => o['type'] == 'vless') as Map;
        expect(vless['flow'], 'xtls-rprx-vision');
        expect((vless['tls'] as Map)['reality'], isNotNull);
        final ss =
            outbounds.firstWhere((o) => o['type'] == 'shadowsocks') as Map;
        expect(ss['method'], '2022-blake3-aes-128-gcm');
      }
    });

    test('XHTTP 明确跳过并给原因（服务端 fallback 不进客户端）', () {
      final result = SingboxConfigBuilder.build(
        [_node('xhttp-node', NodeProtocol.vless, transport: 'xhttp')],
        tunEnabled: true,
        macosTun: true,
      );
      expect(result.skipped.single, contains('xhttp'));
    });

    test('parseHasTunInbound 认配置事实源', () {
      final withTun = SingboxConfigBuilder.build(
        nodes,
        tunEnabled: true,
        macosTun: true,
      );
      final without = SingboxConfigBuilder.build(nodes);
      expect(
        FlutterSingBoxMacOS.parseHasTunInbound(withTun.toJsonString()),
        isTrue,
      );
      expect(
        FlutterSingBoxMacOS.parseHasTunInbound(without.toJsonString()),
        isFalse,
      );
      expect(FlutterSingBoxMacOS.parseHasTunInbound('not json'), isFalse);
    });
  });

  group('助手白名单', () {
    test('bypass/DNS 合法形态放行、注入形态拒绝', () {
      final ok = MacosSystemProxyService.isHelperCommandAllowed;
      expect(
        ok([
          '-setproxybypassdomains',
          'Wi-Fi',
          ...MacosSystemProxyService.defaultBypassDomains,
        ]),
        isTrue,
      );
      expect(ok(['-setproxybypassdomains', 'Wi-Fi', '']), isTrue);
      expect(
        ok(['-setproxybypassdomains', 'Wi-Fi', 'a.com; rm -rf /']),
        isFalse,
      );
      expect(ok(['-setproxybypassdomains', 'Wi-Fi']), isFalse);
      expect(ok(['-setdnsservers', 'Wi-Fi', '172.19.0.1']), isTrue);
      expect(ok(['-setdnsservers', 'Wi-Fi', 'empty']), isTrue);
      expect(ok(['-setdnsservers', 'Wi-Fi', 'example.com']), isFalse);
      expect(ok(['-setdnsservers', 'Wi-Fi', '1.1.1.1', 'empty']), isFalse);
    });

    test('核心命令只有三动词零参数', () {
      final ok = MacosSystemProxyService.isHelperCoreCommandAllowed;
      expect(ok(['core-start']), isTrue);
      expect(ok(['core-stop']), isTrue);
      expect(ok(['core-status']), isTrue);
      expect(ok(['core-start', '/tmp/evil']), isFalse);
      expect(ok(['core-restart']), isFalse);
      expect(ok(['/bin/sh']), isFalse);
    });

    test('助手脚本：固定路径、哈希校验、危险字段拒绝、sh 语法合法', () async {
      final script = MacosSystemProxyService.buildHelperScript(
        501,
        configSourcePath:
            '/Users/x/Library/Application Support/app/using_config.json',
      );
      expect(script, contains('core_start()'));
      expect(script, contains('shasum -a 256'));
      expect(script, contains('fail:hash'));
      expect(script, contains('cache_file'));
      expect(script, contains('-setproxybypassdomains'));
      expect(script, contains('-setdnsservers'));
      expect(script, isNot(contains('eval')));
      final f = File('${dir.path}/helper.sh');
      await f.writeAsString(script);
      final r = await Process.run('/bin/sh', ['-n', f.path]);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      final install = MacosSystemProxyService.buildInstallScript(
        const [],
        501,
        coreBinaryPath: '/Users/x/app/sing-box',
        configSourcePath: '/Users/x/app/using_config.json',
      );
      await f.writeAsString(install);
      final r2 = await Process.run('/bin/sh', ['-n', f.path]);
      expect(r2.exitCode, 0, reason: '${r2.stderr}');
      expect(install, contains('chown root:wheel'));
      expect(install, contains('sing-box.sha256'));
      expect(install, contains(MacosSystemProxyService.legacyHelperDataDir));
      final uninstall = MacosSystemProxyService.buildUninstallScript();
      await f.writeAsString(uninstall);
      final r3 = await Process.run('/bin/sh', ['-n', f.path]);
      expect(r3.exitCode, 0, reason: '${r3.stderr}');
      expect(uninstall, contains('launchctl bootout'));
      expect(uninstall, contains('rm -rf'));
    });
  });

  group('bypass 备份恢复', () {
    test('enable 写默认清单、disable 恢复原清单', () async {
      final fake = FakeMac();
      final svc = MacosSystemProxyService(
        storageDir: dir.path,
        runner: fake.run,
        helperDataDir: '${dir.path}/no-helper',
      );
      expect(await svc.enable(port: 2080), MacosProxyResult.ok);
      expect(fake.bypass, MacosSystemProxyService.defaultBypassDomains);
      expect(await svc.disable(), MacosProxyResult.ok);
      expect(fake.bypass, ['corp.example.com']);
    });

    test('旧备份无 bypass 键：disable 不动 bypass', () async {
      final fake = FakeMac()..bypass = ['keep.example.com'];
      // 0.1.88 形态备份：只有三类代理＋PAC，没有 bypass。
      await File('${dir.path}/system-proxy-backup.json').writeAsString(
        jsonEncode({
          'Wi-Fi': {
            'web': {'enabled': false, 'server': '', 'port': 0},
            'secureweb': {'enabled': false, 'server': '', 'port': 0},
            'socks': {'enabled': false, 'server': '', 'port': 0},
            'autoproxy': {'url': '', 'enabled': false},
          },
        }),
      );
      final svc = MacosSystemProxyService(
        storageDir: dir.path,
        runner: fake.run,
        helperDataDir: '${dir.path}/no-helper',
      );
      expect(await svc.disable(), MacosProxyResult.ok);
      expect(fake.bypass, ['keep.example.com']);
      expect(
        fake.writes.any((w) => w.first == '-setproxybypassdomains'),
        isFalse,
      );
    });

    test('parseBypassDomains/parseDnsServers 空清单形态', () {
      expect(
        MacosSystemProxyService.parseBypassDomains(
          "There aren't any bypass domains set on Wi-Fi.\n",
        ),
        isEmpty,
      );
      expect(MacosSystemProxyService.parseBypassDomains('a.com\n*.local\n'), [
        'a.com',
        '*.local',
      ]);
      expect(
        MacosSystemProxyService.parseDnsServers(
          "There aren't any DNS Servers set on Wi-Fi.\n",
        ),
        isEmpty,
      );
      expect(MacosSystemProxyService.parseDnsServers('1.1.1.1\n'), ['1.1.1.1']);
    });
  });

  group('DNS 备份恢复（TUN）', () {
    test('backupAndSetDns 指隧道、restoreDns 恢复原值', () async {
      final fake = FakeMac();
      final svc = MacosSystemProxyService(
        storageDir: dir.path,
        runner: fake.run,
        helperDataDir: '${dir.path}/no-helper',
      );
      expect(
        await svc.backupAndSetDns(MacosSystemProxyService.tunDnsServer),
        MacosProxyResult.ok,
      );
      expect(fake.dns, ['172.19.0.1']);
      // 重复设置不覆盖原备份。
      expect(
        await svc.backupAndSetDns(MacosSystemProxyService.tunDnsServer),
        MacosProxyResult.ok,
      );
      expect(await svc.restoreDns(), MacosProxyResult.ok);
      expect(fake.dns, ['192.168.1.1']);
      expect(await svc.hasDnsBackup(), isFalse);
      // 无备份 restore 不动系统设置。
      expect(await svc.restoreDns(), MacosProxyResult.ok);
    });

    test('原 DNS 为空（DHCP）：恢复写 empty', () async {
      final fake = FakeMac()..dns = [];
      final svc = MacosSystemProxyService(
        storageDir: dir.path,
        runner: fake.run,
        helperDataDir: '${dir.path}/no-helper',
      );
      await svc.backupAndSetDns('172.19.0.1');
      await svc.restoreDns();
      expect(fake.dns, isEmpty);
      expect(fake.writes.last, ['-setdnsservers', 'Wi-Fi', 'empty']);
    });
  });

  group('守卫重写判定', () {
    test('serviceNeedsRepair 纯判定', () {
      const applied = MacosProxyEntry(
        enabled: true,
        server: '127.0.0.1',
        port: 2080,
      );
      expect(
        MacosSystemProxyService.serviceNeedsRepair(
          applied,
          MacosSystemProxyService.defaultBypassDomains,
          2080,
        ),
        isFalse,
      );
      expect(
        MacosSystemProxyService.serviceNeedsRepair(applied, const [
          'localhost',
        ], 2080),
        isTrue,
        reason: 'bypass 缺默认项',
      );
      expect(
        MacosSystemProxyService.serviceNeedsRepair(
          const MacosProxyEntry(enabled: false),
          MacosSystemProxyService.defaultBypassDomains,
          2080,
        ),
        isTrue,
      );
    });

    test('repair：没偏离不写命令；新服务先备份再覆盖', () async {
      final fake = FakeMac();
      final svc = MacosSystemProxyService(
        storageDir: dir.path,
        runner: fake.run,
        helperDataDir: '${dir.path}/no-helper',
      );
      await svc.enable(port: 2080);
      fake.writes.clear();
      var repair = await svc.repairSystemProxy(port: 2080);
      expect(repair.repaired, isFalse);
      expect(fake.writes, isEmpty, reason: '没偏离不打扰');
      // 网络切换：新服务出现且当前读数偏离（假状态被重置）。
      fake.services = ['Wi-Fi', 'Ethernet'];
      fake.webEnabled = false;
      fake.bypass = [];
      repair = await svc.repairSystemProxy(port: 2080);
      expect(repair.result, MacosProxyResult.ok);
      expect(repair.repaired, isTrue);
      final backup = jsonDecode(
        await File('${dir.path}/system-proxy-backup.json').readAsString(),
      ) as Map<String, dynamic>;
      expect(backup.keys, containsAll(['Wi-Fi', 'Ethernet']));
      expect(fake.webEnabled, isTrue);
    });

    test('守卫防抖合并触发', () async {
      var calls = 0;
      final guard = MacosNetworkGuard(
        onTrigger: () async => calls++,
        debounce: const Duration(milliseconds: 30),
      );
      guard.schedule();
      guard.schedule();
      guard.schedule();
      await Future<void>.delayed(const Duration(milliseconds: 90));
      expect(calls, 1);
      guard.dispose();
    });
  });

  group('root 配置字段校验', () {
    String config(Map<String, dynamic> extra) => jsonEncode({
      'log': {'level': 'info'},
      'dns': {},
      'inbounds': [
        {'type': 'mixed'},
        {'type': 'tun'},
      ],
      'outbounds': [],
      'route': {},
      'experimental': {
        'clash_api': {'external_controller': '127.0.0.1:9090', 'secret': ''},
      },
      ...extra,
    });

    test('生成器形态通过；危险字段拒绝', () {
      final validate = MacosSystemProxyService.validateConfigForRootRun;
      expect(validate(config({}), storageDir: dir.path), isNull);
      expect(
        validate(
          config({
            'experimental': {
              'cache_file': {'enabled': true, 'path': '/tmp/x'},
            },
          }),
          storageDir: dir.path,
        ),
        isNotNull,
      );
      expect(
        validate(
          config({
            'log': {'level': 'info', 'output': '/etc/cron.d/x'},
          }),
          storageDir: dir.path,
        ),
        isNotNull,
      );
      expect(
        validate(
          config({
            'experimental': {
              'clash_api': {'external_controller': '0.0.0.0:9090'},
            },
          }),
          storageDir: dir.path,
        ),
        isNotNull,
      );
      expect(
        validate(
          config({
            'route': {
              'rule_set': [
                {'type': 'remote', 'url': 'https://example.com/x.srs'},
              ],
            },
          }),
          storageDir: dir.path,
        ),
        isNotNull,
      );
      expect(
        validate(
          config({
            'route': {
              'rule_set': [
                {'type': 'local', 'path': '${dir.path}/geoip-cn.srs'},
              ],
            },
          }),
          storageDir: dir.path,
        ),
        isNull,
      );
      expect(validate('not json', storageDir: dir.path), isNotNull);
    });
  });

  group('助手卸载', () {
    test('uninstallHelper 走授权脚本并分型', () async {
      final fake = FakeMac();
      final svc = MacosSystemProxyService(
        storageDir: dir.path,
        runner: fake.run,
        helperDataDir: '${dir.path}/no-helper',
      );
      expect(await svc.uninstallHelper(), MacosProxyResult.ok);
      expect(fake.osascriptCalls, 1);
      final encoded = RegExp(r"'([A-Za-z0-9+/=]+)'")
          .firstMatch(fake.lastOsascript!)!
          .group(1)!;
      expect(utf8.decode(base64Decode(encoded)), contains('launchctl bootout'));
      fake.osascriptResult = ProcessResult(
        0,
        1,
        '',
        'execution error: User canceled. (-128)',
      );
      expect(await svc.uninstallHelper(), MacosProxyResult.cancelled);
    });
  });

  group('状态栏菜单', () {
    test('macOS 菜单含 TUN 勾选、系统代理点击走偏好回调', () async {
      final tray = _FakeTrayOps();
      final c = DesktopTrayController(
        windowOps: _FakeWindowOps(),
        trayOps: tray,
        isWindows: () => false,
        isMacOS: () => true,
        exitProcess: (_) {},
      );
      final hits = <String>[];
      c.onToggleProxy = () async => hits.add('proxy');
      c.onToggleSystemProxy = () async => hits.add('systemProxyPref');
      c.onToggleTun = () async => hits.add('tun');
      await c.init();
      c.updateState(
        const TrayMenuState(
          mode: RoutingMode.rule,
          proxyRunning: true,
          systemProxyApplied: true,
          tunEnabled: true,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      final items = {
        for (final e in tray.menu!.items!)
          if (e.key != null) e.key!: e,
      };
      expect(items.keys, contains('tun'));
      expect(items['tun']!.checked, isTrue);
      expect(items['system_proxy']!.checked, isTrue);
      items['system_proxy']!.onClick?.call(items['system_proxy']!);
      await Future<void>.delayed(const Duration(milliseconds: 320));
      items['tun']!.onClick?.call(items['tun']!);
      await Future<void>.delayed(Duration.zero);
      expect(hits, ['systemProxyPref', 'tun']);
    });
  });
}

class _FakeWindowOps implements TrayWindowOps {
  @override
  void addListener(WindowListener listener) {}
  @override
  Future<void> ensureInitialized() async {}
  @override
  Future<void> setPreventClose(bool value) async {}
  @override
  Future<void> hide() async {}
  @override
  Future<void> show() async {}
  @override
  Future<void> focus() async {}
  @override
  Future<void> destroy() async {}
}

class _FakeTrayOps implements TrayIconOps {
  Menu? menu;
  @override
  void addListener(TrayListener listener) {}
  @override
  Future<void> setIcon(String assetPath) async {}
  @override
  Future<void> setToolTip(String toolTip) async {}
  @override
  Future<void> setTitle(String title) async {}
  @override
  Future<void> setContextMenu(Menu m) async => menu = m;
  @override
  Future<void> popUpContextMenu() async {}
  @override
  Future<void> destroy() async {}
}
