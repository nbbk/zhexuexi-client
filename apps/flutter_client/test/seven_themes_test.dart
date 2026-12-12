// 二十套主题注册表测试（0.1.71 暗色十套＋0.1.73 亮色十套，
// 用户看样图/样机逐套批准）。
//
// 历史：0.1.63 七套主题 → 0.1.69 只留墨蓝一个（原“夜晚”改名，
// id 仍是 'night'）打磨 → 0.1.71 共十套深色配色 → 0.1.73 再加
// 十套亮色配色（浅底＋深色文字；不做白天/夜晚模式，一个主题
// 就是一种颜色，主题只改配色）。文件名沿用 seven_themes_test
// （0.1.63 建的），内容按二十套现状。
// 设置页弹窗切换的 widget 覆盖在 test/settings_page_test.dart。
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zhexuexi_client/core/app_theme.dart';
import 'package:zhexuexi_client/services/theme_notifier.dart';

/// WCAG 相对亮度（0–1），与 app_style_test 同款。
double _relativeLuminance(Color c) {
  double channel(double v) =>
      v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b);
}

/// WCAG 对比度（1–21）；正文 4.5:1。
double _contrast(Color a, Color b) {
  final la = _relativeLuminance(a);
  final lb = _relativeLuminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

void main() {
  group('二十套主题注册表（0.1.71 暗十＋0.1.73 亮十）', () {
    test('共 20 套，顺序与 id 钉死，默认仍是墨蓝 night，暗十在前亮十在后', () {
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
      expect(AppThemes.all.map((t) => t.name).toList(), [
        '墨蓝',
        '墨绿',
        '石墨',
        '绛红',
        '冰蓝',
        '青色',
        '樱粉',
        '玫粉',
        '薄荷',
        '奶茶',
        '云白',
        '雾蓝',
        '青瓷',
        '银灰',
        '桃粉',
        '燕麦',
        '薄荷白',
        '鹅黄',
        '紫藤',
        '珊瑚',
      ]);
      // id 唯一。
      expect(AppThemes.all.map((t) => t.id).toSet().length, 20);
      expect(AppThemes.defaultId, 'night');
      expect(AppThemes.all.first.id, 'night');
      for (final theme in AppThemes.all.take(10)) {
        expect(theme.brightness, Brightness.dark, reason: theme.id);
      }
      for (final theme in AppThemes.all.skip(10)) {
        expect(theme.brightness, Brightness.light, reason: theme.id);
      }
    });

    test('byId：二十套都能取到；null、未知 id、已删旧 id 平滑落回墨蓝', () {
      for (final theme in AppThemes.all) {
        expect(AppThemes.byId(theme.id).id, theme.id);
      }
      expect(AppThemes.byId(null).id, 'night');
      expect(AppThemes.byId('no-such-theme').id, 'night');
      // 已删的旧主题（白天、0.1.63 七套里的旧 id 等）：存了它们的
      // 偏好也不能出现找不到主题的空白／报错，一律落回墨蓝。
      // 注意 graphite 是 0.1.71 新主题 id、cloud-white/mist-blue
      // 是 0.1.73 亮色主题 id（旧白天档同名 id 存量设备会落到
      // 同名亮色主题），不在此列。
      for (final oldId in [
        'day',
        'lake',
        'sunset',
        'deep-night',
        'navy',
        'obsidian-day',
        'glass-day',
      ]) {
        expect(AppThemes.byId(oldId).id, 'night', reason: '旧 id $oldId');
      }
    });

    test('每套派生规则一致：渐变 3/2/2、选中态与开关渐变按主色点缀派生、'
        '玻璃可选字段全留空（只换颜色不换质感）', () {
      for (final theme in AppThemes.all) {
        final t = theme.tokens;
        expect(t.backgroundGradient.length, 3, reason: theme.id);
        expect(t.powerGradient, [t.deepBlue, t.deepBlueLight],
            reason: theme.id);
        // 关态灰不跟主题走，二十套相同。
        expect(t.powerOffGradient, [
          const Color(0xFF9CA3AF),
          const Color(0xFF6B7280),
        ], reason: theme.id);
        expect(t.segmentedSelectedBackground, t.gold, reason: theme.id);
        // 选中字：暗色主色字压点缀底；亮色点缀已压深、衬白字。
        expect(
          t.segmentedSelectedForeground,
          theme.brightness == Brightness.dark ? t.deepBlue : Colors.white,
          reason: theme.id,
        );
        // 主文字：暗色白（默认值，零改动）；亮色带色调深墨。
        if (theme.brightness == Brightness.dark) {
          expect(t.primaryText, Colors.white, reason: theme.id);
        } else {
          expect(_relativeLuminance(t.primaryText), lessThan(0.05),
              reason: theme.id);
        }
        // 玻璃质感二十套共享回落，不给覆盖值。
        expect(t.surfaceGlass, isNull, reason: theme.id);
        expect(t.dialogSurface, isNull, reason: theme.id);
        expect(t.cardRadius, isNull, reason: theme.id);
        expect(t.cardBorderWidth, isNull, reason: theme.id);
        expect(t.glassBarStops, isNull, reason: theme.id);
        expect(t.glassSolidStops, isNull, reason: theme.id);
      }
    });

    test('Logo 染色：暗色九套脸=点缀、弧=点缀高光，墨蓝留空走回落；'
        '亮色十套主色盘上反白（脸=弧，云白保留品牌金）', () {
      expect(AppThemes.night.tokens.logoFace, isNull);
      expect(AppThemes.night.tokens.logoArc, isNull);
      for (final theme in AppThemes.all.skip(1).take(9)) {
        expect(theme.tokens.logoFace, theme.tokens.gold, reason: theme.id);
        expect(theme.tokens.logoArc, theme.tokens.goldHighlight,
            reason: theme.id);
      }
      for (final theme in AppThemes.all.skip(10)) {
        expect(theme.tokens.logoFace, isNotNull, reason: theme.id);
        expect(theme.tokens.logoArc, isNotNull, reason: theme.id);
        // 反白色是浅色（主色圆盘上看得清）。
        expect(_relativeLuminance(theme.tokens.logoFace!), greaterThan(0.5),
            reason: theme.id);
        if (theme.id != 'cloud-white') {
          expect(theme.tokens.logoFace, theme.tokens.logoArc,
              reason: theme.id);
        }
      }
      final cloud = AppThemes.byId('cloud-white');
      expect(cloud.tokens.logoFace, const Color(0xFFEEC362));
      expect(cloud.tokens.logoArc, const Color(0xFFF4D89A));
    });

    test('对比度：暗色十套文字类全部 ≥4.5:1（次要/底、次要/玻璃面、'
        '点缀/底、选中字/选中底、白字/主色）', () {
      for (final theme in AppThemes.all.take(10)) {
        final t = theme.tokens;
        // 玻璃面近似：白 10% 叠底色（六格小字贴的这层）。
        final glass = Color.alphaBlend(
          Colors.white.withValues(alpha: 0.10),
          t.background,
        );
        expect(_contrast(t.secondaryText, t.background),
            greaterThanOrEqualTo(4.5),
            reason: '${theme.id} 次要/底');
        expect(_contrast(t.secondaryText, glass),
            greaterThanOrEqualTo(4.5),
            reason: '${theme.id} 次要/玻璃');
        expect(_contrast(t.gold, t.background), greaterThanOrEqualTo(4.5),
            reason: '${theme.id} 点缀/底');
        expect(
          _contrast(
            t.segmentedSelectedForeground,
            t.segmentedSelectedBackground,
          ),
          greaterThanOrEqualTo(4.5),
          reason: '${theme.id} 选中字/选中底',
        );
        expect(_contrast(Colors.white, t.deepBlue),
            greaterThanOrEqualTo(4.5),
            reason: '${theme.id} 白字/主色');
      }
    });

    test('对比度：亮色十套文字类全部 ≥4.5:1（主文字/底、主文字/卡面、'
        '次要/底、次要/卡面、点缀/底、点缀/卡面、白字/主色、选中字/选中底）', () {
      for (final theme in AppThemes.all.skip(10)) {
        final t = theme.tokens;
        // 卡面近似：白玻璃面（折射亮色档顶 .55）叠底色；再叠渐变
        // 最深一档 g3 是最差情况（卡片压在渐变下部时）。
        final card = Color.alphaBlend(
          Colors.white.withValues(alpha: 0.55),
          t.background,
        );
        final cardOnG3 = Color.alphaBlend(
          Colors.white.withValues(alpha: 0.55),
          t.backgroundGradient[2],
        );
        expect(_contrast(t.primaryText, t.background),
            greaterThanOrEqualTo(4.5),
            reason: '${theme.id} 主文字/底');
        expect(_contrast(t.primaryText, card), greaterThanOrEqualTo(4.5),
            reason: '${theme.id} 主文字/卡面');
        expect(_contrast(t.secondaryText, t.background),
            greaterThanOrEqualTo(4.5),
            reason: '${theme.id} 次要/底');
        expect(_contrast(t.secondaryText, card), greaterThanOrEqualTo(4.5),
            reason: '${theme.id} 次要/卡面');
        expect(_contrast(t.secondaryText, cardOnG3),
            greaterThanOrEqualTo(4.5),
            reason: '${theme.id} 次要/卡面叠渐变深档');
        expect(_contrast(t.gold, t.background), greaterThanOrEqualTo(4.5),
            reason: '${theme.id} 点缀/底');
        expect(_contrast(t.gold, card), greaterThanOrEqualTo(4.5),
            reason: '${theme.id} 点缀/卡面');
        expect(_contrast(Colors.white, t.deepBlue),
            greaterThanOrEqualTo(4.5),
            reason: '${theme.id} 白字/主色');
        expect(
          _contrast(
            t.segmentedSelectedForeground,
            t.segmentedSelectedBackground,
          ),
          greaterThanOrEqualTo(4.5),
          reason: '${theme.id} 选中字/选中底',
        );
      }
    });

    test('亮色两处样机值微调钉死：云白点缀 #86680F、鹅黄主色 #8F6F18', () {
      expect(AppThemes.byId('cloud-white').tokens.gold,
          const Color(0xFF86680F));
      expect(AppThemes.byId('goose-yellow').tokens.deepBlue,
          const Color(0xFF8F6F18));
    });

    test('墨蓝 token 一字不动：底色与渐变是 0.1.65 打磨后的夜晚值', () {
      final t = AppThemes.night.tokens;
      expect(t.background, const Color(0xFF061B3D));
      expect(t.backgroundGradient, [
        const Color(0xFF0C2142),
        const Color(0xFF122646),
        const Color(0xFF172C4B),
      ]);
      expect(t.gold, const Color(0xFFEEC362));
      expect(t.deepBlue, const Color(0xFF082E63));
    });

    test('玫粉点缀是提亮后的 #FF8FBC（样图 #FF7EB0 选中字对比度不够）', () {
      final rose = AppThemes.byId('rose');
      expect(rose.tokens.gold, const Color(0xFFFF8FBC));
      expect(rose.tokens.background, const Color(0xFF2B0716));
    });
  });

  group('主题切换持久化（theme_notifier）', () {
    test('启动读偏好：存了新主题 id 读回该主题；存了旧 id 落回 night；'
        '没有存过回落默认 night', () async {
      SharedPreferences.setMockInitialValues({'app_theme_id': 'rose'});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(appThemeProvider), 'night');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(container.read(appThemeProvider), 'rose');

      SharedPreferences.setMockInitialValues({'app_theme_id': 'sunset'});
      final old = ProviderContainer();
      addTearDown(old.dispose);
      expect(old.read(appThemeProvider), 'night');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(old.read(appThemeProvider), 'night');

      SharedPreferences.setMockInitialValues({});
      final fresh = ProviderContainer();
      addTearDown(fresh.dispose);
      expect(fresh.read(appThemeProvider), 'night');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(fresh.read(appThemeProvider), 'night');
    });

    test('setTheme 切到玫粉再切回墨蓝：状态变、偏好跟着写、重建读回', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(appThemeProvider.notifier);
      await notifier.setTheme('rose');
      expect(container.read(appThemeProvider), 'rose');
      var prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('app_theme_id'), 'rose');
      expect(container.read(appThemeProvider.notifier).current.id, 'rose');
      expect(container.read(appThemeProvider.notifier).isNight, isFalse);

      // 新 notifier 读回持久化的玫粉。
      final container2 = ProviderContainer();
      addTearDown(container2.dispose);
      container2.read(appThemeProvider);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(container2.read(appThemeProvider), 'rose');

      await notifier.setTheme('night');
      expect(container.read(appThemeProvider), 'night');
      prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('app_theme_id'), 'night');
      expect(container.read(appThemeProvider.notifier).isNight, isTrue);
    });

    test('setTheme 切到亮色桃粉：状态变、偏好跟着写、重建读回', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(appThemeProvider.notifier);
      await notifier.setTheme('peach-pink');
      expect(container.read(appThemeProvider), 'peach-pink');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('app_theme_id'), 'peach-pink');
      expect(container.read(appThemeProvider.notifier).current.brightness,
          Brightness.light);

      final container2 = ProviderContainer();
      addTearDown(container2.dispose);
      container2.read(appThemeProvider);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(container2.read(appThemeProvider), 'peach-pink');
    });

    test('setTheme 传不在注册表的 id：忽略，不写坏偏好', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(appThemeProvider.notifier);
      await notifier.setTheme('cyan');
      await notifier.setTheme('no-such-theme');
      expect(container.read(appThemeProvider), 'cyan');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('app_theme_id'), 'cyan');
      // 已删的旧主题 id 同样忽略。
      await notifier.setTheme('lake');
      expect(container.read(appThemeProvider), 'cyan');
      expect(prefs.getString('app_theme_id'), 'cyan');
    });
  });
}
