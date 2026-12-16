// ignore_for_file: deprecated_member_use
// 0.1.90 Windows 托盘系统代理双向同步定向测试：状态变化
// 刷新菜单勾选、busy 不误拦系统代理/TUN、点击分发。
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
  }

  @override
  Future<void> popUpContextMenu() async {}
  @override
  Future<void> destroy() async {}
}

MenuItem _item(_FakeTrayOps tray, String key) =>
    tray.menu!.items!.firstWhere((e) => e.key == key);

void main() {
  test('系统代理真实状态变化刷新托盘勾选（双向同步）', () async {
    final tray = _FakeTrayOps();
    final c = DesktopTrayController(
      windowOps: _FakeWindowOps(),
      trayOps: tray,
      isWindows: () => true,
      isMacOS: () => false,
    );
    await c.init();
    c.updateState(
      const TrayMenuState(proxyRunning: true, systemProxyApplied: false),
    );
    await Future<void>.value();
    expect(_item(tray, 'system_proxy').checked, isFalse);
    // 首页开开关后注册表落地，回读变 true → 菜单勾选跟随。
    c.updateState(
      const TrayMenuState(proxyRunning: true, systemProxyApplied: true),
    );
    await Future<void>.value();
    expect(_item(tray, 'system_proxy').checked, isTrue);
    c.updateState(
      const TrayMenuState(proxyRunning: false, systemProxyApplied: false),
    );
    await Future<void>.value();
    expect(_item(tray, 'system_proxy').checked, isFalse);
  });

  test('busy 时系统代理/TUN 不禁用且点击分发', () async {
    final tray = _FakeTrayOps();
    final c = DesktopTrayController(
      windowOps: _FakeWindowOps(),
      trayOps: tray,
      isWindows: () => true,
      isMacOS: () => false,
    );
    final hits = <String>[];
    c.onToggleSystemProxy = () async => hits.add('systemProxy');
    c.onToggleTun = () async => hits.add('tun');
    await c.init();
    c.updateState(const TrayMenuState(busy: true, proxyRunning: true));
    await Future<void>.value();
    expect(_item(tray, 'system_proxy').disabled, isFalse);
    expect(_item(tray, 'tun').disabled, isFalse);
    _item(tray, 'system_proxy').onClick?.call(_item(tray, 'system_proxy'));
    await Future<void>.delayed(const Duration(milliseconds: 320));
    _item(tray, 'tun').onClick?.call(_item(tray, 'tun'));
    await Future<void>.value();
    expect(hits, ['systemProxy', 'tun']);
  });
}
