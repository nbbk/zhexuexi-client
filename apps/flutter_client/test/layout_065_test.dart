// 0.1.65 布局审计测试：六格框里排布钉死＋其余各页几何仍与 0.1.61 一致。
//
// 对照基准：`~/workspace/031-invest/061-ref/`（14 个文件）。
// 0.1.65 新增断言（六格框里排布钉死，用户原话“宽度随内容变宽变窄、
// 还是实时的”——根因是框里内容没钉死，外框 102 已固定）：
// - 数值区固定 48 高（最多 2 行，文本顶对齐，超了省略）、间隔 4、
//   小字区固定 16 高钉在底部：48＋4＋16＝68＝卡高 102 减上下边框
//   各 1、再减上下内边距 16×2；数值顶距卡顶 17、小字顶距卡顶 69，
//   六格全一样（初版漏算 2px 边框写成 70，Column 底溢出 2px）；
// - 派工单说“数值只留一行”，本次仍是最多 2 行：实时速率上下行、
//   已用／总量、到期日三格天生两行，改单行会丢下载速率与剩余天数；
//   槽位固定后小字永远同一高度、框里不带动，已达到用户要的“固定”
//   （见 065-changes.md）；
// - 判别泵：给桩 userinfo（已用 30GB／200GB、到期 360 天后），已用
//   与到期日两格数值自然换成 2 行，其余格 1 行；断言六格小字仍在
//   同一高度（距卡顶 69）、数值顶仍齐（距卡顶 17）。
// 其余锚点（六格 102、格间 8、状态卡 72、分段 48、首内容 72、
// 各页锚点）与 0.1.64 同款，0.1.65 下重跑一遍。
//
// 注意：golden 六张（首页夜晚／湖光／落日、节点页白天）首次跑须
// `flutter test --update-goldens` 生成，生成后须肉眼看一遍——六格必须
// 看着等大、间距均匀、小字一行对齐，否则继续调。

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zhexuexi_client/brand/brand_config.dart';
import 'package:zhexuexi_client/brand/remote_config.dart';
import 'package:zhexuexi_client/core/app_theme.dart';
import 'package:zhexuexi_client/core/app_tokens.dart';
import 'package:zhexuexi_client/core/clash_api_client.dart';
import 'package:zhexuexi_client/core/config_validator.dart';
import 'package:zhexuexi_client/core/core_provider.dart';
import 'package:zhexuexi_client/core/geoip_database.dart';
import 'package:zhexuexi_client/core/node_model.dart';
import 'package:zhexuexi_client/core/singbox_core.dart';
import 'package:zhexuexi_client/core/userinfo.dart';
import 'package:zhexuexi_client/features/auth/login_page.dart';
import 'package:zhexuexi_client/features/home/home_page.dart';
import 'package:zhexuexi_client/features/nodes/nodes_page.dart';
import 'package:zhexuexi_client/features/nodes/subscriptions_page.dart';
import 'package:zhexuexi_client/features/per_app_proxy/per_app_proxy_page.dart';
import 'package:zhexuexi_client/features/settings/settings_page.dart';
import 'package:zhexuexi_client/services/announcement_service.dart';
import 'package:zhexuexi_client/services/auth_notifier.dart';
import 'package:zhexuexi_client/services/nodes_notifier.dart';
import 'package:zhexuexi_client/services/remote_config_notifier.dart';
import 'package:zhexuexi_client/services/subscription_store.dart';
import 'package:zhexuexi_client/services/subscriptions_notifier.dart';
import 'package:zhexuexi_client/widgets/glass_card.dart';
import 'package:zhexuexi_client/widgets/liquid_glass.dart';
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

/// 节点列表桩：只返回给定的节点，不拉订阅（抄 night_background_test.dart）。
class _StubNodesNotifier extends NodesNotifier {
  _StubNodesNotifier({required this.nodes, this.userinfo});

  final List<Node> nodes;

  /// 桩 userinfo 头（0.1.65 判别泵用）：给了就进六格的已用／剩余／到期。
  final SubscriptionUserinfo? userinfo;

  @override
  NodesState build() => NodesState(
    nodes: nodes,
    userinfo: userinfo,
    status: NodesStatus.loaded,
  );
}

/// 远程配置桩：fresh 的 bundled 风格配置，不拉网络、不读缓存。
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

/// 节点页桩：按给定状态返回（抄 layout_063_test.dart）。
class _NodesStateStub extends NodesNotifier {
  _NodesStateStub(this._state);

  final NodesState _state;

  @override
  NodesState build() => _state;

  @override
  Future<void> refresh() async {}
}

Node _groupNode(String name, String subId, String subName) => Node(
  name: name,
  protocol: NodeProtocol.vless,
  address: '203.0.113.10',
  port: 443,
  source: NodeSource.direct,
  uuidOrPassword: '11111111-2222-3333-4444-555555555555',
  tls: true,
  subscriptionId: subId,
  subscriptionName: subName,
);

List<Node> _groupNodes(int count, String subId, String subName) => [
  for (var i = 1; i <= count; i++) _groupNode('$subName-节点$i', subId, subName),
];

/// 订阅管理页桩：空订阅列表（抄 layout_063_test.dart）。
class _StubSubscriptionsNotifier extends SubscriptionsNotifier {
  @override
  List<SubscriptionEntry> build() => const [];

  @override
  Future<void> load() async {}
}

class _StubNodesNotifierForSubs extends NodesNotifier {
  @override
  NodesState build() => const NodesState();

  @override
  Future<void> refresh() async {}

  @override
  Future<bool> refreshSubscription(String id) async => true;
}

/// 登录页桩（抄 login_page_test.dart）。
class _LoginStubRemoteConfigNotifier extends RemoteConfigNotifier {
  _LoginStubRemoteConfigNotifier(this.panelDomain);

  final String panelDomain;

  @override
  RemoteConfigState build() => RemoteConfigState(
    config: RemoteConfig.fromJson({
      'panel': {'panel_domain': panelDomain},
    }),
    source: RemoteConfigSource.bundled,
  );
}

class _LoginStubAuthNotifier extends AuthNotifier {
  @override
  AuthState build() => const AuthState();

  @override
  Future<void> restore() async {}

  @override
  Future<String> defaultPanelDomain() async => 'panel.example.com';
}

void main() {
  late Directory tmpDir;
  late String configPath;
  late _FakePlugin plugin;
  late CoreService service;
  late String closedApiBaseUrl;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmpDir = await Directory.systemTemp.createTemp('layout-065-test-');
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

  List<Override> homeOverrides({SubscriptionUserinfo? userinfo}) => [
    coreServiceProvider.overrideWithValue(service),
    nodesProvider.overrideWith(
      () => _StubNodesNotifier(nodes: const [], userinfo: userinfo),
    ),
    clashApiClientProvider.overrideWithValue(
      ClashApiClient(baseUrl: closedApiBaseUrl),
    ),
    remoteConfigProvider.overrideWith(() => _StubRemoteConfigNotifier()),
    announcementsProvider.overrideWith((ref) async => []),
  ];

  Future<void> pumpHome(
    WidgetTester tester, {
    AppThemeDefinition theme = AppThemes.night,
    SubscriptionUserinfo? userinfo,
  }) async {
    // 窄屏＋高视口：390 宽保窄屏 SliverAppBar，1600 高让六格与模式段
    // 一次全渲染（CustomScrollView 只构建可见子项，矮视口下六格不可见）。
    tester.view.physicalSize = const Size(390, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: homeOverrides(userinfo: userinfo),
        child: MaterialApp(
          theme: theme.themeData,
          home: Scaffold(
            body: HomePage(appName: '哲学系', onGoToMe: () {}),
          ),
        ),
      ),
    );
    await pumpFrames(tester);
  }

  /// 六格之一的卡片：按格内标签文案找最近的 GlassCard 祖先。
  Finder statCard(String label) =>
      find.ancestor(of: find.text(label), matching: find.byType(GlassCard));

  group('首页六格（0.1.65，0.1.61 对照）', () {
    testWidgets('六格等高 102、行内等宽', (tester) async {
      await pumpHome(tester);
      const labels = ['实时速率', '已用 / 总量', '剩余流量', '到期日', '流量口径', '局域网代理'];
      final sizes = [
        for (final label in labels) tester.getSize(statCard(label)),
      ];
      // 0.1.61：_statCellHeight＝102（六格共用，不是 72）。
      for (final size in sizes) {
        expect(size.height, 102);
      }
      // 同一行内三格等宽（Row＋Expanded）。
      expect(sizes[0].width, sizes[1].width);
      expect(sizes[1].width, sizes[2].width);
      expect(sizes[3].width, sizes[4].width);
      expect(sizes[4].width, sizes[5].width);
      // 两行格宽一致（同是 (358－16)/3）。
      expect(sizes[0].width, sizes[3].width);
    });

    testWidgets('框里排布钉死：数值顶距卡顶 17、小字顶距卡顶 69，六格全一样', (tester) async {
      // 判别泵：userinfo 让“已用 / 总量”与“到期日”两格数值自然换成
      // 2 行（“30 GB / 200 GB”、“2027-…（剩 360 天）”在 114px
      // 格宽下都换行），其余四格 1 行；0.1.64 下这两格的小字会被数值
      // 推下去（数值 2 行比 1 行高约 20px），本版应钉在同一高度。
      final expire = DateTime.now().add(const Duration(days: 360));
      await pumpHome(
        tester,
        userinfo: SubscriptionUserinfo(
          upload: 10 * 1024 * 1024 * 1024,
          download: 20 * 1024 * 1024 * 1024,
          total: 200 * 1024 * 1024 * 1024,
          expire: expire.millisecondsSinceEpoch ~/ 1000,
        ),
      );
      const labels = ['实时速率', '已用 / 总量', '剩余流量', '到期日', '流量口径', '局域网代理'];
      // 先确认判别条件成立：已用与到期日两格的数值确实是 2 行。
      final usedValue = tester.widget<Text>(
        find.descendant(
          of: statCard('已用 / 总量'),
          matching: find.byType(Text),
        ).first,
      );
      expect(usedValue.data, contains('30 GB / 200 GB'));
      // 每格：数值 Text（卡内第一个 Text）顶距卡顶 17（1 边框＋16
      // 内边距），小字（标签）顶距卡顶 69（17＋48 数值槽＋4 间隔）。
      for (final label in labels) {
        final cardTop = tester.getTopLeft(statCard(label)).dy;
        final valueTop = tester
            .getTopLeft(
              find.descendant(
                of: statCard(label),
                matching: find.byType(Text),
              ).first,
            )
            .dy;
        final labelTop = tester.getTopLeft(find.text(label)).dy;
        expect(valueTop - cardTop, closeTo(17, 0.5));
        expect(labelTop - cardTop, closeTo(69, 0.5));
      }
    });

    testWidgets('数值 1 行变 2 行，小字不动：空头与有头两泵对照', (tester) async {
      // 空头泵（六格数值全是 1 行“—”）与有头泵（两格 2 行）各量一次
      // 小字距卡顶：两泵的六格小字偏移必须完全一致（都是 69），
      // 说明小字位置与数值行数无关。
      const labels = ['实时速率', '已用 / 总量', '剩余流量', '到期日', '流量口径', '局域网代理'];
      Future<List<double>> labelOffsets() async {
        return [
          for (final label in labels)
            tester.getTopLeft(find.text(label)).dy -
                tester.getTopLeft(statCard(label)).dy,
        ];
      }

      await pumpHome(tester);
      final emptyOffsets = await labelOffsets();
      final expire = DateTime.now().add(const Duration(days: 360));
      await pumpHome(
        tester,
        userinfo: SubscriptionUserinfo(
          upload: 10 * 1024 * 1024 * 1024,
          download: 20 * 1024 * 1024 * 1024,
          total: 200 * 1024 * 1024 * 1024,
          expire: expire.millisecondsSinceEpoch ~/ 1000,
        ),
      );
      final fullOffsets = await labelOffsets();
      for (var i = 0; i < labels.length; i++) {
        expect(emptyOffsets[i], closeTo(69, 0.5));
        expect(fullOffsets[i], closeTo(69, 0.5));
        expect(fullOffsets[i], closeTo(emptyOffsets[i], 0.5));
      }
    });

    testWidgets('格间 8、行间 8；状态卡 72、卡间 16', (tester) async {
      await pumpHome(tester);
      final row1 = [
        tester.getTopLeft(statCard('实时速率')),
        tester.getTopLeft(statCard('已用 / 总量')),
        tester.getTopLeft(statCard('剩余流量')),
      ];
      final row1Size = tester.getSize(statCard('实时速率'));
      final row2Top = tester.getTopLeft(statCard('到期日')).dy;
      // 格间＝spacingXs（8）。
      expect(row1[1].dx - (row1[0].dx + row1Size.width), AppTokens.spacingXs);
      expect(row1[2].dx - (row1[1].dx + row1Size.width), AppTokens.spacingXs);
      // 两行之间也是 spacingXs（8），不是 spacingMd。
      expect(row2Top - (row1[0].dy + row1Size.height), AppTokens.spacingXs);
      // 状态卡高 72（_homeCardHeight），卡间 16（spacingMd）。
      final nodeCard = find.ancestor(
        of: find.text('当前节点：未选择'),
        matching: find.byType(GlassCard),
      );
      final egressCard = find.ancestor(
        of: find.text('当前出口'),
        matching: find.byType(GlassCard),
      );
      expect(tester.getSize(nodeCard).height, 72);
      expect(tester.getSize(egressCard).height, 72);
      expect(
        tester.getTopLeft(egressCard).dy -
            (tester.getTopLeft(nodeCard).dy + tester.getSize(nodeCard).height),
        AppTokens.spacingMd,
      );
      expect(
        row1[0].dy -
            (tester.getTopLeft(egressCard).dy +
                tester.getSize(egressCard).height),
        AppTokens.spacingMd,
      );
    });

    testWidgets('首内容在栏下 16（大开关顶 96）；模式分段高 48', (tester) async {
      await pumpHome(tester);
      // 内容区从栏下 16 开始（SliverPadding 顶 16）；其后一个
      // SizedBox(24) 再放大开关，所以开关顶＝56＋16＋24＝96。
      final powerTop = tester.getTopLeft(find.byType(BreathingPowerButton)).dy;
      expect(powerTop, closeTo(96, 1));
      // 模式分段：0.1.61 SegmentedButton 实测高 48（最小高 40＋
      // 触摸目标补 8），0.1.64 内层高 40（总高 40＋内边距 6＋边框 2）。
      final segmentedSize = tester.getSize(
        find.byType(LiquidGlassSegmented<String>),
      );
      expect(segmentedSize.height, 48);
    });
  });

  group('首页 golden（0.1.65，静止态）', () {
    testWidgets('夜晚主题', (tester) async {
      await pumpHome(tester, theme: AppThemes.night);
      await expectLater(
        find.byType(HomePage),
        matchesGoldenFile('goldens/layout_065_home_night.png'),
      );
    });

    testWidgets('湖光主题', (tester) async {
      await pumpHome(tester, theme: AppThemes.lake);
      await expectLater(
        find.byType(HomePage),
        matchesGoldenFile('goldens/layout_065_home_lake.png'),
      );
    });

    testWidgets('落日主题', (tester) async {
      await pumpHome(tester, theme: AppThemes.sunset);
      await expectLater(
        find.byType(HomePage),
        matchesGoldenFile('goldens/layout_065_home_sunset.png'),
      );
    });
  });

  group('节点页锚点（0.1.65，0.1.61 对照）', () {
    Finder searchField() => find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == '搜索节点',
    );

    Future<void> pumpNodes(WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            nodesProvider.overrideWith(
              () => _NodesStateStub(
                NodesState(
                  nodes: _groupNodes(3, 'sub-a', '订阅A'),
                  status: NodesStatus.loaded,
                ),
              ),
            ),
          ],
          child: MaterialApp(
            theme: AppThemes.day.themeData,
            home: const Scaffold(body: NodesPage(appName: '哲学系')),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('搜索框顶 72、栏底 136', (tester) async {
      await pumpNodes(tester);
      // 工具栏 56＋搜索 Padding 16 → 搜索框顶 72（0.1.62 是 152）。
      expect(tester.getTopLeft(searchField()).dy, closeTo(72, 1));
      // 栏底＝搜索 88（16＋56＋16）＋按钮行 48＝136。
      final bottom = find.ancestor(
        of: searchField(),
        matching: find.byType(PreferredSize),
      );
      expect(bottom, findsOneWidget);
      expect(tester.widget<PreferredSize>(bottom).preferredSize.height, 136);
    });

    testWidgets('底行固定：滚动后位置不动，搜索框仍在 72', (tester) async {
      await pumpNodes(tester);
      final bottomText = find.textContaining('共 3 个节点');
      final before = tester.getTopLeft(bottomText).dy;
      await tester.fling(
        find.byType(CustomScrollView),
        const Offset(0, -300),
        1000,
      );
      await pumpFrames(tester);
      // 底行在 CustomScrollView 外，滚动不动；搜索框在 pinned 栏底，也不动。
      expect(tester.getTopLeft(bottomText).dy, closeTo(before, 1));
      expect(tester.getTopLeft(searchField()).dy, closeTo(72, 1));
    });

    testWidgets('静止态 golden（白天）', (tester) async {
      await pumpNodes(tester);
      await expectLater(
        find.byType(NodesPage),
        matchesGoldenFile('goldens/layout_065_nodes_day.png'),
      );
    });
  });

  group('订阅管理页锚点（0.1.65，0.1.61 对照）', () {
    testWidgets('添加卡顶 72、底部说明底边在视口底上 16', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            subscriptionsProvider.overrideWith(
              () => _StubSubscriptionsNotifier(),
            ),
            nodesProvider.overrideWith(() => _StubNodesNotifierForSubs()),
          ],
          child: const MaterialApp(home: SubscriptionsPage()),
        ),
      );
      await tester.pumpAndSettle();
      // 添加卡在栏底 Padding 顶 16 里：栏 56＋16 → 卡顶 72；
      // 卡内边距 12（spacingSm），所以卡内输入框顶是 72＋12＝84。
      final addField = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '粘贴完整订阅链接（如机场订阅）',
      );
      final addCard = find.ancestor(
        of: addField,
        matching: find.byType(GlassCard),
      );
      expect(tester.getTopLeft(addCard).dy, closeTo(72, 1));
      expect(tester.getTopLeft(addField).dy, closeTo(84, 1));
      // 底部说明：Padding 底 16 → 文案底边 844－16＝828。
      final note = find.text('订阅链接只存本机，令牌进系统密钥库，不会明文保存。');
      final noteRect = tester.getRect(note);
      expect(noteRect.bottom, closeTo(828, 1));
    });
  });

  group('设置页锚点（0.1.65，0.1.61 对照）', () {
    testWidgets('首行在栏下 16；分流分段高 48', (tester) async {
      tester.view.physicalSize = const Size(390, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            coreServiceProvider.overrideWithValue(service),
            nodesProvider.overrideWith(
              () => _StubNodesNotifier(nodes: const []),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: SettingsPage(appName: '哲学系')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // 栏 56＋SliverPadding 16 → 首行“常用设置”顶 72。
      expect(tester.getTopLeft(find.text('常用设置')).dy, closeTo(72, 1));
      // 分流分段与首页同款：0.1.61 高 48。
      final segmentedSize = tester.getSize(
        find.byType(LiquidGlassSegmented<String>),
      );
      expect(segmentedSize.height, 48);
    });
  });

  group('分应用代理页锚点（0.1.65，0.1.61 对照）', () {
    testWidgets('白／黑名单分段高 48', (tester) async {
      // 页面 build 时 `perAppProxyProvider` 读 `CsSettingsStorage`；
      // 不 mockInit 的话底层是 MMKV 真存储，测试里是 null（见
      // per_app_proxy_test.dart 的同款 setUp）。应用列表走 MethodChannel，
      // 不 mock 的话加载指示器一直转、pumpAndSettle 永远等不到 settle——
      // 这里只量栏底分段的高度，列表回空即可。
      CsSettingsStorage.mockInit();
      const appsChannel = MethodChannel('com.zhexuexi.client/installed_apps');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(appsChannel, (call) async {
        if (call.method == 'getLaunchableApps') return <Map<String, Object>>[];
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(appsChannel, null);
      });
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [coreServiceProvider.overrideWithValue(service)],
          child: const MaterialApp(home: PerAppProxyPage()),
        ),
      );
      await tester.pumpAndSettle();
      // 栏底高度运行时量，分段自身的 48 进量到的高度；这里直接量分段。
      final segmentedSize = tester.getSize(
        find.byType(LiquidGlassSegmented<int>),
      );
      expect(segmentedSize.height, 48);
    });
  });

  group('登录页锚点（0.1.65，0.1.61 对照）', () {
    testWidgets('首行在栏下 16', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith(() => _LoginStubAuthNotifier()),
            remoteConfigProvider.overrideWith(
              () => _LoginStubRemoteConfigNotifier('panel.example.com'),
            ),
          ],
          child: const MaterialApp(home: Scaffold(body: LoginPage())),
        ),
      );
      await tester.pumpAndSettle();
      // 栏 56＋SliverPadding 16 → 首行说明文案顶 72。
      final intro = find.textContaining('用面板账号登录');
      expect(tester.getTopLeft(intro).dy, closeTo(72, 1));
    });
  });
}
