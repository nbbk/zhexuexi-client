// ignore_for_file: deprecated_member_use
// 0.1.27 用 window_manager / tray_manager 的 0.5.x 兼容 API
// （legacy.dart）；新版 nativeapi API 是另一套事件模型，迁移是
// 另一件事，本版先用这套稳定、单测可覆盖的写法。

import 'dart:async';
import 'dart:io';

import 'package:tray_manager/legacy.dart';
import 'package:window_manager/legacy.dart';
import '../l10n/l10n.dart';

/// Windows 系统托盘（0.1.27）：点窗口 × 藏到托盘继续跑，托盘菜单
/// “显示窗口 / 完全退出”；只在 Windows 上接，其它平台不动。
///
/// 行为（按用户原话，不打折）：
/// - 点 ×：窗口隐藏、进程不退、代理保持运行；托盘出现应用图标
///   （修好的透明圆角 logo.png，不带白角）；
/// - 点托盘图标（左键）：窗口重新显示出来；
/// - 右键托盘图标：菜单有“显示窗口”和“完全退出”（0.1.29：右键只弹
///   菜单、不显示窗口；0.1.27 漏实现 onTrayIconRightMouseDown，右键
///   点不出菜单，等于没有正常退出的口子——本版补上）；“完全退出”
///   真终结进程（不是再藏起来）；
/// - 完全退出时代理核心按现有退出逻辑处理：今天点 × 退进程后核心
///   （Windows 服务 clash_sing_service + sing-box）本来就留在后台
///   继续跑，下次启动经 helper HTTP 恢复状态；“完全退出”与今天
///   的 × 行为一致——只结束应用进程，不停核心；要断开代理先在窗
///   口里点开关断开，或退出后重开 App 断开（重开会恢复“运行中”
///   状态，开关在那）；
/// - 0.1.31 改：上面那套“退出不停核心”正是 0.1.30 真机的祸根——
///   残留的 sing-box 既占着 2080 让新版核心起不来（bind 失败）、
///   又锁安装文件夹让更新脚本替换失败回滚。所以“完全退出”与
///   更新重启前都要先停核心（[onBeforeQuit]，主程序在 main 里接
///   CoreService.shutdownForExit：停代理＋杀残留测速核心）；点 ×
///   藏托盘仍不调（代理保持运行）。停核心失败不拦退出（best-effort，
///   15 秒超时兜底）。
/// - 应用内更新（0.1.26）走 exit(0) 真退进程，不走窗口关闭，
///   不受 setPreventClose 影响；更新脚本等主进程退出最多 60 秒。
///
/// 实现：window_manager（拦截关闭）＋ tray_manager（托盘图标与
/// 菜单）。关闭拦截的状态逻辑抽在 [TrayClosePolicy] 里（纯 Dart，
/// 可单测）；控制器把 policy 接到插件，窗口/托盘操作走可注入的
/// [TrayWindowOps] / [TrayIconOps]，测试用 fake。
///
/// 安全顺序（init 里）：托盘图标＋菜单就绪后才开 setPreventClose。
/// 万一托盘哪步失败，× 仍按旧行为直接退出，不会藏起窗口又没托盘
/// 可点回来。main() 里调 init 时也包 try/catch，托盘接不上不阻断启动。

/// 点 × 时的决策（纯逻辑，可单测）。
enum TrayCloseAction {
  /// 藏到托盘：进程不退、代理保持运行。
  hide,

  /// 真关：终结进程。
  quit,
}

/// 关闭拦截的状态机：默认点 × 藏托盘；托盘菜单点了“完全退出”
/// 后，下一次关闭放行（真关）。
class TrayClosePolicy {
  bool _quitRequested = false;

  bool get quitRequested => _quitRequested;

  void requestQuit() => _quitRequested = true;

  TrayCloseAction onCloseRequested() =>
      _quitRequested ? TrayCloseAction.quit : TrayCloseAction.hide;
}

/// 窗口操作（生产走 window_manager，测试走 fake）。
abstract class TrayWindowOps {
  void addListener(WindowListener listener);

  Future<void> ensureInitialized();

  Future<void> setPreventClose(bool value);

  Future<void> hide();

  Future<void> show();

  Future<void> focus();

  Future<void> destroy();
}

/// 托盘操作（生产走 tray_manager，测试走 fake）。
abstract class TrayIconOps {
  void addListener(TrayListener listener);

  Future<void> setIcon(String assetPath);

  Future<void> setToolTip(String toolTip);

  Future<void> setContextMenu(Menu menu);

  /// 手动弹出托盘菜单（0.1.29）：tray_manager 0.9.1 的 legacy API
  /// 里右键不会自动弹菜单，须应用自己调（官方 example 同款写法）。
  Future<void> popUpContextMenu();
}

class _RealWindowOps implements TrayWindowOps {
  @override
  void addListener(WindowListener listener) =>
      windowManager.addListener(listener);

  @override
  Future<void> ensureInitialized() => windowManager.ensureInitialized();

  @override
  Future<void> setPreventClose(bool value) =>
      windowManager.setPreventClose(value);

  @override
  Future<void> hide() => windowManager.hide();

  @override
  Future<void> show() => windowManager.show();

  @override
  Future<void> focus() => windowManager.focus();

  @override
  Future<void> destroy() => windowManager.destroy();
}

class _RealTrayOps implements TrayIconOps {
  @override
  void addListener(TrayListener listener) => trayManager.addListener(listener);

  @override
  Future<void> setIcon(String assetPath) => trayManager.setIcon(assetPath);

  @override
  Future<void> setToolTip(String toolTip) => trayManager.setToolTip(toolTip);

  @override
  Future<void> setContextMenu(Menu menu) => trayManager.setContextMenu(menu);

  @override
  Future<void> popUpContextMenu() => trayManager.popUpContextMenu();
}

class WindowsTrayController with WindowListener, TrayListener {
  WindowsTrayController({
    TrayClosePolicy? policy,
    TrayWindowOps? windowOps,
    TrayIconOps? trayOps,
    bool Function()? isWindows,
    // “完全退出”收尾的超时（默认 15 秒；测试可传短值）。
    this.quitTimeout = const Duration(seconds: 15),
  }) : _policy = policy ?? TrayClosePolicy(),
       _windowOps = windowOps ?? _RealWindowOps(),
       _trayOps = trayOps ?? _RealTrayOps(),
       _isWindows = isWindows ?? (() => Platform.isWindows);

  static final WindowsTrayController instance = WindowsTrayController();

  /// 托盘图标：修好的透明圆角 logo.png（0.1.27 第 ④ 项）。
  static const String trayIconAsset = 'assets/logo/logo.png';

  /// 菜单项 key。
  static const String showItemKey = 'show';
  static const String quitItemKey = 'quit';

  final TrayClosePolicy _policy;
  final TrayWindowOps _windowOps;
  final TrayIconOps _trayOps;
  final bool Function() _isWindows;
  bool _initialized = false;

  /// “完全退出”前跑的收尾（0.1.31）：停核心、不留孤儿。
  /// main.dart 里接 CoreService.shutdownForExit（停代理＋杀残留
  /// 测速核心）；不接时退出行为与以前一致（直接 destroy）。
  /// 收尾失败 / 超时不拦退出。
  Future<void> Function()? onBeforeQuit;

  /// “完全退出”收尾的超时（默认 15 秒；测试可传短值）。
  final Duration quitTimeout;

  /// 只在 Windows 上接插件；其它平台直接返回（不调用任何插件方法，
  /// 桌面外平台没有原生实现，调了会报 MissingPluginException）。
  Future<void> init() async {
    if (!_isWindows() || _initialized) return;
    _initialized = true;
    _windowOps.addListener(this);
    _trayOps.addListener(this);
    await _trayOps.setIcon(trayIconAsset);
    await _trayOps.setToolTip('哲学系');
    await _refreshMenu();
    // 界面语言切换时托盘菜单文案跟随（0.1.76）。
    appLocaleListenable.addListener(() {
      unawaited(_refreshMenu());
    });
    // 托盘就绪后再拦截关闭（见文件头“安全顺序”）。
    await _windowOps.ensureInitialized();
    await _windowOps.setPreventClose(true);
  }

  /// 托盘右键菜单（文案随界面语言，0.1.76）。
  Future<void> _refreshMenu() {
    return _trayOps.setContextMenu(
      Menu(
        items: [
          MenuItem(key: showItemKey, label: tr('显示窗口')),
          MenuItem(key: quitItemKey, label: tr('完全退出')),
        ],
      ),
    );
  }

  @override
  void onWindowClose() {
    switch (_policy.onCloseRequested()) {
      case TrayCloseAction.hide:
        // 点 ×：藏到托盘，进程不退、代理保持运行。
        unawaited(_windowOps.hide());
      case TrayCloseAction.quit:
        unawaited(_windowOps.destroy());
    }
  }

  @override
  void onTrayIconMouseDown() {
    // 左键点托盘图标：窗口重新显示出来（只显示，不弹菜单）。
    unawaited(_showWindow());
  }

  @override
  void onTrayIconRightMouseDown() {
    // 右键点托盘图标：只弹菜单，不显示窗口（0.1.29 修 0.1.27 回归：
    // tray_manager 0.9.1 的 legacy API 里右键不会自动弹菜单，之前
    // 控制器没实现这个回调，右键什么都不发生、点不到“完全退出”；
    // 官方 example 的写法就是这里自己调 popUpContextMenu，
    // Windows 上支持。控制器只在 Windows 上接，不用再判平台）。
    unawaited(_trayOps.popUpContextMenu());
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    switch (menuItem.key) {
      case showItemKey:
        unawaited(_showWindow());
      case quitItemKey:
        // “完全退出”：先停核心（0.1.31，不留孤儿占 2080），
        // 再真终结进程（destroy 越过 setPreventClose）。
        // 收尾 15 秒超时兜底：停不下来也不拦退出。
        _policy.requestQuit();
        unawaited(_quit());
    }
  }

  Future<void> _showWindow() async {
    await _windowOps.show();
    await _windowOps.focus();
  }

  /// “完全退出”：先跑收尾（停核心），再终结进程。
  /// 收尾抛错或 15 秒超时都不拦退出。
  Future<void> _quit() async {
    final beforeQuit = onBeforeQuit;
    if (beforeQuit != null) {
      try {
        await beforeQuit().timeout(quitTimeout);
      } catch (_) {}
    }
    await _windowOps.destroy();
  }

  /// 把窗口显示出来并聚焦（单实例唤醒第二份进程时用；与左键点
  /// 托盘图标同一动作）。
  Future<void> showWindow() => _showWindow();
}
