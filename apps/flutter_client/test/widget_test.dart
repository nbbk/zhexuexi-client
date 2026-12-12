// 冒烟测试：App 能启动、四个 tab 齐全、首页大开关占位在。
import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:zhexuexi_client/main.dart';
import 'package:zhexuexi_client/widgets/power_button.dart';

void main() {
  testWidgets('App 启动：四个 tab 与首页大开关占位', (WidgetTester tester) async {
    // 首页是 ListView 懒加载：默认 600 高视口下开关区在折叠线下
    // 不会被构建，先把视口拉高再断言；宽 390 走手机底部栏
    //（默认 800 宽会走桌面左侧栏）。
    tester.view.physicalSize = const Size(390, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const ProviderScope(child: ZhexuexiApp()));
    // 0.1.62：首页大开关呼吸动画常驻循环，pumpAndSettle 永远等不到
    // 没有帧调度的时刻，改手动刷几帧。
    await tester.pump(const Duration(milliseconds: 500));

    // 品牌名来自包内 brand.json（阶段 0 兜底）。
    expect(find.text('哲学系'), findsWidgets);
    expect(find.text('首页'), findsOneWidget);
    expect(find.text('节点'), findsOneWidget);
    expect(find.text('我的'), findsOneWidget);
    expect(find.text('设置'), findsOneWidget);

    // 首页默认显示“静候连接 / 轻触开启”，大开关是呼吸按钮
    //（中心图标是金色信号弧占位，不写死电源符号）。
    expect(find.text('静候连接'), findsOneWidget);
    expect(find.text('轻触开启'), findsOneWidget);
    expect(find.byType(BreathingPowerButton), findsOneWidget);
  });

  testWidgets('点底部导航能切到节点页', (WidgetTester tester) async {
    // 手机尺寸走底部栏（默认 800 宽会走桌面左侧栏）。
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const ProviderScope(child: ZhexuexiApp()));
    await tester.pump(const Duration(milliseconds: 500));

    await tester.tap(find.text('节点'));
    await tester.pump(const Duration(milliseconds: 500));
    // 0.1.69：搜索默认收起，页上只有右上角搜索图标（tooltip“搜索节点”），
    // 没有“搜索节点”字样的 Text；用图标断言已切到节点页。
    expect(find.byTooltip('搜索节点'), findsOneWidget);
    expect(find.text('一键测速'), findsOneWidget);
  });
}
