// ignore_for_file: deprecated_member_use
// 0.1.91 托盘原生自动菜单定向测试：菜单点击分发到系统
// 代理/TUN 回调全链、诊断日志回调、updateState 签名
// 去重不重建、右键/mac 单击控制器不手动弹出、节点
// 分页子菜单全部可达，以及 CoreService 诊断日志进
// 环形缓冲＋增量流。
import 'package:flutter_test/flutter_test.dart';
import 'package:tray_manager/legacy.dart';
import 'package:window_manager/legacy.dart';
import 'package:zhexuexi_client/core/singbox_core.dart';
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
  Future<void> setTitle(String title) async {}
  @override
  Future<void> setContextMenu(Menu m) async {
    menu = m;
    setMenuCount++;
    calls.add('setMenu');
  }

  @override
  Future<void> popUpContextMenu() async => calls.add('pop');
  @override
  Future<void> destroy() async {}
}

DesktopTrayController _controller(
  _FakeWindowOps win,
  _FakeTrayOps tray, {
  bool windows = true,
  bool mac = false,
}) => DesktopTrayController(
  windowOps: win,
  trayOps: tray,
  isWindows: () => windows,
  isMacOS: () => mac,
  exitProcess: (_) {},
);

MenuItem _item(_FakeTrayOps tray, String key) =>
    tray.menu!.items!.firstWhere((e) => e.key == key);

void main() {
  test('系统代理/TUN 菜单点击分发到回调，诊断日志收到点击记录', () async {
    final win = _FakeWindowOps();
    final tray = _FakeTrayOps();
    final c = _controller(win, tray);
    final hits = <String>[];
    final logs = <String>[];
    c.onToggleSystemProxy = () async => hits.add('systemProxy');
    c.onToggleTun = () async => hits.add('tun');
    c.onDiagnosticLog = logs.add;
    await c.init();

    // 模拟原生菜单点击的双路分发：item.onClick 后
    // TrayListener 同 key 再报一次，去重只触发一遍。
    final systemProxy = _item(tray, DesktopTrayController.systemProxyKey);
    systemProxy.onClick?.call(systemProxy);
    c.onTrayMenuItemClick(systemProxy);
    await Future<void>.delayed(const Duration(milliseconds: 320));
    final tun = _item(tray, DesktopTrayController.tunKey);
    tun.onClick?.call(tun);
    c.onTrayMenuItemClick(tun);
    await Future<void>.value();

    expect(hits, ['systemProxy', 'tun']);
    expect(logs, [
      '托盘菜单点击: ${DesktopTrayController.systemProxyKey}',
      '托盘菜单点击: ${DesktopTrayController.tunKey}',
    ]);
  });

  test('Windows 右键不手动弹出（原生自动弹）；macOS 单击手动弹出（0.1.94）', () async {
    final win = _FakeWindowOps();
    final tray = _FakeTrayOps();
    final c = _controller(win, tray);
    await c.init();
    tray.calls.clear();
    c.onTrayIconRightMouseDown();
    await Future<void>.value();
    expect(tray.calls, isEmpty);
    expect(win.calls, isEmpty);

    final macWin = _FakeWindowOps();
    final macTray = _FakeTrayOps();
    final mac = _controller(macWin, macTray, windows: false, mac: true);
    await mac.init();
    macTray.calls.clear();
    mac.onTrayIconMouseDown();
    await Future<void>.value();
    // 0.1.94：macOS 单击先刷新绑定再手动弹出。
    expect(macTray.calls, ['setMenu', 'pop']);
    expect(macWin.calls, isEmpty);
  });

  test('updateState 签名去重：同状态不重建，状态变才重建一次', () async {
    final tray = _FakeTrayOps();
    final c = _controller(_FakeWindowOps(), tray);
    await c.init();
    final afterInit = tray.setMenuCount;
    // 与 init 时状态相同：不重建。
    c.updateState(const TrayMenuState());
    c.updateState(const TrayMenuState());
    await Future<void>.value();
    expect(tray.setMenuCount, afterInit);
    // 状态变化：重建一次；重复同步同状态不再重建。
    c.updateState(
      const TrayMenuState(proxyRunning: true, systemProxyApplied: true),
    );
    await Future<void>.value();
    expect(tray.setMenuCount, afterInit + 1);
    c.updateState(
      const TrayMenuState(proxyRunning: true, systemProxyApplied: true),
    );
    await Future<void>.value();
    expect(tray.setMenuCount, afterInit + 1);
    expect(_item(tray, DesktopTrayController.systemProxyKey).checked, isTrue);
  });

  test('appendDiagnosticLog 进环形缓冲与增量流（level 4，超限裁剪）', () async {
    final core = CoreService(coreLogMaxLines: 2);
    addTearDown(core.dispose);
    final streamed = <CoreLogEntry>[];
    final sub = core.coreLogStream.listen(streamed.addAll);
    addTearDown(sub.cancel);

    core.appendDiagnosticLog('托盘菜单点击: system_proxy');
    core.appendDiagnosticLog('托盘系统代理切换: 目标=开 结果=成功');
    core.appendDiagnosticLog('托盘 TUN 切换: 目标=关 结果=成功');
    await Future<void>.delayed(Duration.zero);

    expect(core.coreLogEntries.map((e) => e.message), [
      '托盘系统代理切换: 目标=开 结果=成功',
      '托盘 TUN 切换: 目标=关 结果=成功',
    ]);
    expect(core.coreLogEntries.every((e) => e.level == 4), isTrue);
    expect(streamed.map((e) => e.message), [
      '托盘菜单点击: system_proxy',
      '托盘系统代理切换: 目标=开 结果=成功',
      '托盘 TUN 切换: 目标=关 结果=成功',
    ]);
    // 序号单调递增，日志页 key 不撞。
    expect(streamed.map((e) => e.sequence).toList(), orderedEquals([0, 1, 2]));
  });

  test('94 节点分页子菜单全部可达，选中在第 3 页打勾且页标签标记', () async {
    final tray = _FakeTrayOps();
    final c = _controller(_FakeWindowOps(), tray);
    await c.init();
    c.updateState(
      TrayMenuState(
        proxyRunning: true,
        nodes: [
          for (var i = 0; i < 94; i++)
            TrayNodeItem(
              index: i,
              name: '节点$i',
              protocolLabel: 'VLESS',
              checked: i == 79,
              latencyMs: 50 + i,
            ),
        ],
      ),
    );
    await Future<void>.value();
    final menu = tray.menu!;
    List<MenuItem> all(Menu m) => [
      for (final item in m.items ?? const <MenuItem>[]) item,
      for (final item in m.items ?? const <MenuItem>[])
        if (item.submenu != null) ...all(item.submenu!),
    ];
    final items = all(menu);
    final nodeItems = items
        .where(
          (e) => (e.key ?? '').startsWith(DesktopTrayController.nodeKeyPrefix),
        )
        .toList();
    expect(nodeItems.length, 94);
    expect(nodeItems.map((e) => e.key).toSet().length, 94);
    // 第一页直接列 30 条，其余同级分页子菜单第 2/3/4 页。
    final nodesMenu = items.firstWhere(
      (e) => e.key == DesktopTrayController.nodesKey,
    );
    final direct = nodesMenu.submenu!.items!
        .where(
          (e) => (e.key ?? '').startsWith(DesktopTrayController.nodeKeyPrefix),
        )
        .length;
    expect(direct, 30);
    final pageItems = items
        .where(
          (e) =>
              (e.key ?? '').startsWith(DesktopTrayController.nodePageKeyPrefix),
        )
        .toList();
    expect(pageItems.map((e) => e.key), [
      'nodes_page:2',
      'nodes_page:3',
      'nodes_page:4',
    ]);
    expect(pageItems.map((e) => e.submenu!.items!.length), [30, 30, 4]);
    // 选中节点 79 在第 3 页：节点项打勾、延迟显示、页标签带 ✓。
    final selected = nodeItems.firstWhere((e) => e.key == 'node:79');
    expect(selected.checked, isTrue);
    expect(selected.label, contains('129ms'));
    expect(pageItems[1].label, contains('第 3 页'));
    expect(pageItems[1].label, contains('✓'));
    expect(pageItems[0].label, isNot(contains('✓')));
    expect(pageItems[2].label, isNot(contains('✓')));
    // 测速入口保留，截断提示文案消失。
    expect(
      items.any((e) => e.key == DesktopTrayController.testSpeedKey),
      isTrue,
    );
    expect(items.any((e) => (e.label ?? '').contains('请在客户端内选择')), isFalse);
  });
}
