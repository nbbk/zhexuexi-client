// 0.1.14：分应用代理（Android 专属，白名单语义）的回归测试。
// 0.1.41：加黑名单模式——白名单/黑名单两种模式，存储与原生层
// 早就支持 mode 2，本版只补 Dart 状态层与 UI。
//
// 语义：关闭 = 全部应用走代理；白名单 = 仅选中应用走代理；
// 黑名单 = 选中应用不走代理，其余走代理。两份列表各存各的 key，
// 切模式不丢另一份。
// 选择存 MMKV（与原生 VPNService.openTun 读的是同一份），
// 改完核心在跑时须重启核心才生效，页面给“立即重启”操作。
// 不碰真机：应用列表走 MethodChannel mock，核心走 fake 插件。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zhexuexi_client/core/clash_api_client.dart';
import 'package:zhexuexi_client/core/config_validator.dart';
import 'package:zhexuexi_client/core/geoip_database.dart';
import 'package:zhexuexi_client/core/core_provider.dart';
import 'package:zhexuexi_client/core/singbox_core.dart';
import 'package:zhexuexi_client/features/per_app_proxy/per_app_proxy_page.dart';
import 'package:zhexuexi_client/services/per_app_proxy_notifier.dart';

/// 1x1 透明 PNG（mock 的应用图标字节，须是合法图片数据）。
final _fakeIcon = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

const _appsChannel = MethodChannel('com.zhexuexi.client/installed_apps');

List<Map<String, Object>> _fakeApps() => [
  {
    'packageName': 'com.tencent.mm',
    'label': '微信',
    'icon': _fakeIcon,
  },
  {'packageName': 'com.google.android.youtube', 'label': 'YouTube'},
  {'packageName': 'com.example.app', 'label': '示例应用'},
];

/// 插件 fake：只记 start/stop 调用、推状态，不碰平台通道。
class _FakePlugin extends FlutterSingBox {
  final _stateController = StreamController<ProxyState>.broadcast();
  int startCalls = 0;
  int stopCalls = 0;

  @override
  Stream<ProxyState> get proxyStateStream => _stateController.stream;

  @override
  Stream<List<ClientLog>> get logStream => Stream<List<ClientLog>>.empty();

  @override
  Future<void> init() async {}

  @override
  Future<void> startVpn() async {
    startCalls++;
    _stateController.add(const ProxyStarted());
  }

  @override
  Future<void> stopVpn() async {
    stopCalls++;
    _stateController.add(const ProxyStopped());
  }

  @override
  Future<String> getSingBoxVersion() async => '1.14.4';

  void emit(ProxyState state) => _stateController.add(state);

  Future<void> close() => _stateController.close();
}

class _FakeClashApi extends ClashApiClient {
  @override
  Future<TrafficSample> trafficSample({
    Duration timeout = const Duration(seconds: 5),
  }) async => const TrafficSample(up: 0, down: 0);
}

/// geoip 库 fake（0.1.35）：ensure() 只返回固定路径，不碰 rootBundle 与
/// path_provider（测试里没有这两个通道）。
class _FakeGeoipDatabase implements GeoipDatabase {
  @override
  Future<String> ensure() async => '/tmp/fake/geoip-cn.srs';

  @override
  Future<String?> existingPath() async => '/tmp/fake/geoip-cn.srs';

  @override
  Future<String> ensureGeosite() async => '/tmp/fake/geosite-cn.srs';

  @override
  Future<String?> existingGeositePath() async => '/tmp/fake/geosite-cn.srs';
}

class _FakeValidator implements ConfigValidator {
  @override
  Future<List<String>> validate(Map<String, dynamic> config) async => [];
}

void main() {
  group('PerAppProxyNotifier', () {
    setUp(() {
      CsSettingsStorage.mockInit();
    });

    test('默认关闭、模式白名单、列表为空', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final state = container.read(perAppProxyProvider);
      expect(state.enabled, isFalse);
      expect(state.mode, 1);
      expect(state.selected, isEmpty);
    });

    test('黑名单空表时开开关失败、不改状态', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(perAppProxyProvider.notifier);
      notifier.setMode(2);
      expect(container.read(perAppProxyProvider).mode, 2);
      expect(notifier.setEnabled(true), isFalse);
      expect(container.read(perAppProxyProvider).enabled, isFalse);
      // 关着切模式不落盘：落盘模式仍是 0。
      expect(
        CsSettingsStorage.instance.getPerAppProxyMode(),
        0,
      );
    });

    test('切黑名单：mode 落盘为 2、列表写黑名单 key、重启读回黑名单', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(perAppProxyProvider.notifier);
      // 先在白名单里选一个、开起来。
      notifier.togglePackage('com.tencent.mm');
      expect(notifier.setEnabled(true), isTrue);
      // 切黑名单：mode 落盘为 2，列表读黑名单那份（空）。
      notifier.setMode(2);
      expect(container.read(perAppProxyProvider).mode, 2);
      expect(container.read(perAppProxyProvider).enabled, isTrue);
      expect(container.read(perAppProxyProvider).selected, isEmpty);
      expect(CsSettingsStorage.instance.getPerAppProxyMode(), 2);
      // 黑名单里勾一个，写进黑名单 key。
      notifier.togglePackage('com.google.android.youtube');
      expect(
        CsSettingsStorage.instance.getAppList(2),
        ['com.google.android.youtube'],
      );
      // 重启恢复：读回黑名单模式与黑名单列表。
      final container2 = ProviderContainer();
      addTearDown(container2.dispose);
      expect(container2.read(perAppProxyProvider).mode, 2);
      expect(container2.read(perAppProxyProvider).enabled, isTrue);
      expect(
        container2.read(perAppProxyProvider).selected,
        {'com.google.android.youtube'},
      );
    });

    test('白名单列表切走切回不丢', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(perAppProxyProvider.notifier);
      notifier.togglePackage('com.tencent.mm');
      expect(notifier.setEnabled(true), isTrue);
      // 切黑名单、勾一个，再切回白名单。
      notifier.setMode(2);
      notifier.togglePackage('com.google.android.youtube');
      notifier.setMode(1);
      expect(container.read(perAppProxyProvider).mode, 1);
      expect(
        container.read(perAppProxyProvider).selected,
        {'com.tencent.mm'},
      );
      expect(
        CsSettingsStorage.instance.getAppList(2),
        ['com.google.android.youtube'],
      );
      // 重启后两份列表都还在。
      final container2 = ProviderContainer();
      addTearDown(container2.dispose);
      expect(
        container2.read(perAppProxyProvider).selected,
        {'com.tencent.mm'},
      );
      expect(
        CsSettingsStorage.instance.getAppList(2),
        ['com.google.android.youtube'],
      );
    });

    test('关后保留模式与列表、重开恢复', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(perAppProxyProvider.notifier);
      notifier.togglePackage('com.tencent.mm');
      expect(notifier.setEnabled(true), isTrue);
      notifier.setMode(2);
      notifier.togglePackage('com.google.android.youtube');
      // 关：落盘模式回 0，选择器模式与两份列表保留。
      notifier.setEnabled(false);
      expect(container.read(perAppProxyProvider).enabled, isFalse);
      expect(container.read(perAppProxyProvider).mode, 2);
      expect(
        container.read(perAppProxyProvider).selected,
        {'com.google.android.youtube'},
      );
      expect(CsSettingsStorage.instance.getPerAppProxyMode(), 0);
      // 重开：关着时选择器默认白名单，黑名单列表仍在 key 里。
      final container2 = ProviderContainer();
      addTearDown(container2.dispose);
      expect(container2.read(perAppProxyProvider).enabled, isFalse);
      expect(container2.read(perAppProxyProvider).mode, 1);
      expect(
        CsSettingsStorage.instance.getAppList(2),
        ['com.google.android.youtube'],
      );
    });

    test('空表时开开关失败、不改状态', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(perAppProxyProvider.notifier);
      expect(notifier.setEnabled(true), isFalse);
      expect(container.read(perAppProxyProvider).enabled, isFalse);
    });

    test('选应用后开开关成功；关后列表保留、重开恢复', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(perAppProxyProvider.notifier);
      notifier.togglePackage('com.tencent.mm');
      notifier.togglePackage('com.google.android.youtube');
      expect(notifier.setEnabled(true), isTrue);
      expect(container.read(perAppProxyProvider).enabled, isTrue);
      // 持久化：新容器读回同一份 MMKV（mock 是进程内单例）。
      final container2 = ProviderContainer();
      addTearDown(container2.dispose);
      expect(container2.read(perAppProxyProvider).enabled, isTrue);
      expect(
        container2.read(perAppProxyProvider).selected,
        {'com.tencent.mm', 'com.google.android.youtube'},
      );
      // 关后列表保留。
      container2.read(perAppProxyProvider.notifier).setEnabled(false);
      expect(container2.read(perAppProxyProvider).enabled, isFalse);
      expect(
        container2.read(perAppProxyProvider).selected,
        {'com.tencent.mm', 'com.google.android.youtube'},
      );
      // 重开恢复，不用重新勾选。
      expect(
        container2.read(perAppProxyProvider.notifier).setEnabled(true),
        isTrue,
      );
      expect(container2.read(perAppProxyProvider).enabled, isTrue);
    });

    test('取消勾选即从列表移除', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(perAppProxyProvider.notifier);
      notifier.togglePackage('com.tencent.mm');
      notifier.togglePackage('com.tencent.mm');
      expect(container.read(perAppProxyProvider).selected, isEmpty);
    });
  });

  group('PerAppProxyPage', () {
    late Directory tmpDir;
    late String configPath;
    late _FakePlugin plugin;
    late CoreService service;

    setUp(() async {
      CsSettingsStorage.mockInit();
      SharedPreferences.setMockInitialValues({});
      tmpDir = await Directory.systemTemp.createTemp('per-app-proxy-test-');
      configPath = '${tmpDir.path}/using_config.json';
      // 核心 start() 要求已有配置：先写一份假配置，init 时读进内存。
      await File(configPath).writeAsString('{}');
      plugin = _FakePlugin();
      service = CoreService(
        plugin: plugin,
        validator: _FakeValidator(),
        usingConfigPath: () async => configPath,
        ensureSelectedProfile: (_) async {},
        clashApiClient: _FakeClashApi(),
        geoipDatabase: _FakeGeoipDatabase(),
      );
      await service.init();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_appsChannel, (call) async {
            if (call.method == 'getLaunchableApps') return _fakeApps();
            return null;
          });
    });

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_appsChannel, null);
      service.dispose();
      await plugin.close();
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    });

    Future<void> pumpPage(WidgetTester tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [coreServiceProvider.overrideWithValue(service)],
          child: const MaterialApp(home: PerAppProxyPage()),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('列出应用（图标＋名称＋包名），搜索过滤', (tester) async {
      await pumpPage(tester);
      // 行内文本用 ListView 后代找：搜“微信”后搜索框里也有“微信”二字，
      // find.text 会撞上两个。
      Finder appRow(String label) => find.descendant(
        of: find.byType(ListView),
        matching: find.text(label),
      );
      expect(appRow('微信'), findsOneWidget);
      expect(find.text('com.tencent.mm'), findsOneWidget);
      expect(appRow('YouTube'), findsOneWidget);
      expect(appRow('示例应用'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '微信');
      await tester.pump();
      expect(appRow('微信'), findsOneWidget);
      expect(appRow('YouTube'), findsNothing);
      expect(appRow('示例应用'), findsNothing);
    });

    testWidgets('空表时开开关只提示、不开', (tester) async {
      await pumpPage(tester);
      await tester.tap(find.text('仅选中应用走代理'));
      await tester.pump();
      expect(
        find.text('先选至少一个应用，再开启分应用代理'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<SwitchListTile>(find.byType(SwitchListTile))
            .value,
        isFalse,
      );
    });

    testWidgets('勾选后核心没跑：提示下次启动生效，无重启按钮', (tester) async {
      await pumpPage(tester);
      await tester.tap(find.text('微信'));
      await tester.pump();
      expect(find.text('下次启动核心时生效'), findsOneWidget);
      expect(find.text('立即重启'), findsNothing);
      // 选择已持久化（MMKV）。
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(
        container.read(perAppProxyProvider).selected,
        contains('com.tencent.mm'),
      );
    });

    testWidgets('模式选择器：切黑名单后开关文案切换、勾选进黑名单 key', (
      tester,
    ) async {
      await pumpPage(tester);
      expect(find.text('白名单'), findsOneWidget);
      expect(find.text('黑名单'), findsOneWidget);
      expect(find.text('仅选中应用走代理'), findsOneWidget);

      await tester.tap(find.text('黑名单'));
      await tester.pump();
      expect(find.text('选中应用不走代理'), findsOneWidget);
      expect(find.text('仅选中应用走代理'), findsNothing);

      await tester.tap(find.text('微信'));
      await tester.pump();
      expect(
        CsSettingsStorage.instance.getAppList(2),
        contains('com.tencent.mm'),
      );
      expect(CsSettingsStorage.instance.getAppList(1), isEmpty);

      // 切回白名单：黑名单列表保留，白名单还是空的。
      await tester.tap(find.text('白名单'));
      await tester.pump();
      expect(find.text('仅选中应用走代理'), findsOneWidget);
      expect(
        CsSettingsStorage.instance.getAppList(2),
        contains('com.tencent.mm'),
      );
    });

    testWidgets('黑名单空表时开开关只提示、不开', (tester) async {
      await pumpPage(tester);
      await tester.tap(find.text('黑名单'));
      await tester.pump();
      await tester.tap(find.text('选中应用不走代理'));
      await tester.pump();
      expect(
        find.text('先选至少一个应用，再开启分应用代理'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<SwitchListTile>(find.byType(SwitchListTile))
            .value,
        isFalse,
      );
    });

    testWidgets('核心在跑：改完提示重启核心，点立即重启后停再起、横条消失', (
      tester,
    ) async {
      await pumpPage(tester);
      plugin.emit(const ProxyStarted());
      await tester.pump();
      expect(service.status, CoreStatus.started);

      await tester.tap(find.text('微信'));
      await tester.pump();
      expect(find.text('改动在重启核心后生效'), findsOneWidget);
      expect(find.text('立即重启'), findsOneWidget);

      await tester.tap(find.text('立即重启'));
      await tester.pumpAndSettle();
      expect(plugin.stopCalls, 1);
      expect(plugin.startCalls, 1);
      expect(service.status, CoreStatus.started);
      expect(find.text('改动在重启核心后生效'), findsNothing);
      expect(find.text('核心已重启，分应用代理已生效'), findsOneWidget);
    });
  });
}
