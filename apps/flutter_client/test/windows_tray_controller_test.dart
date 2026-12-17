// ignore_for_file: deprecated_member_use
// Windows 系统托盘（0.1.27）的单测：关闭拦截的状态逻辑（纯 Dart）
// 与控制器接线（fake 窗口/托盘操作，不碰真插件、不碰真窗口）。
//
// 托盘是平台相关的：这里只测 Dart 层的状态与接线；CI 编过即为构建
// 证据，真机托盘表现（图标、菜单、× 藏起、左键恢复、完全退出）
// 由用户验。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tray_manager/legacy.dart';
import 'package:window_manager/legacy.dart';
import 'package:zhexuexi_client/services/windows_tray_controller.dart';

/// fake 窗口操作：调用按发生顺序记进共用的 [calls]（窗口与托盘
/// 两边共用一份，init 的先后顺序才能断言）。
class _FakeWindowOps implements TrayWindowOps {
  _FakeWindowOps(this.calls);

  final List<String> calls;

  @override
  void addListener(WindowListener listener) {
    calls.add('addListener');
  }

  @override
  Future<void> ensureInitialized() async {
    calls.add('ensureInitialized');
  }

  @override
  Future<void> setPreventClose(bool value) async {
    calls.add('setPreventClose:$value');
  }

  @override
  Future<void> hide() async {
    calls.add('hide');
  }

  @override
  Future<void> show() async {
    calls.add('show');
  }

  @override
  Future<void> focus() async {
    calls.add('focus');
  }

  @override
  Future<void> destroy() async {
    calls.add('destroy');
  }
}

class _FakeTrayOps implements TrayIconOps {
  _FakeTrayOps(this.calls);

  final List<String> calls;
  Menu? menu;
  String? iconPath;

  @override
  void addListener(TrayListener listener) {
    calls.add('addListener');
  }

  @override
  Future<void> setIcon(String assetPath) async {
    calls.add('setIcon:$assetPath');
    iconPath = assetPath;
  }

  @override
  Future<void> setToolTip(String toolTip) async {
    calls.add('setToolTip:$toolTip');
  }

  @override
  Future<void> setTitle(String title) async {
    calls.add('setTitle:$title');
  }

  @override
  Future<void> setContextMenu(Menu m) async {
    calls.add('setContextMenu');
    menu = m;
  }

  @override
  Future<void> popUpContextMenu() async {
    calls.add('popUpContextMenu');
  }

  @override
  Future<void> destroy() async {
    calls.add('trayDestroy');
  }
}

/// 为可读性，fake 与 controller 一起建（共用一份调用日志）。
class _ControllerBundle {
  _ControllerBundle({
    TrayClosePolicy? policy,
    bool isWindows = true,
    Duration quitTimeout = const Duration(seconds: 15),
  }) : calls = <String>[] {
    windowOps = _FakeWindowOps(calls);
    trayOps = _FakeTrayOps(calls);
    controller = WindowsTrayController(
      policy: policy,
      windowOps: windowOps,
      trayOps: trayOps,
      isWindows: () => isWindows,
      quitTimeout: quitTimeout,
    );
  }

  final List<String> calls;
  late final _FakeWindowOps windowOps;
  late final _FakeTrayOps trayOps;
  late final WindowsTrayController controller;
}

void main() {
  group('TrayClosePolicy（纯逻辑）', () {
    test('默认点 × 藏托盘，不真关', () {
      final policy = TrayClosePolicy();
      expect(policy.quitRequested, isFalse);
      expect(policy.onCloseRequested(), TrayCloseAction.hide);
    });

    test('托盘点了“完全退出”后，下一次关闭放行真关', () {
      final policy = TrayClosePolicy();
      policy.requestQuit();
      expect(policy.quitRequested, isTrue);
      expect(policy.onCloseRequested(), TrayCloseAction.quit);
    });
  });

  group('WindowsTrayController 接线（fake）', () {
    test('init：托盘图标用修好的 logo.png，菜单齐全，拦截关闭最后才开', () async {
      final b = _ControllerBundle();
      await b.controller.init();
      expect(b.trayOps.iconPath, WindowsTrayController.trayIconAsset);
      expect(b.trayOps.iconPath, 'assets/logo/logo.png');
      final items = b.trayOps.menu?.items ?? const [];
      expect(items.map((e) => e.key).whereType<String>(), [
        'show',
        'mode_rule',
        'mode_global',
        'mode_direct',
        'nodes',
        'favorites',
        'system_proxy',
        'tun',
        'restart_core',
              'restart_client',
        'close_connections',
        'copy_env',
        'open_dir',
        'quit',
      ]);
      // 安全顺序：图标＋菜单就绪后才开 setPreventClose，万一托盘
      // 哪步失败，× 仍按旧行为直接退出，不会藏起窗口没托盘可点。
      expect(
        b.calls.indexOf('setPreventClose:true'),
        greaterThan(b.calls.indexOf('setContextMenu')),
      );
      expect(b.calls, contains('ensureInitialized'));
    });

    test('init：非 Windows 不调用任何插件方法', () async {
      final b = _ControllerBundle(isWindows: false);
      await b.controller.init();
      expect(b.calls, isEmpty);
    });

    test('点 ×：窗口隐藏、进程不退（不调 destroy）', () {
      final b = _ControllerBundle();
      b.controller.onWindowClose();
      expect(b.calls, contains('hide'));
      expect(b.calls, isNot(contains('destroy')));
    });

    test('左键点托盘图标：窗口重新显示并获得焦点（不弹菜单）', () async {
      final b = _ControllerBundle();
      b.controller.onTrayIconMouseDown();
      // _showWindow 里 show 之后还有个 await，focus 在下一个
      // microtask 才记下来；等一拍再断言。
      await Future<void>.value();
      expect(b.calls, containsAllInOrder(['show', 'focus']));
      expect(b.calls, isNot(contains('popUpContextMenu')));
    });

    test('右键点托盘图标：原生层自动弹菜单，控制器不手动弹出也不显示窗口（0.1.91）', () async {
      final b = _ControllerBundle();
      b.controller.onTrayIconRightMouseDown();
      await Future<void>.value();
      expect(b.calls, isNot(contains('popUpContextMenu')));
      expect(b.calls, isNot(contains('setContextMenu')));
      expect(b.calls, isNot(contains('show')));
      expect(b.calls, isNot(contains('focus')));
    });

    test('showWindow：窗口重新显示并获得焦点（单实例唤醒用，0.1.29）', () async {
      final b = _ControllerBundle();
      await b.controller.showWindow();
      expect(b.calls, containsAllInOrder(['show', 'focus']));
    });

    test('托盘菜单“打开面板”：窗口重新显示并获得焦点', () async {
      final b = _ControllerBundle();
      b.controller.onTrayMenuItemClick(MenuItem(key: 'show', label: '打开面板'));
      await Future<void>.value();
      expect(b.calls, containsAllInOrder(['show', 'focus']));
      expect(b.calls, isNot(contains('destroy')));
    });

    test('托盘菜单“退出应用”：真终结进程（调 destroy，不是再藏起来）', () async {
      final b = _ControllerBundle();
      b.controller.onTrayMenuItemClick(MenuItem(key: 'quit', label: '退出应用'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(b.calls, containsAllInOrder(['trayDestroy', 'destroy']));
      expect(b.calls, isNot(contains('hide')));
    });

    group('“退出应用”前停核心（0.1.31）', () {
      test('先跑收尾、再 destroy（顺序）', () async {
        final b = _ControllerBundle();
        b.controller.onBeforeQuit = () async {
          b.calls.add('beforeQuit');
        };
        b.controller.onTrayMenuItemClick(MenuItem(key: 'quit', label: '退出应用'));
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(b.calls, containsAllInOrder(['beforeQuit', 'destroy']));
      });

      test('收尾抛错也不拦退出', () async {
        final b = _ControllerBundle();
        b.controller.onBeforeQuit = () async {
          throw StateError('停核心失败');
        };
        b.controller.onTrayMenuItemClick(MenuItem(key: 'quit', label: '退出应用'));
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(b.calls, contains('destroy'));
      });

      test('收尾挂起时超时后仍退出（不用等 15 秒）', () async {
        final b = _ControllerBundle(
          quitTimeout: const Duration(milliseconds: 100),
        );
        b.controller.onBeforeQuit = () => Completer<void>().future;
        b.controller.onTrayMenuItemClick(MenuItem(key: 'quit', label: '退出应用'));
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(b.calls, contains('destroy'));
      });

      test('不接收尾时行为与以前一致（直接 destroy）', () async {
        final b = _ControllerBundle();
        b.controller.onTrayMenuItemClick(MenuItem(key: 'quit', label: '退出应用'));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(b.calls, contains('destroy'));
      });
    });
  });
}
