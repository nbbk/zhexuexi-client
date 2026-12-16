// ignore_for_file: deprecated_member_use
// 0.1.88 Mac 状态栏菜单全项无反应定向测试：菜单点击双路
// 分发（MenuItem.onClick＋TrayListener）、去重、打开面板
// show/focus、退出收尾、init 失败可重试。
import 'package:flutter_test/flutter_test.dart';
import 'package:tray_manager/legacy.dart';
import 'package:window_manager/legacy.dart';
import 'package:zhexuexi_client/core/routing_mode.dart';
import 'package:zhexuexi_client/services/windows_tray_controller.dart';

class _FakeWindowOps implements TrayWindowOps {
  final calls = <String>[];
  @override
  void addListener(WindowListener listener) {}
  @override
  Future<void> ensureInitialized() async {}
  @override
  Future<void> setPreventClose(bool value) async =>
      calls.add('prevent:$value');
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
  bool failSetIcon = false;
  @override
  void addListener(TrayListener listener) {}
  @override
  Future<void> setIcon(String assetPath) async {
    if (failSetIcon) throw StateError('icon failed');
  }

  @override
  Future<void> setToolTip(String toolTip) async {}
  @override
  Future<void> setTitle(String title) async {}
  @override
  Future<void> setContextMenu(Menu m) async => menu = m;
  @override
  Future<void> popUpContextMenu() async => calls.add('pop');
  @override
  Future<void> destroy() async => calls.add('trayDestroy');
}

DesktopTrayController _mac(_FakeWindowOps win, _FakeTrayOps tray) =>
    DesktopTrayController(
      windowOps: win,
      trayOps: tray,
      isWindows: () => false,
      isMacOS: () => true,
      exitProcess: (_) {},
    );

void main() {
  test('macOS 每项 onClick 分发到对应回调（含打开面板/退出）', () async {
    final win = _FakeWindowOps();
    final tray = _FakeTrayOps();
    final c = _mac(win, tray);
    final hits = <String>[];
    c.onSelectMode = (m) async => hits.add('mode:${m.name}');
    c.onToggleProxy = () async => hits.add('proxy');
    c.onCopyEnv = () async => hits.add('env');
    c.onOpenDir = () async => hits.add('dir');
    c.onBeforeQuit = () async => hits.add('beforeQuit');
    await c.init();

    final items = {
      for (final e in tray.menu!.items!) if (e.key != null) e.key!: e,
    };
    // 模拟 nativeapi legacy 点击：先 item.onClick 后 listener。
    for (final key in [
      'show',
      'mode_global',
      'system_proxy',
      'copy_env',
      'open_dir',
    ]) {
      items[key]!.onClick?.call(items[key]!);
      c.onTrayMenuItemClick(items[key]!);
      await Future<void>.delayed(const Duration(milliseconds: 320));
    }
    expect(hits, ['mode:global', 'proxy', 'env', 'dir'],
        reason: '双路分发去重，每项只触发一次');
    expect(win.calls, containsAllInOrder(['show', 'focus']),
        reason: '打开面板 show+focus');

    items['quit']!.onClick?.call(items['quit']!);
    c.onTrayMenuItemClick(items['quit']!);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(hits.where((h) => h == 'beforeQuit').length, 1,
        reason: '退出只收尾一次');
    expect(tray.calls, contains('trayDestroy'));
    expect(win.calls, contains('destroy'));
  });

  test('Windows 系统代理点击走偏好切换，TUN 点击走 TUN 回调', () async {
    final win = _FakeWindowOps();
    final tray = _FakeTrayOps();
    final c = DesktopTrayController(
      windowOps: win,
      trayOps: tray,
      isWindows: () => true,
      isMacOS: () => false,
    );
    final hits = <String>[];
    c.onToggleProxy = () async => hits.add('proxy');
    c.onToggleSystemProxy = () async => hits.add('systemProxyPref');
    c.onToggleTun = () async => hits.add('tun');
    await c.init();
    final items = {
      for (final e in tray.menu!.items!) if (e.key != null) e.key!: e,
    };
    items['system_proxy']!.onClick?.call(items['system_proxy']!);
    await Future<void>.delayed(const Duration(milliseconds: 320));
    items['tun']!.onClick?.call(items['tun']!);
    await Future<void>.value();
    expect(hits, ['systemProxyPref', 'tun']);
    expect(RoutingMode.rule, isNotNull);
  });

  test('init 失败不闩锁：修复后重试成功且菜单就绪', () async {
    final win = _FakeWindowOps();
    final tray = _FakeTrayOps()..failSetIcon = true;
    final c = _mac(win, tray);
    await expectLater(c.init(), throwsStateError);
    tray.failSetIcon = false;
    await c.init();
    expect(tray.menu, isNotNull);
    expect(win.calls, contains('prevent:true'));
  });

  test('关窗挂后台后打开面板：hide 后 show+focus 恢复', () async {
    final win = _FakeWindowOps();
    final tray = _FakeTrayOps();
    final c = _mac(win, tray);
    await c.init();
    c.onWindowClose();
    await Future<void>.value();
    expect(win.calls, contains('hide'));
    final items = {
      for (final e in tray.menu!.items!) if (e.key != null) e.key!: e,
    };
    items['show']!.onClick?.call(items['show']!);
    await Future<void>.value();
    expect(win.calls.sublist(win.calls.indexOf('hide')),
        containsAllInOrder(['hide', 'show', 'focus']));
  });
}
