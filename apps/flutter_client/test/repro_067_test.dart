// 0.1.67 热修复复现测试：0.1.66 真机翻车（用户 2026-12-11 20:22 安卓截图）。
//
// 现象：更新到 0.1.66 后打开，首页一片空白、底栏四个 tab 跑到屏幕最上面，
// 应用没法用（用户原话“完全坏了”“一片空白”“下面四个菜单跑到最上面了”）。
// 同一台小米上 0.1.65 渲染正常。
// 截图：~/workspace/user/files/1000052362_0_qspq.jpg（945×2048：
// 状态栏下就是四个 tab 标签，下面全是空的深 navy）。
//
// 复现方法：泵真实的 AppShell＋HomePage（不要只泵 HomePage 单页，
// 壳与页的拼装本身就是嫌疑点），手机视口、带真实数据形态（有公告、
// 有选中节点、有 userinfo），断言三点：顶栏“哲学系”在顶部、
// BottomNavigationBar 在屏幕底部（底边贴视口高）、六个框可见。
// 注意测试盲区：测试光栅器上 ui.ImageFilter.isShaderFilterSupported
// 是 false，所有玻璃走 blur 回退，折射路径从来没被测试跑过；
// 本文件先覆盖 blur 回退的布局逻辑，折射路径逐项推演约束（见
// 031-invest/067-changes.md），两条路都要有结论。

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
import 'package:zhexuexi_client/core/userinfo.dart';
import 'package:zhexuexi_client/services/announcement_service.dart';
import 'package:zhexuexi_client/services/auth_notifier.dart';
import 'package:zhexuexi_client/services/nodes_notifier.dart';
import 'package:zhexuexi_client/services/remote_config_notifier.dart';
import 'package:zhexuexi_client/services/subscription_auto_refresh.dart';
import 'package:zhexuexi_client/services/subscription_service.dart';
import 'package:zhexuexi_client/widgets/app_shell.dart';
import 'package:zhexuexi_client/widgets/glass_card.dart';
import 'package:zhexuexi_client/widgets/power_button.dart';

/// 插件 fake：只记调用、不碰平台通道（抄 night_background_test.dart）。
class _FakePlugin extends FlutterSingBox {
  final _stateController = StreamController<ProxyState>.broadcast();

  @override
  Stream<ProxyState> get proxyStateStream => _stateController.stream;

  @override
  Stream<List<ClientLog>> get logStream => Stream<List<ClientLog>>.empty();

  @override
  Future<void> init() async {}

  @override
  Future<void> startVpn() async => _stateController.add(const ProxyStarted());

  @override
  Future<void> stopVpn() async => _stateController.add(const ProxyStopped());

  @override
  Future<void> serviceReload() async =>
      _stateController.add(const ProxyStarted());

  @override
  Future<String> getSingBoxVersion() async => '1.14.4';

  Future<void> close() => _stateController.close();
}

/// geoip 库 fake（0.1.35）：只返回固定路径，不碰 rootBundle 与 path_provider。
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

/// 节点列表桩：一个已选中的节点＋用户截图真值的 userinfo（抄 layout_065）。
class _StubNodesNotifier extends NodesNotifier {
  _StubNodesNotifier({required this.nodes, this.userinfo, this.selected});

  final List<Node> nodes;
  final SubscriptionUserinfo? userinfo;
  final String? selected;

  @override
  NodesState build() => NodesState(
    nodes: nodes,
    userinfo: userinfo,
    selectedNodeName: selected,
    status: NodesStatus.loaded,
  );
}

Node _node(String name) => Node(
  name: name,
  protocol: NodeProtocol.vless,
  address: '203.0.113.1',
  port: 443,
  uuidOrPassword: '11111111-2222-3333-4444-555555555555',
  tls: true,
  sni: 'example.com',
  source: NodeSource.direct,
);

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
  Future<String> defaultPanelDomain() async => 'ccpanel.jiankong.cf';

  @override
  Future<void> logout() async {
    state = const AuthState();
  }
}

class _FakeAnnouncementService extends AnnouncementService {
  _FakeAnnouncementService(this.notice);

  final String? notice;

  @override
  Future<String?> fetchNotice() async => notice;

  @override
  Future<List<Announcement>> fetchAnnouncements() async => notice == null
      ? const []
      : [
          Announcement(
            id: 'test-1',
            title: '',
            body: notice!,
            createdAt: DateTime(2026, 11, 26, 9),
          ),
        ];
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
  late String configPath;
  late _FakePlugin plugin;
  late CoreService service;
  late String closedApiBaseUrl;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmpDir = await Directory.systemTemp.createTemp('repro-067-test-');
    configPath = '${tmpDir.path}/using_config.json';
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
    final probe = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    closedApiBaseUrl = 'http://127.0.0.1:${probe.port}';
    await probe.close();
  });

  tearDown(() async {
    service.dispose();
    await plugin.close();
    if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
  });

  /// 大开关呼吸动画常驻循环，pumpAndSettle 永远等不到 settle，
  /// 首页一律用定步进（抄 home_page_test.dart 的 pumpFrames）。
  Future<void> pumpFrames(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// 用户截图真值：已用 28.8 GB／200 GB、剩余 171.2 GB、
  /// 到期 2027-12-07（剩 361 天）；公告是用户那条开发测试公告。
  List<Override> shellOverrides() => [
    coreServiceProvider.overrideWithValue(service),
    nodesProvider.overrideWith(
      () => _StubNodesNotifier(
        nodes: [_node('美国-洛杉矶9929-reality-443-A')],
        selected: '美国-洛杉矶9929-reality-443-A',
        userinfo: SubscriptionUserinfo(
          upload: 10 * 1024 * 1024 * 1024,
          download: 18 * 1024 * 1024 * 1024 + 800 * 1024 * 1024,
          total: 200 * 1024 * 1024 * 1024,
          expire: DateTime(2027, 12, 7).millisecondsSinceEpoch ~/ 1000,
        ),
      ),
    ),
    clashApiClientProvider.overrideWithValue(
      ClashApiClient(baseUrl: closedApiBaseUrl),
    ),
    remoteConfigProvider.overrideWith(() => _StubRemoteConfigNotifier()),
    announcementsProvider.overrideWith(
      (ref) async => [
        Announcement(
          id: 'dev-1',
          title: '',
          body: '发送成功',
          createdAt: DateTime(2026, 12, 11, 15, 30),
        ),
      ],
    ),
    announcementServiceProvider.overrideWithValue(
      _FakeAnnouncementService('发送成功'),
    ),
    subscriptionAutoRefreshProvider.overrideWithValue(_FakeAutoRefresh()),
    subscriptionServiceProvider.overrideWithValue(
      _FakeSubscriptionService(),
    ),
    authProvider.overrideWith(() => _StubAuthNotifier()),
  ];

  Future<void> pumpShell(
    WidgetTester tester, {
    Size viewSize = const Size(390, 844),
    double dpr = 1.0,
  }) async {
    tester.view.physicalSize = viewSize;
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: shellOverrides(),
        child: MaterialApp(
          theme: AppThemes.night.themeData,
          home: const AppShell(appName: '哲学系'),
        ),
      ),
    );
    await pumpFrames(tester);
  }

  /// 六格之一的卡片：按格内标签文案找最近的 GlassCard 祖先。
  Finder statCard(String label) =>
      find.ancestor(of: find.text(label), matching: find.byType(GlassCard));

  group('0.1.67 复现：0.1.66 真机空白＋底栏跑到顶部', () {
    testWidgets('手机视口：顶栏在顶部、底栏在底部、六个框可见', (tester) async {
      await pumpShell(tester);
      // 诊断打印：出问题时直接看各件的位置。
      final navRect = tester.getRect(find.byType(BottomNavigationBar));
      // ignore: avoid_print
      print('0.1.67 底栏 rect: $navRect（视口 390×844）');
      // 顶栏标题“哲学系”在顶部（栏内，y < 56）。SliverAppBar 的
      // render object 是 RenderSliver、不是 RenderBox，不能对它调
      // getRect（0.1.67 复现初版就是这么红的，是测试写法问题，
      // 不是产品问题），只量标题文字的位置。
      expect(find.text('哲学系'), findsWidgets);
      final titleTop = tester.getTopLeft(find.text('哲学系').first).dy;
      expect(titleTop, lessThan(56));
      // 底栏贴着视口底边（底边＝844），不是跑到顶部。
      expect(navRect.bottom, closeTo(844, 1));
      expect(navRect.top, greaterThan(700));
      // 大开关可见（顶约 96），六个框可见且高 102。
      expect(find.byType(BreathingPowerButton), findsOneWidget);
      const labels = [
        '实时速率',
        '已用 / 总量',
        '剩余流量',
        '到期日',
        '流量口径',
        '局域网代理',
      ];
      for (final label in labels) {
        final card = statCard(label);
        expect(card, findsOneWidget, reason: '六格 $label 应可见');
        expect(tester.getSize(card).height, 102);
        expect(tester.getTopLeft(card).dy, lessThan(844));
      }
    });

    testWidgets('真机同款逻辑尺寸（360×800，dpr 3.0）：底栏仍在底部', (tester) async {
      // 注意：tester.view.physicalSize 是物理像素，逻辑尺寸＝
      // 物理尺寸／dpr——360×800 逻辑@dpr 3.0 要填 1080×2400；
      // 初版错填成 360×800 物理（逻辑只剩 120×267），把设置页的
      // ListTile 挤爆了，是测试写法问题，不是产品问题。
      await pumpShell(
        tester,
        viewSize: const Size(1080, 2400),
        dpr: 3.0,
      );
      final navRect = tester.getRect(find.byType(BottomNavigationBar));
      // ignore: avoid_print
      print('0.1.67 底栏 rect（360×800 dpr 3.0）: $navRect');
      expect(navRect.bottom, closeTo(800, 1));
      expect(navRect.top, greaterThan(650));
      expect(find.text('哲学系'), findsWidgets);
    });
  });
}
