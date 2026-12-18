// 切片 6：设置页（两层结构、模式切换入口、开关持久化、DNS 查看、
// 自定义规则管理、诊断包、清除缓存）的 Widget 回归测试。插件、校验器、
// 配置路径全部可注入 fake，不碰平台通道、不碰 MMKV、不碰真核心。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zhexuexi_client/brand/remote_config.dart';
import 'package:zhexuexi_client/core/app_theme.dart';
import 'package:zhexuexi_client/core/clash_api_client.dart';
import 'package:zhexuexi_client/core/config_validator.dart';
import 'package:zhexuexi_client/core/geoip_database.dart';
import 'package:zhexuexi_client/core/core_provider.dart';
import 'package:zhexuexi_client/core/node_model.dart';
import 'package:zhexuexi_client/core/singbox_core.dart';
import 'package:zhexuexi_client/features/settings/settings_page.dart';
import 'package:zhexuexi_client/services/app_update/app_update_provider.dart';
import 'package:zhexuexi_client/services/app_update/app_updater.dart';
import 'package:zhexuexi_client/services/app_update/update_source.dart';
import 'package:zhexuexi_client/services/lan_address.dart';
import 'package:zhexuexi_client/services/nodes_notifier.dart';
import 'package:zhexuexi_client/services/remote_config_notifier.dart';
import 'package:zhexuexi_client/services/remote_config_service.dart';

/// 插件 fake：只记调用、不碰平台通道，状态由测试手动推。
class _FakePlugin extends FlutterSingBox {
  final _stateController = StreamController<ProxyState>.broadcast();
  int reloadCalls = 0;

  @override
  Stream<ProxyState> get proxyStateStream => _stateController.stream;

  // 0.1.9：日志流也桩掉——真实现走 EventChannel `log_event`，
  // 测试里无原生实现，listen 会报 MissingPluginException。
  @override
  Stream<List<ClientLog>> get logStream => Stream<List<ClientLog>>.empty();

  @override
  Future<void> init() async {}

  @override
  Future<void> startVpn() async {
    _stateController.add(const ProxyStarted());
  }

  @override
  Future<void> stopVpn() async {
    _stateController.add(const ProxyStopped());
  }

  @override
  Future<void> serviceReload() async {
    reloadCalls++;
    _stateController.add(const ProxyStarted());
  }

  @override
  Future<String> getSingBoxVersion() async => '1.14.4';

  void emit(ProxyState state) => _stateController.add(state);

  Future<void> close() => _stateController.close();
}

/// Clash API fake：启动后校验（`CoreService._verifyControlApi`）取一帧
/// 就回，不碰真网络；不注入时 Started 后校验在测试里被 HttpClient
/// 回 400 翻成 error（问题 6 的探活副作用，同 home/routing 测试）。
class _FakeClashApi extends ClashApiClient {
  @override
  Future<TrafficSample> trafficSample({
    Duration timeout = const Duration(seconds: 5),
  }) async => const TrafficSample(up: 0, down: 0);
}

/// 校验器 fake：默认通过。
/// geoip 库 fake（0.1.36）：ensure() 只返回固定路径，不碰 rootBundle 与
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

/// 节点列表桩：只返回给定的节点，不拉订阅。
class _StubNodesNotifier extends NodesNotifier {
  _StubNodesNotifier({required this.nodes, this.selected, this.speedTestAt});

  final List<Node> nodes;
  final String? selected;
  final DateTime? speedTestAt;

  @override
  NodesState build() => NodesState(
    nodes: nodes,
    status: NodesStatus.loaded,
    selectedNodeName: selected,
    speedTestAt: speedTestAt,
  );
}

Node _node(String name, {NodeSource source = NodeSource.direct}) => Node(
  name: name,
  protocol: NodeProtocol.vless,
  address: '203.0.113.1',
  port: 443,
  source: source,
  uuidOrPassword: '11111111-2222-3333-4444-555555555555',
  tls: true,
  sni: 'example.com',
);

/// 远程配置桩：只返回给定的配置，不拉网络、不读缓存（home_page_test 同款）。
class _StubRemoteConfigNotifier extends RemoteConfigNotifier {
  _StubRemoteConfigNotifier(this._config);

  final RemoteConfig _config;

  @override
  RemoteConfigState build() =>
      RemoteConfigState(config: _config, source: RemoteConfigSource.fresh);
}

/// 只给 update 段的远程配置，其余字段走 fromJson 默认值。
RemoteConfig _configWithUpdate(Map<String, dynamic> update) =>
    RemoteConfig.fromJson({'config_version': 5, 'update': update});

void main() {
  late Directory tmpDir;
  late String configPath;
  late _FakePlugin plugin;
  late CoreService service;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmpDir = await Directory.systemTemp.createTemp('settings-page-test-');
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
  });

  tearDown(() async {
    service.dispose();
    await plugin.close();
    if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
  });

  Future<void> pumpSettings(
    WidgetTester tester, {
    List<Node> nodes = const [],
    String? selected,
    List<Override> extraOverrides = const [],
  }) async {
    // 设置页内容很长（高级展开后更多），用高视口一次全渲染。
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          coreServiceProvider.overrideWithValue(service),
          nodesProvider.overrideWith(
            () => _StubNodesNotifier(nodes: nodes, selected: selected),
          ),
          ...extraOverrides,
        ],
        child: const MaterialApp(
          home: Scaffold(body: SettingsPage(appName: '哲学系')),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// 点一个开关/按钮：处理里有真异步（写配置、写偏好），tap 与等待
  /// 必须包在 runAsync（真实异步区）里，再 pumpAndSettle 刷界面。
  Future<void> tapAsync(WidgetTester tester, Finder finder) async {
    await tester.runAsync(() async {
      await tester.tap(finder);
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
  }

  /// 读回写盘的配置：真实文件 IO，必须包在 runAsync 里（测试体是
  /// fake-async 区，裸 await 真实 IO 会死锁，见本片模式切换测试
  /// 的定位过程）。
  Future<Map<String, dynamic>> readWrittenConfig(WidgetTester tester) async {
    late final String content;
    await tester.runAsync(() async {
      content = await File(configPath).readAsString();
    });
    return jsonDecode(content) as Map<String, dynamic>;
  }

  testWidgets('分区结构（0.1.72）：外观/代理/通用/高级/关于五区摊平，项一项不丢', (tester) async {
    await pumpSettings(tester);
    // 分区标题都在（测试机非安卓，「应用」区整区不显示）。
    for (final title in ['外观', '代理', '通用', '高级', '关于']) {
      expect(find.text(title), findsOneWidget, reason: title);
    }
    expect(find.text('应用'), findsNothing);
    expect(find.text('分应用代理'), findsNothing);
    // 旧两层结构已撤：没有「常用设置」「高级设置」折叠头。
    expect(find.text('常用设置'), findsNothing);
    expect(find.text('高级设置'), findsNothing);
    // 各区代表项进页直接可见（不再藏折叠里）。
    expect(find.text('界面主题'), findsOneWidget);
    expect(find.text('规则模式'), findsOneWidget);
    expect(find.text('局域网代理'), findsOneWidget);
    expect(find.text('订阅自动更新'), findsOneWidget);
    expect(find.text('TUN 模式'), findsOneWidget);
    expect(find.text('DNS 配置'), findsOneWidget);
    expect(find.text('自定义规则'), findsOneWidget);
    expect(find.text('导出诊断包'), findsOneWidget);
    expect(find.text('连接检测'), findsOneWidget);
    expect(find.text('清除缓存'), findsOneWidget);
    expect(find.text('客户端版本'), findsOneWidget);
    // 关于行显示的客户端版本与 pubspec / appVersion 常量一致（0.1.18）。
    expect(find.text('0.1.101'), findsOneWidget);
    // 分区顺序自上而下：外观 < 代理 < 通用 < 高级 < 关于。
    final tops = [
      for (final title in ['外观', '代理', '通用', '高级', '关于'])
        tester.getTopLeft(find.text(title)).dy,
    ];
    for (var i = 1; i < tops.length; i++) {
      expect(tops[i], greaterThan(tops[i - 1]), reason: '分区顺序 $i');
    }
    // 分区标题在玻璃卡外，必须有 Material 祖先，否则 debug 给文字
    // 加黄下划线（072 Impeller 截图发现后包了透明 Material）。
    expect(
      find.ancestor(of: find.text('外观'), matching: find.byType(Material)),
      findsWidgets,
    );
  });

  testWidgets('模式切换入口：点全局模式，配置写盘 final 指 Proxy', (tester) async {
    await pumpSettings(tester, nodes: [_node('日本-直连')], selected: '日本-直连');
    await tapAsync(tester, find.text('全局模式'));
    final config = await readWrittenConfig(tester);
    expect((config['route'] as Map)['final'], 'Proxy');
  });

  testWidgets('订阅自动更新开关：关掉后偏好持久化', (tester) async {
    await pumpSettings(tester);
    await tapAsync(tester, find.text('订阅自动更新'));
    late final SharedPreferences prefs;
    await tester.runAsync(() async {
      prefs = await SharedPreferences.getInstance();
    });
    expect(prefs.getBool('settings_auto_update'), isFalse);
  });

  testWidgets('通知行：副标题只写新版本提醒，不再写后续版本接入', (tester) async {
    await pumpSettings(tester);
    expect(find.text('通知'), findsOneWidget);
    expect(find.text('新版本提醒'), findsOneWidget);
    expect(find.text('后续版本接入'), findsNothing);
    expect(find.textContaining('后续版本接入'), findsNothing);
  });

  testWidgets('DNS 配置查看：DoH 双路可见，写明不可关闭', (tester) async {
    await pumpSettings(tester);
    // 0.1.72：DNS 摊平进高级区，进页直接可见，不用再点开折叠。
    expect(find.text('DNS 配置'), findsOneWidget);
    expect(find.text('DoH https://223.5.5.5/dns-query'), findsOneWidget);
    expect(find.text('DoH https://8.8.8.8/dns-query（经代理出站）'), findsOneWidget);
    expect(find.text('规则模式默认走代理 DNS；.cn 始终直连解析'), findsOneWidget);
    expect(find.text('防泄漏不可关闭'), findsOneWidget);
    // 全配置摘要里没有明文 UDP 服务器写法。
    expect(find.textContaining('udp'), findsNothing);
  });

  testWidgets('自定义规则：添加成功进列表；重复添加提示且不重复', (tester) async {
    await pumpSettings(tester);
    expect(find.text('暂无自定义规则，默认按内置规则分流'), findsOneWidget);

    await tester.tap(find.text('添加规则'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Example.COM');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('example.com'), findsOneWidget);
    expect(find.text('暂无自定义规则，默认按内置规则分流'), findsNothing);

    // 同域名再加一次：提示原因，列表仍只有一条。
    await tester.tap(find.text('添加规则'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '*.example.com');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('example.com'), findsOneWidget);
    expect(find.text('域名不合格或已存在，未添加'), findsOneWidget);
  });

  testWidgets('自定义规则：不合格域名不添加', (tester) async {
    await pumpSettings(tester);
    await tester.tap(find.text('添加规则'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'not a domain');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('域名不合格或已存在，未添加'), findsOneWidget);
    expect(find.text('暂无自定义规则，默认按内置规则分流'), findsOneWidget);
  });

  testWidgets('TUN 开关：默认开启，关掉后 tun 入站消失、再打开又出现', (tester) async {
    await pumpSettings(tester, nodes: [_node('日本-直连')], selected: '日本-直连');
    // 默认开：点一次关掉，配置里只剩 mixed 入站。
    await tapAsync(tester, find.text('TUN 模式'));
    var config = await readWrittenConfig(tester);
    var inbounds = config['inbounds'] as List;
    expect(inbounds.length, 1);
    // 再点一次打开，tun 入站回来。
    await tapAsync(tester, find.text('TUN 模式'));
    config = await readWrittenConfig(tester);
    inbounds = config['inbounds'] as List;
    expect(inbounds.length, 2);
    expect((inbounds[1] as Map)['type'], 'tun');
    expect((inbounds[1] as Map)['tag'], 'tun-in');
  });

  testWidgets('局域网代理开关：默认关闭，打开后 mixed 监听 0.0.0.0＋写 users、再关回去', (tester) async {
    await pumpSettings(tester, nodes: [_node('日本-直连')], selected: '日本-直连');
    // 默认关：点一次打开，mixed 改听 0.0.0.0。
    await tapAsync(tester, find.text('局域网代理'));
    var config = await readWrittenConfig(tester);
    var inbounds = config['inbounds'] as List;
    var mixed = inbounds.cast<Map<String, dynamic>>().firstWhere(
      (inbound) => inbound['tag'] == 'mixed-in',
    );
    expect(mixed['listen'], '0.0.0.0');
    expect(mixed['listen_port'], 2080);
    // 鉴权默认开：users 里是默认用户名＋自动生成的 12 位密码。
    final users = mixed['users'] as List;
    expect(users.length, 1);
    expect((users.first as Map)['username'], 'zhexuexi');
    expect(((users.first as Map)['password'] as String).length, 12);
    // 再点一次关回去：只听本机，不写 users。
    await tapAsync(tester, find.text('局域网代理'));
    config = await readWrittenConfig(tester);
    inbounds = config['inbounds'] as List;
    mixed = inbounds.cast<Map<String, dynamic>>().firstWhere(
      (inbound) => inbound['tag'] == 'mixed-in',
    );
    expect(mixed['listen'], '127.0.0.1');
    expect(mixed.containsKey('users'), isFalse);
  });

  testWidgets('局域网代理帮助：点感叹号弹窗显示教程，含当前地址与四台设备', (tester) async {
    await pumpSettings(
      tester,
      extraOverrides: [
        lanIpProvider.overrideWith((ref) async => '192.168.1.5'),
      ],
    );
    await tester.tap(find.byTooltip('局域网代理使用教程'));
    await tester.pumpAndSettle();
    expect(find.text('局域网代理怎么用'), findsOneWidget);
    // 当前值：地址是 override 的实时值，用户名是默认值。
    expect(find.text('当前地址：192.168.1.5:2080'), findsOneWidget);
    expect(find.text('用户名：zhexuexi'), findsOneWidget);
    expect(find.text('密码：见下方局域网代理设置里的密码栏，可以改。'), findsOneWidget);
    // 四台设备小节都在，步骤里带当前地址。
    expect(find.text('iPhone'), findsOneWidget);
    expect(find.text('安卓'), findsOneWidget);
    expect(find.text('Windows'), findsOneWidget);
    expect(find.text('macOS'), findsOneWidget);
    expect(find.textContaining('服务器填 192.168.1.5'), findsOneWidget);
    expect(find.textContaining('主机名填 192.168.1.5'), findsOneWidget);
    // 点“知道了”关掉弹窗。
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();
    expect(find.text('局域网代理怎么用'), findsNothing);
  });

  testWidgets('导出诊断包：弹窗显示报告，不含节点地址', (tester) async {
    final node = _node('日本-直连');
    await pumpSettings(tester, nodes: [node], selected: '日本-直连');
    await tester.tap(find.text('导出诊断包'));
    await tester.pumpAndSettle();
    expect(find.text('诊断包'), findsOneWidget);
    expect(find.textContaining('日本-直连'), findsWidgets);
    expect(find.textContaining('203.0.113.1'), findsNothing);
    expect(find.textContaining('x9f2'), findsNothing);
  });

  testWidgets('连接检测：核心未启动时直接报未启动', (tester) async {
    await pumpSettings(tester);
    await tester.tap(find.text('连接检测'));
    await tester.pumpAndSettle();
    // 弹窗标题与设置行标题都是“连接检测”，断言弹窗里的结论文案。
    expect(find.textContaining('核心未启动'), findsOneWidget);
  });

  testWidgets('清除缓存：确认后提示已清除，节点延迟清零', (tester) async {
    final node = _node('日本-直连');
    node.latencyMs = 123;
    // 0.1.25：夹具模拟“刚测到”的结果，时间一起写。
    node.latencyAt = DateTime.now();
    await pumpSettings(tester, nodes: [node], selected: '日本-直连');
    await tester.tap(find.text('清除缓存'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清除'));
    await tester.pumpAndSettle();
    expect(find.text('已清除测速缓存'), findsOneWidget);
    expect(node.latencyMs, isNull);
  });

  testWidgets('检查更新：拉不到配置时报检查失败，不假装已检查', (tester) async {
    // 地址链为空：一次都不拉，直接 failed。
    final failing = RemoteConfigService(configUrls: const []);
    await pumpSettings(
      tester,
      extraOverrides: [remoteConfigServiceProvider.overrideWithValue(failing)],
    );
    await tapAsync(tester, find.text('检查更新'));
    expect(find.textContaining('当前版本 0.1.101'), findsOneWidget);
    expect(find.textContaining('检查失败，请检查网络后重试'), findsOneWidget);
  });

  testWidgets('检查更新：全部地址都 404 时报远程配置暂未发布，不说网络问题', (tester) async {
    // 假 Dio：任何地址都以 DioException 抛 404（服务端缺口：配置还没发布）。
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.reject(
            DioException(
              requestOptions: options,
              response: Response<String>(
                requestOptions: options,
                statusCode: 404,
                data: '',
              ),
              type: DioExceptionType.badResponse,
            ),
          );
        },
      ),
    );
    final service = RemoteConfigService(
      dio: dio,
      configUrls: const ['http://127.0.0.1:18081/client-config.json'],
    );
    await pumpSettings(
      tester,
      extraOverrides: [remoteConfigServiceProvider.overrideWithValue(service)],
    );
    await tapAsync(tester, find.text('检查更新'));
    expect(find.textContaining('当前版本 0.1.101'), findsOneWidget);
    expect(find.textContaining('远程配置暂未发布'), findsOneWidget);
    expect(find.textContaining('请检查网络后重试'), findsNothing);
  });

  testWidgets('检查更新：拉到新版时报已更新到配置版本', (tester) async {
    // 真密钥签名的 fixture（test/fixtures/remote_config_v1.json，
    // v1）：假 Dio 返回它，服务用编译进客户端的公钥验签。
    // 读文件是真实 IO，必须包进 runAsync（假异步区里裸 await
    // 真实 IO 永远等不到完成，见 readWrittenConfig 的注释）。
    late final String envelope;
    await tester.runAsync(() async {
      envelope = await File('test/fixtures/remote_config_v1.json')
          .readAsString();
    });
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.resolve(
            Response<String>(
              requestOptions: options,
              statusCode: 200,
              data: envelope,
            ),
          );
        },
      ),
    );
    final service = RemoteConfigService(
      dio: dio,
      configUrls: const ['http://127.0.0.1:18081/client-config.json'],
    );
    await pumpSettings(
      tester,
      extraOverrides: [remoteConfigServiceProvider.overrideWithValue(service)],
    );
    await tapAsync(tester, find.text('检查更新'));
    expect(find.textContaining('当前版本 0.1.101'), findsOneWidget);
    expect(find.textContaining('已更新到配置 v1'), findsOneWidget);
  });

  testWidgets('更新通道选择器（0.1.40）：全配好时只显示通道名＋状态，无 URL', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final config = _configWithUpdate({
      'server_base_url': 'https://update.example.com',
      'version_path': '/version.json',
      'oss_base_url': 'https://my-bucket.oss-cn-guangzhou.aliyuncs.com',
      'oss_version_path': '/version.json',
    });
    await pumpSettings(
      tester,
      extraOverrides: [
        remoteConfigProvider.overrideWith(
          () => _StubRemoteConfigNotifier(config),
        ),
      ],
    );
    // 设置行：当前通道是默认的自动，副标题仍是三通道顺序（无 URL）。
    expect(find.text('自动：阿里云 OSS → GitHub → 自家服务器'), findsOneWidget);
    await tapAsync(tester, find.text('更新通道'));
    // 四行标题都在。
    expect(find.text('自动'), findsOneWidget);
    expect(find.text('阿里云 OSS'), findsOneWidget);
    expect(find.text('GitHub'), findsOneWidget);
    expect(find.text('自家服务器'), findsOneWidget);
    // 副标题：自动是顺序，OSS 与自家服务器已配置，GitHub 可用。
    expect(find.text('阿里云 OSS → GitHub → 自家服务器'), findsOneWidget);
    expect(find.text('已配置'), findsNWidgets(2));
    expect(find.text('可用'), findsOneWidget);
    expect(find.text('未配置'), findsNothing);
    // 弹窗里找不到任何 URL/域名（0.1.72 起 DNS 摊平进高级区，
    // 页内 DoH 地址常驻可见，断言只圈更新通道弹窗本身）。
    final dialog = find.byType(AlertDialog);
    expect(
      find.descendant(of: dialog, matching: find.textContaining('http')),
      findsNothing,
    );
    expect(
      find.descendant(of: dialog, matching: find.textContaining('oss-cn-')),
      findsNothing,
    );
    expect(
      find.descendant(of: dialog, matching: find.textContaining('example.com')),
      findsNothing,
    );
  });

  testWidgets('更新通道选择器（0.1.40）：全没配时 OSS 与自家服务器显示未配置', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await pumpSettings(
      tester,
      extraOverrides: [
        remoteConfigProvider.overrideWith(
          () => _StubRemoteConfigNotifier(_configWithUpdate({})),
        ),
      ],
    );
    await tapAsync(tester, find.text('更新通道'));
    expect(find.text('阿里云 OSS → GitHub → 自家服务器'), findsOneWidget);
    expect(find.text('未配置'), findsNWidgets(2));
    expect(find.text('已配置'), findsNothing);
    expect(find.text('可用'), findsOneWidget);
    // 同上：只圈弹窗，页内 DoH 地址不算（0.1.72 DNS 摊平）。
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.textContaining('http'),
      ),
      findsNothing,
    );
  });

  testWidgets('更新通道选择器（0.1.40）：只缺 version_path 时自家服务器仍未配置', (tester) async {
    // v4 回归：只配了 server_base_url、缺 version_path 时，自托管
    // 通道不启用——状态必须跟更新源的 enabled 条件一致，不能只看地址。
    SharedPreferences.setMockInitialValues({});
    final config = _configWithUpdate({
      'server_base_url': 'https://update.example.com',
      'oss_base_url': 'https://my-bucket.oss-cn-guangzhou.aliyuncs.com',
    });
    await pumpSettings(
      tester,
      extraOverrides: [
        remoteConfigProvider.overrideWith(
          () => _StubRemoteConfigNotifier(config),
        ),
      ],
    );
    await tapAsync(tester, find.text('更新通道'));
    expect(find.text('已配置'), findsOneWidget);
    expect(find.text('未配置'), findsOneWidget);
  });

  testWidgets('更新通道选择器（0.1.40）：选 GitHub 后设置行变成“GitHub：可用”', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final config = _configWithUpdate({
      'server_base_url': 'https://update.example.com',
      'version_path': '/version.json',
      'oss_base_url': 'https://my-bucket.oss-cn-guangzhou.aliyuncs.com',
      'oss_version_path': '/version.json',
    });
    await pumpSettings(
      tester,
      extraOverrides: [
        remoteConfigProvider.overrideWith(
          () => _StubRemoteConfigNotifier(config),
        ),
      ],
    );
    await tapAsync(tester, find.text('更新通道'));
    await tapAsync(tester, find.text('GitHub'));
    expect(find.text('GitHub：可用'), findsOneWidget);
    expect(find.text('自动：阿里云 OSS → GitHub → 自家服务器'), findsNothing);
  });

  test('清除测速缓存（Notifier 层）：延迟与上次测速时间清零，节点不动', () {
    SharedPreferences.setMockInitialValues({});
    final node = _node('日本-直连');
    node.latencyMs = 123;
    // 0.1.25：夹具模拟“刚测到”的结果，时间一起写，清除后应连时间一起清掉。
    node.latencyAt = DateTime.now();
    final node2 = _node('韩国-直连');
    node2.latencyFailed = true;
    final container = ProviderContainer(
      overrides: [
        nodesProvider.overrideWith(
          () => _StubNodesNotifier(
            nodes: [node, node2],
            speedTestAt: DateTime(2026, 11, 23, 1, 0, 0),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.read(nodesProvider.notifier).clearSpeedResults();
    final state = container.read(nodesProvider);
    expect(state.nodes.length, 2);
    expect(state.nodes[0].latencyMs, isNull);
    expect(state.nodes[0].latencyAt, isNull);
    expect(state.nodes[1].latencyFailed, isFalse);
    expect(state.speedTestAt, isNull);
  });

  testWidgets(
    '主题切换（0.1.72 底部滑出圆圈网格、0.1.73 二十套）：一行四个排五排、点玫粉/桃粉即换不关并持久化，行右侧名跟随',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await pumpSettings(tester);
      expect(find.text('界面主题'), findsOneWidget);
      // 行右侧显示当前主题名（默认墨蓝）；选择框没开时只有这一处。
      expect(find.text('墨蓝'), findsOneWidget);
      await tapAsync(tester, find.text('界面主题'));
      // 选择框打开：标题＋二十套都在（墨蓝在行右侧与格子里各一处）。
      expect(find.text('界面主题'), findsNWidgets(2));
      for (final name in [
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
      ]) {
        expect(find.text(name), findsOneWidget, reason: name);
      }
      expect(find.text('墨蓝'), findsNWidgets(2));
      // 一行四个排五排：前四格同高、第五格换行；二十格齐全。
      Finder cell(String id) => find.byKey(ValueKey('theme-cell-$id'));
      for (final id in [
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
      ]) {
        expect(cell(id), findsOneWidget, reason: id);
      }
      final row1Y = tester.getTopLeft(cell('night')).dy;
      expect(tester.getTopLeft(cell('ink-green')).dy, closeTo(row1Y, 0.5));
      expect(tester.getTopLeft(cell('graphite')).dy, closeTo(row1Y, 0.5));
      expect(tester.getTopLeft(cell('crimson')).dy, closeTo(row1Y, 0.5));
      expect(tester.getTopLeft(cell('ice-blue')).dy, greaterThan(row1Y));
      // 第五排（亮色最后一排）在第四排下面。
      expect(
        tester.getTopLeft(cell('coral')).dy,
        greaterThan(tester.getTopLeft(cell('peach-pink')).dy),
      );
      // 选中描边框落在当前主题（默认墨蓝）：边框是点缀色，
      // 未选格边框透明。
      Color cellBorder(String id) {
        final container = tester.widget<Container>(cell(id));
        return ((container.decoration as BoxDecoration).border as Border)
            .top
            .color;
      }

      expect(cellBorder('night'), AppThemes.night.tokens.gold);
      expect(cellBorder('rose'), Colors.transparent);

      // 点玫粉：立即切换并持久化，选择框不关（连着对比二十套），
      // 选中框跟到玫粉、框本身颜色跟新主题走。
      await tapAsync(tester, find.text('玫粉'));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('app_theme_id'), 'rose');
      expect(find.text('界面主题'), findsNWidgets(2));
      // 选中框跟到玫粉格。边框色读当前 token——测试台的 MaterialApp
      // 没接主题 provider、token 恒为墨蓝，所以这里仍是墨蓝金；
      // 真机上框色跟新主题走（Impeller 玫粉截图验）。
      expect(cellBorder('rose'), AppThemes.night.tokens.gold);
      expect(cellBorder('night'), Colors.transparent);
      // 再点亮色桃粉：同样立即切换并持久化、框不关，选中框跟过去。
      await tapAsync(tester, find.text('桃粉'));
      expect(prefs.getString('app_theme_id'), 'peach-pink');
      expect(find.text('界面主题'), findsNWidgets(2));
      expect(cellBorder('peach-pink'), AppThemes.night.tokens.gold);
      expect(cellBorder('rose'), Colors.transparent);
      // 点右上角关闭：框关掉，主题保持桃粉，行右侧名跟随。
      await tapAsync(tester, find.byTooltip('关闭'));
      expect(find.text('界面主题'), findsOneWidget);
      expect(find.text('桃粉'), findsOneWidget);
      expect(prefs.getString('app_theme_id'), 'peach-pink');
    },
  );

  testWidgets('主题选择框：默认不弹，点行滑出、点外面关掉', (tester) async {
    await pumpSettings(tester);
    expect(find.byKey(const ValueKey('theme-cell-night')), findsNothing);
    await tapAsync(tester, find.text('界面主题'));
    expect(find.byKey(const ValueKey('theme-cell-night')), findsOneWidget);
    // 点外面（遮罩）关框，不换主题。
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('theme-cell-night')), findsNothing);
  });

  testWidgets('主题圆圈（0.1.72/0.1.73）：暗色开关渐变＋点缀点、亮色底色渐变＋主色点，直径 52', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await pumpSettings(tester);
    await tapAsync(tester, find.text('界面主题'));
    // 墨蓝圆圈：powerGradient 两色渐变、直径钉死 52。
    final nightCell = find.byKey(const ValueKey('theme-cell-night'));
    final nightCircles = find.descendant(
      of: nightCell,
      matching: find.byType(Container),
    );
    BoxDecoration? circleDecoration;
    for (final element in nightCircles.evaluate()) {
      final decoration =
          (element.widget as Container).decoration as BoxDecoration?;
      if (decoration?.shape == BoxShape.circle &&
          decoration?.gradient != null) {
        circleDecoration = decoration;
        expect(
          tester.getSize(find.byWidget(element.widget)),
          const Size(52, 52),
        );
      }
    }
    expect(circleDecoration, isNotNull);
    expect(
      (circleDecoration!.gradient as LinearGradient).colors,
      AppThemes.night.tokens.powerGradient,
    );
    // 玫粉格右下角点缀色点是提亮后的 #FF8FBC。
    final roseCell = find.byKey(const ValueKey('theme-cell-rose'));
    final roseContainers = find.descendant(
      of: roseCell,
      matching: find.byType(Container),
    );
    final dotColors = <Color?>[
      for (final element in roseContainers.evaluate())
        ((element.widget as Container).decoration as BoxDecoration?)?.color,
    ];
    expect(dotColors, contains(const Color(0xFFFF8FBC)));
    // 云白（亮色）圆圈：底色浅渐变填充（与墨蓝开关渐变分开），
    // 右下角小点是主色墨蓝。
    final cloud = AppThemes.byId('cloud-white');
    final cloudCell = find.byKey(const ValueKey('theme-cell-cloud-white'));
    final cloudContainers = find.descendant(
      of: cloudCell,
      matching: find.byType(Container),
    );
    BoxDecoration? cloudCircle;
    final cloudDotColors = <Color?>[];
    for (final element in cloudContainers.evaluate()) {
      final decoration =
          (element.widget as Container).decoration as BoxDecoration?;
      if (decoration?.shape == BoxShape.circle &&
          decoration?.gradient != null) {
        cloudCircle = decoration;
      }
      cloudDotColors.add(decoration?.color);
    }
    expect(cloudCircle, isNotNull);
    expect(
      (cloudCircle!.gradient as LinearGradient).colors,
      cloud.tokens.backgroundGradient,
    );
    expect(cloudDotColors, contains(cloud.tokens.deepBlue));
  });

  testWidgets('检查应用更新：已是最新时报当前版本，不弹更新弹窗', (tester) async {
    await pumpSettings(
      tester,
      extraOverrides: [
        appUpdaterProvider.overrideWithValue(
          AppUpdater(
            sources: [
              _StubUpdateSource(
                info: const UpdateReleaseInfo(
                  version: '0.1.0',
                  downloadUrl: 'https://example.com/app.apk',
                  sourceName: 'GitHub',
                ),
              ),
            ],
            currentVersionReader: () async => '0.1.0',
          ),
        ),
      ],
    );
    await tapAsync(tester, find.text('检查应用更新'));
    expect(find.textContaining('已是最新版本（v0.1.0）'), findsOneWidget);
    expect(find.textContaining('发现新版本'), findsNothing);
  });

  testWidgets('检查应用更新：两条通道都失败时报原因，不说已是最新', (tester) async {
    await pumpSettings(
      tester,
      extraOverrides: [
        appUpdaterProvider.overrideWithValue(
          AppUpdater(
            sources: [
              _StubUpdateSource(
                error: const UpdateException.notFound('GitHub 上还没有 Release。'),
              ),
              _StubUpdateSource(
                name: '自托管',
                error: const UpdateException.notEnabled('尚未启用'),
              ),
            ],
            currentVersionReader: () async => '0.1.0',
          ),
        ),
      ],
    );
    await tapAsync(tester, find.text('检查应用更新'));
    expect(find.textContaining('检查失败'), findsOneWidget);
    expect(find.textContaining('GitHub 上还没有 Release'), findsOneWidget);
    expect(find.textContaining('自托管：尚未启用'), findsOneWidget);
    expect(find.textContaining('已是最新版本'), findsNothing);
    // 失败弹窗注明代理用法（0.1.18：查版走代理已做进更新器，
    // 核心开着先走本机代理、不通回落直连）。
    expect(find.textContaining('先走本机代理'), findsOneWidget);
    expect(find.textContaining('检查走手机直连'), findsNothing);
  });

  testWidgets('检查应用更新：点后检查中行尾转圈、行不可点；查完弹结果、转圈消失', (tester) async {
    // 0.1.29：点后要有检查中提示，让人知道点到了、有动作。
    // 延迟桩把检查挂住，测试在检查中途观察转圈与重复点。
    final delayed = _DelayedUpdateSource();
    await pumpSettings(
      tester,
      extraOverrides: [
        appUpdaterProvider.overrideWithValue(
          AppUpdater(
            sources: [delayed],
            currentVersionReader: () async => '0.1.0',
          ),
        ),
      ],
    );
    // 还没点：没有转圈。
    expect(find.byType(CircularProgressIndicator), findsNothing);
    // 点一次：检查挂起，转圈出现，只查了一轮。
    // 不用 tapAsync：转圈是无限动画，pumpAndSettle 永远等不到
    // 会超时；只刷一帧就够看到转圈（与 tapAsync 同款 runAsync
    // 延时，让异步处理跑到挂起的检查上）。
    await tester.runAsync(() async {
      await tester.tap(find.text('检查应用更新'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(delayed.calls, 1);
    // 检查中再点：不开第二轮，也不弹错弹窗（0.1.29 前 checkManual
    // 的 early return 会返回上次结果，没查过时是空失败，设置页会
    // 按它弹一个空的“检查失败”；行上置空后这条路走不到）。
    await tester.tap(find.text('检查应用更新'), warnIfMissed: false);
    await tester.pump();
    expect(delayed.calls, 1);
    expect(find.textContaining('已是最新版本'), findsNothing);
    expect(find.textContaining('检查失败'), findsNothing);
    // 放行检查（与本机同版 → 已是最新）：弹结果、转圈消失。
    delayed.complete(
      const UpdateReleaseInfo(
        version: '0.1.0',
        downloadUrl: 'https://example.com/app.apk',
        sourceName: 'GitHub',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.textContaining('已是最新版本（v0.1.0）'), findsOneWidget);
  });

  testWidgets('检查更新：失败时逐条列原因，并注明代理轮的用法', (tester) async {
    // 假 Dio：任何地址都连不上（断网）。
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.reject(
            DioException(
              requestOptions: options,
              type: DioExceptionType.connectionError,
            ),
          );
        },
      ),
    );
    final service = RemoteConfigService(
      dio: dio,
      configUrls: const [
        'http://127.0.0.1:18081/client-config.json',
        'http://127.0.0.1:18082/client-config.json',
      ],
    );
    await pumpSettings(
      tester,
      extraOverrides: [remoteConfigServiceProvider.overrideWithValue(service)],
    );
    await tapAsync(tester, find.text('检查更新'));
    // 先一句定性，再逐条列原因（两个地址各一条）。
    expect(find.textContaining('检查失败，请检查网络后重试'), findsOneWidget);
    expect(find.textContaining('127.0.0.1:18081'), findsOneWidget);
    expect(find.textContaining('127.0.0.1:18082'), findsOneWidget);
    expect(find.textContaining('连不上'), findsOneWidget);
    // 0.1.4：过时尾注“检查走手机直连，不走代理，开关开了也帮不上”
    // 已删，改按实际写代理轮的用法（开关已开且核心已连接时经代理
    // 再试一轮）。0.1.18：“检查应用更新”失败弹窗里的同一句也已
    // 改成代理用法（查版已走代理，核心开着先走本机代理）。
    expect(find.textContaining('经代理再试一轮'), findsOneWidget);
    expect(find.textContaining('开关开了也帮不上'), findsNothing);
    // 两项弹窗标题可区分：这是“检查更新”（远程配置），不是
    // “检查应用更新”（GitHub Release）。
    expect(find.text('检查应用更新'), findsOneWidget);
  });
}

/// 应用内更新的更新源桩：只返回给定版本或抛给定错误，不碰网络。
class _StubUpdateSource implements UpdateSource {
  _StubUpdateSource({this.name = 'GitHub', this.info, this.error});

  @override
  final String name;
  final UpdateReleaseInfo? info;
  final UpdateException? error;

  @override
  Future<UpdateReleaseInfo> checkLatest() async {
    if (error != null) throw error!;
    return info!;
  }
}

/// 应用内更新的延迟桩（0.1.29）：checkLatest 挂在 Completer 上，
/// 测试手动放行，用来观察“检查应用更新”点后的检查中状态。
/// calls 记查了几轮，检查中重复点不应让它涨。
class _DelayedUpdateSource implements UpdateSource {
  final _completer = Completer<UpdateReleaseInfo>();
  int calls = 0;

  @override
  String get name => 'GitHub';

  @override
  Future<UpdateReleaseInfo> checkLatest() {
    calls++;
    return _completer.future;
  }

  void complete(UpdateReleaseInfo info) {
    if (!_completer.isCompleted) _completer.complete(info);
  }
}
