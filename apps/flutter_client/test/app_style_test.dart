// 风格基础：主题注册表、毛玻璃卡片、呼吸电源开关、平滑转场。
//
// 不碰真机与真偏好文件：SharedPreferences 用 mock；
// 呼吸动画只在“开”时转，关态下 pumpAndSettle 不会被无限动画卡住，
// 开态测试用手动 pump。
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zhexuexi_client/core/app_motion.dart';
import 'package:zhexuexi_client/core/app_theme.dart';
import 'package:zhexuexi_client/core/app_tokens.dart';
import 'package:zhexuexi_client/services/theme_notifier.dart';
import 'package:zhexuexi_client/widgets/glass_card.dart';
import 'package:zhexuexi_client/widgets/liquid_glass.dart';
import 'package:zhexuexi_client/widgets/power_button.dart';

/// 0.1.94 cacheWidth 后 Image.image 是 ResizeImage 包 AssetImage，
/// 取 asset 名先解包。
String? _assetNameOf(Image image) {
  final provider = image.image;
  final inner = provider is ResizeImage ? provider.imageProvider : provider;
  return inner is AssetImage ? inner.assetName : null;
}

bool _isAssetImage(Widget w) => w is Image && _assetNameOf(w) != null;

/// WCAG 相对亮度（0–1）。
double _relativeLuminance(Color c) {
  double channel(double v) =>
      v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b);
}

/// WCAG 对比度（1–21）；正文 4.5:1、非文字图形 3:1。
double _contrast(Color a, Color b) {
  final la = _relativeLuminance(a);
  final lb = _relativeLuminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

void main() {
  group('主题注册表', () {
    test('0.1.73：暗十亮十共二十套配色，默认墨蓝，id 不存在回落默认', () {
      expect(AppThemes.all.map((t) => t.id).toList(), [
        'night',
        'ink-green',
        'graphite',
        'crimson',
        'ice-blue',
        'cyan',
        'sakura',
        'rose',
        'mint',
        'milk-tea',
        'cloud-white',
        'mist-blue',
        'celadon',
        'silver-gray',
        'peach-pink',
        'oat',
        'mint-white',
        'goose-yellow',
        'wisteria',
        'coral',
      ]);
      expect(AppThemes.all.first.name, '墨蓝');
      expect(AppThemes.defaultId, 'night');
      expect(AppThemes.byId('night').name, '墨蓝');
      expect(AppThemes.byId('rose').name, '玫粉');
      expect(AppThemes.byId('peach-pink').name, '桃粉');
      expect(AppThemes.byId('peach-pink').brightness, Brightness.light);
      expect(AppThemes.byId('nope').id, 'night');
      expect(AppThemes.byId(null).id, 'night');
      // 已删的旧主题 id 一律落回墨蓝，不出现找不到主题的空白／报错。
      for (final oldId in ['day', 'lake', 'sunset', 'glass-day']) {
        expect(AppThemes.byId(oldId).id, 'night', reason: '旧 id $oldId');
      }
    });

    test('墨蓝主题 token：墨蓝深底＋香槟金点缀（品牌色）', () {
      final t = AppThemes.night.tokens;
      expect(t.deepBlue, const Color(0xFF082E63));
      expect(t.deepBlueLight, const Color(0xFF0B3D84));
      expect(t.gold, const Color(0xFFEEC362));
      expect(t.goldHighlight, const Color(0xFFF4D89A));
      expect(t.background, const Color(0xFF061B3D));
      expect(t.secondaryText, const Color(0xFFA6B8C9));
      expect(t.powerGradient, [
        const Color(0xFF082E63),
        const Color(0xFF0B3D84),
      ]);
      // 没有紫色/粉色渐变。
      expect(
        t.powerGradient.any(
          (c) => c == const Color(0xFF8B5CF6) || c == const Color(0xFF3B82F6),
        ),
        isFalse,
      );
      expect(AppThemes.night.brightness, Brightness.dark);
    });

    test('墨蓝 scaffold 底色 #061B3D（同色加深，非纯黑），渐变三色齐全', () {
      final night = AppThemes.night;
      expect(night.themeData.scaffoldBackgroundColor, const Color(0xFF061B3D));
      // 0.1.65 夜晚打磨（只动夜晚）：渐变再压平一档（亮度跨度 2.44×→1.6×，
      // 色相不变、向底色 #061B3D 压缩），底色 #061B3D 不动。
      expect(night.tokens.backgroundGradient, [
        const Color(0xFF0C2142),
        const Color(0xFF122646),
        const Color(0xFF172C4B),
      ]);
    });

    test('cardTheme/dialogTheme 兜底：原生 Card/对话框不露 M3 默认深色面', () {
      final night = AppThemes.night.themeData;
      expect(night.cardTheme.color, Colors.white.withValues(alpha: 0.06));
      // 亮色 cardTheme 不动（0.1.95）：云白走底色 60%。
      expect(
        AppThemes.cloudWhite.themeData.cardTheme.color,
        AppThemes.cloudWhite.tokens.background.withValues(alpha: 0.6),
      );
      expect(night.cardTheme.surfaceTintColor, Colors.transparent);
      expect(night.dialogTheme.backgroundColor, const Color(0xFF082E63));
    });

    test('主题定义能编出 ThemeData：底色、扩展 token 都在', () {
      final data = AppThemes.night.themeData;
      expect(data.brightness, Brightness.dark);
      expect(data.scaffoldBackgroundColor, const Color(0xFF061B3D));
      expect(data.extension<AppThemeTokens>(), isNotNull);
      // 顶栏刷成墨蓝（不要 M3 默认浅灰蓝 surface），标题与图标走白色。
      expect(data.appBarTheme.backgroundColor, const Color(0xFF082E63));
      expect(data.appBarTheme.foregroundColor, Colors.white);
    });

    test('墨蓝：文字对比度都达标（点缀字、次要文字、三段选中、开关白图标）', () {
      final def = AppThemes.night;
      final t = def.tokens;
      final bg = t.background;
      // 顶栏：白字在主色上。
      expect(_contrast(Colors.white, t.deepBlue), greaterThanOrEqualTo(4.5));
      // 夜晚点缀字在底色上（主色夜晚只作装饰）。
      expect(_contrast(t.gold, bg), greaterThanOrEqualTo(4.5));
      expect(_contrast(t.secondaryText, bg), greaterThanOrEqualTo(4.5));
      expect(
        _contrast(t.segmentedSelectedForeground, t.segmentedSelectedBackground),
        greaterThanOrEqualTo(4.5),
      );
      // 开关上的白色信号弧是非文字图形，3:1 即可。
      for (final g in t.powerGradient) {
        expect(_contrast(Colors.white, g), greaterThanOrEqualTo(3.0));
      }
    });

    test('0.1.14：夜晚底色是同色加深加纯，不是中性黑', () {
      // 墨蓝夜晚底色有色相：RGB 三通道极差 ≥ 10（纯黑/中性灰是 0）。
      final bg = AppThemes.night.tokens.background;
      final channels = [
        (bg.r * 255).round(),
        (bg.g * 255).round(),
        (bg.b * 255).round(),
      ];
      final spread = channels.reduce(math.max) - channels.reduce(math.min);
      expect(spread, greaterThanOrEqualTo(10));
    });

    test('0.1.14：墨蓝夜晚文字对比度（金、次要、三段选中）都达标', () {
      // 0.1.13 的对比度机查只覆盖四套新皮肤；墨蓝夜晚底色 0.1.14
      // 改成同色加深 #061B3D，这里补上它的三组文字对比度。
      final t = AppThemes.night.tokens;
      final bg = t.background;
      expect(
        _contrast(t.gold, bg),
        greaterThanOrEqualTo(4.5),
        reason: '墨蓝夜晚点缀字',
      );
      expect(
        _contrast(t.secondaryText, bg),
        greaterThanOrEqualTo(4.5),
        reason: '墨蓝夜晚次要文字',
      );
      expect(
        _contrast(t.segmentedSelectedForeground, t.segmentedSelectedBackground),
        greaterThanOrEqualTo(4.5),
        reason: '墨蓝夜晚三段选中',
      );
    });

    test('0.1.65 夜晚打磨：次要文字在玻璃面上仍读得清，渐变压平', () {
      final t = AppThemes.night.tokens;
      // 玻璃面：白 .10 盖在渐变三档上（RefractiveGlass 非 solid 面的顶部
      // tint）。六格小字（bodySmall＝次要文字）就贴在这层玻璃上：旧值
      // #8A9BAE 在最亮一档的玻璃面上只有 3.36:1；新值 #A6B8C9 最差 5.08:1。
      Color overlayWhite(Color bg, double alpha) {
        int blend(double fg, double bg) =>
            (fg * alpha + bg * (1 - alpha)).round();
        return Color.fromARGB(
          0xFF,
          blend(255, bg.r * 255),
          blend(255, bg.g * 255),
          blend(255, bg.b * 255),
        );
      }

      for (final g in t.backgroundGradient) {
        final face = overlayWhite(g, 0.10);
        expect(
          _contrast(t.secondaryText, face),
          greaterThanOrEqualTo(4.5),
          reason: '次要文字 on 玻璃面 $g',
        );
        expect(
          _contrast(Colors.white, face),
          greaterThanOrEqualTo(4.5),
          reason: '白字 on 玻璃面 $g',
        );
      }
      // 渐变压平：首尾亮度比 2.44×→1.6×（苹果式近乎纯色的深底），留 0.1 裕量。
      final first = _relativeLuminance(t.backgroundGradient.first);
      final last = _relativeLuminance(t.backgroundGradient.last);
      expect(last / first, lessThanOrEqualTo(1.7));
    });

    test('墨蓝：ThemeData 能编出来，底色与兜底色跟 token 走', () {
      final def = AppThemes.night;
      final data = def.themeData;
      expect(data.brightness, def.brightness);
      expect(data.scaffoldBackgroundColor, def.tokens.background);
      expect(data.extension<AppThemeTokens>(), isNotNull);
      expect(data.appBarTheme.backgroundColor, def.tokens.deepBlue);
      expect(data.appBarTheme.foregroundColor, Colors.white);
      expect(data.dialogTheme.backgroundColor, def.tokens.deepBlue);
      expect(data.cardTheme.color, Colors.white.withValues(alpha: 0.06));
    });

    test('ThemeNotifier：墨蓝 id 切换持久化，重建读回', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await container.read(appThemeProvider.notifier).setTheme('night');
      expect(container.read(appThemeProvider), 'night');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('app_theme_id'), 'night');
      final container2 = ProviderContainer();
      addTearDown(container2.dispose);
      for (
        var i = 0;
        i < 50 && container2.read(appThemeProvider) != 'night';
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(container2.read(appThemeProvider), 'night');
    });

    test('AppTokens.latencyOkColor：白天夜晚各一支绿，两处共用', () {
      expect(
        AppTokens.latencyOkColor(Brightness.light),
        const Color(0xFF157347),
      );
      expect(
        AppTokens.latencyOkColor(Brightness.dark),
        const Color(0xFF4ADE80),
      );
    });

    test('ThemeNotifier：默认墨蓝，切换持久化，重建读回墨蓝', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(appThemeProvider), 'night');
      // 切到墨蓝并持久化。
      await container.read(appThemeProvider.notifier).setTheme('night');
      expect(container.read(appThemeProvider), 'night');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('app_theme_id'), 'night');
      // 不在注册表里的 id 不接受、不写坏偏好（包括已删的旧主题 id）。
      await container.read(appThemeProvider.notifier).setTheme('nope');
      expect(container.read(appThemeProvider), 'night');
      expect(prefs.getString('app_theme_id'), 'night');
      await container.read(appThemeProvider.notifier).setTheme('day');
      expect(container.read(appThemeProvider), 'night');
      expect(prefs.getString('app_theme_id'), 'night');
      // 新 notifier 读回持久化的值（异步读偏好，多等几轮）。
      final container2 = ProviderContainer();
      addTearDown(container2.dispose);
      for (
        var i = 0;
        i < 50 && container2.read(appThemeProvider) != 'night';
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(container2.read(appThemeProvider), 'night');
    });
  });

  group('毛玻璃卡片', () {
    testWidgets('墨蓝能渲染子内容', (tester) async {
      for (final theme in [AppThemes.night]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme.themeData,
            home: const Scaffold(
              body: GlassBackground(child: GlassCard(child: Text('卡片内容'))),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('卡片内容'), findsOneWidget);
      }
    });

    testWidgets('卡片用 BackdropFilter 做背景模糊', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemes.night.themeData,
          home: const Scaffold(body: GlassCard(child: Text('x'))),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(BackdropFilter), findsOneWidget);
    });
  });

  group('液态玻璃面（0.1.62 液态玻璃：白面三档渐变＋1px 白边，圆角 16 默认）', () {
    testWidgets(
      '0.1.62 液态玻璃：墨蓝是白面三档渐变＋1px 白边（玻璃圆角 16 默认），旧的 token 填充与 2px 描边已撤',
      (tester) async {
        Future<List<Container>> pumpCard(AppThemeDefinition theme) async {
          await tester.pumpWidget(
            MaterialApp(
              theme: theme.themeData,
              home: const Scaffold(body: GlassCard(child: Text('x'))),
            ),
          );
          await tester.pumpAndSettle();
          return tester.widgetList<Container>(find.byType(Container)).toList();
        }

        List<double> radii(List<Container> containers) => containers
            .map((c) => c.decoration)
            .whereType<BoxDecoration>()
            .map((d) => d.borderRadius)
            .whereType<BorderRadius>()
            .map((r) => r.topLeft.x)
            .toList();
        List<Color?> fills(List<Container> containers) => containers
            .map((c) => c.decoration)
            .whereType<BoxDecoration>()
            .map((d) => d.color)
            .toList();
        List<double> borderWidths(List<Container> containers) => containers
            .map((c) => c.decoration)
            .whereType<BoxDecoration>()
            .map((d) => d.border)
            .whereType<Border>()
            .map((b) => b.top.width)
            .toList();
        List<Gradient?> gradients(List<Container> containers) => containers
            .map((c) => c.decoration)
            .whereType<BoxDecoration>()
            .map((d) => d.gradient)
            .toList();
        // 液态玻璃暗色白面：三档 .18 / .08 / .04（0.1.95 降强）。
        bool hasLiquidGradient(List<Gradient?> gs) =>
            gs.whereType<LinearGradient>().any(
              (g) =>
                  g.colors.length == 3 &&
                  g.colors[0] == Colors.white.withValues(alpha: 0.18),
            );

        final nightContainers = await pumpCard(AppThemes.night);
        // 墨蓝不设 cardRadius，走默认 16（0.1.62 的 22 是玻璃拟物主题的值）。
        expect(radii(nightContainers), contains(16));
        expect(radii(nightContainers), isNot(contains(22)));
        expect(borderWidths(nightContainers), contains(1));
        expect(borderWidths(nightContainers), isNot(contains(2)));
        expect(
          fills(nightContainers),
          isNot(contains(const Color(0x99E6EEF8))),
        );
        expect(hasLiquidGradient(gradients(nightContainers)), isTrue);
      },
    );
  });

  group('呼吸电源开关', () {
    // 0.1.74：动态只在开时——关态静止可以 settle，开态呼吸循环
    // 仍用 pump(Duration) 定步进。
    testWidgets('关态：点一下回调、不写死电源图标、显示 PNG Logo', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemes.night.themeData,
          home: Scaffold(
            body: BreathingPowerButton(
              isOn: false,
              enabled: true,
              onPressed: () => taps++,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      // 没有传统电源图标。
      expect(find.byIcon(Icons.power), findsNothing);
      expect(find.byIcon(Icons.power_settings_new), findsNothing);
      // 中心是 PNG Logo（0.1.63 起恢复真实 Logo 图，不再是线稿标记）。
      // 按钮内部待机色／金色两层图标叠加，所以 PowerButtonIcon 有 2 个。
      final iconFinder = find.byType(PowerButtonIcon);
      expect(iconFinder, findsNWidgets(2));
      // 两层各 4 张图（底图＋三道弧），共 8 张 Image＋AssetImage。
      final imageFinder = find.descendant(
        of: iconFinder,
        matching: find.byWidgetPredicate(_isAssetImage),
      );
      expect(imageFinder, findsNWidgets(8));
      final assetNames = tester
          .widgetList<Image>(imageFinder)
          .map((w) => _assetNameOf(w)!)
          .toSet();
      expect(assetNames, {
        'assets/logo/logo_no_arcs.png',
        'assets/logo/logo_arc_0.png',
        'assets/logo/logo_arc_1.png',
        'assets/logo/logo_arc_2.png',
      });
      // Logo 是图片层，没有任何手绘 CustomPaint。
      expect(
        find.descendant(of: iconFinder, matching: find.byType(CustomPaint)),
        findsNothing,
      );
      // 关态全置灰（0.1.74）：两层 Logo 都不染色（color 为 null，
      // 资产原金经去色矩阵变灰），不再有冰白弧/主题色。
      final arcFinder = find.descendant(
        of: iconFinder,
        matching: find.byWidgetPredicate(
          (w) =>
              w is Image &&
              _assetNameOf(w) != null &&
              _assetNameOf(w)!.contains('logo_arc'),
        ),
      );
      expect(arcFinder, findsWidgets);
      for (final image in tester.widgetList<Image>(imageFinder)) {
        expect(image.color, isNull);
      }
      // 关态弧层包在 Opacity(0.25) 里（压暗）。
      expect(
        find.ancestor(
          of: arcFinder,
          matching: find.byWidgetPredicate(
            (w) => w is Opacity && w.opacity == 0.25,
          ),
        ),
        findsWidgets,
      );
      await tester.tap(find.byType(BreathingPowerButton));
      await tester.pump(const Duration(milliseconds: 500));
      expect(taps, 1);
    });

    testWidgets('关态：不可点时点了没反应', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemes.night.themeData,
          home: Scaffold(
            body: BreathingPowerButton(
              isOn: false,
              enabled: false,
              onPressed: () => taps++,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.byType(BreathingPowerButton));
      await tester.pump(const Duration(milliseconds: 500));
      expect(taps, 0);
    });

    testWidgets('开态：玻璃盘＋金色 PNG Logo＋两圈呼吸光圈（不用 pumpAndSettle，呼吸动画在转）', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemes.night.themeData,
          home: Scaffold(
            body: BreathingPowerButton(
              isOn: true,
              enabled: true,
              onPressed: () {},
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      // 盘面是液态玻璃（不再是深蓝渐变容器）；AnimatedContainer
      // 只有两圈光圈（0.1.74 边框色平滑过渡用）。
      expect(find.byType(LiquidGlass), findsOneWidget);
      expect(find.byType(AnimatedContainer), findsNWidgets(2));
      // 开态 Logo 全原金不染色（0.1.74）：开态层 4 张图 color 全 null。
      final onIcon = find.byWidgetPredicate(
        (w) => w is PowerButtonIcon && w.isOn,
      );
      expect(onIcon, findsOneWidget);
      final onImages = find.descendant(
        of: onIcon,
        matching: find.byWidgetPredicate(_isAssetImage),
      );
      expect(onImages, findsNWidgets(4));
      for (final image in tester.widgetList<Image>(onImages)) {
        expect(image.color, isNull);
      }
      // 两圈呼吸光圈（内圈 1.5px、外圈 1px 描边），开态金圈动态。
      expect(find.byType(Opacity), findsWidgets);
    });

    // 0.1.74 状态语言：外圈动态只在开时。关态静止（光圈 opacity
    // 恒定、能 settle），开态呼吸（opacity 随时间变），连接中脉冲，
    // 开→关顺滑收尾后静止。
    List<double> ringOpacities(WidgetTester tester) => tester
        .widgetList<Opacity>(
          find.descendant(
            of: find.byType(BreathingPowerButton),
            matching: find.byType(Opacity),
          ),
        )
        .map((w) => w.opacity)
        .toList();

    Widget button({required bool isOn, required bool enabled}) => MaterialApp(
      theme: AppThemes.night.themeData,
      home: Scaffold(
        body: BreathingPowerButton(
          isOn: isOn,
          enabled: enabled,
          onPressed: () {},
        ),
      ),
    );

    testWidgets('关态外圈静止：opacity 恒定且能 settle', (tester) async {
      await tester.pumpWidget(button(isOn: false, enabled: true));
      await tester.pumpAndSettle();
      final first = ringOpacities(tester);
      await tester.pump(const Duration(seconds: 3));
      expect(ringOpacities(tester), first);
    });

    testWidgets('开态外圈动态：opacity 随呼吸变化', (tester) async {
      await tester.pumpWidget(button(isOn: true, enabled: true));
      await tester.pump(const Duration(milliseconds: 300));
      final first = ringOpacities(tester);
      await tester.pump(const Duration(milliseconds: 600));
      expect(ringOpacities(tester), isNot(first));
    });

    testWidgets('连接中外圈脉冲动态', (tester) async {
      await tester.pumpWidget(button(isOn: false, enabled: false));
      await tester.pump(const Duration(milliseconds: 250));
      final first = ringOpacities(tester);
      await tester.pump(const Duration(milliseconds: 250));
      expect(ringOpacities(tester), isNot(first));
    });

    testWidgets('开→关顺滑收尾后静止', (tester) async {
      await tester.pumpWidget(button(isOn: true, enabled: true));
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpWidget(button(isOn: false, enabled: true));
      // 收尾 600ms＋交叉淡入淡出 250ms 内完成，之后能 settle。
      await tester.pumpAndSettle();
      final first = ringOpacities(tester);
      await tester.pump(const Duration(seconds: 3));
      expect(ringOpacities(tester), first);
    });

    testWidgets('PowerButtonIcon：传图标就用图标，不传显示 PNG Logo', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                const PowerButtonIcon(color: Colors.white),
                const PowerButtonIcon(
                  icon: Icons.bolt_outlined,
                  color: Colors.white,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.bolt_outlined), findsOneWidget);
      // 不传图标的那一个显示 PNG Logo（底图＋三道弧，共 4 张图）。
      final logoIcon = find.byWidgetPredicate(
        (w) => w is PowerButtonIcon && w.icon == null,
      );
      expect(logoIcon, findsOneWidget);
      final logoImages = find.descendant(
        of: logoIcon,
        matching: find.byWidgetPredicate(_isAssetImage),
      );
      expect(logoImages, findsNWidgets(4));
      expect(
        tester
            .widgetList<Image>(logoImages)
            .map((w) => _assetNameOf(w)!)
            .toSet(),
        {
          'assets/logo/logo_no_arcs.png',
          'assets/logo/logo_arc_0.png',
          'assets/logo/logo_arc_1.png',
          'assets/logo/logo_arc_2.png',
        },
      );
      expect(
        find.descendant(of: logoIcon, matching: find.byType(CustomPaint)),
        findsNothing,
      );
    });
  });

  group('平滑转场', () {
    test('fadeSlideRoute：淡入滑动，时长统一 300ms', () {
      final route = fadeSlideRoute((_) => const Text('x'));
      expect(route.transitionDuration, const Duration(milliseconds: 300));
      expect(
        route.reverseTransitionDuration,
        const Duration(milliseconds: 300),
      );
      expect(AppMotion.page, const Duration(milliseconds: 300));
      expect(AppMotion.press, const Duration(milliseconds: 200));
      expect(AppMotion.list, const Duration(milliseconds: 250));
      expect(AppMotion.state, const Duration(milliseconds: 250));
    });
  });
}
