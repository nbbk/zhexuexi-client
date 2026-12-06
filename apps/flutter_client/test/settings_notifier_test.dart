// 问题 6：TUN 默认开启的回归测试。
//
// 不碰真偏好文件：SharedPreferences 用 mock 初始值。
// 注意：`SharedPreferences.getInstance()` 在同一 isolate 里缓存实例，
// `setMockInitialValues` 在第一次 getInstance 之后再调不会生效；
// 所以“明确关过/开过”的用例不用换 mock 值，改走 `setTun` 真持久化
// 再建新容器读回（读到的是同一份 mock 偏好里的新值）。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zhexuexi_client/core/egress_preference.dart';
import 'package:zhexuexi_client/services/settings_notifier.dart';

void main() {
  test('TUN 默认开启：从未存过时同步默认值与读回值都是 true', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    // build() 先给默认值（同步），异步读回后再覆盖一次。
    expect(container.read(settingsProvider).tun, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(container.read(settingsProvider).tun, isTrue);
  });

  test('明确关过的用户保持关，不强行改回开', () async {
    SharedPreferences.setMockInitialValues({});
    final first = ProviderContainer();
    addTearDown(first.dispose);
    await first.read(settingsProvider.notifier).setTun(false);
    expect(first.read(settingsProvider).tun, isFalse);
    first.dispose();

    // 新容器（模拟 App 重启）：读回持久化的 false，不回落默认 true。
    // 先读一次触发 build（同步给默认值），再等异步读回覆盖。
    final second = ProviderContainer();
    addTearDown(second.dispose);
    expect(second.read(settingsProvider).tun, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(second.read(settingsProvider).tun, isFalse);
  });

  test('明确开过的用户保持开', () async {
    SharedPreferences.setMockInitialValues({});
    final first = ProviderContainer();
    addTearDown(first.dispose);
    await first.read(settingsProvider.notifier).setTun(false);
    await first.read(settingsProvider.notifier).setTun(true);
    first.dispose();

    final second = ProviderContainer();
    addTearDown(second.dispose);
    expect(second.read(settingsProvider).tun, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(second.read(settingsProvider).tun, isTrue);
  });

  test('出口优先默认跟随节点；改过后重启读回改过的值', () async {
    SharedPreferences.setMockInitialValues({});
    final first = ProviderContainer();
    addTearDown(first.dispose);
    expect(
      first.read(settingsProvider).egressPreference,
      EgressPreference.followNode,
    );
    await first
        .read(settingsProvider.notifier)
        .setEgressPreference(EgressPreference.preferIPv6);
    expect(
      first.read(settingsProvider).egressPreference,
      EgressPreference.preferIPv6,
    );
    first.dispose();

    final second = ProviderContainer();
    addTearDown(second.dispose);
    expect(
      second.read(settingsProvider).egressPreference,
      EgressPreference.followNode,
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(
      second.read(settingsProvider).egressPreference,
      EgressPreference.preferIPv6,
    );
  });

  test('0.1.47 一次性迁移：0.1.46 存的默认 prefer_ipv4 改跟随节点', () async {
    // 0.1.46 的默认档键也是 `prefer_ipv4`：第一次启动时改写成
    // `follow_node`（行为不变，0.1.46 默认实际效果就是跟节点走）。
    // 注意：本文件头注释的坑——`setMockInitialValues` 在第一次
    // getInstance 之后再调不会生效；所以迁移前的旧值直接写进共用
    // 的 mock 偏好（不是换 mock 初始值），再建新容器模拟重启。
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('settings_egress_preference', 'prefer_ipv4');
    await prefs.remove('settings_egress_preference_migrated_047');
    final container = ProviderContainer();
    addTearDown(container.dispose);
    // 先读一次触发 build（同步给默认值），再等异步读回＋迁移覆盖。
    container.read(settingsProvider);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(
      container.read(settingsProvider).egressPreference,
      EgressPreference.followNode,
    );
    expect(
      prefs.getString('settings_egress_preference'),
      'follow_node',
    );
    expect(
      prefs.getBool('settings_egress_preference_migrated_047'),
      isTrue,
    );
  });

  test('迁移后显式点的 IPv4 优先不再被改回跟随节点', () async {
    // 标记已立：再存 `prefer_ipv4` 就是用户在 0.1.47 里显式点的
    // “IPv4 优先”，下次启动不迁移。同样直接写共用 mock 偏好。
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('settings_egress_preference', 'prefer_ipv4');
    await prefs.setBool('settings_egress_preference_migrated_047', true);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    // 先读一次触发 build（同步给默认值），再等异步读回覆盖。
    container.read(settingsProvider);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(
      container.read(settingsProvider).egressPreference,
      EgressPreference.preferIPv4,
    );
  });
}
