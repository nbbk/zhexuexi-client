// 0.1.95 追加定向测试：
// 1. 首页六卡跟随当前选中节点所属订阅（主订阅/第三方/关主订阅/
//    无 userinfo/手动节点），跨订阅切换节点时六卡跟随切换；
// 2. 平面玻璃面（节点行/首页六卡）与真玻璃面像素对比＋
//    可见 BackdropFilter 层数（前台峰值削减）。
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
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
import 'package:zhexuexi_client/core/geoip_database.dart';
import 'package:zhexuexi_client/core/core_provider.dart';
import 'package:zhexuexi_client/core/node_model.dart';
import 'package:zhexuexi_client/core/singbox_core.dart';
import 'package:zhexuexi_client/core/userinfo.dart';
import 'package:zhexuexi_client/features/home/home_page.dart';
import 'package:zhexuexi_client/features/nodes/nodes_page.dart';
import 'package:zhexuexi_client/services/announcement_service.dart';
import 'package:zhexuexi_client/services/auth_notifier.dart';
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

Node _node(String name, String subId, String subName, String address) => Node(
  name: name,
  protocol: NodeProtocol.vless,
  address: address,
  port: 443,
  uuidOrPassword: '11111111-2222-3333-4444-555555555555',
  tls: true,
  sni: 'example.com',
  source: NodeSource.direct,
  subscriptionId: subId,
  subscriptionName: subName,
);

final _primaryNode = _node('主节点-直连', 'primary', '主订阅', '203.0.113.1');
final _thirdNode = _node('第三方节点-直连', 'custom_1', '第三方订阅', '203.0.113.2');
final _manualNode = _node('手动节点', 'single_nodes', '手动添加', '203.0.113.3');

int _expireInDays(int days) =>
    DateTime.now().add(Duration(days: days)).millisecondsSinceEpoch ~/ 1000;

// 主订阅：已用 300 B / 总量 1000 B，剩余 700 B，30 天后到期。
final _primaryInfo = SubscriptionUserinfo.parse(
  'upload=100; download=200; total=1000; expire=${_expireInDays(30)}',
);
// 第三方：已用 2 GB / 总量 10 GB，剩余 8 GB，60 天后到期。
final _thirdInfo = SubscriptionUserinfo.parse(
  'upload=1073741824; download=1073741824; total=10737418240; '
  'expire=${_expireInDays(60)}',
);

SubscriptionSummary _summary({
  required String id,
  required String name,
  required bool isPrimary,
  bool enabled = true,
  SubscriptionUserinfo? userinfo,
  int nodeCount = 1,
}) => SubscriptionSummary(
  id: id,
  name: name,
  isPrimary: isPrimary,
  enabled: enabled,
  nodeCount: nodeCount,
  userinfo: userinfo,
);

NodesState _state({
  List<Node> nodes = const [],
  String? selected,
  bool primaryEnabled = true,
  SubscriptionUserinfo? thirdInfo,
  bool withThird = true,
}) => NodesState(
  nodes: nodes,
  userinfo: primaryEnabled ? _primaryInfo : null,
  status: NodesStatus.loaded,
  selectedNodeName: selected,
  subscriptionSummaries: [
    _summary(
      id: 'primary',
      name: '主订阅',
      isPrimary: true,
      enabled: primaryEnabled,
      userinfo: primaryEnabled ? _primaryInfo : null,
      nodeCount: primaryEnabled ? 1 : 0,
    ),
    if (withThird)
      _summary(
        id: 'custom_1',
        name: '第三方订阅',
        isPrimary: false,
        userinfo: thirdInfo ?? _thirdInfo,
      ),
  ],
);

class _StubNodesNotifier extends NodesNotifier {
  _StubNodesNotifier(this._initial);

  final NodesState _initial;

  @override
  NodesState build() => _initial;

  @override
  Future<void> refresh() async {}

  /// 模拟在节点页切换选中节点（只变选中名，与真 selectNode
  /// 成功后的状态变化同口径；六卡应跟随新节点所属订阅）。
  void switchTo(String name) => state = state.copyWith(selectedNodeName: name);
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
  group('homeTraffic 解析（六卡口径）', () {
    test('选中主订阅节点：显示主订阅，多订阅时标注主订阅名', () {
      final traffic = _state(
        nodes: [_primaryNode, _thirdNode],
        selected: '主节点-直连',
      ).homeTraffic;
      expect(traffic.userinfo?.used, 300);
      expect(traffic.isPrimary, isTrue);
      expect(traffic.subscriptionName, '主订阅');
      expect(traffic.labelWithName, isTrue);
    });

    test('选中第三方节点：显示第三方 userinfo，不冒充主订阅', () {
      final traffic = _state(
        nodes: [_primaryNode, _thirdNode],
        selected: '第三方节点-直连',
      ).homeTraffic;
      expect(traffic.userinfo?.used, 2147483648);
      expect(traffic.isPrimary, isFalse);
      expect(traffic.subscriptionName, '第三方订阅');
      expect(traffic.labelWithName, isTrue);
    });

    test('关主订阅、只剩第三方：第三方照常显示', () {
      final traffic = _state(
        nodes: [_thirdNode],
        selected: '第三方节点-直连',
        primaryEnabled: false,
      ).homeTraffic;
      expect(traffic.userinfo?.used, 2147483648);
      expect(traffic.subscriptionName, '第三方订阅');
    });

    test('第三方无 userinfo：为 null（显示 —），不回落主订阅数字', () {
      final state = NodesState(
        nodes: [_primaryNode, _thirdNode],
        userinfo: _primaryInfo,
        status: NodesStatus.loaded,
        selectedNodeName: '第三方节点-直连',
        subscriptionSummaries: [
          _summary(
            id: 'primary',
            name: '主订阅',
            isPrimary: true,
            userinfo: _primaryInfo,
          ),
          _summary(id: 'custom_1', name: '第三方订阅', isPrimary: false),
        ],
      );
      expect(state.homeTraffic.userinfo, isNull);
      expect(state.homeTraffic.subscriptionName, '第三方订阅');
    });

    test('选中手动单节点：无流量数据并标手动', () {
      final traffic = _state(
        nodes: [_primaryNode, _manualNode],
        selected: '手动节点',
      ).homeTraffic;
      expect(traffic.userinfo, isNull);
      expect(traffic.isManual, isTrue);
    });

    test('无节点且无主订阅：回落第一条有 userinfo 的启用订阅', () {
      final traffic = _state(primaryEnabled: false).homeTraffic;
      expect(traffic.userinfo?.used, 2147483648);
      expect(traffic.subscriptionName, '第三方订阅');
    });

    test('单条主订阅：不标注订阅名（保持全部节点原文案）', () {
      final traffic = _state(
        nodes: [_primaryNode],
        selected: '主节点-直连',
        withThird: false,
      ).homeTraffic;
      expect(traffic.userinfo?.used, 300);
      expect(traffic.labelWithName, isFalse);
    });
  });

  group('首页六卡跟随当前订阅（widget）', () {
    late Directory tmpDir;
    late CoreService service;
    late _FakePlugin plugin;
    late String closedApiBaseUrl;
    late _StubNodesNotifier stub;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      tmpDir = await Directory.systemTemp.createTemp('home-traffic-095-');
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

    Future<void> pumpHome(WidgetTester tester, NodesState initial) async {
      stub = _StubNodesNotifier(initial);
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            coreServiceProvider.overrideWithValue(service),
            nodesProvider.overrideWith(() => stub),
            clashApiClientProvider.overrideWithValue(
              ClashApiClient(baseUrl: closedApiBaseUrl),
            ),
            remoteConfigProvider.overrideWith(
              () => _StubRemoteConfigNotifier(),
            ),
            announcementsProvider.overrideWith((ref) async => []),
          ],
          child: MaterialApp(
            theme: AppThemes.night.themeData,
            home: Scaffold(
              body: HomePage(appName: '哲学系', onGoToMe: () {}),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
    }

    testWidgets('跨订阅切换节点：六卡跟随切换（主→第三方→主）', (tester) async {
      await pumpHome(
        tester,
        _state(nodes: [_primaryNode, _thirdNode], selected: '主节点-直连'),
      );
      // 主订阅口径：已用/总量、剩余、口径格与小字都标主订阅。
      expect(find.text('300 B / 1000 B'), findsOneWidget);
      expect(find.text('700 B'), findsOneWidget);
      expect(find.text('主订阅'), findsOneWidget);
      expect(find.textContaining('流量口径：主订阅'), findsOneWidget);
      expect(find.textContaining('剩 30 天'), findsOneWidget);

      // 切到第三方订阅的节点：六卡整套跟随第三方。
      stub.switchTo('第三方节点-直连');
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('当前节点：第三方节点-直连'), findsOneWidget);
      expect(find.text('2 GB / 10 GB'), findsOneWidget);
      expect(find.text('8 GB'), findsOneWidget);
      expect(find.text('第三方订阅'), findsOneWidget);
      expect(find.textContaining('流量口径：第三方订阅'), findsOneWidget);
      expect(find.textContaining('剩 60 天'), findsOneWidget);
      expect(find.text('300 B / 1000 B'), findsNothing);

      // 切回主订阅节点：六卡跟随切回。
      stub.switchTo('主节点-直连');
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('300 B / 1000 B'), findsOneWidget);
      expect(find.text('2 GB / 10 GB'), findsNothing);
    });

    testWidgets('关主订阅只用第三方：六卡显示第三方流量', (tester) async {
      await pumpHome(
        tester,
        _state(
          nodes: [_thirdNode],
          selected: '第三方节点-直连',
          primaryEnabled: false,
        ),
      );
      expect(find.text('2 GB / 10 GB'), findsOneWidget);
      expect(find.text('8 GB'), findsOneWidget);
      expect(find.text('第三方订阅'), findsOneWidget);
      expect(find.textContaining('剩 60 天'), findsOneWidget);
    });

    testWidgets('第三方无 userinfo：三格 — 并写明哪条订阅没给', (tester) async {
      await pumpHome(
        tester,
        NodesState(
          nodes: [_primaryNode, _thirdNode],
          userinfo: _primaryInfo,
          status: NodesStatus.loaded,
          selectedNodeName: '第三方节点-直连',
          subscriptionSummaries: [
            _summary(
              id: 'primary',
              name: '主订阅',
              isPrimary: true,
              userinfo: _primaryInfo,
            ),
            _summary(id: 'custom_1', name: '第三方订阅', isPrimary: false),
          ],
        ),
      );
      // 实时速率＋已用/总量＋剩余＋到期四格都是 —（不冒充主订阅）。
      expect(find.text('—'), findsNWidgets(4));
      expect(find.text('300 B / 1000 B'), findsNothing);
      expect(find.textContaining('当前订阅「第三方订阅」未提供流量数据'), findsOneWidget);
    });

    testWidgets('六卡平面面：首页 BackdropFilter 只剩悬浮 chrome', (tester) async {
      await pumpHome(
        tester,
        _state(nodes: [_primaryNode, _thirdNode], selected: '主节点-直连'),
      );
      // 六卡全是 flat；当前节点卡/出口卡/分段/顶栏仍是真玻璃。
      final cards = tester.widgetList<GlassCard>(find.byType(GlassCard));
      expect(cards.where((c) => c.flat).length, 6);
      final filters = tester.widgetList(find.byType(BackdropFilter)).length;
      // 改前：六卡 6＋当前节点/出口 2＋分段 1＋顶栏 1＝10；
      // 改后：2＋1＋1＝4。
      expect(filters, 4);
    });
  });

  group('平面玻璃面（前台峰值）', () {
    testWidgets('像素对比：flat 面与真玻璃面在渐变底上接近', (tester) async {
      tester.view.physicalSize = const Size(800, 400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final boundaryKey = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemes.night.themeData,
          home: Scaffold(
            body: RepaintBoundary(
              key: boundaryKey,
              child: GlassBackground(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      Expanded(
                        child: GlassCard(
                          height: 200,
                          child: Center(child: Text('真玻璃')),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: GlassCard(
                          flat: true,
                          height: 200,
                          child: Center(child: Text('平面面')),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      // 真玻璃一块 BackdropFilter，平面面零层。
      expect(find.byType(BackdropFilter), findsOneWidget);

      final boundary =
          boundaryKey.currentContext!.findRenderObject()
              as RenderRepaintBoundary;
      // toImage/toByteData 是真异步，必须全程在 runAsync 里
      // （在 testWidgets 的 fake 时间区 await 永远等不到）。
      late int imageWidth;
      late List<int> rgba;
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1.0);
        imageWidth = image.width;
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        rgba = data!.buffer.asUint8List();
        // 截图留档供观感核对（/tmp，不进仓）。
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('/tmp/flat-vs-glass-095.png')
            .writeAsBytes(png!.buffer.asUint8List());
      });
      (int, int, int) pixel(int x, int y) {
        final i = (y * imageWidth + x) * 4;
        return (rgba[i], rgba[i + 1], rgba[i + 2]);
      }

      // 两卡内部对应位置采样（避开文字与边框）：左卡 x=60，
      // 右卡同相对位置 x=60+392（卡宽 376＋间距 16）。
      for (final y in [60, 120, 180]) {
        final glass = pixel(60, y);
        final flat = pixel(60 + 392, y);
        // 渐变底模糊后还是渐变，差异只剩 saturate 1.85 对
        // 底色的增艳；每通道差应在个位数到十几以内。
        expect(
          (glass.$1 - flat.$1).abs(),
          lessThanOrEqualTo(16),
          reason: 'y=$y glass=$glass flat=$flat',
        );
        expect(
          (glass.$2 - flat.$2).abs(),
          lessThanOrEqualTo(16),
          reason: 'y=$y glass=$glass flat=$flat',
        );
        expect(
          (glass.$3 - flat.$3).abs(),
          lessThanOrEqualTo(16),
          reason: 'y=$y glass=$glass flat=$flat',
        );
      }
    });

    testWidgets('节点行平面面：展开分组后行内零 BackdropFilter', (tester) async {
      SharedPreferences.setMockInitialValues({});
      // 真文件/网络 IO 必须在 runAsync 里（testWidgets 本体是
      // fake 时间区，直接 await 永远等不到完成）。
      late Directory tmpDir;
      late _FakePlugin plugin;
      late CoreService service;
      late String closedApiBaseUrl;
      await tester.runAsync(() async {
        tmpDir = await Directory.systemTemp.createTemp('flat-nodes-095-');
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
      addTearDown(() async {
        service.dispose();
        await plugin.close();
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });

      final nodes = [
        for (var i = 0; i < 30; i++)
          _node('节点$i', 'custom_1', '第三方订阅', '203.0.113.${i + 1}'),
      ];
      tester.view.physicalSize = const Size(480, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            coreServiceProvider.overrideWithValue(service),
            nodesProvider.overrideWith(
              () => _StubNodesNotifier(
                _state(nodes: nodes, selected: '节点0', primaryEnabled: false),
              ),
            ),
            clashApiClientProvider.overrideWithValue(
              ClashApiClient(baseUrl: closedApiBaseUrl),
            ),
            remoteConfigProvider.overrideWith(
              () => _StubRemoteConfigNotifier(),
            ),
            announcementsProvider.overrideWith((ref) async => []),
            announcementServiceProvider.overrideWithValue(
              _FakeAnnouncementService(),
            ),
            subscriptionAutoRefreshProvider.overrideWithValue(
              _FakeAutoRefresh(),
            ),
            subscriptionServiceProvider.overrideWithValue(
              _FakeSubscriptionService(),
            ),
            authProvider.overrideWith(() => _StubAuthNotifier()),
          ],
          child: MaterialApp(
            theme: AppThemes.night.themeData,
            home: const AppShell(appName: '哲学系'),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(
        find.descendant(
          of: find.byType(BottomNavigationBar),
          matching: find.byIcon(AppIcons.globe),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text('第三方订阅（30）'));
      await tester.pump(const Duration(milliseconds: 500));

      final rowCards = tester.widgetList<GlassCard>(
        find.descendant(
          of: find.byType(NodesPage),
          matching: find.byType(GlassCard),
        ),
      );
      expect(rowCards.length, greaterThan(5));
      expect(rowCards.every((c) => c.flat), isTrue);
      // 节点页内 BackdropFilter 只剩顶栏一层（改前每行一层，
      // 可视区＋缓存区约 20 层）。
      final pageFilters = tester
          .widgetList(
            find.descendant(
              of: find.byType(NodesPage),
              matching: find.byType(BackdropFilter),
            ),
          )
          .length;
      expect(pageFilters, lessThanOrEqualTo(1));
      // 入场动画播完后 AnimatedOpacity 撤掉，不留离屏层。
      await tester.pump(const Duration(seconds: 2));
      final fadeRows = tester.widgetList(
        find.descendant(
          of: find.byType(NodesPage),
          matching: find.byType(AnimatedOpacity),
        ),
      );
      expect(fadeRows.length, lessThanOrEqualTo(12));
    });
  });
}
