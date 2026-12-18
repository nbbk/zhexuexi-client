// 0.1.95 内存定向测试：tab 懒构建（未访问不建页面、访问后
// 保状态）、非选中 tab TickerMode 停动画、导航栏 Logo 限宽
// 解码、图片缓存上限常量。
import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zhexuexi_client/brand/brand_config.dart';
import 'package:zhexuexi_client/brand/remote_config.dart';
import 'package:zhexuexi_client/core/app_theme.dart';
import 'package:zhexuexi_client/core/clash_api_client.dart';
import 'package:zhexuexi_client/core/config_validator.dart';
import 'package:zhexuexi_client/core/core_provider.dart';
import 'package:zhexuexi_client/core/geoip_database.dart';
import 'package:zhexuexi_client/core/node_model.dart';
import 'package:zhexuexi_client/core/singbox_core.dart';
import 'package:zhexuexi_client/features/home/home_page.dart';
import 'package:zhexuexi_client/features/me/me_page.dart';
import 'package:zhexuexi_client/features/nodes/nodes_page.dart';
import 'package:zhexuexi_client/features/settings/settings_page.dart';
import 'package:zhexuexi_client/main.dart'
    show imageCacheMaximumSize, imageCacheMaximumSizeBytes;
import 'package:zhexuexi_client/services/announcement_service.dart';
import 'package:zhexuexi_client/services/auth_notifier.dart';
import 'package:zhexuexi_client/services/favorite_store.dart';
import 'package:zhexuexi_client/services/nodes_notifier.dart';
import 'package:zhexuexi_client/services/remote_config_notifier.dart';
import 'package:zhexuexi_client/services/subscription_auto_refresh.dart';
import 'package:zhexuexi_client/services/subscription_service.dart';
import 'package:zhexuexi_client/widgets/app_icon.dart';
import 'package:zhexuexi_client/widgets/app_shell.dart';
import 'package:zhexuexi_client/widgets/glass_card.dart';

class _FakePlugin extends FlutterSingBox {
  final _stateController = StreamController<ProxyState>.broadcast();

  @override
  Stream<ProxyState> get proxyStateStream => _stateController.stream;

  @override
  Stream<List<ClientLog>> get logStream => Stream<List<ClientLog>>.empty();

  @override
  Future<void> init() async {}

  @override
  Future<String> getSingBoxVersion() async => '1.14.4';

  Future<void> close() => _stateController.close();
}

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

class _FakeClashApi extends ClashApiClient {
  @override
  Future<TrafficSample> trafficSample({
    Duration timeout = const Duration(seconds: 5),
  }) async => const TrafficSample(up: 0, down: 0);
}

Node _testNode(String name, {String address = '203.0.113.1'}) => Node(
  name: name,
  protocol: NodeProtocol.vless,
  address: address,
  port: 443,
  uuidOrPassword: '11111111-2222-3333-4444-555555555555',
  tls: true,
  sni: 'example.com',
  source: NodeSource.direct,
  subscriptionId: 'sub-test',
  subscriptionName: '测试订阅',
);

class _StubNodesNotifier extends NodesNotifier {
  _StubNodesNotifier([this._nodes]);

  final List<Node>? _nodes;

  @override
  NodesState build() => NodesState(
    nodes: _nodes ?? [_testNode('甲-直连')],
    status: NodesStatus.loaded,
  );

  // 进节点页会自动 refresh 一次；桩里直接空转，不碰网络/存储。
  @override
  Future<void> refresh() async {}
}

class _StubRemoteConfigNotifier extends RemoteConfigNotifier {
  @override
  RemoteConfigState build() => RemoteConfigState(
    config: RemoteConfig(
      configVersion: 2,
      minAppVersion: '0.1.0',
      forceUpdate: false,
      brand: BrandConfig.defaults(),
      panelDomain: 'panel.example.com',
      panelApiBase: '',
      minPanelVersion: '1.3.29',
      subscriptionUrl: '',
      subscriptionBackupUrls: const [],
      subscriptionFormat: 'singbox',
      features: const RemoteConfigFeatures(),
    ),
    source: RemoteConfigSource.fresh,
  );
}

class _StubAuthNotifier extends AuthNotifier {
  @override
  AuthState build() => const AuthState();

  @override
  Future<void> restore() async {}

  @override
  Future<String> defaultPanelDomain() async => 'panel.example.com';

  @override
  Future<void> logout() async {
    state = const AuthState();
  }
}

class _FakeAnnouncementService extends AnnouncementService {
  @override
  Future<String?> fetchNotice() async => null;

  @override
  Future<List<Announcement>> fetchAnnouncements() async => const [];
}

class _FakeAutoRefresh extends SubscriptionAutoRefresh {
  @override
  Future<bool> maybeRefresh({
    required Future<void> Function() refresh,
    required bool Function() didSucceed,
    required bool hasBinding,
  }) async => false;

  @override
  Future<void> markRefreshed() async {}
}

class _FakeSubscriptionService extends SubscriptionService {
  @override
  Future<bool> hasBinding() async => true;

  @override
  Future<String?> readSubscriptionUrl() async =>
      'https://example.com/x9f2/sub_0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
}

void main() {
  late Directory tmpDir;
  late CoreService service;
  late _FakePlugin plugin;
  late String closedApiBaseUrl;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmpDir = await Directory.systemTemp.createTemp('perf-095-test-');
    plugin = _FakePlugin();
    service = CoreService(
      plugin: plugin,
      validator: _FakeValidator(),
      usingConfigPath: () async => '${tmpDir.path}/using_config.json',
      ensureSelectedProfile: (_) async {},
      clashApiClient: _FakeClashApi(),
      geoipDatabase: _FakeGeoipDatabase(),
    );
    await service.init();
    final probe = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    closedApiBaseUrl = 'http://127.0.0.1:${probe.port}';
    await probe.close();
  });

  tearDown(() async {
    service.dispose();
    await plugin.close();
    if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
  });

  List<Override> shellOverrides({List<Node>? nodes}) => [
    coreServiceProvider.overrideWithValue(service),
    nodesProvider.overrideWith(() => _StubNodesNotifier(nodes)),
    clashApiClientProvider.overrideWithValue(
      ClashApiClient(baseUrl: closedApiBaseUrl),
    ),
    remoteConfigProvider.overrideWith(() => _StubRemoteConfigNotifier()),
    announcementsProvider.overrideWith((ref) async => []),
    announcementServiceProvider.overrideWithValue(_FakeAnnouncementService()),
    subscriptionAutoRefreshProvider.overrideWithValue(_FakeAutoRefresh()),
    subscriptionServiceProvider.overrideWithValue(_FakeSubscriptionService()),
    authProvider.overrideWith(() => _StubAuthNotifier()),
  ];

  Future<void> pumpShell(
    WidgetTester tester,
    Size viewSize, {
    List<Node>? nodes,
  }) async {
    tester.view.physicalSize = viewSize;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: shellOverrides(nodes: nodes),
        child: MaterialApp(
          theme: AppThemes.night.themeData,
          home: const AppShell(appName: '哲学系'),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> tapTab(WidgetTester tester, IconData icon) async {
    await tester.tap(
      find.descendant(
        of: find.byType(BottomNavigationBar),
        matching: find.byIcon(icon),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
  }

  bool tickerEnabledFor(WidgetTester tester, Type pageType) {
    final ticker = tester.widget<TickerMode>(
      find
          .ancestor(
            of: find.byType(pageType, skipOffstage: false),
            matching: find.byType(TickerMode, skipOffstage: false),
          )
          .first,
    );
    return ticker.enabled;
  }

  test('图片缓存上限：8MiB + 50 条（0.1.101 收紧）', () {
    expect(imageCacheMaximumSizeBytes, 8 << 20);
    expect(imageCacheMaximumSize, 50);
  });

  testWidgets('tab 懒构建：未访问不建、访问后保状态、非选中停动画', (tester) async {
    await pumpShell(tester, const Size(480, 1600));

    // 冷启动只建首页，其余三页不在树里（含 offstage）。
    expect(find.byType(HomePage), findsOneWidget);
    expect(find.byType(NodesPage, skipOffstage: false), findsNothing);
    expect(find.byType(MePage, skipOffstage: false), findsNothing);
    expect(find.byType(SettingsPage, skipOffstage: false), findsNothing);
    expect(tickerEnabledFor(tester, HomePage), isTrue);

    // 访问节点页：建出来；我的/设置仍未建。
    await tapTab(tester, AppIcons.globe);
    expect(find.byType(NodesPage), findsOneWidget);
    expect(find.byType(MePage, skipOffstage: false), findsNothing);
    expect(find.byType(SettingsPage, skipOffstage: false), findsNothing);
    expect(tickerEnabledFor(tester, NodesPage), isTrue);
    expect(tickerEnabledFor(tester, HomePage), isFalse);
    final nodesState = tester.state(find.byType(NodesPage));

    // 切回首页：节点页保留在树里（状态不丢），动画停转。
    await tapTab(tester, AppIcons.home);
    expect(find.byType(NodesPage, skipOffstage: false), findsOneWidget);
    expect(tickerEnabledFor(tester, NodesPage), isFalse);
    expect(tickerEnabledFor(tester, HomePage), isTrue);

    // 再回节点页：同一个 State（滚动/展开等状态保留）。
    await tapTab(tester, AppIcons.globe);
    expect(identical(tester.state(find.byType(NodesPage)), nodesState), isTrue);
    expect(tickerEnabledFor(tester, NodesPage), isTrue);
  });

  test('dedupKey 与收藏哈希只算一次（同一实例同一字符串对象）', () {
    final node = _testNode('甲-直连');
    expect(identical(node.dedupKey, node.dedupKey), isTrue);
    expect(identical(favoriteKeyHash(node), favoriteKeyHash(node)), isTrue);
  });

  testWidgets('94 节点展开分组：只建可视区+缓存区行，入场动画只前 12 行', (tester) async {
    final nodes = [
      for (var i = 0; i < 94; i++)
        _testNode('节点$i', address: '203.0.113.${i + 1}'),
    ];
    await pumpShell(tester, const Size(480, 800), nodes: nodes);
    await tapTab(tester, AppIcons.globe);

    // 展开分组（组头文案带节点数）。
    await tester.tap(find.text('测试订阅（94）'));
    await tester.pump(const Duration(milliseconds: 500));

    // 虚拟列表：建出来的行（每行一张 GlassCard）远少于 94，
    // 深处节点还没建。480×800 视口 + 250 缓存区约 20 行。
    final rowCards = find.descendant(
      of: find.byType(NodesPage),
      matching: find.byType(GlassCard),
    );
    expect(tester.widgetList(rowCards).length, lessThan(35));
    expect(find.text('节点93'), findsNothing);
    // 入场逐项淡入只包前 12 行，深处行不包动画组件、
    // 不等序号×80ms（原来第 93 行等 7.4 秒才显形）。
    final fadeRows = find.descendant(
      of: find.byType(NodesPage),
      matching: find.byType(AnimatedOpacity),
    );
    expect(tester.widgetList(fadeRows).length, lessThanOrEqualTo(12));

    // 跑完入场延时/动画，不留挂起定时器。
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('宽屏导航栏 Logo cacheWidth 限 128 解码', (tester) async {
    await pumpShell(tester, const Size(800, 1600));
    final logo = tester.widget<Image>(
      find.descendant(
        of: find.byType(NavigationRail),
        matching: find.byType(Image),
      ),
    );
    expect(logo.image, isA<ResizeImage>());
    expect((logo.image as ResizeImage).width, 128);
  });
}
