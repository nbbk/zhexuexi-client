import 'package:material_ui/material_ui.dart';

import '../core/app_tokens.dart';
import '../features/home/home_page.dart';
import '../features/me/me_page.dart';
import '../features/nodes/nodes_page.dart';
import '../features/settings/settings_page.dart';
import 'app_icon.dart';
import 'glass_card.dart';
import 'liquid_glass.dart';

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
/// 0.1.62 液态玻璃：顶栏是常驻玻璃条（[LiquidGlassAppBar]，
/// Scaffold 开 `extendBodyBehindAppBar`，内容从玻璃下经过）；
/// 窄屏底栏是悬浮玻璃胶囊（[LiquidGlassBottomNav]，选中态白片
/// .6s 主弹簧滑动），Scaffold 开 `extendBody`；宽屏左侧栏的
/// [NavigationRail] 背景换成玻璃条面（[LiquidGlass.bar]）。
///
/// 用宽度断点、不用平台分支：桌面窗口拉窄了也能用底部栏，
/// 测试里改视口宽度就能覆盖两档。
class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.appName});

  /// 品牌名（AppBar 标题用）。
  final String appName;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _tabIndex = 0;

  /// 四个 tab 的导航项（底部栏与左侧栏共用同一份定义，
  /// 图标与文案不各写一份）。
  static const List<({IconData icon, String label})> _tabs = [
    (icon: AppIcons.home, label: '首页'),
    (icon: AppIcons.globe, label: '节点'),
    (icon: AppIcons.user, label: '我的'),
    (icon: AppIcons.settings, label: '设置'),
  ];

  void _setTab(int index) => setState(() => _tabIndex = index);

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= AppTokens.navBreakpoint;
    final pages = <Widget>[
      HomePage(onGoToMe: () => _setTab(2)),
      const NodesPage(),
      const MePage(),
      const SettingsPage(),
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
        extendBodyBehindAppBar: true,
        appBar: LiquidGlassAppBar(title: Text(widget.appName)),
        body: Row(
          children: [
            LiquidGlass.bar(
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
                    borderRadius: BorderRadius.circular(
                      AppTokens.radiusMedium,
                    ),
                    child: Image.asset(
                      'assets/logo/logo.png',
                      width: 40,
                      height: 40,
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
    return Scaffold(
      extendBodyBehindAppBar: true,
      extendBody: true,
      appBar: LiquidGlassAppBar(title: Text(widget.appName)),
      body: body,
      bottomNavigationBar: LiquidGlassBottomNav(
        currentIndex: _tabIndex,
        onTap: _setTab,
        tabs: _tabs,
      ),
    );
  }
}
