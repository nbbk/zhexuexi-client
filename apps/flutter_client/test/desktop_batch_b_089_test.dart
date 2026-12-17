// ignore_for_file: deprecated_member_use
// 0.1.89 批次 B 定向测试：Windows 托盘每项分发＋busy 不拦
// 系统代理/TUN＋菜单签名去重（0.1.91 起原生自动弹菜单、
// 右键不手动重建/弹出）、节点子菜单分页（0.1.91）
// 与标签、看门狗重启判定、端口冲突换端口、网速格式化、
// 数据备份凭证口径。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tray_manager/legacy.dart';
import 'package:window_manager/legacy.dart';
import 'package:zhexuexi_client/core/clash_api_client.dart';
import 'package:zhexuexi_client/core/routing_mode.dart';
import 'package:zhexuexi_client/core/singbox_core.dart';
import 'package:zhexuexi_client/services/data_backup.dart';
import 'package:zhexuexi_client/services/desktop_core_guard.dart';
import 'package:zhexuexi_client/services/lan_proxy_notifier.dart';
import 'package:zhexuexi_client/services/settings_notifier.dart';
import 'package:zhexuexi_client/services/subscription_store.dart';
import 'package:zhexuexi_client/services/windows_tray_controller.dart';

class _FakeWindowOps implements TrayWindowOps {
  final calls = <String>[];
  @override
  void addListener(WindowListener listener) {}
  @override
  Future<void> ensureInitialized() async {}
  @override
  Future<void> setPreventClose(bool value) async {}
  @override
  Future<void> hide() async => calls.add('hide');
  @override
  Future<void> show() async => calls.add('show');
  @override
  Future<void> focus() async => calls.add('focus');
  @override
  Future<void> destroy() async => calls.add('destroy');
}

class _FakeTrayOps implements TrayIconOps {
  final calls = <String>[];
  Menu? menu;
  int setMenuCount = 0;
  @override
  void addListener(TrayListener listener) {}
  @override
  Future<void> setIcon(String assetPath) async {}
  @override
  Future<void> setToolTip(String toolTip) async {}
  @override
  Future<void> setTitle(String title) async => calls.add('title:$title');
  @override
  Future<void> setContextMenu(Menu m) async {
    menu = m;
    setMenuCount++;
    calls.add('setMenu');
  }

  @override
  Future<void> popUpContextMenu() async {
    calls.add('pop');
  }

  @override
  Future<void> destroy() async {}
}

DesktopTrayController _windows(_FakeWindowOps win, _FakeTrayOps tray) =>
    DesktopTrayController(
      windowOps: win,
      trayOps: tray,
      isWindows: () => true,
      isMacOS: () => false,
      exitProcess: (_) {},
    );

List<MenuItem> _allItems(Menu menu) => [
  for (final item in menu.items ?? const <MenuItem>[])
    if (item.submenu != null) ..._allItems(item.submenu!) else item,
];

MenuItem _item(Menu menu, String key) =>
    _allItems(menu).firstWhere((i) => i.key == key);

TrayNodeItem _node(int i, {bool checked = false, int? latency}) => TrayNodeItem(
  index: i,
  name: '节点$i',
  protocolLabel: 'VLESS',
  checked: checked,
  latencyMs: latency,
);

void main() {
  group('Windows 托盘分发（0.1.89）', () {
    test('每项点击都分发到对应回调（含节点/测速/重启/关连接）', () async {
      final win = _FakeWindowOps();
      final tray = _FakeTrayOps();
      final c = _windows(win, tray);
      final hits = <String>[];
      c.onSelectMode = (m) async => hits.add('mode:${m.name}');
      c.onToggleSystemProxy = () async => hits.add('sysproxy');
      c.onToggleTun = () async => hits.add('tun');
      c.onCopyEnv = () async => hits.add('env');
      c.onOpenDir = () async => hits.add('dir');
      c.onSelectNode = (i, name) async => hits.add('node:$i:$name');
      c.onTestSpeed = () async => hits.add('speed');
      c.onRestartCore = () async => hits.add('restart');
      c.onCloseConnections = () async => hits.add('close');
      await c.init();
      c.updateState(
        TrayMenuState(
          proxyRunning: true,
          nodes: [_node(0, checked: true, latency: 88), _node(1)],
        ),
      );
      final menu = c.buildMenu();
      for (final key in [
        DesktopTrayController.modeGlobalKey,
        DesktopTrayController.systemProxyKey,
        DesktopTrayController.tunKey,
        DesktopTrayController.copyEnvKey,
        DesktopTrayController.openDirKey,
        DesktopTrayController.testSpeedKey,
        DesktopTrayController.restartCoreKey,
        DesktopTrayController.closeConnectionsKey,
        '${DesktopTrayController.nodeKeyPrefix}1',
      ]) {
        final item = _item(menu, key);
        expect(item.disabled, isFalse, reason: key);
        item.onClick?.call(item);
        // 去重窗口 300ms 只拦同 key 双路，不同 key 不受影响。
        await Future<void>.delayed(Duration.zero);
      }
      expect(hits, [
        'mode:global',
        'sysproxy',
        'tun',
        'env',
        'dir',
        'speed',
        'restart',
        'close',
        'node:1:节点1',
      ]);
    });

    test('busy 只禁用模式/节点，系统代理与 TUN 仍可点', () async {
      final c = _windows(_FakeWindowOps(), _FakeTrayOps());
      await c.init();
      c.updateState(TrayMenuState(busy: true, nodes: [_node(0)]));
      final menu = c.buildMenu();
      expect(_item(menu, DesktopTrayController.modeRuleKey).disabled, isTrue);
      expect(
        _item(menu, '${DesktopTrayController.nodeKeyPrefix}0').disabled,
        isTrue,
      );
      expect(
        _item(menu, DesktopTrayController.systemProxyKey).disabled,
        isFalse,
      );
      expect(_item(menu, DesktopTrayController.tunKey).disabled, isFalse);
    });

    test('状态没变不重建菜单，变了才重建；右键原生弹菜单不手动重建/弹出（0.1.91）', () async {
      final tray = _FakeTrayOps();
      final c = _windows(_FakeWindowOps(), tray);
      await c.init();
      final afterInit = tray.setMenuCount;
      c.updateState(const TrayMenuState(proxyRunning: true));
      c.updateState(const TrayMenuState(proxyRunning: true));
      c.updateState(const TrayMenuState(proxyRunning: true));
      await Future<void>.delayed(Duration.zero);
      expect(tray.setMenuCount, afterInit + 1);
      c.updateState(const TrayMenuState(proxyRunning: false));
      await Future<void>.delayed(Duration.zero);
      expect(tray.setMenuCount, afterInit + 2);
      tray.calls.clear();
      c.onTrayIconRightMouseDown();
      await Future<void>.delayed(Duration.zero);
      expect(tray.calls, isEmpty);
    });

    test('右键后状态变化按签名重建一次，同状态不重复重建（0.1.91）', () async {
      final tray = _FakeTrayOps();
      final c = _windows(_FakeWindowOps(), tray);
      await c.init();
      c.onTrayIconRightMouseDown();
      await Future<void>.delayed(Duration.zero);
      final afterRightClick = tray.setMenuCount;
      c.updateState(const TrayMenuState(proxyRunning: true));
      await Future<void>.delayed(Duration.zero);
      expect(tray.setMenuCount, afterRightClick + 1);
      c.updateState(const TrayMenuState(proxyRunning: true));
      await Future<void>.delayed(Duration.zero);
      expect(tray.setMenuCount, afterRightClick + 1);
    });

    test('核心没跑时重启/关连接禁用，节点打勾与延迟标签', () async {
      final c = _windows(_FakeWindowOps(), _FakeTrayOps());
      await c.init();
      c.updateState(
        TrayMenuState(
          nodes: [
            _node(0, checked: true, latency: 123),
            const TrayNodeItem(
              index: 1,
              name: 'HY2 节点',
              protocolLabel: 'Hysteria2',
              latencyFailed: true,
            ),
            const TrayNodeItem(
              index: 2,
              name: 'AnyTLS 节点',
              protocolLabel: 'AnyTLS',
            ),
          ],
        ),
      );
      final menu = c.buildMenu();
      expect(
        _item(menu, DesktopTrayController.restartCoreKey).disabled,
        isTrue,
      );
      expect(
        _item(menu, DesktopTrayController.closeConnectionsKey).disabled,
        isTrue,
      );
      final first = _item(menu, '${DesktopTrayController.nodeKeyPrefix}0');
      expect(first.checked, isTrue);
      expect(first.label, contains('123ms'));
      expect(
        _item(menu, '${DesktopTrayController.nodeKeyPrefix}1').label,
        contains('Hysteria2'),
      );
      expect(
        _item(menu, '${DesktopTrayController.nodeKeyPrefix}2').label,
        contains('AnyTLS'),
      );
    });
  });

  group('节点子菜单分页（0.1.91）', () {
    test('94 节点分 4 页全部可达，选中在第 3 页', () {
      final nodes = [for (var i = 0; i < 94; i++) _node(i, checked: i == 79)];
      final pages = paginateTrayNodes(nodes);
      expect(pages.map((p) => p.length), [30, 30, 30, 4]);
      expect(
        [for (final page in pages) ...page.map((n) => n.index)],
        [for (var i = 0; i < 94; i++) i],
        reason: '每项恰出现一次、顺序不变',
      );
      expect(pages[2].any((n) => n.index == 79 && n.checked), isTrue);
      expect(trayNodePageSize, 30);
    });

    test('一页以内单页，空列表无页，整页边界不生空页', () {
      expect(paginateTrayNodes([_node(0), _node(1)]).length, 1);
      expect(paginateTrayNodes(const []), isEmpty);
      expect(
        paginateTrayNodes([for (var i = 0; i < 30; i++) _node(i)]).length,
        1,
      );
      expect(
        paginateTrayNodes([for (var i = 0; i < 31; i++) _node(i)])
            .map((p) => p.length),
        [30, 1],
      );
    });
  });

  group('核心看门狗判定', () {
    final t0 = DateTime(2026, 12, 16, 22);

    test('在跑意外退出自动重启，退避递增，上限后放弃', () {
      final w = CoreWatchdog();
      w.onStatus(CoreStatus.starting, CoreStatus.started, t0);
      var d = w.onStatus(
        CoreStatus.started,
        CoreStatus.error,
        t0.add(const Duration(seconds: 10)),
      );
      expect(d.action, WatchdogAction.restart);
      expect(d.delay, const Duration(seconds: 2));
      w.onStatus(CoreStatus.starting, CoreStatus.started, t0);
      d = w.onStatus(
        CoreStatus.started,
        CoreStatus.error,
        t0.add(const Duration(seconds: 20)),
      );
      expect(d.delay, const Duration(seconds: 5));
      w.onStatus(CoreStatus.starting, CoreStatus.started, t0);
      d = w.onStatus(
        CoreStatus.started,
        CoreStatus.error,
        t0.add(const Duration(seconds: 30)),
      );
      expect(d.delay, const Duration(seconds: 15));
      w.onStatus(CoreStatus.starting, CoreStatus.started, t0);
      d = w.onStatus(
        CoreStatus.started,
        CoreStatus.error,
        t0.add(const Duration(seconds: 40)),
      );
      expect(d.action, WatchdogAction.giveUp);
    });

    test('手动停不重启、启动失败不重启、抑制期不重启', () {
      final w = CoreWatchdog();
      w.onStatus(CoreStatus.starting, CoreStatus.started, t0);
      expect(
        w.onStatus(CoreStatus.started, CoreStatus.stopped, t0).action,
        WatchdogAction.none,
      );
      expect(
        w.onStatus(CoreStatus.starting, CoreStatus.error, t0).action,
        WatchdogAction.none,
      );
      w.onStatus(CoreStatus.starting, CoreStatus.started, t0);
      w.suppress = true;
      expect(
        w.onStatus(CoreStatus.started, CoreStatus.error, t0).action,
        WatchdogAction.none,
      );
    });

    test('稳定运行够久后崩溃计数清零', () {
      final w = CoreWatchdog();
      w.onStatus(CoreStatus.starting, CoreStatus.started, t0);
      w.onStatus(
        CoreStatus.started,
        CoreStatus.error,
        t0.add(const Duration(seconds: 5)),
      );
      expect(w.attempts, 1);
      final t1 = t0.add(const Duration(minutes: 5));
      w.onStatus(CoreStatus.starting, CoreStatus.started, t1);
      final d = w.onStatus(
        CoreStatus.started,
        CoreStatus.error,
        t1.add(const Duration(seconds: 61)),
      );
      expect(d.action, WatchdogAction.restart);
      expect(d.delay, const Duration(seconds: 2));
      expect(w.attempts, 1);
    });
  });

  group('端口冲突换端口', () {
    test('isTcpPortFree 真绑判定', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      expect(await isTcpPortFree(server.port), isFalse);
      final free = await findFreeTcpPort();
      expect(free, isNotNull);
      expect(await isTcpPortFree(free!), isTrue);
    });

    testWidgets('端口被占自动换空闲端口并写回偏好、返回提示', (tester) async {
      SharedPreferences.setMockInitialValues({});
      late WidgetRef captured;
      await tester.pumpWidget(
        ProviderScope(
          child: Consumer(
            builder: (context, ref, _) {
              captured = ref;
              return const SizedBox();
            },
          ),
        ),
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(Consumer)),
      );
      await tester.runAsync(() async {
        await container.read(lanProxyProvider.notifier).setPort(2080);
        final notice = await ensureMixedPortFree(
          captured,
          isDesktop: true,
          portFree: (port) async => port != 2080,
          freePort: () async => 32080,
          recheckDelay: Duration.zero,
        );
        expect(notice, contains('2080'));
        expect(notice, contains('32080'));
        expect(container.read(lanProxyProvider).port, 32080);
        // 原偏好端口空出来后自动换回（0.1.96 端口稳定），
        // 不长期停在临时端口上漂移。
        final none = await ensureMixedPortFree(
          captured,
          isDesktop: true,
          portFree: (_) async => true,
          recheckDelay: Duration.zero,
        );
        expect(none, isNull);
        expect(container.read(lanProxyProvider).port, 2080);
      });
    });
  });

  group('状态栏网速格式化', () {
    test('紧凑单位', () {
      expect(formatTraySpeed(0), '0B');
      expect(formatTraySpeed(512), '512B');
      expect(formatTraySpeed(1024), '1K');
      expect(formatTraySpeed(1536), '1.5K');
      expect(formatTraySpeed(300 * 1024), '300K');
      expect(formatTraySpeed(12 * 1024 * 1024), '12M');
      expect(traySpeedTitle(up: 300 * 1024, down: 1536), '↓1.5K ↑300K');
    });
  });

  group('数据备份凭证口径', () {
    test('含订阅与设置，不含登录令牌/局域网密码', () async {
      final backup = buildDataBackup(
        exportedAt: DateTime(2026, 12, 16),
        appVersion: '0.1.89',
        settings: const SettingsState(),
        lanProxy: const LanProxyState(password: 'secret-lan-password'),
        mode: RoutingMode.rule,
        subscriptions: const [
          SubscriptionEntry(
            id: 'primary',
            name: '主订阅',
            url: 'https://example.com/sub/token',
            enabled: true,
            isPrimary: true,
          ),
        ],
        singleNodeTexts: const ['vless://example'],
        customRules: const [],
        selectedNodeName: '节点0',
        themeId: 'ink-blue',
      );
      final text = jsonEncode(backup);
      expect(text, contains('https://example.com/sub/token'));
      expect(text, isNot(contains('secret-lan-password')));
      expect(backup['excluded'], contains('loginToken'));

      final dir = await Directory.systemTemp.createTemp('backup-test');
      addTearDown(() => dir.delete(recursive: true));
      final path = await writeDataBackup(
        backup,
        supportDir: dir,
        at: DateTime(2026, 12, 16, 22, 30, 5),
      );
      expect(path, endsWith('zhexuexi-backup-20261216-223005.json'));
      final written = jsonDecode(await File(path).readAsString());
      expect(written['format'], 'zhexuexi-backup');
    });
  });

  test('closeAllConnections 核心没跑回 false 不抛', () async {
    final client = ClashApiClient(baseUrl: 'http://127.0.0.1:1');
    expect(await client.closeAllConnections(), isFalse);
  });
}
