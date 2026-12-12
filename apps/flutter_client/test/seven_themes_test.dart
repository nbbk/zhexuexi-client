// 0.1.69 单主题测试：只留墨蓝（原“夜晚”改名，id 仍是 'night'）。
//
// 原七套主题（湖光/落日/深夜/云白/雾蓝/深蓝/石墨＋其余 22 套）已全部
// 删除，注册表只剩墨蓝一个；主题可注册可扩展的架子保留（all／byId），
// 以后再加主题只加一个主题定义。设置页弹窗切换的 widget 覆盖在
// test/settings_page_test.dart（主题切换测试）。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zhexuexi_client/core/app_theme.dart';
import 'package:zhexuexi_client/services/theme_notifier.dart';

void main() {
  group('单主题注册表（0.1.69：只留墨蓝）', () {
    test('共 1 套，id 是 night，显示名是墨蓝，默认主题仍是 night', () {
      expect(AppThemes.all.length, 1);
      final only = AppThemes.all.single;
      expect(only.id, 'night');
      expect(only.name, '墨蓝');
      expect(only.brightness, Brightness.dark);
      expect(AppThemes.defaultId, 'night');
      expect(AppThemes.night.id, 'night');
      expect(AppThemes.night.name, '墨蓝');
    });

    test('byId：null、未知 id、已删的旧主题 id 都平滑落回墨蓝', () {
      expect(AppThemes.byId(null).id, 'night');
      expect(AppThemes.byId('no-such-theme').id, 'night');
      // 已删的旧主题（白天、七套、其余皮肤）：存了它们的偏好或远程配置
      // 也不能出现找不到主题的空白／报错，一律落回墨蓝。
      for (final oldId in [
        'day',
        'lake',
        'sunset',
        'deep-night',
        'cloud-white',
        'mist-blue',
        'navy',
        'graphite',
        'obsidian-day',
        'glass-day',
      ]) {
        expect(AppThemes.byId(oldId).id, 'night', reason: '旧 id $oldId');
      }
    });

    test('墨蓝 token：底色与渐变是 0.1.65 打磨后的夜晚值', () {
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
  });

  group('主题切换持久化（theme_notifier）', () {
    test('启动读偏好：存了旧主题 id 也落回 night；没有存过回落默认 night', () async {
      SharedPreferences.setMockInitialValues({'app_theme_id': 'sunset'});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      // 先读一次触发 build（build 里起 Future 读偏好），再等它完成。
      expect(container.read(appThemeProvider), 'night');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(container.read(appThemeProvider), 'night');

      SharedPreferences.setMockInitialValues({});
      final fresh = ProviderContainer();
      addTearDown(fresh.dispose);
      expect(fresh.read(appThemeProvider), 'night');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(fresh.read(appThemeProvider), 'night');
    });

    test('setTheme 切到墨蓝：状态变、偏好跟着写', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(appThemeProvider.notifier);
      await notifier.setTheme('night');
      expect(container.read(appThemeProvider), 'night');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('app_theme_id'), 'night');
      expect(container.read(appThemeProvider.notifier).current.id, 'night');
      expect(container.read(appThemeProvider.notifier).isNight, isTrue);
    });

    test('setTheme 传不在注册表的 id：忽略，不写坏偏好', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(appThemeProvider.notifier);
      await notifier.setTheme('night');
      await notifier.setTheme('no-such-theme');
      expect(container.read(appThemeProvider), 'night');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('app_theme_id'), 'night');
      // 已删的旧主题 id 同样忽略。
      await notifier.setTheme('lake');
      expect(container.read(appThemeProvider), 'night');
      expect(prefs.getString('app_theme_id'), 'night');
    });
  });
}
