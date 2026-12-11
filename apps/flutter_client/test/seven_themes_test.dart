// 0.1.63 七套主题测试：注册表、样图取值、切换持久化。
//
// 七套来自样图「液态玻璃 UI 样图」（检查 inspection_id
// 18f7d645-5df5-4a32-b7b2-ef8ff8b5c788，底色取样图手机屏简化版）：
// 湖光·渐变、落日·渐变、深夜·渐变、纯色·云白、纯色·雾蓝、纯色·深蓝、
// 纯色·石墨。玻璃面七套共用 0.1.64 值（白面 .42/.15/.08，弹窗 .94/.90）。
// 设置页弹窗切换的 widget 覆盖在 test/settings_page_test.dart
//（主题切换测试里追加七套用例）。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zhexuexi_client/core/app_theme.dart';
import 'package:zhexuexi_client/services/theme_notifier.dart';

void main() {
  group('七套主题注册表', () {
    test('共 30 套，id 唯一，默认主题仍是 night', () {
      expect(AppThemes.all.length, 30);
      final ids = AppThemes.all.map((t) => t.id).toList();
      expect(ids.toSet().length, ids.length);
      expect(AppThemes.defaultId, 'night');
      expect(AppThemes.byId(null).id, 'night');
      expect(AppThemes.byId('no-such-theme').id, 'night');
    });

    test('七套都在，id/名字/亮度与样图一致', () {
      const expected = <String, (String, Brightness)>{
        'lake': ('湖光·渐变', Brightness.light),
        'sunset': ('落日·渐变', Brightness.dark),
        'deep-night': ('深夜·渐变', Brightness.dark),
        'cloud-white': ('纯色·云白', Brightness.light),
        'mist-blue': ('纯色·雾蓝', Brightness.light),
        'navy': ('纯色·深蓝', Brightness.dark),
        'graphite': ('纯色·石墨', Brightness.dark),
      };
      for (final entry in expected.entries) {
        final theme = AppThemes.byId(entry.key);
        expect(theme.id, entry.key);
        expect(theme.name, entry.value.$1);
        expect(theme.brightness, entry.value.$2);
      }
    });

    test('七套底色渐变与样图取样一致', () {
      // 0.1.64：三套渐变调柔和（样图原值饱和 ×0.55、亮度向底色压缩，
      // 色相不变；底色 background 不动，仍是样图原值第一档）。
      const expected = <String, List<Color>>{
        'lake': [Color(0xFFA8CCE6), Color(0xFF8BB0CC), Color(0xFF7395B9)],
        'sunset': [Color(0xFF3F3652), Color(0xFF8B5062), Color(0xFF9E693E)],
        'deep-night': [Color(0xFF0B0F18), Color(0xFF142237), Color(0xFF111926)],
        'cloud-white': [Color(0xFFEEF1F4)],
        'mist-blue': [Color(0xFFAEC6DB)],
        'navy': [Color(0xFF082E63)],
        'graphite': [Color(0xFF232A32)],
      };
      const backgrounds = <String, Color>{
        'lake': Color(0xFF8FD0FF),
        'sunset': Color(0xFF3A2A5E),
        'deep-night': Color(0xFF050D1E),
        'cloud-white': Color(0xFFEEF1F4),
        'mist-blue': Color(0xFFAEC6DB),
        'navy': Color(0xFF082E63),
        'graphite': Color(0xFF232A32),
      };
      for (final entry in expected.entries) {
        final theme = AppThemes.byId(entry.key);
        expect(theme.tokens.backgroundGradient, entry.value);
        expect(theme.tokens.background, backgrounds[entry.key]);
      }
    });

    test('七套 Logo 颜色两档：浅色纯色深蓝弧＋深金脸，其余冰白弧＋香槟金脸', () {
      const lightSolids = {'cloud-white', 'mist-blue'};
      for (final theme in AppThemes.all) {
        if (![
          'lake',
          'sunset',
          'deep-night',
          'cloud-white',
          'mist-blue',
          'navy',
          'graphite',
        ].contains(theme.id)) {
          continue;
        }
        if (lightSolids.contains(theme.id)) {
          expect(theme.tokens.logoArc, const Color(0xFF0B3D84));
          expect(theme.tokens.logoFace, const Color(0xFF9C7C14));
        } else {
          expect(theme.tokens.logoArc, const Color(0xFFF2F7FF));
          expect(theme.tokens.logoFace, const Color(0xFFEEC362));
        }
      }
    });

    test('七套玻璃面共用 0.1.64 值（.42/.15/.08，弹窗 .94/.90）', () {
      for (final id in [
        'lake',
        'sunset',
        'deep-night',
        'cloud-white',
        'mist-blue',
        'navy',
        'graphite',
      ]) {
        final theme = AppThemes.byId(id);
        // 通用面 0.1.64 往回收：0.1.63 样图值 [.62, .22, .12] 太奶；
        // 弹窗面不动（.94/.90，弹窗要不透）。
        expect(theme.tokens.glassBarStops, [0.42, 0.15, 0.08]);
        expect(theme.tokens.glassSolidStops, [0.94, 0.90]);
      }
    });
  });

  group('主题切换持久化（theme_notifier）', () {
    test('启动读偏好：存了哪个 id 就用哪个；没有存过回落默认 night', () async {
      SharedPreferences.setMockInitialValues({'app_theme_id': 'sunset'});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      // 先读一次触发 build（build 里起 Future 读偏好），再等它完成。
      expect(container.read(appThemeProvider), 'night');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(container.read(appThemeProvider), 'sunset');

      SharedPreferences.setMockInitialValues({});
      final fresh = ProviderContainer();
      addTearDown(fresh.dispose);
      expect(fresh.read(appThemeProvider), 'night');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(fresh.read(appThemeProvider), 'night');
    });

    test('setTheme 切到七套新主题：状态变、偏好跟着写', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(appThemeProvider.notifier);
      await notifier.setTheme('lake');
      expect(container.read(appThemeProvider), 'lake');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('app_theme_id'), 'lake');
      await notifier.setTheme('graphite');
      expect(container.read(appThemeProvider), 'graphite');
      expect(prefs.getString('app_theme_id'), 'graphite');
      expect(container.read(appThemeProvider.notifier).current.id, 'graphite');
    });

    test('setTheme 传不在注册表的 id：忽略，不写坏偏好', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(appThemeProvider.notifier);
      await notifier.setTheme('lake');
      await notifier.setTheme('no-such-theme');
      expect(container.read(appThemeProvider), 'lake');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('app_theme_id'), 'lake');
    });
  });
}
