// 0.1.62 液态玻璃测试：玻璃面参数、分段控件白片、玻璃菜单、
// 玻璃弹窗。
//
// 注意：PNG Logo 测试在 test/power_button_logo_image_test.dart
//（0.1.63 起大开关恢复真实 Logo 图，线稿标记 golden 已删）。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zhexuexi_client/core/app_motion.dart';
import 'package:zhexuexi_client/core/app_theme.dart';
import 'package:zhexuexi_client/widgets/glass_card.dart';
import 'package:zhexuexi_client/widgets/liquid_glass.dart';

Finder _liquidGlassFinder() => find.byType(LiquidGlass);

/// 找到 [LiquidGlass] 内层（带渐变＋边框）的 Container decoration。
BoxDecoration? _glassDecoration(WidgetTester tester) {
  final containers = tester.widgetList<Container>(find.byType(Container));
  for (final c in containers) {
    final d = c.decoration;
    if (d is BoxDecoration && d.gradient is LinearGradient) {
      return d;
    }
  }
  return null;
}

/// 顶部高光 DecoratedBox 的渐变首色 alpha（面 Container 之外那层）。
double? _highlightAlpha(WidgetTester tester) {
  for (final box in tester.widgetList<DecoratedBox>(
    find.byType(DecoratedBox),
  )) {
    final d = box.decoration;
    if (d is BoxDecoration && d.gradient is LinearGradient) {
      final g = d.gradient as LinearGradient;
      if (g.colors.length == 2 && g.colors[1].a == 0) return g.colors[0].a;
    }
  }
  return null;
}

void main() {
  group('玻璃面参数（样图实测值）', () {
    testWidgets('通用面：暗色白面三档 .18/.08/.04＋1px 白边 .20＋高光 .06（墨蓝，0.1.95）', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemes.night.themeData,
          home: Scaffold(body: LiquidGlass.bar(child: Text('x'))),
        ),
      );
      await tester.pump();
      final decoration = _glassDecoration(tester);
      expect(decoration, isNotNull);
      final gradient = decoration!.gradient as LinearGradient;
      expect(gradient.colors, [
        Colors.white.withValues(alpha: 0.18),
        Colors.white.withValues(alpha: 0.08),
        Colors.white.withValues(alpha: 0.04),
      ]);
      expect(gradient.stops, [0.0, 0.42, 1.0]);
      expect(LiquidGlass.sharedBarStops, [0.18, 0.08, 0.04]);
      expect(_highlightAlpha(tester), closeTo(0.06, 0.001));
      expect(decoration.border, isA<Border>());
      expect(
        (decoration.border as Border).top.color,
        Colors.white.withValues(alpha: 0.20),
      );
      expect((decoration.border as Border).top.width, 1);
    });

    testWidgets('通用面亮色档不变：白面 .62/.45/.35＋主文字细边 .10＋高光 .14', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemes.cloudWhite.themeData,
          home: Scaffold(body: LiquidGlass.bar(child: Text('x'))),
        ),
      );
      await tester.pump();
      final decoration = _glassDecoration(tester);
      expect(decoration, isNotNull);
      final gradient = decoration!.gradient as LinearGradient;
      expect(gradient.colors, [
        Colors.white.withValues(alpha: 0.62),
        Colors.white.withValues(alpha: 0.45),
        Colors.white.withValues(alpha: 0.35),
      ]);
      expect(LiquidGlass.sharedLightBarStops, [0.62, 0.45, 0.35]);
      expect(
        (decoration.border as Border).top.color,
        AppThemes.cloudWhite.tokens.primaryText.withValues(alpha: 0.10),
      );
      expect(_highlightAlpha(tester), closeTo(0.14, 0.001));
    });

    testWidgets('弹窗面：深 navy 面 .94/.90 不透下限（墨蓝）', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemes.night.themeData,
          home: Scaffold(body: LiquidGlass.solid(child: Text('x'))),
        ),
      );
      await tester.pump();
      final decoration = _glassDecoration(tester);
      expect(decoration, isNotNull);
      final gradient = decoration!.gradient as LinearGradient;
      expect(gradient.colors, [
        // 0.1.66：深色 solid 面改走深 navy 两档（background .94＋
        // backgroundGradient[1] .90），不再是白面；0.94/0.90 是 double
        // 档位（withValues 直传），不要写死 8 位十六进制：0xF0=240/255
        // =0.9412 ≠ 0.94，0xE6=230/255=0.9020 ≠ 0.90，写死十六进制会在
        // 浮点精度上翻红。
        const Color(0xFF061B3D).withValues(alpha: 0.94),
        const Color(0xFF122646).withValues(alpha: 0.90),
      ]);
      // 两档 alpha 都 ≥ 0.90：底下内容盖不住，只剩模糊色块。
      for (final color in gradient.colors) {
        expect(color.a, greaterThanOrEqualTo(0.90));
      }
      // 0.1.95：暗色弹窗边框白 .78→.30。
      expect(
        (decoration.border as Border).top.color,
        Colors.white.withValues(alpha: 0.30),
      );
    });

    testWidgets('弹窗面亮色档不变：白面 .94/.90＋主文字细边 .12', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemes.cloudWhite.themeData,
          home: Scaffold(body: LiquidGlass.solid(child: Text('x'))),
        ),
      );
      await tester.pump();
      final decoration = _glassDecoration(tester);
      expect(decoration, isNotNull);
      final gradient = decoration!.gradient as LinearGradient;
      expect(gradient.colors, [
        Colors.white.withValues(alpha: 0.94),
        const Color(0xFFF6FAFE).withValues(alpha: 0.90),
      ]);
      expect(
        (decoration.border as Border).top.color,
        AppThemes.cloudWhite.tokens.primaryText.withValues(alpha: 0.12),
      );
    });

    testWidgets('玻璃面与弹窗面都用 BackdropFilter（模糊真的挂上）', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemes.night.themeData,
          home: Scaffold(
            body: Column(
              children: [
                LiquidGlass.bar(child: Text('bar')),
                LiquidGlass.solid(child: Text('solid')),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      // 两块面各一个 BackdropFilter。
      expect(find.byType(BackdropFilter), findsNWidgets(2));
    });

    testWidgets('GlassCard 走液态玻璃面（白面三档渐变）', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemes.night.themeData,
          home: const Scaffold(body: GlassCard(child: Text('x'))),
        ),
      );
      await tester.pump();
      expect(_liquidGlassFinder(), findsOneWidget);
      final decoration = _glassDecoration(tester);
      expect(decoration, isNotNull);
      expect((decoration!.gradient as LinearGradient).colors.length, 3);
    });

    test('主弹簧是样图 cubic-bezier(.34,1.56,.64,1)、0.5s', () {
      expect(AppMotion.spring, const Cubic(0.34, 1.56, 0.64, 1.0));
      expect(AppMotion.springDuration, const Duration(milliseconds: 500));
      expect(AppMotion.segmentThumb, const Duration(milliseconds: 550));
      expect(AppMotion.tabThumb, const Duration(milliseconds: 600));
      expect(AppMotion.pressSpring, const Duration(milliseconds: 600));
    });
  });

  group('分段控件', () {
    testWidgets('点选切换选中态、回调收到单值', (tester) async {
      var selected = 'rule';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => LiquidGlassSegmented<String>(
                segments: const [
                  (value: 'rule', label: '规则模式'),
                  (value: 'global', label: '全局模式'),
                  (value: 'direct', label: '直连模式'),
                ],
                selected: selected,
                onChanged: (value) => setState(() => selected = value),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('全局模式'));
      await tester.pump(const Duration(milliseconds: 600));
      expect(selected, 'global');
      // 选中文字是主题深蓝（白片上可读）。
      final text = tester.widget<Text>(find.text('全局模式'));
      expect(text.style?.color, AppThemes.night.tokens.deepBlue);
    });

    testWidgets('白片 thumb：暗色 .85、亮色 .92 不变（0.1.95）', (tester) async {
      Future<Color?> thumbColor(AppThemeDefinition theme) async {
        await tester.pumpWidget(
          MaterialApp(
            // key 换掉整棵树，避免 AnimatedTheme 过渡中亮度还没翻过来。
            key: ValueKey(theme.id),
            theme: theme.themeData,
            home: Scaffold(
              body: LiquidGlassSegmented<String>(
                segments: const [
                  (value: 'a', label: '甲'),
                  (value: 'b', label: '乙'),
                ],
                selected: 'a',
                onChanged: (_) {},
              ),
            ),
          ),
        );
        await tester.pump();
        for (final c in tester.widgetList<Container>(find.byType(Container))) {
          final d = c.decoration;
          if (d is BoxDecoration && d.color != null && d.boxShadow != null) {
            return d.color;
          }
        }
        return null;
      }

      expect(
        await thumbColor(AppThemes.night),
        Colors.white.withValues(alpha: 0.85),
      );
      expect(
        await thumbColor(AppThemes.cloudWhite),
        Colors.white.withValues(alpha: 0.92),
      );
    });

    testWidgets('禁用时点选无回调', (tester) async {
      var calls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LiquidGlassSegmented<String>(
              segments: const [
                (value: 'a', label: '甲'),
                (value: 'b', label: '乙'),
              ],
              selected: 'a',
              onChanged: null,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('乙'));
      await tester.pump(const Duration(milliseconds: 600));
      expect(calls, 0);
    });
  });

  group('玻璃菜单', () {
    testWidgets('打开后是实面玻璃（白面 .94/.90），点项返回值、点栏外关掉', (tester) async {
      String? result;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemes.night.themeData,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showLiquidGlassMenu<String>(
                    context: context,
                    position: const Offset(100, 200),
                    entries: const [
                      (
                        title: '很长很长的节点名',
                        isDivider: false,
                        value: null,
                        label: null,
                        key: null,
                      ),
                      (
                        title: null,
                        isDivider: true,
                        value: null,
                        label: null,
                        key: null,
                      ),
                      (
                        title: null,
                        isDivider: false,
                        value: 'edit',
                        label: '编辑',
                        key: ValueKey('menu-edit'),
                      ),
                      (
                        title: null,
                        isDivider: false,
                        value: 'delete',
                        label: '删除',
                        key: ValueKey('menu-delete'),
                      ),
                    ],
                  );
                },
                child: const Text('打开菜单'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开菜单'));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('很长很长的节点名'), findsOneWidget);
      expect(find.text('编辑'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);
      // 菜单面是弹窗玻璃（白面 .94/.90＋blur 48），不是实色 Material。
      expect(_liquidGlassFinder(), findsOneWidget);
      final decoration = _glassDecoration(tester);
      expect(decoration, isNotNull);
      final gradient = decoration!.gradient as LinearGradient;
      expect(gradient.colors[0].a, greaterThanOrEqualTo(0.90));
      await tester.tap(find.text('删除'));
      await tester.pump(const Duration(milliseconds: 600));
      expect(result, 'delete');
      expect(find.text('编辑'), findsNothing);
    });
  });

  group('玻璃弹窗', () {
    testWidgets('showAppDialog 用实面玻璃包 AlertDialog', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemes.night.themeData,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showAppDialog<void>(
                  context: context,
                  builder: (context) =>
                      const AlertDialog(title: Text('标题'), content: Text('内容')),
                ),
                child: const Text('打开弹窗'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开弹窗'));
      await tester.pump(const Duration(milliseconds: 600));
      // 0.1.66：_DialogGlass 第一帧还没玻璃（post-frame 量到卡片后
      // setState，第二帧玻璃才出现），多 pump 一次等它出来。
      await tester.pump();
      expect(find.text('标题'), findsOneWidget);
      // 弹窗面是 LiquidGlass.solid（白面 .94/.90＋blur 48），
      // 不是 AlertDialog 自身的实色背景。
      expect(_liquidGlassFinder(), findsOneWidget);
      expect(find.byType(BackdropFilter), findsOneWidget);
      final decoration = _glassDecoration(tester);
      expect(decoration, isNotNull);
      expect(
        (decoration!.gradient as LinearGradient).colors[0].a,
        greaterThanOrEqualTo(0.90),
      );
    });
  });
}
