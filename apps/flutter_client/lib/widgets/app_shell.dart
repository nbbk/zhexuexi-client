import 'package:material_ui/material_ui.dart';

import '../core/app_theme.dart';
import '../core/app_tokens.dart';
import '../features/home/home_page.dart';
import '../features/me/me_page.dart';
import '../features/nodes/nodes_page.dart';
import '../features/settings/settings_page.dart';
import 'app_icon.dart';
import 'glass_card.dart';
import 'liquid_glass.dart';
import 'refractive_glass.dart';
import '../l10n/l10n.dart';

/// 多端导航壳：四个 tab（首页 / 节点 / 我的 / 设置），只导航容器分端，
/// 页面内容同一套组件。
///
/// - 窄屏（宽度 < [AppTokens.navBreakpoint]，手机）：底部导航栏；
/// - 宽屏（宽度 ≥ 断点，桌面窗口 / 平板）：左侧导航栏
///  （[NavigationRail]，顶上放品牌 Logo）。
///
/// 背景（0.1.27）：四个 tab 的背景只在壳里画一次（[GlassBackground]
/// 包住 [IndexedStack]），四个页各自不再包背景——背景不可能再不一致；
/// 渐变本身的颜色不动，以现在的节点/设置页为准。
///
/// 内存（0.1.95）：tab 懒构建——没访问过的 tab 只占一个
/// [SizedBox.shrink] 占位，不建页面（节点/我的/设置三页的
/// element/render 树与玻璃层冷启动时都不存在）；访问后留在
/// [IndexedStack] 里保留状态（滚动位置、展开分组等不丢）。
/// 非选中 tab 包 [TickerMode]（enabled: false）停动画
/// （大开关呼吸、公告跑马灯），切回来自动续。
///
/// 0.1.63 液态玻璃（修 0.1.62 的布局）：
/// - 窄屏顶栏不再由壳提供：各 tab 页自己画 pinned
///   [LiquidGlassSliverAppBar]（玻璃背景放 flexibleSpace，内容在视口里
///   从栏下滑过、被模糊，初始布局与 0.1.61 一致；品牌名经 [appName]
///   传给各页作栏标题）；
/// - 窄屏底栏恢复 0.1.61 的 [BottomNavigationBar]（固定在底部、四个 tab，
///   位置尺寸与 0.1.61 一致），只做玻璃蒙皮（[RefractiveGlass] 包一层，
///   半透明＋模糊），选中态留在栏内（颜色切换，不用滑动白片）——
///   0.1.62 的悬浮胶囊 [LiquidGlassBottomNav] 已撤（白片盖住流量卡、
///   tab 落在胶囊外）；Scaffold 不再开 `extendBody`／
///   `extendBodyBehindAppBar`，各页不再留顶部/底部内边距；
/// - 宽屏：顶栏仍是壳的标准 [LiquidGlassAppBar]（不 extendBody），
///   左侧栏 [NavigationRail] 背景仍是玻璃条面（[RefractiveGlass]）。
///
/// 用宽度断点、不用平台分支：桌面窗口拉窄了也能用底部栏，
/// 测试里改视口宽度就能覆盖两档。
class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.appName});

  /// 品牌名（AppBar 标题用；窄屏时传给各 tab 页作 SliverAppBar 标题）。
  final String appName;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _tabIndex = 0;

  /// 已访问过的 tab（0.1.95 懒构建）：只有这些 tab 才真正建页面，
  /// 没访问的在 [IndexedStack] 里只占占位；访问后不移除，
  /// 状态（滚动位置、展开分组、搜索词等）切走再回来保留。
  final Set<int> _visitedTabs = {0};

  /// 四个 tab 的导航项（底部栏与左侧栏共用同一份定义，
  /// 图标与文案不各写一份）。
  static List<({IconData icon, String label})> get _tabs => [
    (icon: AppIcons.home, label: tr('首页')),
    (icon: AppIcons.globe, label: tr('节点')),
    (icon: AppIcons.user, label: tr('我的')),
    (icon: AppIcons.settings, label: tr('设置')),
  ];

  void _setTab(int index) => setState(() {
    _tabIndex = index;
    _visitedTabs.add(index);
  });

  /// 已建 tab 页面的 widget 实例缓存（0.1.95 前台峰值）：
  /// 壳每次 setState（切 tab）若都新建四个页面 widget，
  /// IndexedStack 里每个已访问页都会跟着整页 build 一遍
  /// （首页/节点页 build 都不轻，切一次页全页重建＋玻璃
  /// 重栅格）。缓存同一实例后，TickerMode 开关变化只重建
  /// 壳与包装层，页面 element 因 widget 同一性短路、不再
  /// build；页面内部状态与 provider 监听照常更新。
  final Map<int, Widget> _pageCache = {};
  String? _pageCacheAppName;

  /// 第 [index] 个 tab 的页面（只在已访问时才调用，见 [_visitedTabs]）。
  Widget _page(int index) {
    // 品牌名变了（远程配置下发）缓存作废，页面标题跟着换。
    if (_pageCacheAppName != widget.appName) {
      _pageCache.clear();
      _pageCacheAppName = widget.appName;
    }
    return _pageCache.putIfAbsent(
      index,
      () => switch (index) {
        0 => HomePage(onGoToMe: () => _setTab(2), appName: widget.appName),
        1 => NodesPage(appName: widget.appName),
        2 => MePage(appName: widget.appName),
        _ => SettingsPage(appName: widget.appName),
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= AppTokens.navBreakpoint;
    // 0.1.95 懒构建：未访问 tab 用占位（不建页面、零树开销），
    // 已访问的保留在 IndexedStack 里保状态；非选中 tab 的
    // TickerMode 关掉，呼吸/跑马灯等动画停转不空耗。
    final pages = <Widget>[
      for (var i = 0; i < _tabs.length; i++)
        if (_visitedTabs.contains(i))
          TickerMode(enabled: i == _tabIndex, child: _page(i))
        else
          const SizedBox.shrink(),
    ];
    // 0.1.27：背景只在壳里画一次——宽屏与窄屏两套 Scaffold 共用
    // 同一个 body，包在这里两套都覆盖；四个页各自的 GlassBackground
    // 已全部去掉。宽屏时 body 本来就在 ConstrainedBox（640）里，
    // 背景画的位置与原来（各页自己包）完全一致，不改视觉。
    final body = GlassBackground(
      child: IndexedStack(index: _tabIndex, children: pages),
    );
    if (wide) {
      return Scaffold(
        appBar: LiquidGlassAppBar(title: Text(widget.appName)),
        body: Row(
          children: [
            RefractiveGlass(
              borderRadius: 0,
              child: NavigationRail(
                selectedIndex: _tabIndex,
                onDestinationSelected: _setTab,
                labelType: NavigationRailLabelType.all,
                backgroundColor: Colors.transparent,
                leading: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: AppTokens.spacingSm,
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(AppTokens.radiusMedium),
                    child: Image.asset(
                      'assets/logo/logo.png',
                      width: 40,
                      height: 40,
                      // 0.1.95 内存：资产 1600×1600 全尺寸解码占
                      // 约 9.8MiB（RGBA）＋同量级 GPU 纹理，显示
                      // 只有 40 逻辑像素；限宽 128 解码（DPR 3
                      // 下 120 物理像素仍够清晰），降到约 64KiB。
                      cacheWidth: 128,
                    ),
                  ),
                ),
                destinations: [
                  for (final tab in _tabs)
                    NavigationRailDestination(
                      icon: AppIcon(icon: tab.icon),
                      selectedIcon: AppIcon(icon: tab.icon),
                      label: Text(tab.label),
                    ),
                ],
              ),
            ),
            const VerticalDivider(width: 1),
            Expanded(
              // 宽屏内容列居中＋上限（0.1.19）：页面是手机设计的单列
              // UI，拉满 1280 会把开关与卡片都抻宽；上限见
              // [AppTokens.desktopContentMaxWidth]。
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: AppTokens.desktopContentMaxWidth,
                  ),
                  child: body,
                ),
              ),
            ),
          ],
        ),
      );
    }
    // 窄屏：恢复 0.1.61 的 BottomNavigationBar（固定在底部），只做
    // 玻璃蒙皮——RefractiveGlass 包一层（真折射），
    // 栏本身背景透明、elevation 0，位置尺寸与 0.1.61 一致。
    // 选中态留在栏内：只换文字/图标色，不用滑动白片，绝不盖到
    // 页面内容上。暗色选中白／未选 #b9c9da（样图值，0.1.61 的
    // 金色选中在玻璃面上可读性差）；亮色（0.1.73 样机）选中走
    // 点缀色、未选走次要文字色。
    final tokens = appThemeTokensOf(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      body: body,
      bottomNavigationBar: RefractiveGlass(
        borderRadius: 0,
        padding: EdgeInsets.zero,
        child: BottomNavigationBar(
          currentIndex: _tabIndex,
          onTap: _setTab,
          type: BottomNavigationBarType.fixed,
          backgroundColor: Colors.transparent,
          elevation: 0,
          selectedItemColor: dark ? Colors.white : tokens.gold,
          unselectedItemColor: dark
              ? const Color(0xFFB9C9DA)
              : tokens.secondaryText,
          items: [
            for (final tab in _tabs)
              BottomNavigationBarItem(
                icon: AppIcon(icon: tab.icon),
                label: tab.label,
              ),
          ],
        ),
      ),
    );
  }
}
