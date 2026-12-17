// ignore_for_file: deprecated_member_use
// 0.1.94 macOS 状态栏菜单定向测试：单击手动弹出（先刷新
// 绑定再弹出）、菜单开着期间 updateState 不重建（防 dispose
// 显示中的绑定跳过排队点击）、关后延迟刷新待刷状态、
// 收藏子菜单空/有两态、诊断日志记弹出/关闭。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tray_manager/legacy.dart';
import 'package:window_manager/legacy.dart';
import 'package:zhexuexi_client/services/windows_tray_controller.dart';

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
  final calls = <String>[];
  Menu? menu;
  int setMenuCount = 0;

  /// 非空时 popUp 挂起，模拟菜单打开中。
  Completer<void>? popGate;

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
  Future<void> popUpContextMenu() async {
    calls.add('pop');
    await popGate?.future;
  }

  @override
  Future<void> destroy() async {}
}

DesktopTrayController _mac(_FakeTrayOps tray) => DesktopTrayController(
  windowOps: _FakeWindowOps(),
  trayOps: tray,
  isWindows: () => false,
  isMacOS: () => true,
  exitProcess: (_) {},
);

void main() {
  test('mac 单击先刷新绑定再手动弹出，诊断日志记弹出/关闭', () async {
    final tray = _FakeTrayOps();
    final c = _mac(tray);
    final logs = <String>[];
    c.onDiagnosticLog = logs.add;
    await c.init();
    tray.calls.clear();
    c.onTrayIconMouseDown();
    await Future<void>.value();
    expect(tray.calls, ['setMenu', 'pop']);
    // 关后 400ms 释放并记关闭。
    await Future<void>.delayed(const Duration(milliseconds: 450));
    expect(logs, ['状态栏菜单弹出', '状态栏菜单关闭']);
  });

  test('菜单开着期间 updateState 不重建，关后延迟刷新待刷状态', () async {
    final tray = _FakeTrayOps();
    final c = _mac(tray);
    await c.init();
    tray.popGate = Completer<void>();
    c.onTrayIconMouseDown();
    await Future<void>.value();
    final duringOpen = tray.setMenuCount;
    // 菜单打开中状态变化：只记状态，不重建原生菜单。
    c.updateState(
      const TrayMenuState(proxyRunning: true, systemProxyApplied: true),
    );
    await Future<void>.value();
    expect(tray.setMenuCount, duringOpen);
    // 菜单关闭：延迟一拍后刷新到最新状态。
    tray.popGate!.complete();
    await Future<void>.delayed(const Duration(milliseconds: 450));
    expect(tray.setMenuCount, duringOpen + 1);
    final systemProxy = tray.menu!.items!.firstWhere(
      (e) => e.key == DesktopTrayController.systemProxyKey,
    );
    expect(systemProxy.checked, isTrue);
  });

  test('菜单开着时重复单击不重复弹出', () async {
    final tray = _FakeTrayOps();
    final c = _mac(tray);
    await c.init();
    tray.popGate = Completer<void>();
    c.onTrayIconMouseDown();
    await Future<void>.value();
    c.onTrayIconMouseDown();
    c.onTrayIconRightMouseDown();
    await Future<void>.value();
    expect(tray.calls.where((e) => e == 'pop').length, 1);
    tray.popGate!.complete();
    await Future<void>.delayed(const Duration(milliseconds: 450));
  });

  test('收藏子菜单空/有两态（mac 与 win 同口径）', () async {
    final tray = _FakeTrayOps();
    final c = _mac(tray);
    await c.init();
    var fav = tray.menu!.items!.firstWhere(
      (e) => e.key == DesktopTrayController.favoritesKey,
    );
    expect(fav.label, '收藏');
    expect(fav.submenu!.items!.single.label, '暂无收藏节点');
    expect(fav.submenu!.items!.single.disabled, isTrue);

    c.updateState(
      const TrayMenuState(
        favoriteNodes: [
          TrayNodeItem(
            index: 0,
            name: '甲',
            protocolLabel: 'VLESS',
            checked: true,
            latencyMs: 42,
          ),
        ],
      ),
    );
    await Future<void>.value();
    fav = tray.menu!.items!.firstWhere(
      (e) => e.key == DesktopTrayController.favoritesKey,
    );
    expect(fav.submenu!.items!.single.label, contains('甲'));
    expect(fav.submenu!.items!.single.checked, isTrue);
  });

  test('mac 菜单点击分发到回调（系统代理/打开面板）', () async {
    final tray = _FakeTrayOps();
    final c = _mac(tray);
    final hits = <String>[];
    c.onToggleSystemProxy = () async => hits.add('systemProxy');
    await c.init();
    final item = tray.menu!.items!.firstWhere(
      (e) => e.key == DesktopTrayController.systemProxyKey,
    );
    item.onClick?.call(item);
    await Future<void>.value();
    expect(hits, ['systemProxy']);
  });
}
