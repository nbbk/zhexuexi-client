// ignore_for_file: deprecated_member_use
// 桌面托盘/状态栏（Windows 0.1.27 起，macOS 0.1.87 加入）：
// window_manager / tray_manager 的 legacy 兼容 API，菜单项支持
// checked/disabled/separator，两平台共用同一套菜单模型。

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:tray_manager/legacy.dart';
import 'package:tray_manager/tray_manager.dart' show ContextMenuTrigger;
import 'package:window_manager/legacy.dart';

import '../core/routing_mode.dart';
import '../l10n/l10n.dart';

/// 节点子菜单一项（0.1.89）：与节点页同一口径——节点名＋
/// 协议标识＋延迟（ms／测速失败／未测速），当前选中打勾。
/// [index] 是节点在客户端节点列表里的下标，点击时连同
/// [name] 一起回传校验，列表变化时不选错节点。
class TrayNodeItem {
  const TrayNodeItem({
    required this.index,
    required this.name,
    required this.protocolLabel,
    this.checked = false,
    this.latencyMs,
    this.latencyFailed = false,
  });

  final int index;
  final String name;
  final String protocolLabel;
  final bool checked;
  final int? latencyMs;
  final bool latencyFailed;

  String get label {
    final latency = latencyMs != null
        ? '${latencyMs}ms'
        : latencyFailed
        ? tr('测速失败')
        : tr('未测速');
    return '$name · $protocolLabel · $latency';
  }
}

/// 节点子菜单每页条数（0.1.91 分页）：第一页直接列在
/// 「节点」子菜单里，其余每页一个同级「更多节点（第 N
/// 页）」嵌套子菜单，全部节点可达、不截断。单页约 30
/// 条防菜单撑爆屏幕。
const int trayNodePageSize = 30;

/// 节点子菜单分页（纯逻辑，可单测）：按 [pageSize] 切页，
/// 顺序不变、每项恰出现一次；空列表返回空。选中项留在
/// 它所在的那一页（菜单构建时该页子菜单标签加 ✓ 标记）。
List<List<TrayNodeItem>> paginateTrayNodes(
  List<TrayNodeItem> nodes, {
  int pageSize = trayNodePageSize,
}) {
  return [
    for (var start = 0; start < nodes.length; start += pageSize)
      nodes.sublist(
        start,
        start + pageSize > nodes.length ? nodes.length : start + pageSize,
      ),
  ];
}

/// 托盘/状态栏「系统代理」点击的目标值（0.1.92，纯逻辑，
/// 可单测）：与首页大开关同语义——按点击时的真实状态翻转，
/// 不按偏好翻转。真实开 = 系统代理已应用（[applied] 回读
/// 注册表/networksetup）；回读不可用（null）时回落
/// 「核心在跑且偏好开」。不依赖菜单 checked 传入值：菜单
/// 勾选可能滞后于真实状态，目标必须在执行时新鲜判定。
///
/// 背景：偏好默认开且独立持久，核心关闭时 checked 关、偏好
/// 开，按偏好翻转第一次点击只把偏好关掉（无可见效果），
/// 第二次才联动启动——点两次才开。按真实状态翻转一次到位。
bool traySystemProxyTarget({
  required bool coreRunning,
  required bool preference,
  required bool? applied,
}) {
  final realOn = applied ?? (coreRunning && preference);
  return !realOn;
}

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
    this.nodes = const [],
    this.favoriteNodes = const [],
    this.testingSpeed = false,
  });

  final RoutingMode mode;

  /// 核心是否在跑。macOS「系统代理」勾选与大开关同源（系统
  /// 代理恒随核心启停）；Windows 勾选看 [systemProxyApplied]。
  final bool proxyRunning;

  /// 系统代理真实状态（Windows 0.1.88 回读注册表、macOS
  /// 0.1.89 回读 networksetup）：非 null 时「系统代理」
  /// 勾选以它为准，不再等同大开关（核心在跑但系统代理
  /// 关着时不勾，核心没跑但残留指向 ours 时勾着提醒）。
  /// 传 null 时勾选回落 [proxyRunning]。
  final bool? systemProxyApplied;

  /// 「系统代理」项的勾选值（纯判定，可单测）。
  bool get systemProxyChecked => systemProxyApplied ?? proxyRunning;

  final bool tunEnabled;

  /// TUN 项在桌面两平台显示（Windows 0.1.87、macOS
  /// 0.1.89 起 TUN 与系统代理独立开关）。
  final bool showTun;

  /// 切换中（模式切换忙）：只禁用模式与节点项防竞态。
  /// 系统代理/TUN 是独立偏好切换，不被模式切换的忙碌态
  /// 拦住——0.1.88 真机模式切换一旦卡住，托盘里系统代理
  /// 与 TUN 跟着一起点不动（灰着无反应），本版拆开。
  final bool busy;

  /// 节点子菜单项（0.1.89）：已按可支持口径过滤（xhttp 等
  /// 不支持节点不进菜单，与配置生成跳过口径一致）。
  final List<TrayNodeItem> nodes;

  /// 收藏节点（0.1.93）：独立「收藏」子菜单的数据，
  /// 按收藏先后排；0.1.94 起为空也显示子菜单（内含
  /// 置灰「暂无收藏节点」），功能可发现。原「节点」
  /// 分页菜单保持不变，收藏不混排进去。
  final List<TrayNodeItem> favoriteNodes;

  /// 正在测速：测速入口禁用并显示测速中。
  final bool testingSpeed;

  TrayMenuState copyWith({
    RoutingMode? mode,
    bool? proxyRunning,
    bool? systemProxyApplied,
    bool? tunEnabled,
    bool? showTun,
    bool? busy,
    List<TrayNodeItem>? nodes,
    List<TrayNodeItem>? favoriteNodes,
    bool? testingSpeed,
  }) {
    return TrayMenuState(
      mode: mode ?? this.mode,
      proxyRunning: proxyRunning ?? this.proxyRunning,
      systemProxyApplied: systemProxyApplied ?? this.systemProxyApplied,
      tunEnabled: tunEnabled ?? this.tunEnabled,
      showTun: showTun ?? this.showTun,
      busy: busy ?? this.busy,
      nodes: nodes ?? this.nodes,
      favoriteNodes: favoriteNodes ?? this.favoriteNodes,
      testingSpeed: testingSpeed ?? this.testingSpeed,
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
  Future<void> setTitle(String title);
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
  Future<void> setTitle(String title) => trayManager.setTitle(title);
  @override
  Future<void> setContextMenu(Menu menu) async {
    await trayManager.setContextMenu(menu);
    // 0.1.91：菜单只由原生层自动弹出（Windows 右键、
    // macOS 单击），控制器不再手动重建＋弹出。手动路每次
    // 右键先 setContextMenu 换绑定再 openContextMenu，旧
    // 绑定随即销毁，菜单开着期间状态同步又可重建，点击
    // 落到已销毁的原生项上无反应。原生自动菜单显示的
    // 就是当前绑定，点击与显示同一份。
    // 0.1.94：macOS 不走原生自动触发（clicked），改由
    // 控制器在图标点击回调里手动弹出。原生自动触发时
    // 菜单由 AppKit 跟踪循环显示，菜单项点击事件经
    // NativeCallable 排队投递 Dart；菜单开着期间只要
    // 状态同步重建菜单，旧绑定 dispose 会把排队未投递
    // 的点击一并跳过（nativeapi 明示 queued events
    // skipped on removal），真机表现为菜单能开、点什么
    // 都无反应。手动弹出时控制器先刷新绑定再弹出，
    // 且菜单开着期间 updateState 只记状态不重建，
    // 显示与点击始终同一份绑定。Windows 原生右键触发
    // 真机已正常，保持不变。
    trayManager.trayIcon?.setContextMenuTrigger(
      Platform.isWindows
          ? ContextMenuTrigger.rightClicked
          : ContextMenuTrigger.none,
    );
  }

  @override
  Future<void> popUpContextMenu() => trayManager.popUpContextMenu();
  @override
  Future<void> destroy() => trayManager.destroy();
}

/// 桌面托盘/状态栏控制器（Windows＋macOS 共用）。
///
/// 交互（0.1.87，用户确认口径）：
/// - Windows：托盘左键显示窗口，右键由原生层自动弹菜单；
///   点 × 最小化到托盘。
/// - macOS：状态栏图标单击由原生层自动下拉菜单（不打开
///   主窗口）；点窗口 ❌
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
    this.quitTimeout = const Duration(seconds: 30),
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
  static const String nodesKey = 'nodes';
  static const String favoritesKey = 'favorites';
  static const String nodeKeyPrefix = 'node:';
  static const String nodePageKeyPrefix = 'nodes_page:';
  static const String testSpeedKey = 'test_speed';
  static const String restartCoreKey = 'restart_core';
  static const String restartClientKey = 'restart_client';
  static const String closeConnectionsKey = 'close_connections';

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

  /// 「系统代理」点击（Windows 0.1.88、macOS 0.1.89）：
  /// 切换系统代理偏好（核心在跑立即应用/恢复；核心没跑
  /// 切到开时由 main 联动启动核心，切到关只记偏好，
  /// 0.1.91）。没接此回调时回落 [onToggleProxy] 大开关
  /// 逻辑。
  Future<void> Function()? onToggleSystemProxy;
  Future<void> Function()? onToggleTun;
  Future<void> Function()? onCopyEnv;
  Future<void> Function()? onOpenDir;

  /// 节点子菜单选中（0.1.89）：下标＋节点名回传，main 按
  /// 当前列表校验后走与节点页同一 selectNode。
  Future<void> Function(int index, String name)? onSelectNode;

  /// 节点子菜单「测速」：与节点页一键测速同一入口。
  Future<void> Function()? onTestSpeed;

  /// 「重启核心」：停后按当前配置再起（手动重启不触发
  /// 看门狗计数）。
  Future<void> Function()? onRestartCore;

  /// 「重启客户端」：停核心恢复代理后拉起新进程。
  Future<void> Function()? onRestartClient;

  /// 「关闭全部连接」：Clash API 关全部现有连接。
  Future<void> Function()? onCloseConnections;

  /// 窗口藏到后台后／显示前钩子（macOS 关窗隐藏 Dock
  /// 图标切 activation policy 用，0.1.89）。
  void Function()? onAfterHide;
  void Function()? onBeforeShow;

  /// 诊断日志回调（0.1.91）：菜单点击分发时记一行，
  /// main 接到 CoreService 诊断日志（日志页可见）。
  void Function(String message)? onDiagnosticLog;

  final Duration quitTimeout;

  bool get _isDesktop => _isWindows() || _isMacOS();

  Future<void> init() async {
    if (!_isDesktop || _initialized) return;
    _initialized = true;
    try {
      _state = _state.copyWith(showTun: _isWindows() || _isMacOS());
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

  String? _menuSignature;

  /// 菜单内容签名：状态没变就不重建原生菜单。0.1.88 每次
  /// 同步都 setContextMenu 重建（设置/状态一变就重建，
  /// 旧绑定随即销毁）——菜单正开着时重建会把显示中的
  /// 原生菜单项换掉，点击落到已销毁的绑定上无反应；
  /// 签名去重后只有内容真变才重建。
  String _signatureOf(TrayMenuState s) => [
    s.mode.name,
    s.proxyRunning,
    s.systemProxyApplied,
    s.tunEnabled,
    s.showTun,
    s.busy,
    s.testingSpeed,
    appLocaleListenable.value.name,
    for (final n in s.nodes) '${n.index}|${n.label}|${n.checked}',
    'fav',
    for (final n in s.favoriteNodes) '${n.index}|${n.label}|${n.checked}',
  ].join(';');

  /// 同步菜单状态（模式/代理/TUN/节点变化时 main 调）：
  /// 签名去重，内容真变才重建原生菜单（0.1.91 起菜单由
  /// 原生层自动弹出，不再弹出前重建）。
  void updateState(TrayMenuState state) {
    _state = state.copyWith(showTun: _isWindows() || _isMacOS());
    if (!_initialized) return;
    // 0.1.94：macOS 菜单开着期间不重建原生菜单（重建会
    // dispose 正在显示的绑定，排队中的点击被跳过）；
    // 状态先记下，菜单关掉后统一刷新。
    if (_menuOpen) {
      _pendingMenuRefresh = true;
      return;
    }
    final signature = _signatureOf(_state);
    if (signature == _menuSignature) return;
    _menuSignature = signature;
    unawaited(_refreshMenu());
  }

  String _speedTitle = '';

  /// 状态栏网速标题（macOS 0.1.89）：同值不重复写原生层。
  void setSpeedTitle(String title) {
    if (!_initialized || title == _speedTitle) return;
    _speedTitle = title;
    unawaited(_trayOps.setTitle(title));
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
    final nodePages = paginateTrayNodes(s.nodes);
    MenuItem nodeItem(TrayNodeItem node) => MenuItem.checkbox(
      key: '$nodeKeyPrefix${node.index}',
      label: node.label,
      checked: node.checked,
      disabled: s.busy,
      onClick: click('$nodeKeyPrefix${node.index}'),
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
        // 节点子菜单（0.1.89，0.1.91 分页）：选中打勾、
        // 延迟显示、测速入口；每页 trayNodePageSize 条，
        // 第一页直接列，其余进同级「更多节点（第 N 页）」
        // 嵌套子菜单，全部节点可达。选中项所在页的标签
        // 加 ✓ 标记，不打开分页也能看出选中在哪页。
        MenuItem.submenu(
          key: nodesKey,
          label: tr('节点'),
          submenu: Menu(
            items: [
              MenuItem(
                key: testSpeedKey,
                label: s.testingSpeed ? tr('测速中…') : tr('测速'),
                disabled: s.testingSpeed || s.busy,
                onClick: click(testSpeedKey),
              ),
              MenuItem.separator(),
              if (nodePages.isEmpty)
                MenuItem(label: tr('暂无节点'), disabled: true),
              if (nodePages.isNotEmpty)
                for (final node in nodePages.first) nodeItem(node),
              if (nodePages.length > 1) MenuItem.separator(),
              for (var page = 1; page < nodePages.length; page++)
                MenuItem.submenu(
                  key: '$nodePageKeyPrefix${page + 1}',
                  label:
                      '${trf('更多节点（第 {0} 页）', [page + 1])}'
                      '${nodePages[page].any((n) => n.checked) ? ' ✓' : ''}',
                  submenu: Menu(
                    items: [for (final node in nodePages[page]) nodeItem(node)],
                  ),
                ),
            ],
          ),
        ),
        // 收藏子菜单（0.1.93，0.1.94 常显）：独立一段，
        // 点开直接看收藏节点（选中打勾、延迟显示与节点
        // 菜单同口径，点击走同一选择链）；空收藏时显示
        // 置灰「暂无收藏节点」，让功能可发现。原「节点」
        // 分页菜单保持不变。
        MenuItem.submenu(
          key: favoritesKey,
          label: tr('收藏'),
          submenu: Menu(
            items: s.favoriteNodes.isEmpty
                ? [MenuItem(label: tr('暂无收藏节点'), disabled: true)]
                : [for (final node in s.favoriteNodes) nodeItem(node)],
          ),
        ),
        // 系统代理/TUN 不随模式切换 busy 禁用（0.1.89 拆开，
        // 见 TrayMenuState.busy 注释）。
        MenuItem.checkbox(
          key: systemProxyKey,
          label: tr('系统代理'),
          checked: s.systemProxyChecked,
          onClick: click(systemProxyKey),
        ),
        if (s.showTun)
          MenuItem.checkbox(
            key: tunKey,
            label: tr('TUN 模式'),
            checked: s.tunEnabled,
            onClick: click(tunKey),
          ),
        MenuItem.separator(),
        MenuItem(
          key: restartCoreKey,
          label: tr('重启核心'),
          disabled: !s.proxyRunning,
          onClick: click(restartCoreKey),
        ),
        MenuItem(
          key: restartClientKey,
          label: tr('重启客户端'),
          onClick: click(restartClientKey),
        ),
        MenuItem(
          key: closeConnectionsKey,
          label: tr('关闭全部连接'),
          disabled: !s.proxyRunning,
          onClick: click(closeConnectionsKey),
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

  Future<void> _refreshMenu() {
    _menuSignature = _signatureOf(_state);
    return _trayOps.setContextMenu(buildMenu());
  }

  @override
  void onWindowClose() {
    switch (_policy.onCloseRequested()) {
      case TrayCloseAction.hide:
        unawaited(_windowOps.hide().then((_) => onAfterHide?.call()));
      case TrayCloseAction.quit:
        unawaited(_windowOps.destroy());
    }
  }

  bool _menuOpen = false;
  bool _pendingMenuRefresh = false;

  @override
  void onTrayIconMouseDown() {
    // Windows 左键显示窗口；macOS 单击手动下拉菜单
    // （0.1.94，见 _RealTrayOps.setContextMenu 注释），
    // 不打开主窗口。
    if (_isWindows()) {
      unawaited(_showWindow());
    } else if (_isMacOS()) {
      unawaited(_popUpMacMenu());
    }
  }

  @override
  void onTrayIconRightMouseDown() {
    // Windows 右键由原生层自动弹菜单
    // （ContextMenuTrigger.rightClicked），控制器不再
    // 手动重建＋弹出（0.1.91）。macOS 右键与单击同口径
    // 手动下拉（0.1.94）。
    if (_isMacOS()) {
      unawaited(_popUpMacMenu());
    }
  }

  /// macOS 状态栏菜单手动弹出（0.1.94）：弹出前刷新一遍
  /// 绑定（显示与点击同一份），菜单开着期间 updateState
  /// 只记状态不重建；关掉后延迟一拍再刷待刷状态，让
  /// 排队投递的菜单点击先分发完，避免 dispose 旧绑定
  /// 把点击跳过。诊断日志记弹出/关闭，真机可定位点击
  /// 链断在哪一段。
  Future<void> _popUpMacMenu() async {
    if (!_initialized || _menuOpen) return;
    _menuOpen = true;
    onDiagnosticLog?.call(tr('状态栏菜单弹出'));
    try {
      await _refreshMenu();
      await _trayOps.popUpContextMenu();
    } catch (e) {
      onDiagnosticLog?.call(trf('状态栏菜单弹出失败: {0}', ['$e']));
    } finally {
      // popUp 返回即菜单已关（AppKit 跟踪循环同步返回）；
      // 若平台改为异步返回，_menuOpen 期间的防重建同样
      // 覆盖显示期。延迟释放防重建，等点击投递分发完。
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 400), () {
          _menuOpen = false;
          onDiagnosticLog?.call(tr('状态栏菜单关闭'));
          if (_pendingMenuRefresh) {
            _pendingMenuRefresh = false;
            unawaited(_refreshMenu());
          }
        }),
      );
    }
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
        now.difference(_lastDispatchAt!) < const Duration(milliseconds: 300)) {
      return;
    }
    _lastDispatchKey = key;
    _lastDispatchAt = now;
    debugPrint('托盘菜单点击: $key');
    onDiagnosticLog?.call(trf('托盘菜单点击: {0}', [key]));
    if (key.startsWith(nodeKeyPrefix)) {
      final index = int.tryParse(key.substring(nodeKeyPrefix.length));
      final item = _state.nodes.where((n) => n.index == index).firstOrNull;
      if (index != null && item != null) {
        unawaited(onSelectNode?.call(index, item.name) ?? Future.value());
      }
      return;
    }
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
        // 桌面两平台都改切换系统代理偏好（Windows 0.1.88、
        // macOS 0.1.89，与 TUN 独立开关）；没接回调时回落
        // 大开关启停。
        if (onToggleSystemProxy != null) {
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
      case testSpeedKey:
        unawaited(onTestSpeed?.call() ?? Future.value());
      case restartCoreKey:
        unawaited(onRestartCore?.call() ?? Future.value());
      case restartClientKey:
        unawaited(onRestartClient?.call() ?? Future.value());
      case closeConnectionsKey:
        unawaited(onCloseConnections?.call() ?? Future.value());
      case quitItemKey:
        _policy.requestQuit();
        unawaited(_quit());
    }
  }

  Future<void> _showWindow() async {
    onBeforeShow?.call();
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

  /// 重启客户端收尾：新进程已安排拉起后走正常退出链
  /// （onBeforeQuit 幂等停核心/恢复代理）。
  Future<void> quitForRestart() async {
    _policy.requestQuit();
    await _quit();
  }
}

/// 旧名保留（单实例唤醒等既有引用）。
typedef WindowsTrayController = DesktopTrayController;
