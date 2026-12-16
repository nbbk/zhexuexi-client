// ignore_for_file: deprecated_member_use
// 桌面托盘/状态栏（Windows 0.1.27 起，macOS 0.1.87 加入）：
// window_manager / tray_manager 的 legacy 兼容 API，菜单项支持
// checked/disabled/separator，两平台共用同一套菜单模型。

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:tray_manager/legacy.dart';
import 'package:window_manager/legacy.dart';
import '../core/routing_mode.dart';
import '../l10n/l10n.dart';

/// 托盘/状态栏菜单的实时状态（0.1.87）：由主程序从 Riverpod
/// 状态同步进来，菜单打勾只反映真实状态，不假勾。
class TrayMenuState {
  const TrayMenuState({
    this.mode = RoutingMode.rule,
    this.proxyRunning = false,
    this.systemProxyApplied,
    this.tunEnabled = false,
    this.showTun = false,
    this.busy = false,
  });

  final RoutingMode mode;

  /// 核心是否在跑。macOS「系统代理」勾选与大开关同源（系统
  /// 代理恒随核心启停）；Windows 勾选看 [systemProxyApplied]。
  final bool proxyRunning;

  /// Windows 系统代理真实状态（0.1.88，回读注册表判定）：
  /// 非 null 时「系统代理」勾选以它为准，不再等同大开关
  /// （核心在跑但系统代理关着时不勾，核心没跑但残留指向
  /// ours 时勾着提醒）。macOS 传 null，勾选回落
  /// [proxyRunning]（原口径不变）。
  final bool? systemProxyApplied;

  /// 「系统代理」项的勾选值（纯判定，可单测）。
  bool get systemProxyChecked => systemProxyApplied ?? proxyRunning;

  final bool tunEnabled;

  /// TUN 项只在 Windows 显示（macOS 无 TUN）。
  final bool showTun;

  /// 切换中（模式/开关忙）：相关项禁用，防连点竞态。
  final bool busy;

  TrayMenuState copyWith({
    RoutingMode? mode,
    bool? proxyRunning,
    bool? systemProxyApplied,
    bool? tunEnabled,
    bool? showTun,
    bool? busy,
  }) {
    return TrayMenuState(
      mode: mode ?? this.mode,
      proxyRunning: proxyRunning ?? this.proxyRunning,
      systemProxyApplied: systemProxyApplied ?? this.systemProxyApplied,
      tunEnabled: tunEnabled ?? this.tunEnabled,
      showTun: showTun ?? this.showTun,
      busy: busy ?? this.busy,
    );
  }
}

/// 「复制环境变量」文本（0.1.87）：指向本机 mixed 入站。
/// macOS 用 POSIX export 写法，Windows 用 PowerShell $env: 写法，
/// 粘进对应终端即可用。
String proxyEnvText({required int port, required bool isWindows}) {
  final http = 'http://127.0.0.1:$port';
  final socks = 'socks5://127.0.0.1:$port';
  if (isWindows) {
    return '\$env:http_proxy="$http"; \$env:https_proxy="$http"; '
        '\$env:all_proxy="$socks"';
  }
  return 'export http_proxy=$http https_proxy=$http all_proxy=$socks';
}

/// 点 × 时的决策（纯逻辑，可单测）。
enum TrayCloseAction {
  /// 藏到托盘/后台：进程不退、代理保持运行。
  hide,

  /// 真关：终结进程。
  quit,
}

/// 关闭拦截状态机：默认点 × 藏后台；菜单点了「退出」后放行真关。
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
  Future<void> popUpContextMenu();
  Future<void> destroy();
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
  @override
  Future<void> destroy() => trayManager.destroy();
}

/// 桌面托盘/状态栏控制器（Windows＋macOS 共用）。
///
/// 交互（0.1.87，用户确认口径）：
/// - Windows：托盘左键显示窗口，右键弹菜单；点 × 最小化到托盘。
/// - macOS：状态栏图标单击下拉菜单（不打开主窗口）；点窗口 ❌
///   只关窗口挂后台，状态栏图标在、代理不断；真退出走菜单
///   「退出」或 Dock 右键退出（Dock 退出走 AppLifecycleListener
///   收尾，见 main.dart）。
/// - 「退出」：先停核心＋恢复系统代理（onBeforeQuit），再销毁
///   托盘图标与窗口真退进程；收尾失败/超时不拦退出。
/// - 菜单状态经 [updateState] 与客户端内操作双向同步。
///
/// 安全顺序：托盘图标＋菜单就绪后才开 setPreventClose；托盘接
/// 不上时 × 仍按旧行为退出，不会藏起窗口没入口回来。
class DesktopTrayController with WindowListener, TrayListener {
  DesktopTrayController({
    TrayClosePolicy? policy,
    TrayWindowOps? windowOps,
    TrayIconOps? trayOps,
    bool Function()? isWindows,
    bool Function()? isMacOS,
    this.quitTimeout = const Duration(seconds: 15),
    void Function(int code)? exitProcess,
  }) : _policy = policy ?? TrayClosePolicy(),
       _windowOps = windowOps ?? _RealWindowOps(),
       _trayOps = trayOps ?? _RealTrayOps(),
       _isWindows = isWindows ?? (() => Platform.isWindows),
       _isMacOS = isMacOS ?? (() => Platform.isMacOS),
       _exitProcess = exitProcess ?? exit;

  static final DesktopTrayController instance = DesktopTrayController();

  static const String trayIconAsset = 'assets/logo/logo.png';

  static const String showItemKey = 'show';
  static const String modeRuleKey = 'mode_rule';
  static const String modeGlobalKey = 'mode_global';
  static const String modeDirectKey = 'mode_direct';
  static const String systemProxyKey = 'system_proxy';
  static const String tunKey = 'tun';
  static const String copyEnvKey = 'copy_env';
  static const String openDirKey = 'open_dir';
  static const String quitItemKey = 'quit';

  final TrayClosePolicy _policy;
  final TrayWindowOps _windowOps;
  final TrayIconOps _trayOps;
  final bool Function() _isWindows;
  final bool Function() _isMacOS;
  final void Function(int code) _exitProcess;
  bool _initialized = false;
  TrayMenuState _state = const TrayMenuState();

  /// 「退出」前收尾：停核心＋恢复系统代理（main 接
  /// CoreService.shutdownForExit）。失败/超时不拦退出。
  Future<void> Function()? onBeforeQuit;

  /// 菜单动作回调（main 接 Riverpod 逻辑；不接时点击无动作）。
  Future<void> Function(RoutingMode mode)? onSelectMode;
  Future<void> Function()? onToggleProxy;

  /// Windows「系统代理」点击（0.1.88）：切换系统代理偏好
  /// （核心在跑立即应用/恢复，没跑只记偏好），不再启停核心。
  /// macOS 不接此回调，点击仍走 [onToggleProxy] 大开关逻辑。
  Future<void> Function()? onToggleSystemProxy;
  Future<void> Function()? onToggleTun;
  Future<void> Function()? onCopyEnv;
  Future<void> Function()? onOpenDir;

  final Duration quitTimeout;

  bool get _isDesktop => _isWindows() || _isMacOS();

  Future<void> init() async {
    if (!_isDesktop || _initialized) return;
    _initialized = true;
    try {
      _state = _state.copyWith(showTun: _isWindows());
      _windowOps.addListener(this);
      _trayOps.addListener(this);
      await _trayOps.setIcon(trayIconAsset);
      await _trayOps.setToolTip('哲学系');
      await _refreshMenu();
      appLocaleListenable.addListener(() {
        unawaited(_refreshMenu());
      });
      await _windowOps.ensureInitialized();
      await _windowOps.setPreventClose(true);
    } catch (e) {
      // 0.1.88：初始化失败不闩锁，main 在 runApp 后会再调一次
      // init 重试（此前 _initialized 先置位，失败后菜单在但
      // 回调/拦截可能没接上且永远不再重试）。
      _initialized = false;
      debugPrint('托盘初始化失败，将重试: $e');
      rethrow;
    }
  }

  /// 同步菜单状态（模式/代理/TUN/忙碌变化时 main 调）。
  void updateState(TrayMenuState state) {
    _state = state.copyWith(showTun: _isWindows());
    if (_initialized) unawaited(_refreshMenu());
  }

  TrayMenuState get state => _state;

  /// 菜单模型（纯构建，可单测）：打开面板 / 三模式单选 /
  /// 系统代理 / TUN（仅 Windows）/ 复制环境变量 / 打开目录 / 退出。
  Menu buildMenu() {
    final s = _state;
    // 每项带 onClick 与 TrayListener 双路分发（0.1.88）：legacy
    // API 点击时先调 item.onClick 再通知 listeners，任一路在
    // 真机上没接通另一路仍能触发；_dispatchMenuKey 去重防双触发。
    void Function(MenuItem) click(String key) =>
        (_) => _dispatchMenuKey(key);
    MenuItem modeItem(String key, RoutingMode mode) => MenuItem.checkbox(
      key: key,
      label: mode.label,
      checked: s.mode == mode,
      disabled: s.busy,
      onClick: click(key),
    );
    return Menu(
      items: [
        MenuItem(
          key: showItemKey,
          label: tr('打开面板'),
          onClick: click(showItemKey),
        ),
        MenuItem.separator(),
        modeItem(modeRuleKey, RoutingMode.rule),
        modeItem(modeGlobalKey, RoutingMode.global),
        modeItem(modeDirectKey, RoutingMode.direct),
        MenuItem.separator(),
        MenuItem.checkbox(
          key: systemProxyKey,
          label: tr('系统代理'),
          checked: s.systemProxyChecked,
          disabled: s.busy,
          onClick: click(systemProxyKey),
        ),
        if (s.showTun)
          MenuItem.checkbox(
            key: tunKey,
            label: tr('TUN 模式'),
            checked: s.tunEnabled,
            disabled: s.busy,
            onClick: click(tunKey),
          ),
        MenuItem(
          key: copyEnvKey,
          label: tr('复制环境变量'),
          onClick: click(copyEnvKey),
        ),
        MenuItem(
          key: openDirKey,
          label: tr('打开目录'),
          onClick: click(openDirKey),
        ),
        MenuItem.separator(),
        MenuItem(
          key: quitItemKey,
          label: tr('退出应用'),
          onClick: click(quitItemKey),
        ),
      ],
    );
  }

  Future<void> _refreshMenu() => _trayOps.setContextMenu(buildMenu());

  @override
  void onWindowClose() {
    switch (_policy.onCloseRequested()) {
      case TrayCloseAction.hide:
        unawaited(_windowOps.hide());
      case TrayCloseAction.quit:
        unawaited(_windowOps.destroy());
    }
  }

  @override
  void onTrayIconMouseDown() {
    if (_isMacOS()) {
      // macOS 状态栏单击：下拉菜单，不打开主窗口。
      unawaited(_trayOps.popUpContextMenu());
    } else {
      unawaited(_showWindow());
    }
  }

  @override
  void onTrayIconRightMouseDown() {
    unawaited(_trayOps.popUpContextMenu());
  }

  String? _lastDispatchKey;
  DateTime? _lastDispatchAt;

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    final key = menuItem.key;
    if (key != null) _dispatchMenuKey(key);
  }

  /// 菜单点击分发（onClick 与 TrayListener 双路共用，300ms 内
  /// 同 key 只触发一次防双路重复执行）。
  void _dispatchMenuKey(String key) {
    final now = DateTime.now();
    if (_lastDispatchKey == key &&
        _lastDispatchAt != null &&
        now.difference(_lastDispatchAt!) <
            const Duration(milliseconds: 300)) {
      return;
    }
    _lastDispatchKey = key;
    _lastDispatchAt = now;
    debugPrint('托盘菜单点击: $key');
    switch (key) {
      case showItemKey:
        unawaited(_showWindow());
      case modeRuleKey:
        unawaited(onSelectMode?.call(RoutingMode.rule) ?? Future.value());
      case modeGlobalKey:
        unawaited(onSelectMode?.call(RoutingMode.global) ?? Future.value());
      case modeDirectKey:
        unawaited(onSelectMode?.call(RoutingMode.direct) ?? Future.value());
      case systemProxyKey:
        // Windows 改切换系统代理偏好（0.1.88）；macOS 保持
        // 大开关启停逻辑不变。
        if (_isWindows() && onToggleSystemProxy != null) {
          unawaited(onToggleSystemProxy!.call());
        } else {
          unawaited(onToggleProxy?.call() ?? Future.value());
        }
      case tunKey:
        unawaited(onToggleTun?.call() ?? Future.value());
      case copyEnvKey:
        unawaited(onCopyEnv?.call() ?? Future.value());
      case openDirKey:
        unawaited(onOpenDir?.call() ?? Future.value());
      case quitItemKey:
        _policy.requestQuit();
        unawaited(_quit());
    }
  }

  Future<void> _showWindow() async {
    await _windowOps.show();
    await _windowOps.focus();
  }

  Future<void> _quit() async {
    final beforeQuit = onBeforeQuit;
    if (beforeQuit != null) {
      try {
        await beforeQuit().timeout(quitTimeout);
      } catch (_) {}
    }
    try {
      await _trayOps.destroy();
    } catch (_) {}
    await _windowOps.destroy();
    // macOS destroy 只关窗口不退进程（状态栏应用口径）：真退出
    // 显式 exit，核心与系统代理已在 onBeforeQuit 收尾。
    if (_isMacOS()) _exitProcess(0);
  }

  Future<void> showWindow() => _showWindow();
}

/// 旧名保留（单实例唤醒等既有引用）。
typedef WindowsTrayController = DesktopTrayController;
