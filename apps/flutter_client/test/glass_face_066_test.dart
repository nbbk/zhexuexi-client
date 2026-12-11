// 0.1.66 复现测试：六个框玻璃面宽度＋顶栏公告重叠。
//
// ① 六个框外框大小不一（用户 2026-12-11 安卓实测第一排 173/273/182、
// 第二排 274/178/171；Windows 同样毛病）：根因不在 Row（Row 是三等分
// Expanded＋8px 缝，是对的），在玻璃卡片的面／边框——面和边框是 Stack
// 里的非定位孩子，按内容尺寸画，内容多宽边框就多宽。
// 0.1.65 的 layout_065 测试量的是 GlassCard 的 render box（一律满格，
// 全过），与真机不符；这次量玻璃面本身（带边框＋渐变的那个 Container），
// 修前必须红（六个面宽不等），修后六个等宽、等于 (390−2×16−2×8)/3＝114。
// 另断言数值文字在格内水平居中：修前面比格子窄、贴在格子左侧；
// 修后面撑满格子、文字居中。
//
// ② 顶栏公告重叠：公告卡片滑到置顶栏底下时，夜晚主题顶栏玻璃太透
// （折射面白 .10/.04/.02），跑马灯的字透出来跟“哲学系”标题叠在一起。
// 本测试把一条长公告滚进顶栏底下，取顶栏内标题右侧条带像素的亮度极差：
// 修前大（跑马灯字透出来），修后小（顶栏加实、糊到读不出）。
// 像素采样必须包在 tester.runAsync 里：toImage 是真异步光栅化，直接在
// 测试体里调会让体后收尾那次 pump 等不到帧，测试挂起 10 分钟超时
// （实测：不包 runAsync 时 body 已结束、tearDown 始终不跑；包上后
// 1 秒完成。blur_proof 避开了这坑——它读 golden PNG 文件，不调
// live RepaintBoundary.toImage）。
//
// harness 抄 test/layout_065_test.dart（0.1.65 的做法：复制，不 import
// 测试文件）。视口 390×1600、dpr 1.0、定步进 pumpFrames（大开关呼吸
// 动画常驻，禁用 pumpAndSettle）。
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
import 'package:zhexuexi_client/core/core_provider.dart';
import 'package:zhexuexi_client/core/geoip_database.dart';
import 'package:zhexuexi_client/core/node_model.dart';
import 'package:zhexuexi_client/core/singbox_core.dart';
import 'package:zhexuexi_client/core/userinfo.dart';
import 'package:zhexuexi_client/features/home/home_page.dart';
import 'package:zhexuexi_client/services/announcement_service.dart';
import 'package:zhexuexi_client/services/nodes_notifier.dart';
import 'package:zhexuexi_client/services/remote_config_notifier.dart';
import 'package:zhexuexi_client/widgets/glass_card.dart';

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

void main() {
  late Directory tmpDir;
  late String configPath;
  late _FakePlugin plugin;
  late CoreService service;
  late String closedApiBaseUrl;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmpDir = await Directory.systemTemp.createTemp('glass-face-066-test-');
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

  List<Override> homeOverrides({
    SubscriptionUserinfo? userinfo,
    List<Announcement> announcements = const [],
  }) => [
    coreServiceProvider.overrideWithValue(service),
    nodesProvider.overrideWith(
      () => _StubNodesNotifier(nodes: const [], userinfo: userinfo),
    ),
    clashApiClientProvider.overrideWithValue(
      ClashApiClient(baseUrl: closedApiBaseUrl),
    ),
    remoteConfigProvider.overrideWith(() => _StubRemoteConfigNotifier()),
    announcementsProvider.overrideWith((ref) async => announcements),
  ];

  Future<void> pumpHome(
    WidgetTester tester, {
    AppThemeDefinition theme = AppThemes.night,
    SubscriptionUserinfo? userinfo,
    List<Announcement> announcements = const [],
  }) async {
    // 窄屏＋高视口：390 宽保窄屏 SliverAppBar，1600 高让六格与模式段
    // 一次全渲染（CustomScrollView 只构建可见子项，矮视口下六格不可见）。
    tester.view.physicalSize = const Size(390, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: homeOverrides(
          userinfo: userinfo,
          announcements: announcements,
        ),
        child: MaterialApp(
          theme: theme.themeData,
          home: RepaintBoundary(
            key: const Key('glass-face-066-capture'),
            child: Scaffold(
              body: HomePage(appName: '哲学系', onGoToMe: () {}),
            ),
          ),
        ),
      ),
    );
    await pumpFrames(tester);
  }

  /// 六格之一的卡片：按格内标签文案找最近的 GlassCard 祖先。
  Finder statCard(String label) =>
      find.ancestor(of: find.text(label), matching: find.byType(GlassCard));

  /// 六格之一的玻璃面：卡片子树里带边框＋渐变的那一个 Container
  /// （外层阴影 Container 只有 boxShadow、没有 gradient，不算；
  /// 顶部高光是 DecoratedBox，不是 Container）。
  /// 0.1.65 的教训：量 GlassCard 的 render box 没用——它一律满格，
  /// 全过却与真机不符；这次只认面宽。
  Size faceSize(WidgetTester tester, String label) {
    final faces = find.descendant(
      of: statCard(label),
      matching: find.byWidgetPredicate((w) {
        if (w is! Container) return false;
        final d = w.decoration;
        return d is BoxDecoration &&
            d.gradient != null &&
            d.border != null;
      }),
    );
    expect(faces, findsOneWidget, reason: '$label 格内应恰有一个玻璃面');
    return tester.getSize(faces.first);
  }

  /// 用户截图里的真值（2026-12-11 安卓截图）：已用 28.8 GB／200 GB、
  /// 剩余 171.2 GB、到期 2027-12-07。字节数按 1024 进制取整到 1 位小数
  /// 正好是这两个数（30,923,000,000 字节＝28.799…GB→28.8 GB；
  /// 剩余 183,825,364,800 字节＝171.199…GB→171.2 GB）。
  SubscriptionUserinfo userScreenshotUserinfo() => SubscriptionUserinfo(
    upload: 10923000000,
    download: 20000000000,
    total: 200 * 1024 * 1024 * 1024,
    expire: DateTime(2027, 12, 7).millisecondsSinceEpoch ~/ 1000,
  );

  group('六个框玻璃面等宽（0.1.66，bug ①）', () {
    testWidgets('六个玻璃面等宽、等于 (390−2×16−2×8)/3＝114', (tester) async {
      await pumpHome(tester, userinfo: userScreenshotUserinfo());
      // 先确认判别条件成立：已用与到期日两格的数值确实是用户截图里的值。
      final usedValue = tester.widget<Text>(
        find
            .descendant(
              of: statCard('已用 / 总量'),
              matching: find.byType(Text),
            )
            .first,
      );
      expect(usedValue.data, contains('28.8 GB / 200 GB'));
      final expireValue = tester.widget<Text>(
        find
            .descendant(
              of: statCard('到期日'),
              matching: find.byType(Text),
            )
            .first,
      );
      expect(expireValue.data, contains('2027-12-07'));

      const labels = [
        '实时速率',
        '已用 / 总量',
        '剩余流量',
        '到期日',
        '流量口径',
        '局域网代理',
      ];
      final widths = [
        for (final label in labels) faceSize(tester, label).width,
      ];
      // ignore: avoid_print
      print('0.1.66 六格面宽: $widths');
      for (final w in widths) {
        expect(w, closeTo(114, 0.5));
      }
      for (final label in labels) {
        expect(faceSize(tester, label).height, closeTo(102, 0.5));
      }
    });

    testWidgets('数值文字在格内水平居中（修前面窄、贴格子左侧）', (tester) async {
      await pumpHome(tester, userinfo: userScreenshotUserinfo());
      const labels = [
        '实时速率',
        '已用 / 总量',
        '剩余流量',
        '到期日',
        '流量口径',
        '局域网代理',
      ];
      for (final label in labels) {
        final cardCenter = tester.getCenter(statCard(label)).dx;
        final valueText = find
            .descendant(
              of: statCard(label),
              matching: find.byType(Text),
            )
            .first;
        final valueCenter = tester.getCenter(valueText).dx;
        // ignore: avoid_print
        print('0.1.66 $label 文字中心 $valueCenter，格子中心 $cardCenter');
        expect(valueCenter, closeTo(cardCenter, 0.5));
      }
    });
  });

  group('顶栏公告重叠（0.1.66，bug ②）', () {
    testWidgets('公告滑进顶栏底下时标题区糊到读不出、标题仍在', (tester) async {
      // 一条超长公告（单条循环、无缝滚过顶栏区；标题够长，任何时刻
      // 都有字在采样条带里）。
      const longTitle =
          '这是一条很长的测试公告，用来验证顶栏玻璃是否把滚动内容糊住看不清'
          '这是一条很长的测试公告，用来验证顶栏玻璃是否把滚动内容糊住看不清';
      await pumpHome(
        tester,
        announcements: const [
          Announcement(id: 'a1', title: longTitle, body: ''),
        ],
      );
      expect(find.text(longTitle), findsOneWidget);
      // 公告卡顶在栏下 16（56＋16＝72）、高 72：往上滚 90，卡底
      // （144−90＝54）正好卡进顶栏（0–56）里，跑马灯字在栏下。
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -90));
      await pumpFrames(tester);

      // toImage 是真异步光栅化，须包在 runAsync 里跑（直接在测试体里调
      // 会让体后收尾那次 pump 等不到帧、测试挂起不完成；见 066-changes）。
      final bytes = (await tester.runAsync(() async {
        final boundary =
            tester.renderObject(find.byKey(const Key('glass-face-066-capture')))
                as RenderRepaintBoundary;
        final img = await boundary.toImage(pixelRatio: 1.0);
        final data = await img.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        img.dispose();
        return data!.buffer.asUint8List();
      }))!;
      const width = 390;
      // 采样条带：标题“哲学系”在左侧（x＜150），只量右侧 x 150–380、
      // y 8–48（栏内），看跑马灯字透出来多少。
      double minLum = 255, maxLum = 0;
      for (var y = 8; y < 48; y++) {
        for (var x = 150; x < 380; x++) {
          final i = (y * width + x) * 4;
          final lum =
              0.2126 * bytes[i] + 0.7152 * bytes[i + 1] + 0.0722 * bytes[i + 2];
          if (lum < minLum) minLum = lum;
          if (lum > maxLum) maxLum = lum;
        }
      }
      final range = maxLum - minLum;
      // ignore: avoid_print
      print('0.1.66 顶栏条带亮度极差: $range（min $minLum，max $maxLum）');
      // 修前实测 33.77（跑马灯亮字透过 .10/.04/.02 的淡面，字读得出来）；
      // 修后实测 15.07（顶栏加实 .92/.88＋blur 32，字糊成读不出的色块）。
      // 阈值 25 卡在两者中间。
      expect(range, lessThan(25));
      // 标题本身仍在（它画在玻璃上面，不受面加实影响）。
      expect(find.text('哲学系'), findsOneWidget);
    });
  });
}
