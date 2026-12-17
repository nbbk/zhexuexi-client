// ignore_for_file: deprecated_member_use
// 0.1.87 桌面托盘/状态栏菜单定向测试：菜单状态打勾、平台裁剪、
// 动作回调、复制环境变量文本、macOS 单击原生下拉（0.1.91 控制器不手动弹出）。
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
  Future<void> setPreventClose(bool value) async => calls.add('prevent:$value');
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
  Future<void> popUpContextMenu() async => calls.add('pop');
  @override
  Future<void> destroy() async => calls.add('trayDestroy');
}

DesktopTrayController _controller(
  _FakeTrayOps tray, {
  bool windows = true,
  bool mac = false,
}) {
  return DesktopTrayController(
    windowOps: _FakeWindowOps(),
    trayOps: tray,
    isWindows: () => windows,
    isMacOS: () => mac,
  );
}

void main() {
  test('菜单打勾反映真实状态：模式单选、代理/TUN 勾选', () async {
    final tray = _FakeTrayOps();
    final c = _controller(tray);
    await c.init();
    c.updateState(
      const TrayMenuState(
        mode: RoutingMode.global,
        proxyRunning: true,
        tunEnabled: false,
      ),
    );
    await Future<void>.value();
    final items = {
      for (final e in tray.menu!.items!)
        if (e.key != null) e.key!: e,
    };
    expect(items['mode_global']!.checked, isTrue);
    expect(items['mode_rule']!.checked, isFalse);
    expect(items['mode_direct']!.checked, isFalse);
    expect(items['system_proxy']!.checked, isTrue);
    expect(items['tun']!.checked, isFalse);
  });

  test('macOS 菜单含 TUN 项（0.1.89），单击原生下拉、控制器不手动弹出（0.1.91）', () async {
    final tray = _FakeTrayOps();
    final c = _controller(tray, windows: false, mac: true);
    await c.init();
    final keys = tray.menu!.items!.map((e) => e.key);
    expect(keys, contains('tun'));
    expect(keys, containsAll(['show', 'system_proxy', 'quit']));
    c.onTrayIconMouseDown();
    await Future<void>.value();
    expect(tray.calls, isNot(contains('pop')));
  });

  test('忙碌时模式项禁用、系统代理不被拦（0.1.89 拆开）', () async {
    final tray = _FakeTrayOps();
    final c = _controller(tray);
    await c.init();
    c.updateState(const TrayMenuState(busy: true));
    await Future<void>.value();
    final items = {
      for (final e in tray.menu!.items!)
        if (e.key != null) e.key!: e,
    };
    expect(items['mode_rule']!.disabled, isTrue);
    expect(items['system_proxy']!.disabled, isFalse);
    expect(items['show']!.disabled, isFalse);
  });

  test('菜单动作回调：模式/代理/TUN/复制/打开目录', () async {
    final tray = _FakeTrayOps();
    final c = _controller(tray);
    await c.init();
    final hits = <String>[];
    c.onSelectMode = (m) async => hits.add('mode:${m.name}');
    c.onToggleProxy = () async => hits.add('proxy');
    c.onToggleTun = () async => hits.add('tun');
    c.onCopyEnv = () async => hits.add('env');
    c.onOpenDir = () async => hits.add('dir');
    for (final key in [
      'mode_direct',
      'system_proxy',
      'tun',
      'copy_env',
      'open_dir',
    ]) {
      c.onTrayMenuItemClick(MenuItem(key: key));
    }
    await Future<void>.value();
    expect(hits, ['mode:direct', 'proxy', 'tun', 'env', 'dir']);
  });

  test('复制环境变量文本按平台 shell 习惯', () {
    expect(
      proxyEnvText(port: 2080, isWindows: false),
      'export http_proxy=http://127.0.0.1:2080 '
      'https_proxy=http://127.0.0.1:2080 all_proxy=socks5://127.0.0.1:2080',
    );
    expect(
      proxyEnvText(port: 2080, isWindows: true),
      contains('\$env:http_proxy="http://127.0.0.1:2080"'),
    );
  });
}
