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
    test('注册了三十套皮肤（二十三套＋七套液态玻璃主题），默认夜晚，id 不存在回落默认', () {
      expect(AppThemes.all.map((t) => t.id).toList(), [
        'day',
        'night',
        'obsidian-day',
        'obsidian-night',
        'celadon-day',
        'celadon-night',
        'sakura-day',
        'sakura-night',
        'violet-day',
        'violet-night',
        'seasalt-day',
        'seasalt-night',
        'lime-day',
        'lime-night',
        'peach-day',
        'peach-night',
        'lemon-day',
        'lemon-night',
        'moonlight-day',
        'moonlight-night',
        'comet-day',
        'comet-night',
        'glass-day',
        // 0.1.63 七套液态玻璃主题（样图「液态玻璃 UI 样图」）。
        'lake',
        'sunset',
        'deep-night',
        'cloud-white',
        'mist-blue',
        'navy',
        'graphite',
      ]);
      expect(AppThemes.defaultId, 'night');
      expect(AppThemes.byId('night').name, '夜晚');
      expect(AppThemes.byId('nope').id, 'night');
      expect(AppThemes.byId(null).id, 'night');
    });

    test('白天主题 token 是定好的品牌色（墨蓝＋香槟金＋象牙白）', () {
      final t = AppThemes.day.tokens;
      expect(t.deepBlue, const Color(0xFF082E63));
      expect(t.deepBlueLight, const Color(0xFF0B3D84));
      expect(t.gold, const Color(0xFFEEC362));
      expect(t.goldHighlight, const Color(0xFFF4D89A));
      // 0.1.29：白天背景调柔和、调暗（#FAF7F0 → #F3ECDB），色相不变。
      expect(t.background, const Color(0xFFF3ECDB));
      expect(t.secondaryText, const Color(0xFF5C6B7A));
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
    });

    test('夜晚主题 token：墨蓝深底＋香槟金点缀', () {
      expect(AppThemes.night.brightness, Brightness.dark);
      expect(AppThemes.night.tokens.background, const Color(0xFF061B3D));
      expect(AppThemes.night.tokens.gold, const Color(0xFFEEC362));
    });

    test('夜晚 scaffold 底色 #061B3D（同色加深，非纯黑），渐变三色齐全', () {
      final night = AppThemes.night;
      expect(night.themeData.scaffoldBackgroundColor, const Color(0xFF061B3D));
      // 0.1.65 夜晚打磨（只动夜晚）：渐变再压平一档（亮度跨度 2.44×→1.6×，
      // 色相不变、向底色 #061B3D 压缩），底色 #061B3D 不动。
      expect(night.tokens.backgroundGradient, [
        const Color(0xFF0C2142),
        const Color(0xFF122646),
        const Color(0xFF172C4B),
      ]);
      // 白天渐变回归象牙白（0.1.29：两端调柔和、调暗，末端不再是纯白）。
      expect(AppThemes.day.tokens.backgroundGradient, [
        const Color(0xFFF3ECDB),
        const Color(0xFFF9F5EC),
      ]);
    });

    test('cardTheme/dialogTheme 兜底：原生 Card/对话框不露 M3 默认深色面', () {
      final night = AppThemes.night.themeData;
      expect(night.cardTheme.color, Colors.white.withValues(alpha: 0.12));
      expect(night.cardTheme.surfaceTintColor, Colors.transparent);
      expect(night.dialogTheme.backgroundColor, const Color(0xFF082E63));
      final day = AppThemes.day.themeData;
      expect(
        day.cardTheme.color,
        const Color(0xFFF3ECDB).withValues(alpha: 0.6),
      );
      expect(day.dialogTheme.backgroundColor, const Color(0xFFF3ECDB));
    });

    test('主题定义能编出 ThemeData：底色、扩展 token 都在', () {
      final data = AppThemes.day.themeData;
      expect(data.brightness, Brightness.light);
      expect(data.scaffoldBackgroundColor, const Color(0xFFF3ECDB));
      expect(data.extension<AppThemeTokens>(), isNotNull);
      expect(AppThemes.night.themeData.brightness, Brightness.dark);
      // 顶栏刷成墨蓝（不要 M3 默认浅灰蓝 surface），标题与图标走白色。
      expect(data.appBarTheme.backgroundColor, const Color(0xFF082E63));
      expect(data.appBarTheme.foregroundColor, Colors.white);
      expect(
        AppThemes.night.themeData.appBarTheme.backgroundColor,
        const Color(0xFF082E63),
      );
      expect(
        AppThemes.night.themeData.appBarTheme.foregroundColor,
        Colors.white,
      );
    });

    test('新皮肤：四套 × 白天/夜晚的 token 是定好的色值', () {
      // 曜石黑金。
      var t = AppThemes.obsidianDay.tokens;
      expect(t.deepBlue, const Color(0xFF0B0B10));
      expect(t.deepBlueLight, const Color(0xFF1C1C26));
      expect(t.gold, const Color(0xFFD4AF37));
      expect(t.background, const Color(0xFFEFECE4));
      expect(t.powerGradient, [
        const Color(0xFF0B0B10),
        const Color(0xFF2A2A35),
      ]);
      expect(
        AppThemes.obsidianNight.tokens.background,
        const Color(0xFF0C0C1C),
      );
      expect(AppThemes.obsidianNight.brightness, Brightness.dark);
      // 青瓷月白。
      t = AppThemes.celadonDay.tokens;
      expect(t.deepBlue, const Color(0xFF1F5C4D));
      expect(t.deepBlueLight, const Color(0xFF3E8A76));
      expect(t.gold, const Color(0xFFC9A86A));
      expect(t.background, const Color(0xFFE7E4D5));
      expect(t.secondaryText, const Color(0xFF4E6A61));
      expect(AppThemes.celadonNight.tokens.background, const Color(0xFF07231C));
      expect(
        AppThemes.celadonNight.tokens.segmentedSelectedForeground,
        const Color(0xFF07231C),
      );
      // 落樱粉。
      t = AppThemes.sakuraDay.tokens;
      expect(t.deepBlue, const Color(0xFF9E3D5E));
      expect(t.deepBlueLight, const Color(0xFFC96A8C));
      expect(t.gold, const Color(0xFFF0B8C8));
      expect(t.background, const Color(0xFFFFE4E8));
      expect(t.secondaryText, const Color(0xFF7E5F6B));
      expect(AppThemes.sakuraNight.tokens.background, const Color(0xFF240F1B));
      expect(
        AppThemes.sakuraNight.tokens.segmentedSelectedForeground,
        const Color(0xFF240F1B),
      );
      // 星野紫。
      t = AppThemes.violetDay.tokens;
      expect(t.deepBlue, const Color(0xFF4C2A85));
      expect(t.deepBlueLight, const Color(0xFF7B5EA7));
      expect(t.gold, const Color(0xFFEEC362));
      expect(t.background, const Color(0xFFEEEAF7));
      expect(AppThemes.violetNight.tokens.background, const Color(0xFF160B31));
      expect(AppThemes.violetNight.brightness, Brightness.dark);
      // 墨蓝两档原样不动。
      expect(AppThemes.day.tokens.deepBlue, const Color(0xFF082E63));
      expect(AppThemes.night.tokens.background, const Color(0xFF061B3D));
      // 海盐蓝（0.1.14 新增）。
      t = AppThemes.seasaltDay.tokens;
      expect(t.deepBlue, const Color(0xFF256A9E));
      expect(t.deepBlueLight, const Color(0xFF3A90D1));
      expect(t.gold, const Color(0xFF8EC8EA));
      expect(t.background, const Color(0xFFD5E9F9));
      expect(t.secondaryText, const Color(0xFF1B4E75));
      expect(AppThemes.seasaltNight.tokens.background, const Color(0xFF0B2233));
      expect(AppThemes.seasaltNight.tokens.gold, const Color(0xFF8FC3E8));
      expect(
        AppThemes.seasaltNight.tokens.segmentedSelectedForeground,
        const Color(0xFF0B2233),
      );
      // 青柠绿（0.1.14 新增）。
      t = AppThemes.limeDay.tokens;
      expect(t.deepBlue, const Color(0xFF1E7A4E));
      expect(t.deepBlueLight, const Color(0xFF259760));
      expect(t.gold, const Color(0xFF8FD8B4));
      expect(t.background, const Color(0xFFE1F4E8));
      expect(t.secondaryText, const Color(0xFF145134));
      expect(AppThemes.limeNight.tokens.background, const Color(0xFF0B241A));
      expect(AppThemes.limeNight.tokens.gold, const Color(0xFF7ED3B4));
      expect(
        AppThemes.limeNight.tokens.segmentedSelectedForeground,
        const Color(0xFF0B241A),
      );
      // 蜜桃珊瑚（0.1.14 新增）。
      t = AppThemes.peachDay.tokens;
      expect(t.deepBlue, const Color(0xFFB44A30));
      expect(t.deepBlueLight, const Color(0xFFD37159));
      expect(t.gold, const Color(0xFFF6B89A));
      expect(t.background, const Color(0xFFFBEDE5));
      expect(t.secondaryText, const Color(0xFF8C3925));
      expect(AppThemes.peachNight.tokens.background, const Color(0xFF2A140E));
      expect(
        AppThemes.peachNight.tokens.segmentedSelectedForeground,
        const Color(0xFF2A140E),
      );
      // 月昼银（0.1.14 新增，深夜星空系列）。
      t = AppThemes.moonlightDay.tokens;
      expect(t.deepBlue, const Color(0xFF4A5A6A));
      expect(t.deepBlueLight, const Color(0xFF677E94));
      expect(t.gold, const Color(0xFFC8D6E8));
      expect(t.background, const Color(0xFFD3DCE9));
      expect(t.secondaryText, const Color(0xFF35404C));
      expect(
        AppThemes.moonlightNight.tokens.background,
        const Color(0xFF0D1420),
      );
      expect(
        AppThemes.moonlightNight.tokens.segmentedSelectedForeground,
        const Color(0xFF0D1420),
      );
      // 彗星青（0.1.14 新增，深夜星空系列）。
      t = AppThemes.cometDay.tokens;
      expect(t.deepBlue, const Color(0xFF146B7A));
      expect(t.deepBlueLight, const Color(0xFF1EA1B7));
      expect(t.gold, const Color(0xFF7ED8E0));
      expect(t.background, const Color(0xFFC8EDF0));
      expect(t.secondaryText, const Color(0xFF0D454E));
      expect(AppThemes.cometNight.tokens.background, const Color(0xFF07191D));
      expect(
        AppThemes.cometNight.tokens.segmentedSelectedForeground,
        const Color(0xFF07191D),
      );
    });

    test('新皮肤：文字对比度都达标（白天主色字、夜晚点缀字、次要文字、'
        '三段选中、开关白图标）', () {
      const defs = [
        AppThemes.obsidianDay,
        AppThemes.obsidianNight,
        AppThemes.celadonDay,
        AppThemes.celadonNight,
        AppThemes.sakuraDay,
        AppThemes.sakuraNight,
        AppThemes.violetDay,
        AppThemes.violetNight,
        AppThemes.seasaltDay,
        AppThemes.seasaltNight,
        AppThemes.limeDay,
        AppThemes.limeNight,
        AppThemes.peachDay,
        AppThemes.peachNight,
        AppThemes.lemonDay,
        AppThemes.lemonNight,
        AppThemes.moonlightDay,
        AppThemes.moonlightNight,
        AppThemes.cometDay,
        AppThemes.cometNight,
        AppThemes.glassDay,
      ];
      for (final def in defs) {
        final t = def.tokens;
        final bg = t.background;
        // 顶栏：白字在主色上（白天夜晚都走这对）。
        expect(
          _contrast(Colors.white, t.deepBlue),
          greaterThanOrEqualTo(4.5),
          reason: '${def.id} 顶栏白字',
        );
        // 白天主色字在底色上；夜晚点缀字在底色上（主色夜晚只作装饰）。
        if (def.brightness == Brightness.light) {
          expect(
            _contrast(t.deepBlue, bg),
            greaterThanOrEqualTo(4.5),
            reason: '${def.id} 主色字',
          );
        } else {
          expect(
            _contrast(t.gold, bg),
            greaterThanOrEqualTo(4.5),
            reason: '${def.id} 点缀字',
          );
        }
        expect(
          _contrast(t.secondaryText, bg),
          greaterThanOrEqualTo(4.5),
          reason: '${def.id} 次要文字',
        );
        expect(
          _contrast(
            t.segmentedSelectedForeground,
            t.segmentedSelectedBackground,
          ),
          greaterThanOrEqualTo(4.5),
          reason: '${def.id} 三段选中',
        );
        // 开关上的白色信号弧是非文字图形，3:1 即可。
        for (final g in t.powerGradient) {
          expect(
            _contrast(Colors.white, g),
            greaterThanOrEqualTo(3.0),
            reason: '${def.id} 开关图标',
          );
        }
      }
    });

    test('0.1.14：夜晚底色是同色加深加纯，不是中性黑', () {
      // 每套夜晚底色都有色相：RGB 三通道极差 ≥ 10
      //（纯黑/中性灰是 0；曜石最浅的一档是 16）。
      for (final def in AppThemes.all.where(
        (d) => d.brightness == Brightness.dark,
      )) {
        final bg = def.tokens.background;
        final channels = [
          (bg.r * 255).round(),
          (bg.g * 255).round(),
          (bg.b * 255).round(),
        ];
        final spread = channels.reduce(math.max) - channels.reduce(math.min);
        expect(spread, greaterThanOrEqualTo(10), reason: '${def.id} 夜晚底色');
      }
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

    test('新皮肤：ThemeData 能编出来，底色与兜底色跟 token 走', () {
      for (final def in [
        AppThemes.obsidianDay,
        AppThemes.obsidianNight,
        AppThemes.celadonDay,
        AppThemes.celadonNight,
        AppThemes.sakuraDay,
        AppThemes.sakuraNight,
        AppThemes.violetDay,
        AppThemes.violetNight,
        AppThemes.seasaltDay,
        AppThemes.seasaltNight,
        AppThemes.limeDay,
        AppThemes.limeNight,
        AppThemes.peachDay,
        AppThemes.peachNight,
        AppThemes.lemonDay,
        AppThemes.lemonNight,
        AppThemes.moonlightDay,
        AppThemes.moonlightNight,
        AppThemes.cometDay,
        AppThemes.cometNight,
      ]) {
        final data = def.themeData;
        expect(data.brightness, def.brightness);
        expect(data.scaffoldBackgroundColor, def.tokens.background);
        expect(data.extension<AppThemeTokens>(), isNotNull);
        expect(data.appBarTheme.backgroundColor, def.tokens.deepBlue);
        expect(data.appBarTheme.foregroundColor, Colors.white);
        if (def.brightness == Brightness.light) {
          expect(data.dialogTheme.backgroundColor, def.tokens.background);
          expect(
            data.cardTheme.color,
            def.tokens.background.withValues(alpha: 0.6),
          );
        } else {
          expect(data.dialogTheme.backgroundColor, def.tokens.deepBlue);
          expect(data.cardTheme.color, Colors.white.withValues(alpha: 0.12));
        }
      }
    });

    test('ThemeNotifier：新皮肤 id 切换持久化，重建读回', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await container.read(appThemeProvider.notifier).setTheme('sakura-night');
      expect(container.read(appThemeProvider), 'sakura-night');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('app_theme_id'), 'sakura-night');
      final container2 = ProviderContainer();
      addTearDown(container2.dispose);
      for (
        var i = 0;
        i < 50 && container2.read(appThemeProvider) != 'sakura-night';
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(container2.read(appThemeProvider), 'sakura-night');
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

    test('ThemeNotifier：默认夜晚，切换持久化，重建读回夜晚', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(appThemeProvider), 'night');
      // 切到白天并持久化。
      await container.read(appThemeProvider.notifier).setTheme('day');
      expect(container.read(appThemeProvider), 'day');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('app_theme_id'), 'day');
      // 不在注册表里的 id 不接受、不写坏偏好。
      await container.read(appThemeProvider.notifier).setTheme('nope');
      expect(container.read(appThemeProvider), 'day');
      expect(prefs.getString('app_theme_id'), 'day');
      // toggle 切回夜晚。
      await container.read(appThemeProvider.notifier).toggle();
      expect(container.read(appThemeProvider), 'night');
      // 新 notifier 读回持久化的值（异步读偏好，多等几轮）。
      await container.read(appThemeProvider.notifier).setTheme('night');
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
    testWidgets('白天与夜晚都能渲染子内容', (tester) async {
      for (final theme in [AppThemes.day, AppThemes.night]) {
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
          theme: AppThemes.day.themeData,
          home: const Scaffold(body: GlassCard(child: Text('x'))),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(BackdropFilter), findsOneWidget);
    });
  });

  group('玻璃拟物主题（0.1.18 新增，0.1.19 改 token：偏蓝＋通透）', () {
    test('token 是共享 token 文件里的值', () {
      final t = AppThemes.glassDay.tokens;
      expect(t.background, const Color(0xFFDAE7F2));
      expect(t.gold, const Color(0xFF2B7FFF));
      expect(t.deepBlue, const Color(0xFF33475B));
      expect(t.deepBlueLight, const Color(0xFF0F2A4A));
      expect(t.secondaryText, const Color(0xFF55677A));
      expect(t.backgroundGradient, [
        const Color(0xFFDAE7F2),
        const Color(0xFFEBF2F8),
      ]);
      expect(t.surfaceGlass, const Color(0x99E6EEF8));
      // 0.1.20：弹窗表面必须不透明（实色近白横带），卡片仍半透明。
      expect(t.dialogSurface, const Color(0xFFEAF1F8));
      expect(t.dialogSurface!.toARGB32() >> 24, 0xFF);
      expect(AppThemes.byId('glass-day').id, 'glass-day');
    });

    test('玻璃主题的弹窗底色是不透明的 dialogSurface，其他主题仍走原规则', () {
      final glass = AppThemes.glassDay.themeData;
      expect(glass.dialogTheme.backgroundColor, const Color(0xFFEAF1F8));
      // 默认主题没设 dialogSurface：白天仍是实色底色（原规则）。
      final day = AppThemes.day.themeData;
      expect(day.dialogTheme.backgroundColor, const Color(0xFFF3ECDB));
    });

    testWidgets(
      '0.1.62 液态玻璃：两主题都是白面三档渐变＋1px 白边（玻璃圆角 22／默认 16），旧的 token 填充与 2px 描边已撤',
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
        // 液态玻璃白面：三档 .42 / .15 / .08（0.1.64 从 .62/.22/.12 往回收）。
        bool hasLiquidGradient(List<Gradient?> gs) =>
            gs.whereType<LinearGradient>().any(
              (g) =>
                  g.colors.length == 3 &&
                  g.colors[0] == Colors.white.withValues(alpha: 0.42),
            );

        final glassContainers = await pumpCard(AppThemes.glassDay);
        expect(radii(glassContainers), contains(22));
        expect(borderWidths(glassContainers), contains(1));
        expect(borderWidths(glassContainers), isNot(contains(2)));
        expect(
          fills(glassContainers),
          isNot(contains(const Color(0x99E6EEF8))),
        );
        expect(hasLiquidGradient(gradients(glassContainers)), isTrue);

        final dayContainers = await pumpCard(AppThemes.day);
        expect(radii(dayContainers), contains(16));
        expect(radii(dayContainers), isNot(contains(22)));
        expect(borderWidths(dayContainers), contains(1));
        expect(borderWidths(dayContainers), isNot(contains(2)));
        expect(
          fills(dayContainers),
          isNot(contains(const Color(0xFFF3ECDB).withValues(alpha: 0.65))),
        );
        expect(hasLiquidGradient(gradients(dayContainers)), isTrue);
      },
    );
  });

  group('呼吸电源开关', () {
    // 0.1.62：呼吸常驻循环，pumpAndSettle 永远等不到 settle，
    // 本组一律用 pump(Duration) 定步进。
    testWidgets('关态：点一下回调、不写死电源图标、显示 PNG Logo', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemes.day.themeData,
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
        matching: find.byWidgetPredicate(
          (w) => w is Image && w.image is AssetImage,
        ),
      );
      expect(imageFinder, findsNWidgets(8));
      final assetNames = tester
          .widgetList<Image>(imageFinder)
          .map((w) => (w.image as AssetImage).assetName)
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
      // 关态（待机色层可见）：弧线深蓝、侧脸深金。
      final arcFinder = find.descendant(
        of: iconFinder,
        matching: find.byWidgetPredicate(
          (w) => w is Image && w.color == const Color(0xFF082E63),
        ),
      );
      expect(arcFinder, findsWidgets);
      expect(
        find.descendant(
          of: iconFinder,
          matching: find.byWidgetPredicate(
            (w) => w is Image && w.color == const Color(0xFF9C7C14),
          ),
        ),
        findsWidgets,
      );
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
          theme: AppThemes.day.themeData,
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
          theme: AppThemes.day.themeData,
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
      // 盘面是液态玻璃（不再是深蓝渐变 AnimatedContainer）。
      expect(find.byType(LiquidGlass), findsOneWidget);
      expect(find.byType(AnimatedContainer), findsNothing);
      // 开态图标两色都变金色（浅色用深金）：开态层 4 张图全是深金。
      final onIcon = find.byWidgetPredicate(
        (w) => w is PowerButtonIcon && w.isOn,
      );
      expect(onIcon, findsOneWidget);
      final onImages = find.descendant(
        of: onIcon,
        matching: find.byWidgetPredicate(
          (w) => w is Image && w.image is AssetImage,
        ),
      );
      expect(onImages, findsNWidgets(4));
      for (final image in tester.widgetList<Image>(onImages)) {
        expect(image.color, const Color(0xFF9C7C14));
      }
      // 两圈呼吸光圈常驻（内圈 1.5px、外圈 1px 描边）。
      expect(find.byType(Opacity), findsWidgets);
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
        matching: find.byWidgetPredicate(
          (w) => w is Image && w.image is AssetImage,
        ),
      );
      expect(logoImages, findsNWidgets(4));
      expect(
        tester
            .widgetList<Image>(logoImages)
            .map((w) => (w.image as AssetImage).assetName)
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
