// 切片 4：节点测速＋自动选节点的回归测试。
//
// 不碰真核心：Clash API 用本机假 HttpServer（delay 按名字给数），
// 核心状态用桩（只认 status 与 updateSelectorDefault），订阅用桩
// （直接给节点列表）。0.1.29：测速只走核心的真实端到端拨测
// （Clash API delay），开关关着时 Windows 起测量核心（用桩
// [_FakeMeasurementOps]，指向同一个假 API 服务器）、
// 其他平台按失败标原因，不再走直连探测。5 分钟后台重测的定时器
// 只在测速后才启动，跑测试时不会触发；tearDown 里 dispose container
// 取消它。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zhexuexi_client/core/clash_api_client.dart';
import 'package:zhexuexi_client/core/core_provider.dart';
import 'package:zhexuexi_client/core/egress_ip_version.dart';
import 'package:zhexuexi_client/core/egress_preference.dart';
import 'package:zhexuexi_client/core/node_ipv6_egress.dart';
import 'package:zhexuexi_client/core/node_model.dart';
import 'package:zhexuexi_client/core/singbox_core.dart';
import 'package:zhexuexi_client/services/direct_latency_probe.dart';
import 'package:zhexuexi_client/services/nodes_notifier.dart';
import 'package:zhexuexi_client/services/selected_node_store.dart';
import 'package:zhexuexi_client/services/settings_notifier.dart';
import 'package:zhexuexi_client/services/speed_result_store.dart';
import 'package:zhexuexi_client/services/speed_test_core.dart';
import 'package:zhexuexi_client/services/subscription_parser.dart';
import 'package:zhexuexi_client/services/subscription_service.dart';
import 'package:zhexuexi_client/services/subscription_store.dart';

/// 插件 fake：只提供状态流，不碰平台通道。
class _FakePlugin extends FlutterSingBox {
  final _stateController = StreamController<ProxyState>.broadcast();

  @override
  Stream<ProxyState> get proxyStateStream => _stateController.stream;

  // 0.1.9：日志流也桩掉——真实现走 EventChannel `log_event`，
  // 测试里无原生实现，listen 会报 MissingPluginException。
  @override
  Stream<List<ClientLog>> get logStream => Stream<List<ClientLog>>.empty();

  @override
  Future<void> init() async {}

  Future<void> close() => _stateController.close();
}

/// 核心桩：状态手动给，updateSelectorDefault 只记调用。
class _StubCoreService extends CoreService {
  _StubCoreService() : super(plugin: _FakePlugin());

  CoreStatus statusValue = CoreStatus.stopped;

  /// 启动探活位（0.1.29：true＝核心在跑但出站拨测失败，测速按失败
  /// 标原因、不回落直连）。
  bool probeFailedValue = false;
  String? probeErrorValue;

  @override
  bool get probeFailed => probeFailedValue;

  @override
  String? get lastProbeError => probeErrorValue;

  final List<String> persistedTags = [];
  bool persistOk = true;

  @override
  CoreStatus get status => statusValue;

  /// 当前生效的配置原文（测量核心用；null＝没有可用配置）。
  String? currentConfigJsonValue;

  @override
  String? get currentConfigJson => currentConfigJsonValue;

  /// 测速不改主开关状态的证据：start/stop 的调用次数，测速后须为 0。
  int startCalls = 0;
  int stopCalls = 0;

  @override
  Future<void> start({bool isRetry = false, int? expectedGeneration}) async {
    startCalls++;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  @override
  Future<bool> updateSelectorDefault(String tag) async {
    persistedTags.add(tag);
    return persistOk;
  }

  /// 0.1.46，P1-4：测速后探测状态变了就调 rebuildIfSelectedEgressChanged；
  /// 记调用次数供断言（真实现在桩里走不通：applyNodes 没成功过，
  /// _lastAppliedNodes 是 null，直接回 false；核心侧“变了才重建”
  /// 的决策在 core_service_test 里测）。
  int rebuildEgressCalls = 0;

  @override
  Future<bool> rebuildIfSelectedEgressChanged(
    String? selectedNodeName,
    NodeIPv6Egress current,
  ) async {
    rebuildEgressCalls++;
    return super.rebuildIfSelectedEgressChanged(selectedNodeName, current);
  }

  /// 0.1.47：测速批开始时策略是 ipv4_only 且原因是选中节点被标无
  /// v6，就请核心临时重建成探测模式。桩里记调用次数供断言，并按
  /// [rebuildProbeResult] 回（默认 ready＝重建成功、探测能跑）；
  /// 真实现的决策在 core_service_test 里测。0.1.50：结果可控——
  /// 测 apiNotBack 的用例把它置成 [ProbeRebuildResult.apiNotBack]，
  /// 测批中抛异常的用例置 [rebuildProbeError]。
  int rebuildProbeCalls = 0;
  ProbeRebuildResult rebuildProbeResult = ProbeRebuildResult.ready;
  Object? rebuildProbeError;

  @override
  Future<ProbeRebuildResult> rebuildConfigForProbe(
    String? selectedNodeName,
  ) async {
    rebuildProbeCalls++;
    if (rebuildProbeError != null) throw rebuildProbeError!;
    return rebuildProbeResult;
  }
}

/// 订阅桩：直接给节点列表，不拉网络、不碰密钥库。
/// 假安全存储：内存 Map，不碰真密钥库的 MethodChannel。
class _FakeSecureStorage extends FlutterSecureStorage {
  final _map = <String, String>{};

  @override
  Future<String?> read({
    required String key,
    AndroidOptions? aOptions,
    AppleOptions? iOptions,
    LinuxOptions? lOptions,
    WindowsOptions? wOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
  }) async => _map[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    AndroidOptions? aOptions,
    AppleOptions? iOptions,
    LinuxOptions? lOptions,
    WindowsOptions? wOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
  }) async {
    if (value == null) {
      _map.remove(key);
    } else {
      _map[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    AndroidOptions? aOptions,
    AppleOptions? iOptions,
    LinuxOptions? lOptions,
    WindowsOptions? wOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
  }) async {
    _map.remove(key);
  }
}

class _StubSubscriptionService extends SubscriptionService {
  List<Node> nodes = [];

  /// 按完整订阅地址给节点（0.1.49 两组测试用）；没配的地址走 [nodes]。
  final Map<String, List<Node>> nodesByUrl = {};

  @override
  Future<String?> readSubscriptionUrl() async => 'https://example.com/sub';

  @override
  Future<NodeListResult> fetchNodes({required String subscriptionUrl}) async =>
      NodeListResult(
        nodes: nodesByUrl[subscriptionUrl] ?? nodes,
        failedCount: 0,
        userinfo: null,
        format: SubscriptionFormat.singbox,
      );
}

/// 测量核心桩：不起真子进程，句柄指向同一个假 API 服务器（测到的
/// 就是 API 表里的数）；记起/停次数与最后一次收到的配置，供断言
/// “测量配置去掉了 TUN 入站、控制器换了地址”。配置变换与真实现
/// [WindowsMeasurementCoreOps] 同款走 [buildMeasurementConfig]
///（真实现是写临时配置文件前做变换，这里是记下来前做变换）。
class _FakeMeasurementOps implements MeasurementCoreOps {
  String? apiBaseUrl;
  bool failStart = false;
  int starts = 0;
  int disposes = 0;
  String? lastConfigJson;
  String? lastControllerAddress;

  @override
  Future<MeasurementCoreHandle?> start({
    required String configJson,
    required String controllerAddress,
  }) async {
    starts++;
    lastConfigJson = buildMeasurementConfig(
      configJson,
      controllerAddress: controllerAddress,
    );
    lastControllerAddress = controllerAddress;
    if (failStart) return null;
    return MeasurementCoreHandle(
      baseUrl: apiBaseUrl ?? 'http://127.0.0.1:1',
      dispose: () async {
        disposes++;
      },
    );
  }
}

/// 直连探测桩（0.1.31）：按地址给数，不真拨号。
/// 203.0.113.1→120、.2→64、.3→190、.4→null（探不通）、
/// .5（grpc 节点）→95：直连不看配置有没有出站，只拨地址端口，
/// 所以 grpc 节点也能测到。数与代理延迟表（300/86/210）不同，
/// 断言能分清走的是哪条路。
class _FakeDirectProbe extends DirectLatencyProbe {
  _FakeDirectProbe(this.byAddress);

  final Map<String, int?> byAddress;

  /// 0.1.103：记每次收到的超时（断言直连独立 5 秒）与同时在途
  /// 路数（断言直连批量同走 8 路 worker 池）；[delay] 拖慢每次
  /// 探测，让并发看得见。
  final List<Duration> timeouts = [];
  Duration delay = Duration.zero;
  int currentConcurrent = 0;
  int maxConcurrent = 0;

  @override
  Future<int?> probe(Node node, {required Duration timeout}) async {
    timeouts.add(timeout);
    currentConcurrent++;
    if (currentConcurrent > maxConcurrent) {
      maxConcurrent = currentConcurrent;
    }
    try {
      await Future<void>.delayed(delay);
      return byAddress[node.address];
    } finally {
      currentConcurrent--;
    }
  }
}

/// 测量核心的源配置（桩核心的 currentConfigJson）：带 TUN 入站与
/// 9090 控制器——测量配置须把 TUN 去掉、控制器换到空闲端口。
const _measurementSourceConfig = '''
{
  "inbounds": [
    {"type": "tun", "auto_route": true, "strict_route": true},
    {"type": "mixed", "listen": "127.0.0.1", "listen_port": 2080}
  ],
  "experimental": {
    "clash_api": {"external_controller": "127.0.0.1:9090"}
  },
  "outbounds": []
}
''';

/// 假 API 服务器的拖慢开关（组测速互斥测试用：让第一轮还在飞，
/// 第二轮进不去）。
Duration _apiDelay = Duration.zero;

Node _node(
  String name,
  NodeSource source, {
  String transport = 'tcp',
  String address = '203.0.113.1',
  String? realityPublicKey,
  EgressIpVersion? egressIpVersion,
}) => Node(
  name: name,
  protocol: NodeProtocol.vless,
  address: address,
  port: 443,
  source: source,
  uuidOrPassword: '11111111-2222-3333-4444-555555555555',
  transport: transport,
  tls: true,
  realityPublicKey: realityPublicKey,
  egressIpVersion: egressIpVersion,
);

/// 五个节点：香港-中转 300ms、智利-直连 86ms、日本-直连 210ms、
/// 坏节点-直连测速失败、grpc-直连配置里没有出站（测速失败）。
/// 地址各不相同：多订阅合并按内容去重（去重键不含名字），
/// 同地址＋同 UUID 的节点会被当成同一条。
List<Node> _fiveNodes() => [
  _node('香港-中转', NodeSource.relay, address: '203.0.113.1'),
  _node('智利-直连', NodeSource.direct, address: '203.0.113.2'),
  _node('日本-直连', NodeSource.direct, address: '203.0.113.3'),
  _node('坏节点-直连', NodeSource.direct, address: '203.0.113.4'),
  _node(
    'grpc-直连',
    NodeSource.direct,
    transport: 'grpc',
    address: '203.0.113.5',
  ),
];

/// 同样五个节点，分到两个订阅组（0.1.49 按组自动选择用）：
/// 主订阅（默认名“主订阅”）：香港-中转 300ms、智利-直连 86ms；
/// 手动加的“第三方机场”：日本-直连 210ms、坏节点-直连失败、
/// grpc-直连配置里没有出站（测速失败）。
/// 注意：夹具里不预置 subscriptionId/subscriptionName——refresh()
/// 时 _tagNodes 按订阅 entry 重打来源，预置的值会被盖掉；
/// 两组是 loadGroupedNodes() 里用两条真实订阅建出来的。
List<Node> _groupedFiveNodes() => [
  _node('香港-中转', NodeSource.relay, address: '203.0.113.1'),
  _node('智利-直连', NodeSource.direct, address: '203.0.113.2'),
  _node('日本-直连', NodeSource.direct, address: '203.0.113.3'),
  _node('坏节点-直连', NodeSource.direct, address: '203.0.113.4'),
  _node(
    'grpc-直连',
    NodeSource.direct,
    transport: 'grpc',
    address: '203.0.113.5',
  ),
];

void main() {
  // refresh() 会读订阅列表（SharedPreferences）：普通 test() 没有
  // binding，先初始化并给 mock 偏好（空绑定＝只有主订阅）。
  // 注意：test binding 会把 HttpClient 换成永远回 400 的假实现，
  // 假 Clash API 服务器要走真 HTTP，这里把它还原
  //（setupHttpOverrides 只在 binding 创建时调一次，不会每测重设）。
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  SharedPreferences.setMockInitialValues({});

  late HttpServer apiServer;
  late List<String> putBodies;
  late int putStatus;
  late int delayHits;
  late Map<String, int?> delays;
  // 0.1.46，P1-4：出口 v6 探测的假表与计数（与 v4 测速分开记）。
  late Map<String, int?> v6Delays;
  late Set<String> v6TimeoutNames;
  late int v6DelayHits;
  late List<String> v6DelayNames;
  // 0.1.52：v6 探测的拖慢开关——让 v6 探测慢慢回，看批量等不等它。
  late Duration v6ApiDelay;
  // 0.1.103：v6 探测同时在途路数（断言限 2 路排队）。
  late int currentV6Concurrent;
  late int maxV6Concurrent;
  // 0.1.103：按节点名拖慢 v4 delay（worker 池逐个回填测试：
  // 第一个节点慢、其余快，看后面的先回填）。
  late Map<String, Duration> apiDelayByName;
  // 0.1.53 方案 A：`GET /proxies` 的假 history 表（tag → 延迟＋
  // 测量时间）；null 表示这个端点 404（组扫测没在跑／读不到），
  // 批量全走补拨（即 0.1.53 以前的行为）；非 null 时按表回
  // `{"proxies": {tag: {"history": [{"time", "delay"}]}}}`。
  // proxiesHistoryHits 记整表读了几次（全新鲜批量应只读 1 次）。
  late Map<String, ({int delay, DateTime measuredAt})>? proxiesHistory;
  late int proxiesHistoryHits;
  // 0.1.47：v4 备用池按地址模拟——v4DeadUrls 里的地址一律 503
  // （主地址死了，池子切下一个，节点照样测出延迟）。
  late Set<String> v4DeadUrls;
  // 0.1.47：v6 备用池按地址模拟——v6DeadUrls 里的地址一律 503，
  // v6TimeoutUrls 里的一律 504；v6DelayUrls 记每次探测试了哪个地址。
  late Set<String> v6DeadUrls;
  late Set<String> v6TimeoutUrls;
  late List<String> v6DelayUrls;
  // 测速调用记录（预算、并发上限、重试次数）。
  late List<String> delayNames;
  late List<String?> delayTimeouts;
  late Map<String, int> delayHitsByName;
  late int currentConcurrent;
  late int maxConcurrent;
  late _StubCoreService core;
  late _StubSubscriptionService subscription;
  late _FakeMeasurementOps measurementOps;
  late _FakeDirectProbe directProbe;
  // 0.1.29：平台开关——默认 Windows（测量核心能起），非 Windows
  // 的用例把它置 false（0.1.31：改走直连拨测兜底，不再按失败标原因）。
  late bool isWindowsValue;
  late ProviderContainer container;
  late String baseUrl;
  late SharedPreferences testPrefs;

  /// 建一个 container（setUp 与“重启”测试共用：重启＝dispose 旧的、
  /// 用同一套 overrides 建新的，mock 偏好是全局的、落盘的值还在）。
  ProviderContainer buildContainer() => ProviderContainer(
    overrides: [
      subscriptionServiceProvider.overrideWithValue(subscription),
      coreServiceProvider.overrideWithValue(core),
      clashApiClientProvider.overrideWithValue(
        ClashApiClient(baseUrl: baseUrl),
      ),
      // 测速核心走桩：live API 指向假服务器，测量核心走桩
      // （句柄同样指向假服务器），平台由 isWindowsValue 控制。
      speedTestCoreProvider.overrideWithValue(
        SpeedTestCore(
          core: core,
          liveApi: () => ClashApiClient(baseUrl: baseUrl),
          ops: measurementOps,
          canStartMeasurement: () => isWindowsValue,
        ),
      ),
      // 订阅列表走假存储＋测试偏好：不碰真安全存储的 MethodChannel。
      subscriptionStoreProvider.overrideWithValue(
        SubscriptionStore(storage: _FakeSecureStorage(), prefs: testPrefs),
      ),
      // 0.1.25：测速结果落盘走同一个 mock 偏好（重启模拟靠它）。
      speedResultStoreProvider.overrideWithValue(
        SpeedResultStore(prefs: testPrefs),
      ),
      // 0.1.46，P1-4：出口 v6 探测结果落盘走同一个 mock 偏好。
      nodeIPv6EgressStoreProvider.overrideWithValue(
        NodeIPv6EgressStore(prefs: testPrefs),
      ),
      // 0.1.31：直连探测走桩（按地址给数，不真拨号）。
      directLatencyProbeProvider.overrideWithValue(directProbe),
    ],
  );

  /// 起一个 Clash API 假服务器：delay 按 [delays] 表给数，
  /// 没在表里的返回 503；PUT /proxies/Proxy 记 body、回 204。
  Future<String> startApiServer() async {
    putBodies = [];
    delayHits = 0;
    apiServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    apiServer.listen((request) async {
      try {
        final segments = request.uri.pathSegments;
        if (request.method == 'GET' &&
            segments.length == 1 &&
            segments[0] == 'proxies' &&
            proxiesHistory != null) {
          // 0.1.53 方案 A：整表读——tag → 最新一条 history
          // （延迟＋RFC3339 时间戳）；上游只放最新一条，这里同款。
          proxiesHistoryHits++;
          final entries = proxiesHistory!.entries
              .map((e) {
                final time = e.value.measuredAt.toUtc().toIso8601String();
                return '"${e.key}":{"history":[{"time":"$time","delay":${e.value.delay}}]}';
              })
              .join(',');
          final response = request.response;
          response.headers.contentType = ContentType.json;
          response.write('{"proxies":{$entries}}');
          await response.close();
          return;
        }
        if (request.method == 'GET' &&
            segments.length == 3 &&
            segments[0] == 'proxies' &&
            segments[2] == 'delay') {
          // 注意：pathSegments 已经是 percent 解码后的，中文名直接就是原文，
          // 再调 Uri.decodeComponent 会对 raw 非 ASCII 抛错（见复现）。
          final name = segments[1];
          final url = request.uri.queryParameters['url'] ?? '';
          if (ClashApiClient.ipv6SpeedTestUrls.contains(url)) {
            // 出口 v6 探测（0.1.46，P1-4；0.1.47 改备用池）：与 v4
            // 测速分开计数——已有测试断言 v4 的 delayHits（如一键测速
            // 5 次），探测不能把那个数顶掉。表里有的给延迟（有 v6），
            // 没有的回 503（无 v6）；超时名单里的回 504（探测超时，
            // 不写结果）。0.1.47：按地址模拟——v6DeadUrls 里的地址
            // 一律 503（地址死了，探测试下一个）、v6TimeoutUrls 里
            // 的一律 504（地址挂起），用来测池子切换与“全 503 才判
            // noIPv6 / 混着超时不写”的语义。
            v6DelayHits++;
            v6DelayNames.add(name);
            v6DelayUrls.add(url);
            // 0.1.103：并发跟踪——同时在途的 v6 探测数（上限 2）。
            currentV6Concurrent++;
            if (currentV6Concurrent > maxV6Concurrent) {
              maxV6Concurrent = currentV6Concurrent;
            }
            // 0.1.52：拖慢开关——让 v6 探测慢慢回，看批量等不等它。
            await Future<void>.delayed(v6ApiDelay);
            currentV6Concurrent--;
            final response = request.response;
            response.headers.contentType = ContentType.json;
            if (v6DeadUrls.contains(url)) {
              response.statusCode = HttpStatus.serviceUnavailable;
              response.write(
                '{"message":"An error occurred in the delay test"}',
              );
              await response.close();
              return;
            }
            if (v6TimeoutUrls.contains(url)) {
              response.statusCode = HttpStatus.gatewayTimeout;
              response.write('{"message":"Timeout"}');
              await response.close();
              return;
            }
            if (v6TimeoutNames.contains(name)) {
              response.statusCode = HttpStatus.gatewayTimeout;
              response.write('{"message":"Timeout"}');
              await response.close();
              return;
            }
            final v6delay = v6Delays[name];
            if (v6delay == null) {
              response.statusCode = HttpStatus.serviceUnavailable;
              response.write(
                '{"message":"An error occurred in the delay test"}',
              );
            } else {
              response.write('{"delay":$v6delay}');
            }
            await response.close();
            return;
          }
          delayHits++;
          delayNames.add(name);
          delayTimeouts.add(request.uri.queryParameters['timeout']);
          delayHitsByName[name] = (delayHitsByName[name] ?? 0) + 1;
          // 并发跟踪：同时在途的 delay 请求数（0.1.103 上限 8）。
          currentConcurrent++;
          if (currentConcurrent > maxConcurrent) {
            maxConcurrent = currentConcurrent;
          }
          try {
            // [_apiDelay] 设了就先等一等（组测速互斥测试用）；
            // [apiDelayByName] 按名拖慢单个节点（0.1.103）。
            await Future<void>.delayed(apiDelayByName[name] ?? _apiDelay);
            await Future<void>.delayed(const Duration(milliseconds: 30));
          } finally {
            currentConcurrent--;
          }
          final response = request.response;
          response.headers.contentType = ContentType.json;
          if (v4DeadUrls.contains(url)) {
            // 0.1.47：这个 v4 地址死了（503），池子切下一个地址；
            // 节点本身没问题，不能凭一个死地址就判节点失败。
            response.statusCode = HttpStatus.serviceUnavailable;
            response.write('{"message":"An error occurred in the delay test"}');
            await response.close();
            return;
          }
          if (name == 'slow-node') {
            // 504：规定时间内没测出延迟（原因与 503 的拨号失败分开）。
            response.statusCode = HttpStatus.gatewayTimeout;
            response.write('{"message":"Timeout"}');
            await response.close();
            return;
          }
          if (name == 'flaky-node') {
            // 第一次 504（超时）、试下一个地址后通：0.1.47 池子
            // 代替了 0.1.2 的“超时重试一次”。
            if (delayHitsByName[name] == 1) {
              response.statusCode = HttpStatus.gatewayTimeout;
              response.write('{"message":"Timeout"}');
            } else {
              response.write('{"delay":120}');
            }
            await response.close();
            return;
          }
          final delay = delays[name];
          if (delay == null) {
            response.statusCode = HttpStatus.serviceUnavailable;
            response.write('{"message":"An error occurred in the delay test"}');
          } else {
            response.write('{"delay":$delay}');
          }
          await response.close();
          return;
        }
        if (request.method == 'PUT' &&
            segments.length == 2 &&
            segments[0] == 'proxies') {
          putBodies.add(await utf8.decoder.bind(request).join());
          request.response.statusCode = putStatus;
          await request.response.close();
          return;
        }
        if (request.method == 'GET' &&
            segments.length == 1 &&
            segments[0] == 'version') {
          // 0.1.50：控制接口活检——SpeedTestCore.ensureApi 发 live
          // API 前先 ping（GET /version），CoreService 重建后等接口
          // 回来也靠它；假服务器回 200 表示接口活着。
          request.response.write('{"version": "1.14.4"}');
          await request.response.close();
          return;
        }
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
      } catch (_) {}
    });
    return 'http://127.0.0.1:${apiServer.port}';
  }

  setUp(() async {
    delays = {'香港-中转': 300, '智利-直连': 86, '日本-直连': 210};
    // 0.1.46，P1-4：默认三个能测通的节点出口都有 v6（探测不改变
    // 已有测试的行为）；各探测用例按需改这张表。
    v6Delays = {'香港-中转': 280, '智利-直连': 90, '日本-直连': 200};
    v6TimeoutNames = {};
    v6DelayHits = 0;
    v6DelayNames = [];
    v6ApiDelay = Duration.zero;
    currentV6Concurrent = 0;
    maxV6Concurrent = 0;
    apiDelayByName = {};
    // 0.1.53：组扫测 history 默认不回（端点 404＝没有组扫测结果），
    // 各复用用例按需配这张表；整表读次数每用例从 0 数。
    proxiesHistory = null;
    proxiesHistoryHits = 0;
    // 0.1.47：备用池按地址模拟默认全通（没有死地址、没有挂起地址）。
    v4DeadUrls = {};
    v6DeadUrls = {};
    v6TimeoutUrls = {};
    v6DelayUrls = [];
    delayNames = [];
    delayTimeouts = [];
    delayHitsByName = {};
    currentConcurrent = 0;
    maxConcurrent = 0;
    putStatus = HttpStatus.noContent;
    baseUrl = await startApiServer();
    testPrefs = await SharedPreferences.getInstance();
    // 0.1.25：测速结果落盘走同一个 mock 偏好，各用例开始前清掉，
    // 不然上一个用例存的值会被下一个用例的 refresh() 恢复回来。
    await SpeedResultStore(prefs: testPrefs).clear();
    // 0.1.46，P1-4：出口 v6 探测结果落盘同理清掉，不然上一个用例
    // 测出的结果会被下一个用例的 refresh() 恢复回来。
    await NodeIPv6EgressStore(prefs: testPrefs).clear();
    // 0.1.38：上次选中落盘走同一个 mock 偏好，同理清掉，不然上一个
    // 用例选的节点会被下一个用例的 refresh() 恢复回来（默认选中就
    // 不再是第一个直连节点）。
    await SelectedNodeStore(prefs: testPrefs).clear();
    // 0.1.47：出口优先开关也走同一个 mock 偏好——“DNS 策略是
    // ipv4_only 时跳过探测”那个用例会把开关拨到“关闭”并写盘；
    // 不清掉，后面的用例在第二轮测速时读回的就是 ipv4Only，
    // 批开始决策变成 (ipv4_only, disabled)，v6 探测整批被跳掉
    // （上一轮全量失败“第二轮重测 noIPv6 节点”就是这么来的：
    // 第一轮时设置还没异步读回来、默认跟随节点，探了；第二轮时
    // 读回来了、变关闭，不探了）。清掉后各用例的开关都是默认
    // “跟随节点”。
    await testPrefs.remove('settings_egress_preference');
    await testPrefs.remove('settings_egress_preference_migrated_047');
    core = _StubCoreService()
      ..currentConfigJsonValue = _measurementSourceConfig;
    measurementOps = _FakeMeasurementOps()..apiBaseUrl = baseUrl;
    directProbe = _FakeDirectProbe({
      '203.0.113.1': 120,
      '203.0.113.2': 64,
      '203.0.113.3': 190,
      '203.0.113.4': null,
      '203.0.113.5': 95,
    });
    isWindowsValue = true;
    subscription = _StubSubscriptionService()..nodes = _fiveNodes();
    container = buildContainer();
    addTearDown(() async {
      container.dispose();
      await apiServer.close(force: true);
      _apiDelay = Duration.zero;
      v6ApiDelay = Duration.zero;
    });
  });

  Future<NodesNotifier> loadNodes() async {
    final notifier = container.read(nodesProvider.notifier);
    await notifier.refresh();
    expect(container.read(nodesProvider).nodes.length, 5);
    return notifier;
  }

  /// 两个订阅组的五个节点（0.1.49 按组自动选择用）：主订阅（默认名
  /// “主订阅”）拿前两个，手动加的“第三方机场”拿后三个。走真实的
  /// SubscriptionStore 加第二条订阅＋按地址分发的桩——refresh() 时
  /// _tagNodes 按订阅 entry 打来源，两组节点的 subscriptionId 才
  /// 真实分开（只在夹具里预置会被盖掉，见 _groupedFiveNodes 注释）。
  /// 主订阅不改名：testPrefs 是整文件共用的 mock，改名会漏到后面的用例。
  Future<NodesNotifier> loadGroupedNodes() async {
    const customUrl = 'https://airport.example.com/sub/abcdef123456';
    final store = container.read(subscriptionStoreProvider);
    final added = await store.addCustom(customUrl);
    expect(added.error, isNull);
    expect(await store.rename(added.entry!.id, '第三方机场'), isTrue);
    final grouped = _groupedFiveNodes();
    subscription.nodesByUrl['https://example.com/sub'] = grouped.sublist(0, 2);
    subscription.nodesByUrl[customUrl] = grouped.sublist(2);
    final notifier = container.read(nodesProvider.notifier);
    await notifier.refresh();
    final nodes = container.read(nodesProvider).nodes;
    expect(nodes.length, 5);
    return notifier;
  }

  /// 某个节点所在订阅组的 key（从当前状态里按节点名取——entry id
  /// 是 `primary`／`custom_<时间戳>`，不在用例里写死）。
  String groupKeyOf(String nodeName) => NodesNotifier.subscriptionGroupKey(
    container.read(nodesProvider).nodes.firstWhere((n) => n.name == nodeName),
  );

  group('自动选择按组与取消（0.1.49）', () {
    test('组头自动选择：只测该组、只在该组里挑，原因写清组名', () async {
      core.statusValue = CoreStatus.started;
      final notifier = await loadGroupedNodes();
      final groupA = groupKeyOf('智利-直连');
      expect(await notifier.autoSelect(groupKey: groupA), isTrue);

      final state = container.read(nodesProvider);
      expect(state.selectedNodeName, '智利-直连');
      expect(state.autoSelectEnabled, isTrue);
      expect(state.autoSelectGroupKey, groupA);
      expect(state.selectionReason, contains('智利-直连'));
      expect(state.selectionReason, contains('86ms'));
      expect(state.selectionReason, contains('主订阅'));
      expect(state.selectionReason, contains('共测 2 个'));
      expect(state.selectionReason, contains('0 个失败'));
      final byName = {for (final n in state.nodes) n.name: n};
      // 另一组一个没动：延迟还是空、也没标失败。
      expect(byName['日本-直连']!.latencyMs, isNull);
      expect(byName['日本-直连']!.latencyFailed, isFalse);
      expect(byName['坏节点-直连']!.latencyMs, isNull);
      expect(byName['坏节点-直连']!.latencyFailed, isFalse);
      expect(byName['grpc-直连']!.latencyMs, isNull);
      expect(byName['grpc-直连']!.latencyFailed, isFalse);
    });

    test('组头自动选择：已有结果时不再重测，直接在组里选', () async {
      core.statusValue = CoreStatus.started;
      final notifier = await loadGroupedNodes();
      final groupA = groupKeyOf('智利-直连');
      await notifier.testAllSpeeds();
      // 把假服务器的延迟改掉：如果重测，选出来的会变。
      delays['日本-直连'] = 10;
      expect(await notifier.autoSelect(groupKey: groupA), isTrue);
      expect(container.read(nodesProvider).selectedNodeName, '智利-直连');
      // B 组没重测：日本还是 210。
      final japan = container
          .read(nodesProvider)
          .nodes
          .firstWhere((n) => n.name == '日本-直连');
      expect(japan.latencyMs, 210);
    });

    test('组头自动选择：该组全失败时不选，原因写清是该组', () async {
      core.statusValue = CoreStatus.started;
      delays.clear();
      final notifier = await loadGroupedNodes();
      final before = container.read(nodesProvider).selectedNodeName;
      expect(await notifier.autoSelect(groupKey: groupKeyOf('智利-直连')), isFalse);
      final state = container.read(nodesProvider);
      expect(state.selectedNodeName, before); // 默认规则，没动
      expect(state.selectionReason, '该组节点测速失败，无法自动选择');
      expect(state.autoSelectEnabled, isFalse);
      expect(putBodies, isEmpty);
    });

    test('全部自动选择：仍全局挑最快，范围记 null', () async {
      core.statusValue = CoreStatus.started;
      final notifier = await loadGroupedNodes();
      expect(await notifier.autoSelect(), isTrue);
      final state = container.read(nodesProvider);
      expect(state.selectedNodeName, '智利-直连');
      expect(state.autoSelectEnabled, isTrue);
      expect(state.autoSelectGroupKey, isNull);
      // 全局文案与原来一字不差（不加“全部”二字）。
      expect(state.selectionReason, contains('共测 5 个'));
      expect(state.selectionReason, contains('2 个失败'));
      expect(state.selectionReason, isNot(contains('组')));
    });

    test('手动点节点：关掉自动选择开关，也清掉作用范围', () async {
      core.statusValue = CoreStatus.started;
      final notifier = await loadGroupedNodes();
      final groupA = groupKeyOf('智利-直连');
      await notifier.autoSelect(groupKey: groupA);
      expect(container.read(nodesProvider).autoSelectGroupKey, groupA);
      final japan = container
          .read(nodesProvider)
          .nodes
          .firstWhere((n) => n.name == '日本-直连');
      expect(await notifier.selectNode(japan), isTrue);
      final state = container.read(nodesProvider);
      expect(state.selectedNodeName, '日本-直连');
      expect(state.autoSelectEnabled, isFalse);
      expect(state.autoSelectGroupKey, isNull);
    });

    test('后台重测：只重测自动选择的组，不碰其他组', () async {
      core.statusValue = CoreStatus.started;
      final notifier = await loadGroupedNodes();
      await notifier.autoSelect(groupKey: groupKeyOf('智利-直连'));
      // 改表：香港改 250——A 组确实重测了（值会变），但仍比智利慢、不切换；
      // 日本改 10——如果重测是全量，日本会被测出 10ms；只重测 A 组，
      // 日本还是从来没测过（延迟空、也没标失败）。
      delays['日本-直连'] = 10;
      delays['香港-中转'] = 250;
      await notifier.retestOnce();
      final state = container.read(nodesProvider);
      expect(state.selectedNodeName, '智利-直连');
      final hongKong = state.nodes.firstWhere((n) => n.name == '香港-中转');
      expect(hongKong.latencyMs, 250);
      final japan = state.nodes.firstWhere((n) => n.name == '日本-直连');
      expect(japan.latencyMs, isNull);
      expect(japan.latencyFailed, isFalse);
    });

    test('后台重测：组里出现更快的节点就切换，只在组里找', () async {
      core.statusValue = CoreStatus.started;
      final notifier = await loadGroupedNodes();
      final groupA = groupKeyOf('智利-直连');
      await notifier.autoSelect(groupKey: groupA);
      // 组内出现更快的（20ms，比 86ms 快够 50ms 门槛）。
      delays['香港-中转'] = 20;
      await notifier.retestOnce();
      final state = container.read(nodesProvider);
      expect(state.selectedNodeName, '香港-中转');
      expect(state.selectionReason, isNot(contains('第三方机场')));
      expect(state.selectionReason, contains('主订阅组'));
      expect(state.autoSelectGroupKey, groupA);
    });

    test('取消一键测速：已测的保留，没测的还是未测速，入口恢复可用', () async {
      // 0.1.103：8 路 worker 池——20 个节点、每请求拖 500ms，
      // 第一波 8 个测完（进度到 8）时取消：在途的第二波等回来，
      // worker 不再领新节点，最后 4 个没轮到。
      _apiDelay = const Duration(milliseconds: 500);
      core.statusValue = CoreStatus.started;
      subscription.nodes = [
        for (var i = 0; i < 20; i++)
          _node('node-$i', NodeSource.direct, address: '203.0.113.${i + 1}'),
      ];
      for (var i = 0; i < 20; i++) {
        delays['node-$i'] = 100 + i;
        v6Delays['node-$i'] = 90;
      }
      final notifier = container.read(nodesProvider.notifier);
      await notifier.refresh();
      final run = notifier.testAllSpeeds();
      for (
        var i = 0;
        i < 200 && container.read(nodesProvider).speedTestedCount < 8;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(
        container.read(nodesProvider).speedTestedCount,
        greaterThanOrEqualTo(8),
      );
      notifier.cancelSpeedTest();
      expect(await run, isTrue);
      final state = container.read(nodesProvider);
      expect(state.testingSpeed, isFalse);
      expect(state.speedTestedCount, lessThan(20));
      expect(state.speedTestedCount, greaterThanOrEqualTo(8));
      final byName = {for (final n in state.nodes) n.name: n};
      // 第一波已测的保留。
      expect(byName['node-0']!.latencyMs, 100);
      expect(byName['node-7']!.latencyMs, 107);
      // 没轮到的还是未测速（最后 4 个没被领走，没标失败）。
      for (var i = 16; i < 20; i++) {
        expect(byName['node-$i']!.latencyMs, isNull);
        expect(byName['node-$i']!.latencyFailed, isFalse);
      }
    });

    test('取消自动选择：不选，原因写“已取消自动选择”', () async {
      _apiDelay = const Duration(milliseconds: 300);
      core.statusValue = CoreStatus.started;
      final notifier = await loadNodes();
      final run = notifier.autoSelect();
      // 等测速跑起来再取消（testingSpeed 置上才算开始）。
      for (
        var i = 0;
        i < 100 && !container.read(nodesProvider).testingSpeed;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(container.read(nodesProvider).testingSpeed, isTrue);
      notifier.cancelSpeedTest();
      expect(await run, isFalse);
      final state = container.read(nodesProvider);
      expect(state.autoSelectEnabled, isFalse);
      expect(state.selectionReason, '已取消自动选择');
      expect(state.selectedNodeName, '智利-直连'); // 默认规则，没动
      expect(putBodies, isEmpty);
    });

    test('不在测速中时点取消：什么都不做，下一次测速正常跑', () async {
      core.statusValue = CoreStatus.started;
      final notifier = await loadNodes();
      notifier.cancelSpeedTest();
      expect(await notifier.testAllSpeeds(), isTrue);
      expect(container.read(nodesProvider).speedTestedCount, 5);
    });
  });

  test('一键测速：全部测到，失败的标灰、不丢节点', () async {
    core.statusValue = CoreStatus.started;
    final notifier = await loadNodes();
    expect(await notifier.testAllSpeeds(), isTrue);

    final state = container.read(nodesProvider);
    expect(state.testingSpeed, isFalse);
    expect(state.speedTestedCount, 5);
    expect(state.speedTestTotal, 5);
    expect(state.speedTestAt, isNotNull);
    expect(state.speedTestError, isNull);
    // 开关开着：走 live API，测量核心没起过。
    expect(measurementOps.starts, 0);
    // 开关开着：走 Clash API——0.1.103 无开批预热（不拨 selector
    // `Proxy`），3 个通的节点各 1 次，坏节点批量最多试 2 个地址
    // （主地址＋一个备用，全 503 才判失败），共 3＋2＝5 次。
    expect(delayHits, 5);
    expect(delayNames.contains('Proxy'), isFalse);
    expect(delayHitsByName['坏节点-直连'], 2);
    // 批量与单点同预算：第 1 次 5 秒、后面 3 秒（0.1.103 删补拨
    // 放宽预算 10 秒／5 秒）。顺序不固定（8 路并发），按个数断言：
    // 4 个节点各第 1 次是 5000，坏节点第 2 次是 3000。
    expect(delayTimeouts.where((t) => t == '5000').length, 4);
    expect(delayTimeouts.where((t) => t == '3000').length, 1);
    expect(delayTimeouts.contains('10000'), isFalse);
    final byName = {for (final n in state.nodes) n.name: n};
    expect(byName['香港-中转']!.latencyMs, 300);
    expect(byName['智利-直连']!.latencyMs, 86);
    expect(byName['日本-直连']!.latencyMs, 210);
    // 坏节点：delay 接口 503 → 失败标灰。
    expect(byName['坏节点-直连']!.latencyMs, isNull);
    expect(byName['坏节点-直连']!.latencyFailed, isTrue);
    // grpc 节点：配置里没有出站，不调接口，直接标失败。
    expect(byName['grpc-直连']!.latencyMs, isNull);
    expect(byName['grpc-直连']!.latencyFailed, isTrue);
  });

  group('出口 v6 探测（0.1.46，P1-4）', () {
    test('v4 测通后顺带测 v6：有 v6 的标 hasIPv6、无 v6 的标 noIPv6、落盘', () async {
      core.statusValue = CoreStatus.started;
      // v6 探测表：香港有 v6（280ms）、智利无 v6（不在表里→503）、
      // 日本有 v6（200ms）。
      v6Delays = {'香港-中转': 280, '日本-直连': 200};
      final notifier = await loadNodes();
      expect(await notifier.testAllSpeeds(), isTrue);

      final state = container.read(nodesProvider);
      final byName = {for (final n in state.nodes) n.name: n};
      expect(byName['香港-中转']!.ipv6Egress, NodeIPv6Egress.hasIPv6);
      expect(byName['智利-直连']!.ipv6Egress, NodeIPv6Egress.noIPv6);
      expect(byName['日本-直连']!.ipv6Egress, NodeIPv6Egress.hasIPv6);
      // v4 测失败的节点不探测（坏节点、grpc 仍是 unknown）。
      expect(byName['坏节点-直连']!.ipv6Egress, NodeIPv6Egress.unknown);
      expect(byName['grpc-直连']!.ipv6Egress, NodeIPv6Egress.unknown);
      // 落盘：同一份 mock 偏好里读得到（重启后 refresh() 恢复回来）。
      final stored = await NodeIPv6EgressStore(prefs: testPrefs).readAll();
      expect(stored[byName['香港-中转']!.dedupKey]?.status, NodeIPv6Egress.hasIPv6);
      expect(stored[byName['智利-直连']!.dedupKey]?.status, NodeIPv6Egress.noIPv6);
      // v6 探测走了 v6 备用池，且没顶掉 v4 的计数（3 通＋坏节点
      // 批量 2 次＝5，0.1.103 无预热）；只测通了的 3 个节点。
      // v6 池子不截断：香港首地址就通（1 次）、智利 5 个地址全
      // 503（5 次）、日本首地址就通（1 次），共 7 次。
      expect(delayHits, 5);
      expect(v6DelayHits, 7);
      expect(v6DelayNames.toSet(), {'香港-中转', '智利-直连', '日本-直连'});
      // 智利试了池子全部 5 个地址（按顺序），才判 noIPv6——单个
      // 地址死过，不能凭它一个就判死刑。v6DelayNames 与 v6DelayUrls
      // 是平行列表（同一下标是同一次探测），按名字挑出智利那 5 次。
      final chiliUrls = [
        for (var i = 0; i < v6DelayNames.length; i++)
          if (v6DelayNames[i] == '智利-直连') v6DelayUrls[i],
      ];
      expect(chiliUrls, ClashApiClient.ipv6SpeedTestUrls);
      // 香港与日本都是首地址就通（各 1 次），没往下试。
      expect(v6DelayNames.where((n) => n == '香港-中转').length, 1);
      expect(v6DelayNames.where((n) => n == '日本-直连').length, 1);
      // 选中节点（智利-直连）的状态变了（unknown→noIPv6），测速收尾
      // 请核心重建了一次（核心侧“变了才重建”的决策在 core_service_test
      // 里测）。
      expect(core.rebuildEgressCalls, 1);
    });

    test('v6 探测超时不写（仍是 unknown，下次再测）', () async {
      core.statusValue = CoreStatus.started;
      v6Delays = {'香港-中转': 280, '日本-直连': 200};
      v6TimeoutNames = {'智利-直连'};
      final notifier = await loadNodes();
      expect(await notifier.testAllSpeeds(), isTrue);

      final byName = {
        for (final n in container.read(nodesProvider).nodes) n.name: n,
      };
      expect(byName['智利-直连']!.ipv6Egress, NodeIPv6Egress.unknown);
      expect(byName['香港-中转']!.ipv6Egress, NodeIPv6Egress.hasIPv6);
      final stored = await NodeIPv6EgressStore(prefs: testPrefs).readAll();
      expect(stored.containsKey(byName['智利-直连']!.dedupKey), isFalse);
    });

    test('DNS 策略是 ipv4_only 时跳过探测（AAAA 空答，测了也是假阴性）', () async {
      core.statusValue = CoreStatus.started;
      final notifier = await loadNodes();
      // 出口优先拨到“关闭（仅 IPv4）”：当前策略变 ipv4_only。
      await container
          .read(settingsProvider.notifier)
          .setEgressPreference(EgressPreference.ipv4Only);
      expect(await notifier.testAllSpeeds(), isTrue);

      final state = container.read(nodesProvider);
      expect(
        state.nodes.every((n) => n.ipv6Egress == NodeIPv6Egress.unknown),
        isTrue,
      );
      expect(v6DelayHits, 0);
      // “关闭”是用户显式关 v6，不请核心重建成探测模式（必须尊重）。
      expect(core.rebuildProbeCalls, 0);
    });

    test('档位 auto 且未确认：先请核心重建成探测模式再测，不锁死在 ipv4_only（0.1.60）', () async {
      core.statusValue = CoreStatus.started;
      // 默认选中的是智利-直连（第一个直连节点）：给它 auto 档，
      // 其余节点不带档位。批开始决策是 (ipv4_only, egressIpVersion)，
      // 但探测必须跑——不然 auto 永远量不出有 v6、永远锁在 ipv4_only。
      subscription.nodes = [
        _node('香港-中转', NodeSource.relay, address: '203.0.113.1'),
        _node(
          '智利-直连',
          NodeSource.direct,
          address: '203.0.113.2',
          egressIpVersion: EgressIpVersion.auto,
        ),
        _node('日本-直连', NodeSource.direct, address: '203.0.113.3'),
        _node('坏节点-直连', NodeSource.direct, address: '203.0.113.4'),
        _node(
          'grpc-直连',
          NodeSource.direct,
          transport: 'grpc',
          address: '203.0.113.5',
        ),
      ];
      final notifier = await loadNodes();
      expect(await notifier.testAllSpeeds(), isTrue);
      // 请过一次核心重建成探测模式，v6 探测跑起来了（默认表里三个
      // 能测通的节点都有 v6，各 1 个地址就停）。
      expect(core.rebuildProbeCalls, 1);
      expect(v6DelayHits, 3);
      final byName = {
        for (final n in container.read(nodesProvider).nodes) n.name: n,
      };
      expect(byName['智利-直连']!.ipv6Egress, NodeIPv6Egress.hasIPv6);
      expect(byName['香港-中转']!.ipv6Egress, NodeIPv6Egress.hasIPv6);
      expect(byName['日本-直连']!.ipv6Egress, NodeIPv6Egress.hasIPv6);
    });

    test('档位 v4：不请核心重建、不探测 v6（0.1.60）', () async {
      core.statusValue = CoreStatus.started;
      // 默认选中的智利-直连带 v4 档：批开始决策是 (ipv4_only,
      // egressIpVersion)，v4 档就是不要 v6——不重建、不探测。
      subscription.nodes = [
        _node('香港-中转', NodeSource.relay, address: '203.0.113.1'),
        _node(
          '智利-直连',
          NodeSource.direct,
          address: '203.0.113.2',
          egressIpVersion: EgressIpVersion.v4,
        ),
        _node('日本-直连', NodeSource.direct, address: '203.0.113.3'),
        _node('坏节点-直连', NodeSource.direct, address: '203.0.113.4'),
        _node(
          'grpc-直连',
          NodeSource.direct,
          transport: 'grpc',
          address: '203.0.113.5',
        ),
      ];
      final notifier = await loadNodes();
      expect(await notifier.testAllSpeeds(), isTrue);
      expect(core.rebuildProbeCalls, 0);
      expect(v6DelayHits, 0);
      final state = container.read(nodesProvider);
      expect(
        state.nodes.every((n) => n.ipv6Egress == NodeIPv6Egress.unknown),
        isTrue,
      );
    });

    test('无档位且未确认：先请核心重建成探测模式再测，不锁死在 ipv4_only（0.1.61 Bug 1）', () async {
      core.statusValue = CoreStatus.started;
      // 默认选中的智利-直连不带档位、没测过：批开始决策是
      // (ipv4_only, followNode)（fail-closed），但探测必须跑——
      // 不然直连节点永远量不出有 v6、永远锁在 ipv4_only。
      // 五个节点都不带档位（_fiveNodes 默认），与 auto 那项同款。
      final notifier = await loadNodes();
      expect(await notifier.testAllSpeeds(), isTrue);
      // 请过一次核心重建成探测模式，v6 探测跑起来了（默认表里三个
      // 能测通的节点都有 v6，各 1 个地址就停）。
      expect(core.rebuildProbeCalls, 1);
      expect(v6DelayHits, 3);
      final byName = {
        for (final n in container.read(nodesProvider).nodes) n.name: n,
      };
      expect(byName['智利-直连']!.ipv6Egress, NodeIPv6Egress.hasIPv6);
      expect(byName['香港-中转']!.ipv6Egress, NodeIPv6Egress.hasIPv6);
      expect(byName['日本-直连']!.ipv6Egress, NodeIPv6Egress.hasIPv6);
    });

    test('缓存 24 小时内成功结论不复测：第二轮不再调 v6 探测', () async {
      core.statusValue = CoreStatus.started;
      final notifier = await loadNodes();
      expect(await notifier.testAllSpeeds(), isTrue);
      expect(v6DelayHits, 3);
      expect(await notifier.testAllSpeeds(), isTrue);
      expect(v6DelayHits, 3);
    });

    test('失败结论不锁 24 小时：第二轮重测 noIPv6 节点（0.1.47）', () async {
      core.statusValue = CoreStatus.started;
      // 智利不在 v6 表里 → 第一轮 5 个地址全 503 → noIPv6。
      v6Delays = {'香港-中转': 280, '日本-直连': 200};
      final notifier = await loadNodes();
      expect(await notifier.testAllSpeeds(), isTrue);
      expect(v6DelayHits, 7);
      final byName1 = {
        for (final n in container.read(nodesProvider).nodes) n.name: n,
      };
      expect(byName1['智利-直连']!.ipv6Egress, NodeIPv6Egress.noIPv6);
      // 第二轮：香港/日本是新鲜的 hasIPv6，不复测；智利是 noIPv6，
      // 重测（5 个地址全 503，还是 noIPv6）。批开始策略是 ipv4_only
      // （选中节点智利被标无 v6），先请核心重建成探测模式再测。
      // 0.1.61：第一轮批开始也是 ipv4_only（无档位＋没测过，
      // fail-closed），同样重建过一次，所以总数是 2 不是 1。
      expect(await notifier.testAllSpeeds(), isTrue);
      expect(v6DelayHits, 12);
      expect(core.rebuildProbeCalls, 2);
      final byName2 = {
        for (final n in container.read(nodesProvider).nodes) n.name: n,
      };
      expect(byName2['智利-直连']!.ipv6Egress, NodeIPv6Egress.noIPv6);
      expect(byName2['香港-中转']!.ipv6Egress, NodeIPv6Egress.hasIPv6);
    });

    test('首地址死了试下一个：第一个 503、第二个通了就判有 v6', () async {
      core.statusValue = CoreStatus.started;
      // 主用地址 api6.ipify.org 死了（503），第二个
      // ipv6.google.com/generate_204 通了。
      v6DeadUrls = {ClashApiClient.ipv6SpeedTestUrls.first};
      final notifier = await loadNodes();
      expect(await notifier.testAllSpeeds(), isTrue);

      final byName = {
        for (final n in container.read(nodesProvider).nodes) n.name: n,
      };
      // 三个节点都有 v6（默认表），主地址死不影响结论。
      expect(byName['香港-中转']!.ipv6Egress, NodeIPv6Egress.hasIPv6);
      expect(byName['智利-直连']!.ipv6Egress, NodeIPv6Egress.hasIPv6);
      expect(byName['日本-直连']!.ipv6Egress, NodeIPv6Egress.hasIPv6);
      // 每个节点试了 2 个地址（第 1 个 503、第 2 个通了就停）。
      expect(v6DelayHits, 6);
      expect(
        v6DelayUrls.toSet(),
        ClashApiClient.ipv6SpeedTestUrls.take(2).toSet(),
      );
    });

    test('混着超时不写：部分 503、部分超时时保持未知', () async {
      core.statusValue = CoreStatus.started;
      // 智利不在 v6 表里（会 503），但第 2 个地址挂起（504）。
      v6Delays = {'香港-中转': 280, '日本-直连': 200};
      v6TimeoutUrls = {ClashApiClient.ipv6SpeedTestUrls[1]};
      final notifier = await loadNodes();
      expect(await notifier.testAllSpeeds(), isTrue);

      final byName = {
        for (final n in container.read(nodesProvider).nodes) n.name: n,
      };
      // 智利：4 个 503＋1 个超时，不是“全 503”，不判 noIPv6。
      expect(byName['智利-直连']!.ipv6Egress, NodeIPv6Egress.unknown);
      final stored = await NodeIPv6EgressStore(prefs: testPrefs).readAll();
      expect(stored.containsKey(byName['智利-直连']!.dedupKey), isFalse);
    });
  });

  group('批量测速不等 v6 探测（0.1.52）', () {
    test('v6 探测再慢也不拖 v4 结果：进度先到 5，角标事后才落', () async {
      core.statusValue = CoreStatus.started;
      final notifier = await loadNodes();
      // v6 探测每个拖 3 秒（真机上没 v6 的节点要烧满 4–5 个地址×3 秒；
      // 这里 3 秒已远大于 v4 整批的时间，够证明“不等”）。
      v6ApiDelay = const Duration(seconds: 3);
      final stopwatch = Stopwatch()..start();
      var testDone = false;
      final run = notifier.testAllSpeeds().then((v) {
        testDone = true;
        return v;
      });
      // 等 v4 结果齐了（进度到 5），不要等 testAllSpeeds() 本身——
      // 它在 finally 里等后台 v6 探测跑完才收尾（保恢复重建）。
      while (container.read(nodesProvider).speedTestedCount < 5) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(
          stopwatch.elapsed < const Duration(seconds: 10),
          isTrue,
          reason: 'v4 结果 10 秒还没齐，说明批量在等 v6 探测',
        );
      }
      // v4 齐了时远不到 3 秒：批量没等 v6 探测。
      expect(stopwatch.elapsed < const Duration(seconds: 2), isTrue);
      expect(testDone, isFalse);
      final byName = {
        for (final n in container.read(nodesProvider).nodes) n.name: n,
      };
      expect(byName['香港-中转']!.latencyMs, 300);
      expect(byName['智利-直连']!.latencyMs, 86);
      expect(byName['日本-直连']!.latencyMs, 210);
      // v6 探测还没回来：角标还是 unknown。
      expect(byName['香港-中转']!.ipv6Egress, NodeIPv6Egress.unknown);
      await run;
      expect(testDone, isTrue);
      // 探测跑完后角标落到节点上（默认三节点都有 v6）。
      final after = {
        for (final n in container.read(nodesProvider).nodes) n.name: n,
      };
      expect(after['香港-中转']!.ipv6Egress, NodeIPv6Egress.hasIPv6);
      expect(after['智利-直连']!.ipv6Egress, NodeIPv6Egress.hasIPv6);
      expect(after['日本-直连']!.ipv6Egress, NodeIPv6Egress.hasIPv6);
    });

    test('单点测试仍触发 v6 探测：测完角标也落到节点上', () async {
      core.statusValue = CoreStatus.started;
      final notifier = await loadNodes();
      final node = container
          .read(nodesProvider)
          .nodes
          .firstWhere((n) => n.name == '智利-直连');
      expect(await notifier.testSingleSpeed(node), isTrue);
      final after = container
          .read(nodesProvider)
          .nodes
          .firstWhere((n) => n.name == '智利-直连');
      expect(after.latencyMs, 86);
      expect(after.ipv6Egress, NodeIPv6Egress.hasIPv6);
    });
  });

  group('批量测速复用组扫测（0.1.53 方案 A）', () {
    /// 三个能拨的节点都新鲜（1–4 分钟前，组间隔 5 分钟内）：
    /// history 里的延迟与 delays 表一致（300/86/210），复用还是
    /// 现拨分得清——靠 delayNames 与 latencyFromGroupHistory。
    void setFreshHistory() {
      final now = DateTime.now();
      proxiesHistory = {
        '香港-中转': (
          delay: 300,
          measuredAt: now.subtract(const Duration(minutes: 1)),
        ),
        '智利-直连': (
          delay: 86,
          measuredAt: now.subtract(const Duration(minutes: 2)),
        ),
        '日本-直连': (
          delay: 210,
          measuredAt: now.subtract(const Duration(minutes: 4)),
        ),
      };
    }

    test('(a) 全新鲜：一次整表读出齐、新鲜节点零拨测', () async {
      core.statusValue = CoreStatus.started;
      setFreshHistory();
      final notifier = await loadNodes();
      expect(await notifier.testAllSpeeds(), isTrue);

      final state = container.read(nodesProvider);
      // 整表只读 1 次；三个新鲜节点一个 delay 调用都没发。
      expect(proxiesHistoryHits, 1);
      expect(
        delayNames.where((n) => n == '香港-中转' || n == '智利-直连' || n == '日本-直连'),
        isEmpty,
      );
      final byName = {for (final n in state.nodes) n.name: n};
      expect(byName['香港-中转']!.latencyMs, 300);
      expect(byName['智利-直连']!.latencyMs, 86);
      expect(byName['日本-直连']!.latencyMs, 210);
      // (c) 测量时间进 state：复用的是 history 里的时间戳，不是现在。
      expect(byName['香港-中转']!.latencyFromGroupHistory, isTrue);
      expect(byName['智利-直连']!.latencyFromGroupHistory, isTrue);
      expect(byName['日本-直连']!.latencyFromGroupHistory, isTrue);
      final hkAt = byName['香港-中转']!.latencyAt!;
      expect(
        hkAt.isBefore(DateTime.now().subtract(const Duration(seconds: 30))),
        isTrue,
        reason: '复用的测量时间是 1 分钟前，不是刚拨的',
      );
      expect(
        DateTime.now().difference(hkAt) < const Duration(minutes: 3),
        isTrue,
      );
      expect(state.speedTestAt, isNotNull);
      // 没 history 的两个节点照常补拨：坏节点 503 标失败、grpc 没出站标失败。
      expect(byName['坏节点-直连']!.latencyFailed, isTrue);
      expect(byName['grpc-直连']!.latencyFailed, isTrue);
      expect(state.speedTestedCount, 5);
      expect(state.testingSpeed, isFalse);
      // 复用的节点照常顺带探 v6（测通了的才探）：角标事后落。
      expect(byName['香港-中转']!.ipv6Egress, NodeIPv6Egress.hasIPv6);
      expect(byName['智利-直连']!.ipv6Egress, NodeIPv6Egress.hasIPv6);
      expect(byName['日本-直连']!.ipv6Egress, NodeIPv6Egress.hasIPv6);
    });

    test('(b) 过期与缺失的节点被补拨、新鲜节点不动', () async {
      core.statusValue = CoreStatus.started;
      final now = DateTime.now();
      proxiesHistory = {
        // 香港新鲜（1 分钟前）→ 复用；智利过期（6 分钟前，超一个
        // 组间隔）→ 补拨；日本缺失 → 补拨。
        '香港-中转': (
          delay: 300,
          measuredAt: now.subtract(const Duration(minutes: 1)),
        ),
        '智利-直连': (
          delay: 86,
          measuredAt: now.subtract(const Duration(minutes: 6)),
        ),
      };
      final notifier = await loadNodes();
      expect(await notifier.testAllSpeeds(), isTrue);

      final byName = {
        for (final n in container.read(nodesProvider).nodes) n.name: n,
      };
      expect(byName['香港-中转']!.latencyMs, 300);
      expect(byName['香港-中转']!.latencyFromGroupHistory, isTrue);
      expect(byName['智利-直连']!.latencyMs, 86);
      expect(byName['智利-直连']!.latencyFromGroupHistory, isFalse);
      expect(byName['日本-直连']!.latencyMs, 210);
      expect(byName['日本-直连']!.latencyFromGroupHistory, isFalse);
      // 新鲜节点没被拨过；过期／缺失的被现拨过。
      expect(delayNames.contains('香港-中转'), isFalse);
      expect(delayNames.contains('智利-直连'), isTrue);
      expect(delayNames.contains('日本-直连'), isTrue);
      // 补拨与单点同预算（0.1.103）：智利＋日本＋坏节点第 1 次
      // 各 5000，坏节点批量最多 2 地址、第 2 次 3000；无预热。
      expect(delayNames.contains('Proxy'), isFalse);
      expect(delayTimeouts.where((t) => t == '5000').length, 3);
      expect(delayTimeouts.where((t) => t == '3000').length, 1);
      expect(delayTimeouts.contains('10000'), isFalse);
    });

    test('(d) 自动选择不用过期数：过期节点的旧成绩不进候选', () async {
      core.statusValue = CoreStatus.started;
      final now = DateTime.now();
      proxiesHistory = {
        '香港-中转': (
          delay: 300,
          measuredAt: now.subtract(const Duration(minutes: 1)),
        ),
        // 智利的 history 过期（10 分钟前），且现拨也测不到
        // （delays 表里拿掉 → 503）。
        '智利-直连': (
          delay: 86,
          measuredAt: now.subtract(const Duration(minutes: 10)),
        ),
      };
      delays.remove('智利-直连');
      final notifier = await loadNodes();
      expect(await notifier.testAllSpeeds(), isTrue);

      final byName = {
        for (final n in container.read(nodesProvider).nodes) n.name: n,
      };
      expect(byName['智利-直连']!.latencyFailed, isTrue);
      expect(byName['智利-直连']!.latencyFromGroupHistory, isFalse);
      // 自动选择只在有新鲜延迟的节点里挑（香港 300、日本 210）→ 挑日本。
      expect(await notifier.autoSelect(), isTrue);
      expect(container.read(nodesProvider).selectedNodeName, '日本-直连');
    });

    test('(e) 全部重测：全新鲜也不读 history，现拨全部', () async {
      core.statusValue = CoreStatus.started;
      setFreshHistory();
      final notifier = await loadNodes();
      expect(await notifier.testAllSpeeds(forceRetest: true), isTrue);

      // 整表一次都没读。
      expect(proxiesHistoryHits, 0);
      // 三个能拨的节点都被现拨过。
      expect(delayNames.contains('香港-中转'), isTrue);
      expect(delayNames.contains('智利-直连'), isTrue);
      expect(delayNames.contains('日本-直连'), isTrue);
      final byName = {
        for (final n in container.read(nodesProvider).nodes) n.name: n,
      };
      expect(byName['香港-中转']!.latencyFromGroupHistory, isFalse);
      expect(byName['智利-直连']!.latencyFromGroupHistory, isFalse);
      expect(byName['日本-直连']!.latencyFromGroupHistory, isFalse);
    });

    test('(e) 组测速长按重测：只重测这一组、现拨、不读 history', () async {
      core.statusValue = CoreStatus.started;
      setFreshHistory();
      final notifier = await loadGroupedNodes();
      final groupA = groupKeyOf('智利-直连');
      final groupNodes = container
          .read(nodesProvider)
          .nodes
          .where((n) => NodesNotifier.subscriptionGroupKey(n) == groupA)
          .toList();
      expect(groupNodes.length, 2);
      expect(
        await notifier.testGroupSpeeds(groupA, groupNodes, forceRetest: true),
        isTrue,
      );
      expect(proxiesHistoryHits, 0);
      expect(delayNames.contains('智利-直连'), isTrue);
      // 另一组一个没动。
      final japan = container
          .read(nodesProvider)
          .nodes
          .firstWhere((n) => n.name == '日本-直连');
      expect(japan.latencyMs, isNull);
      expect(japan.latencyFailed, isFalse);
    });

    test('(f) 核心未启动回落直连：state 记 directFallback，横幅才能写明原因', () async {
      isWindowsValue = false;
      core.statusValue = CoreStatus.stopped;
      final notifier = await loadNodes();
      expect(await notifier.testAllSpeeds(), isTrue);

      final state = container.read(nodesProvider);
      expect(state.speedTestKind, LatencyKind.direct);
      expect(state.speedTestDirectFallback, isTrue);
      // 再跑一轮代理测速：标记复位（横幅不再写“核心未启动”）。
      core.statusValue = CoreStatus.started;
      expect(await notifier.testAllSpeeds(), isTrue);
      final after = container.read(nodesProvider);
      expect(after.speedTestKind, LatencyKind.proxy);
      expect(after.speedTestDirectFallback, isFalse);
    });

    test('(f) 组测速回落直连也记 directFallback', () async {
      isWindowsValue = false;
      core.statusValue = CoreStatus.stopped;
      final notifier = await loadGroupedNodes();
      final groupA = groupKeyOf('智利-直连');
      final groupNodes = container
          .read(nodesProvider)
          .nodes
          .where((n) => NodesNotifier.subscriptionGroupKey(n) == groupA)
          .toList();
      expect(await notifier.testGroupSpeeds(groupA, groupNodes), isTrue);
      final state = container.read(nodesProvider);
      expect(state.speedTestKind, LatencyKind.direct);
      expect(state.speedTestDirectFallback, isTrue);
    });
  });

  group('重建后等接口＋批尾恢复（0.1.50）', () {
    /// 第一轮把选中节点（智利-直连，默认选中）标成 noIPv6：v6 表里
    /// 不放它，5 个地址全 503 → noIPv6；第二轮批开始策略就是
    /// ipv4_only（forcedNoIPv6），门控会请核心重建成探测模式。
    /// 0.1.61：第一轮批开始也是 ipv4_only（无档位＋没测过，
    /// fail-closed），门控同样重建一次，所以第一轮后计数是 1。
    Future<NodesNotifier> loadNodesWithNoIPv6Selected() async {
      core.statusValue = CoreStatus.started;
      v6Delays = {'香港-中转': 280, '日本-直连': 200};
      final notifier = await loadNodes();
      expect(await notifier.testAllSpeeds(), isTrue);
      final byName = {
        for (final n in container.read(nodesProvider).nodes) n.name: n,
      };
      expect(byName['智利-直连']!.ipv6Egress, NodeIPv6Egress.noIPv6);
      expect(core.rebuildProbeCalls, 1);
      return notifier;
    }

    test('重建成功：delay 能测出，不报“核心没有响应”', () async {
      final notifier = await loadNodesWithNoIPv6Selected();
      expect(await notifier.testAllSpeeds(), isTrue);
      // 0.1.61：第一轮 fail-closed 重建 1 次＋本轮 noIPv6 重建 1 次。
      expect(core.rebuildProbeCalls, 2);

      final byName = {
        for (final n in container.read(nodesProvider).nodes) n.name: n,
      };
      expect(byName['智利-直连']!.latencyMs, 86);
      expect(
        container
            .read(nodesProvider)
            .nodes
            .any((n) => n.latencyFailureReason == '核心没有响应'),
        isFalse,
      );
    });

    test('重建后接口不回来：整批不发 delay、不标“核心没有响应”、原因写重建失败', () async {
      final notifier = await loadNodesWithNoIPv6Selected();
      core.rebuildProbeResult = ProbeRebuildResult.apiNotBack;
      final hitsBefore = delayHits;
      final egressBefore = core.rebuildEgressCalls;
      expect(await notifier.testAllSpeeds(), isTrue);

      // 一个 delay 调用都没发（连 warmup 都没有），不是 12 个
      // “核心没有响应”。
      expect(delayHits, hitsBefore);
      final state = container.read(nodesProvider);
      expect(
        state.nodes.every(
          (n) =>
              n.latencyFailed &&
              n.latencyFailureReason == NodesNotifier.probeRebuildFailureReason,
        ),
        isTrue,
      );
      expect(state.speedTestError, NodesNotifier.probeRebuildFailureReason);
      // 批尾恢复在 finally 里跑了（配置恢复成正常）。
      expect(core.rebuildEgressCalls, egressBefore + 1);
    });

    test('批中途抛异常：恢复仍跑、测速中标志复位', () async {
      final notifier = await loadNodesWithNoIPv6Selected();
      core.rebuildProbeError = StateError('模拟重建抛错');
      final egressBefore = core.rebuildEgressCalls;
      await expectLater(notifier.testAllSpeeds(), throwsA(isA<StateError>()));
      expect(core.rebuildEgressCalls, egressBefore + 1);
      expect(container.read(nodesProvider).testingSpeed, isFalse);
    });

    test('单节点：重建失败只记原因、不发 delay', () async {
      final notifier = await loadNodesWithNoIPv6Selected();
      core.rebuildProbeResult = ProbeRebuildResult.apiNotBack;
      final hitsBefore = delayHits;
      final nodes = container.read(nodesProvider).nodes;
      final chili = nodes.firstWhere((n) => n.name == '智利-直连');
      expect(await notifier.testSingleSpeed(chili), isTrue);

      expect(delayHits, hitsBefore);
      expect(chili.latencyFailed, isTrue);
      expect(
        chili.latencyFailureReason,
        NodesNotifier.probeRebuildFailureReason,
      );
      expect(
        container.read(nodesProvider).speedTestError,
        NodesNotifier.probeRebuildFailureReason,
      );
    });
  });

  test('一键测速：核心未启动（Windows）时起测量核心测，不动主开关', () async {
    core.statusValue = CoreStatus.stopped;
    final notifier = await loadNodes();
    expect(await notifier.testAllSpeeds(), isTrue);

    final state = container.read(nodesProvider);
    expect(state.testingSpeed, isFalse);
    expect(state.speedTestedCount, 5);
    expect(state.speedTestTotal, 5);
    expect(state.speedTestAt, isNotNull);
    expect(state.speedTestError, isNull);
    // 测量核心起过一次、测完停掉了；主开关的 start/stop 一次没调，
    // 核心状态还是 stopped。
    expect(measurementOps.starts, 1);
    expect(measurementOps.disposes, 1);
    expect(core.startCalls, 0);
    expect(core.stopCalls, 0);
    expect(core.statusValue, CoreStatus.stopped);
    // 测量配置：TUN 入站去掉了，控制器换到了空闲端口（不是 9090）。
    final config = jsonDecode(measurementOps.lastConfigJson!) as Map;
    final inbounds = config['inbounds'] as List;
    expect(inbounds.any((e) => e['type'] == 'tun'), isFalse);
    expect(inbounds.any((e) => e['type'] == 'mixed'), isTrue);
    final experimental = config['experimental'] as Map;
    final clashApi = experimental['clash_api'] as Map;
    expect(
      clashApi['external_controller'],
      measurementOps.lastControllerAddress,
    );
    expect(clashApi['external_controller'], isNot('127.0.0.1:9090'));
    // 测的是走代理的真实延迟（与开关开着同一口径）：
    // 香港 300、智利 86、日本 210。坏节点批量最多试 2 个地址，
    // 无预热，所以是 3＋2＝5 次（0.1.103）。
    expect(delayHits, 5);
    final byName = {for (final n in state.nodes) n.name: n};
    expect(byName['香港-中转']!.latencyMs, 300);
    expect(byName['智利-直连']!.latencyMs, 86);
    expect(byName['日本-直连']!.latencyMs, 210);
    // 坏节点：delay 接口 503 → 失败标灰。
    expect(byName['坏节点-直连']!.latencyMs, isNull);
    expect(byName['坏节点-直连']!.latencyFailed, isTrue);
    expect(byName['坏节点-直连']!.latencyFailureReason, '连接失败');
    // grpc 节点：配置里没有出站，不调接口，直接标失败。
    expect(byName['grpc-直连']!.latencyMs, isNull);
    expect(byName['grpc-直连']!.latencyFailed, isTrue);
    expect(byName['grpc-直连']!.latencyFailureReason, '暂不支持测速');
  });

  test('一键测速：核心未启动（非 Windows）时走直连拨测兜底，出数不报核心未启动', () async {
    isWindowsValue = false;
    core.statusValue = CoreStatus.stopped;
    final notifier = await loadNodes();
    expect(await notifier.testAllSpeeds(), isTrue);

    final state = container.read(nodesProvider);
    expect(state.testingSpeed, isFalse);
    expect(state.speedTestedCount, 5);
    expect(state.speedTestTotal, 5);
    expect(state.speedTestAt, isNotNull);
    // 兜底：不是失败——横幅错误为空，口径记 direct。
    expect(state.speedTestError, isNull);
    expect(state.speedTestKind, LatencyKind.direct);
    // 没调 Clash API、没起测量核心、没动主开关。
    expect(delayHits, 0);
    expect(measurementOps.starts, 0);
    expect(core.startCalls, 0);
    expect(core.stopCalls, 0);
    final byName = {for (final n in state.nodes) n.name: n};
    // 直连的数（与代理延迟表 300/86/210 不同，证明走的是直连探测器）：
    // 香港 120、智利 64、日本 190；口径都是 direct。
    expect(byName['香港-中转']!.latencyMs, 120);
    expect(byName['香港-中转']!.latencyKind, LatencyKind.direct);
    expect(byName['智利-直连']!.latencyMs, 64);
    expect(byName['智利-直连']!.latencyKind, LatencyKind.direct);
    expect(byName['日本-直连']!.latencyMs, 190);
    expect(byName['日本-直连']!.latencyKind, LatencyKind.direct);
    // grpc 节点：直连不看配置有没有出站，只拨地址端口，也能测到。
    expect(byName['grpc-直连']!.latencyMs, 95);
    expect(byName['grpc-直连']!.latencyKind, LatencyKind.direct);
    // 坏节点：探不通，标失败、原因连接失败。
    expect(byName['坏节点-直连']!.latencyMs, isNull);
    expect(byName['坏节点-直连']!.latencyFailed, isTrue);
    expect(byName['坏节点-直连']!.latencyFailureReason, '连接失败');
  });

  test('一键测速：测量核心起不来时按失败标原因', () async {
    core.statusValue = CoreStatus.stopped;
    measurementOps.failStart = true;
    final notifier = await loadNodes();
    expect(await notifier.testAllSpeeds(), isTrue);

    final state = container.read(nodesProvider);
    expect(state.speedTestError, '测量核心启动失败，请打开代理开关后再测速');
    expect(measurementOps.starts, 1);
    expect(measurementOps.disposes, 0);
    expect(delayHits, 0);
    expect(state.nodes.every((n) => n.latencyFailed), isTrue);
  });

  test('一键测速：没有可用配置时测量核心起不来，按失败标原因', () async {
    core.statusValue = CoreStatus.stopped;
    core.currentConfigJsonValue = null;
    final notifier = await loadNodes();
    expect(await notifier.testAllSpeeds(), isTrue);

    final state = container.read(nodesProvider);
    expect(state.speedTestError, '没有可用配置：请先拉取订阅生成配置再测速');
    expect(measurementOps.starts, 0);
    expect(delayHits, 0);
    expect(state.nodes.every((n) => n.latencyFailed), isTrue);
  });

  test('组测速：只测该组节点，其他组不动', () async {
    core.statusValue = CoreStatus.stopped;
    final notifier = await loadNodes();
    final nodes = container.read(nodesProvider).nodes;
    expect(await notifier.testGroupSpeeds('g-a', nodes.sublist(0, 2)), isTrue);

    final state = container.read(nodesProvider);
    expect(state.testingSpeed, isFalse);
    expect(state.testingGroupKey, isNull);
    expect(state.speedTestedCount, 2);
    expect(state.speedTestTotal, 2);
    expect(state.speedTestAt, isNotNull);
    // 核心未启动（Windows）：走测量核心测该组，测完停掉。
    expect(measurementOps.starts, 1);
    expect(measurementOps.disposes, 1);
    expect(core.startCalls, 0);
    final byName = {for (final n in state.nodes) n.name: n};
    expect(byName['香港-中转']!.latencyMs, 300);
    expect(byName['智利-直连']!.latencyMs, 86);
    // 其他组一个没动：延迟还是空、也没标失败。
    expect(byName['日本-直连']!.latencyMs, isNull);
    expect(byName['日本-直连']!.latencyFailed, isFalse);
    expect(byName['坏节点-直连']!.latencyMs, isNull);
    expect(byName['坏节点-直连']!.latencyFailed, isFalse);
    expect(byName['grpc-直连']!.latencyMs, isNull);
    expect(byName['grpc-直连']!.latencyFailed, isFalse);
  });

  test('组测速：空组返回 false，不改状态', () async {
    core.statusValue = CoreStatus.stopped;
    final notifier = await loadNodes();
    expect(await notifier.testGroupSpeeds('g-a', []), isFalse);
    expect(container.read(nodesProvider).testingSpeed, isFalse);
    expect(container.read(nodesProvider).testingGroupKey, isNull);
  });

  test('组测速互斥：进行中时一键/单节点/另一组都返回 false', () async {
    _apiDelay = const Duration(milliseconds: 300);
    core.statusValue = CoreStatus.started;
    final notifier = await loadNodes();
    final nodes = container.read(nodesProvider).nodes;
    final first = notifier.testGroupSpeeds('g-a', nodes.sublist(0, 2));
    // 测速入口先 await 拿 API（一轮微任务）：让第一轮把
    // testingSpeed 置上，再去试其他入口。
    await Future<void>.delayed(Duration.zero);
    // 第一轮还在飞（假 API 被拖慢 300ms）：三路都进不去。
    expect(await notifier.testAllSpeeds(), isFalse);
    expect(await notifier.testSingleSpeed(nodes[0]), isFalse);
    expect(await notifier.testGroupSpeeds('g-b', nodes.sublist(2, 4)), isFalse);
    expect(await first, isTrue);
    final state = container.read(nodesProvider);
    expect(state.testingSpeed, isFalse);
    expect(state.testingGroupKey, isNull);
    expect(state.speedTestedCount, 2);
  });

  test('一键测速：开关开着但探活失败，按失败标原因、不回落直连', () async {
    // 0.1.29：核心在跑但探活失败，不再改走直连探测——按探活原因
    // 标失败，横幅写清原因。
    core.statusValue = CoreStatus.started;
    core.probeFailedValue = true;
    core.probeErrorValue = '代理出站拨测失败：拨测超时（10 秒无响应）';
    final notifier = await loadNodes();
    expect(await notifier.testAllSpeeds(), isTrue);

    final state = container.read(nodesProvider);
    expect(state.speedTestError, contains('代理出站拨测失败'));
    expect(state.speedTestedCount, 5);
    // 没碰 Clash API（delay 接口一次没调），测量核心也没起。
    expect(delayHits, 0);
    expect(measurementOps.starts, 0);
    final byName = {for (final n in state.nodes) n.name: n};
    for (final node in byName.values) {
      expect(node.latencyMs, isNull);
      expect(node.latencyFailed, isTrue);
      expect(node.latencyFailureReason, '代理出站拨测失败：拨测超时（10 秒无响应）');
    }
  });

  test('单节点测速：开关开着但探活失败，同样按失败标原因并写横幅', () async {
    core.statusValue = CoreStatus.started;
    core.probeFailedValue = true;
    core.probeErrorValue = '核心已启动但控制接口无响应';
    final notifier = await loadNodes();
    final node = container
        .read(nodesProvider)
        .nodes
        .firstWhere((n) => n.name == '智利-直连');
    expect(await notifier.testSingleSpeed(node), isTrue);

    final state = container.read(nodesProvider);
    expect(state.speedTestError, contains('控制接口无响应'));
    expect(delayHits, 0);
    expect(measurementOps.starts, 0);
    expect(node.latencyMs, isNull);
    expect(node.latencyFailed, isTrue);
    expect(node.latencyFailureReason, '核心已启动但控制接口无响应');
  });

  test('自动选择：选延迟最低的可用节点，说明写清测了几个、失败几个', () async {
    core.statusValue = CoreStatus.started;
    final notifier = await loadNodes();
    expect(await notifier.autoSelect(), isTrue);

    final state = container.read(nodesProvider);
    expect(state.selectedNodeName, '智利-直连');
    expect(state.autoSelectEnabled, isTrue);
    expect(state.selectionReason, contains('智利-直连'));
    expect(state.selectionReason, contains('86ms'));
    expect(state.selectionReason, contains('代理延迟'));
    expect(state.selectionReason, contains('共测 5 个'));
    expect(state.selectionReason, contains('2 个失败'));
    // 运行时切换走了 PUT，默认选择也落了盘。
    expect(putBodies, ['{"name":"智利-直连"}']);
    expect(core.persistedTags, ['智利-直连']);
  });

  test('自动选择：核心未启动（Windows）时走测量核心选，跳过 grpc 节点', () async {
    core.statusValue = CoreStatus.stopped;
    final notifier = await loadNodes();
    expect(await notifier.autoSelect(), isTrue);

    final state = container.read(nodesProvider);
    // grpc 配置里没有出站、测不到、选不了：跳过它选 86ms 的智利。
    expect(state.selectedNodeName, '智利-直连');
    expect(state.autoSelectEnabled, isTrue);
    expect(state.selectionReason, contains('代理延迟'));
    expect(state.selectionReason, contains('86ms'));
    expect(measurementOps.starts, 1);
    expect(core.startCalls, 0);
    expect(delayHits, greaterThan(0));
    // 核心没启动：运行时切换不调接口，只落盘。
    expect(putBodies, isEmpty);
    expect(core.persistedTags, ['智利-直连']);
  });

  test('自动选择：已有结果时不再重测，直接选', () async {
    core.statusValue = CoreStatus.started;
    final notifier = await loadNodes();
    await notifier.testAllSpeeds();
    // 把假服务器的延迟改掉：如果重测，选出来的会变。
    delays['日本-直连'] = 10;
    expect(await notifier.autoSelect(), isTrue);
    expect(container.read(nodesProvider).selectedNodeName, '智利-直连');
  });

  test('自动选择：全部失败时不选，原因写清楚', () async {
    core.statusValue = CoreStatus.started;
    delays.clear();
    final notifier = await loadNodes();
    expect(await notifier.autoSelect(), isFalse);
    final state = container.read(nodesProvider);
    expect(state.selectedNodeName, '智利-直连'); // 默认规则，没动
    expect(state.selectionReason, '全部节点测速失败，无法自动选择');
    expect(putBodies, isEmpty);
  });

  test('手动点节点：切换＋落盘，关掉自动选择开关', () async {
    core.statusValue = CoreStatus.started;
    final notifier = await loadNodes();
    await notifier.autoSelect();
    expect(container.read(nodesProvider).autoSelectEnabled, isTrue);

    final japan = container
        .read(nodesProvider)
        .nodes
        .firstWhere((n) => n.name == '日本-直连');
    expect(await notifier.selectNode(japan), isTrue);
    final state = container.read(nodesProvider);
    expect(state.selectedNodeName, '日本-直连');
    expect(state.autoSelectEnabled, isFalse);
    expect(state.selectionReason, contains('日本-直连'));
    expect(putBodies.last, '{"name":"日本-直连"}');
    expect(core.persistedTags.last, '日本-直连');
  });

  test('手动点不支持的节点：不切，原因写清楚', () async {
    core.statusValue = CoreStatus.started;
    final notifier = await loadNodes();
    final grpc = container
        .read(nodesProvider)
        .nodes
        .firstWhere((n) => n.name == 'grpc-直连');
    expect(await notifier.selectNode(grpc), isFalse);
    expect(container.read(nodesProvider).selectionReason, '该节点暂不支持，无法选择');
    expect(putBodies, isEmpty);
  });

  test('核心没启动时点节点：只落盘不调接口，下次启动还用它', () async {
    core.statusValue = CoreStatus.stopped;
    final notifier = await loadNodes();
    final japan = container
        .read(nodesProvider)
        .nodes
        .firstWhere((n) => n.name == '日本-直连');
    expect(await notifier.selectNode(japan), isTrue);
    expect(container.read(nodesProvider).selectedNodeName, '日本-直连');
    expect(putBodies, isEmpty);
    expect(core.persistedTags, ['日本-直连']);
  });

  test('核心切换失败（PUT 不通）：不切，选中节点保持原样', () async {
    core.statusValue = CoreStatus.started;
    final notifier = await loadNodes();
    // 把 PUT 接口搞坏：关掉假服务器再建一个只回 404 的。
    await apiServer.close(force: true);
    apiServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    apiServer.listen((request) async {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
    });
    // clashApiClient 仍指向旧端口（已关闭），PUT 直接连不上。
    final japan = container
        .read(nodesProvider)
        .nodes
        .firstWhere((n) => n.name == '日本-直连');
    expect(await notifier.selectNode(japan), isFalse);
    expect(container.read(nodesProvider).selectedNodeName, '智利-直连');
    expect(container.read(nodesProvider).selectionReason, '切换失败，核心没有响应');
    expect(core.persistedTags, isEmpty);
  });

  test('核心切换失败（PUT 回 400，名字不在组里）：原因不是“核心没有响应”', () async {
    core.statusValue = CoreStatus.started;
    final notifier = await loadNodes();
    // 假服务器 PUT 回 400：sing-box 对组里没有的名字就是这么回的。
    putStatus = HttpStatus.badRequest;
    final japan = container
        .read(nodesProvider)
        .nodes
        .firstWhere((n) => n.name == '日本-直连');
    expect(await notifier.selectNode(japan), isFalse);
    expect(container.read(nodesProvider).selectedNodeName, '智利-直连');
    expect(container.read(nodesProvider).selectionReason, '切换失败，节点不在运行配置里');
    expect(core.persistedTags, isEmpty);
  });

  test('手动点多入站节点（0.1.45）：PUT 与落盘用的都是该入站自己的 tag', () async {
    core.statusValue = CoreStatus.started;
    // 三条入站同属一个节点；0.1.45 起 selector 里每条入站各占自己
    // 的一位，不再归成组 tag。地址各不相同（合并按内容去重，
    // 同地址＋同 UUID 算同一条）。
    subscription.nodes = [
      _node('测试机-reality-443-A', NodeSource.direct, address: '203.0.113.1'),
      _node('测试机-reality-443-B', NodeSource.relay, address: '203.0.113.2'),
      _node('测试机-hy2-443-A', NodeSource.direct, address: '203.0.113.3'),
    ];
    final notifier = container.read(nodesProvider.notifier);
    await notifier.refresh();
    expect(container.read(nodesProvider).nodes.length, 3);
    final target = container
        .read(nodesProvider)
        .nodes
        .firstWhere((n) => n.name == '测试机-reality-443-A');
    expect(await notifier.selectNode(target), isTrue);
    final state = container.read(nodesProvider);
    expect(state.selectedNodeName, '测试机-reality-443-A');
    // 0.1.45：PUT 的就是该入站自己的 tag（以前是组 tag '测试机'；
    // 再以前 PUT 自身 tag 时 sing-box 回 400、界面报“核心没有响应”。
    // 组撤掉后，点哪条入站就切哪条，不再有组 tag 这回事。
    expect(putBodies, ['{"name":"测试机-reality-443-A"}']);
    expect(core.persistedTags, ['测试机-reality-443-A']);
  });

  test('一键测速：504 标“超时不可达”，503 标“连接失败”', () async {
    core.statusValue = CoreStatus.started;
    subscription.nodes = [
      _node('智利-直连', NodeSource.direct, address: '203.0.113.2'),
      _node('slow-node', NodeSource.direct, address: '203.0.113.4'),
      _node('坏节点-直连', NodeSource.direct, address: '203.0.113.6'),
    ];
    final notifier = container.read(nodesProvider.notifier);
    await notifier.refresh();
    expect(await notifier.testAllSpeeds(), isTrue);
    final byName = {
      for (final n in container.read(nodesProvider).nodes) n.name: n,
    };
    expect(byName['智利-直连']!.latencyMs, 86);
    expect(byName['slow-node']!.latencyFailed, isTrue);
    expect(byName['slow-node']!.latencyFailureReason, '超时不可达');
    // 0.1.103：批量最多试 2 个地址——slow-node 2 个地址全超时
    // （还是超时，原因不变、明确标超时不可达），坏节点 2 个
    // 地址全 503。
    expect(delayHitsByName['slow-node'], 2);
    expect(delayHitsByName['坏节点-直连'], 2);
    expect(byName['坏节点-直连']!.latencyFailed, isTrue);
    expect(byName['坏节点-直连']!.latencyFailureReason, '连接失败');
  });

  test('一键测速：第一个地址超时、试下一个地址通了就记延迟', () async {
    // 0.1.47：池子代替了 0.1.2 的“超时重试一次”——flaky-node 第
    // 一个地址 504（超时，冷拨号丢包），第二个地址通了（120ms）。
    core.statusValue = CoreStatus.started;
    subscription.nodes = [
      _node('flaky-node', NodeSource.direct, address: '203.0.113.2'),
    ];
    final notifier = container.read(nodesProvider.notifier);
    await notifier.refresh();
    expect(await notifier.testAllSpeeds(), isTrue);
    final node = container.read(nodesProvider).nodes.first;
    expect(node.latencyMs, 120);
    expect(node.latencyFailed, isFalse);
    expect(delayHitsByName['flaky-node'], 2);
  });

  test('一键测速：v4 主地址死了切下一个，节点照样测出延迟', () async {
    // 0.1.47：v4 也改备用池——www.gstatic.com 死了（503），池子
    // 切 api4.ipify.org，节点照样测出延迟，不判失败。
    core.statusValue = CoreStatus.started;
    v4DeadUrls = {ClashApiClient.speedTestUrls.first};
    final notifier = await loadNodes();
    expect(await notifier.testAllSpeeds(), isTrue);

    final byName = {
      for (final n in container.read(nodesProvider).nodes) n.name: n,
    };
    expect(byName['香港-中转']!.latencyMs, 300);
    expect(byName['智利-直连']!.latencyMs, 86);
    expect(byName['日本-直连']!.latencyMs, 210);
    // 每个能测通的节点试了 2 个地址（第 1 个 503、第 2 个通了就停）。
    expect(delayHitsByName['香港-中转'], 2);
    expect(delayHitsByName['智利-直连'], 2);
    expect(delayHitsByName['日本-直连'], 2);
  });

  test('一键测速：REALITY 节点 1 秒内就 503，原因写核心版本问题', () async {
    core.statusValue = CoreStatus.started;
    subscription.nodes = [
      _node(
        'reality-node',
        NodeSource.direct,
        address: '203.0.113.2',
        realityPublicKey: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      ),
      _node('坏节点-直连', NodeSource.direct, address: '203.0.113.6'),
    ];
    final notifier = container.read(nodesProvider.notifier);
    await notifier.refresh();
    expect(await notifier.testAllSpeeds(), isTrue);
    final byName = {
      for (final n in container.read(nodesProvider).nodes) n.name: n,
    };
    expect(byName['reality-node']!.latencyFailed, isTrue);
    expect(
      byName['reality-node']!.latencyFailureReason,
      'REALITY 握手失败（核心版本问题，可能）',
    );
    // 非 REALITY 节点同样快速 503，还是笼统“连接失败”。
    expect(byName['坏节点-直连']!.latencyFailureReason, '连接失败');
  });

  test('一键测速：并发上限 8 路（0.1.103 由 2 路提高）', () async {
    // 旧测试锁定“并发不超过 2 路”（0.1.2 单地址无备用池时的
    // 取舍）；0.1.103 有备用池兜底、批量判定收紧，改锁 8 路：
    // 12 个节点同时测，在途 delay 请求数超过旧上限 2、且不超 8。
    core.statusValue = CoreStatus.started;
    subscription.nodes = [
      for (var i = 0; i < 12; i++)
        _node('node-$i', NodeSource.direct, address: '203.0.113.${i + 1}'),
    ];
    for (var i = 0; i < 12; i++) {
      delays['node-$i'] = 100 + i;
      v6Delays['node-$i'] = 90;
    }
    final notifier = container.read(nodesProvider.notifier);
    await notifier.refresh();
    expect(await notifier.testAllSpeeds(), isTrue);
    expect(maxConcurrent, lessThanOrEqualTo(8));
    expect(maxConcurrent, greaterThan(2));
    final state = container.read(nodesProvider);
    expect(state.speedTestedCount, 12);
    expect(state.nodes.every((n) => n.latencyMs != null), isTrue);
  });

  test('一键测速：不开批预热，当前节点不通也不挡整批（0.1.103）', () async {
    core.statusValue = CoreStatus.started;
    // selector `Proxy` 不在 delays 表里（拨它会 503）：旧版开批
    // 先串行预热它，当前节点不通时整批先干等；现在不拨它，
    // 各节点同池并发、直接出结果。
    final notifier = await loadNodes();
    expect(await notifier.testAllSpeeds(), isTrue);
    expect(delayNames.contains('Proxy'), isFalse);
    final byName = {
      for (final n in container.read(nodesProvider).nodes) n.name: n,
    };
    expect(byName['智利-直连']!.latencyMs, 86);
  });

  group('测速提速（0.1.103）', () {
    test('worker 池逐个回填：慢节点不挡后面的结果与进度', () async {
      core.statusValue = CoreStatus.started;
      subscription.nodes = [
        for (var i = 0; i < 10; i++)
          _node('node-$i', NodeSource.direct, address: '203.0.113.${i + 1}'),
      ];
      for (var i = 0; i < 10; i++) {
        delays['node-$i'] = 100 + i;
        v6Delays['node-$i'] = 90;
      }
      // 第一个节点拖 600ms，其余约 30ms：旧按批调度下同批快的
      // 要等慢的；worker 池里快的测完立刻领下一个，进度先到 9，
      // 最后一个节点的结果在慢节点回来前就回填。
      apiDelayByName['node-0'] = const Duration(milliseconds: 600);
      final notifier = container.read(nodesProvider.notifier);
      await notifier.refresh();
      final run = notifier.testAllSpeeds();
      for (
        var i = 0;
        i < 100 && container.read(nodesProvider).speedTestedCount < 9;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      final mid = container.read(nodesProvider);
      expect(mid.speedTestedCount, 9);
      final midByName = {for (final n in mid.nodes) n.name: n};
      expect(midByName['node-9']!.latencyMs, 109);
      expect(midByName['node-0']!.latencyMs, isNull);
      expect(midByName['node-0']!.latencyFailed, isFalse);
      expect(await run, isTrue);
      expect(container.read(nodesProvider).speedTestedCount, 10);
    });

    test('单点测速走完整 4 地址池、预算 5+3 秒（批量才截断到 2）', () async {
      core.statusValue = CoreStatus.started;
      final notifier = await loadNodes();
      final bad = container
          .read(nodesProvider)
          .nodes
          .firstWhere((n) => n.name == '坏节点-直连');
      expect(await notifier.testSingleSpeed(bad), isTrue);
      expect(bad.latencyFailed, isTrue);
      // 完整池：4 个地址全试，第 1 次 5 秒、后面各 3 秒。
      expect(delayHitsByName['坏节点-直连'], 4);
      expect(delayTimeouts, ['5000', '3000', '3000', '3000']);
    });

    test('v6 探测限 2 路排队，不再无上限并发', () async {
      core.statusValue = CoreStatus.started;
      subscription.nodes = [
        for (var i = 0; i < 8; i++)
          _node('node-$i', NodeSource.direct, address: '203.0.113.${i + 1}'),
      ];
      for (var i = 0; i < 8; i++) {
        delays['node-$i'] = 100 + i;
        v6Delays['node-$i'] = 90;
      }
      // 每个 v6 探测拖 200ms：8 个探测若无上限会同时在途。
      v6ApiDelay = const Duration(milliseconds: 200);
      final notifier = container.read(nodesProvider.notifier);
      await notifier.refresh();
      expect(await notifier.testAllSpeeds(), isTrue);
      expect(maxV6Concurrent, lessThanOrEqualTo(2));
      expect(maxV6Concurrent, greaterThan(1));
      // 排队只是晚落，结论不丢：8 个角标全落。
      final state = container.read(nodesProvider);
      expect(
        state.nodes.every((n) => n.ipv6Egress == NodeIPv6Egress.hasIPv6),
        isTrue,
      );
      expect(v6DelayHits, 8);
    });

    test('直连兜底：8 路 worker 池＋单节点独立 5 秒超时', () async {
      isWindowsValue = false;
      core.statusValue = CoreStatus.stopped;
      subscription.nodes = [
        for (var i = 0; i < 12; i++)
          _node('node-$i', NodeSource.direct, address: '203.0.113.${i + 1}'),
      ];
      for (var i = 0; i < 12; i++) {
        directProbe.byAddress['203.0.113.${i + 1}'] = 50 + i;
      }
      directProbe.delay = const Duration(milliseconds: 100);
      final notifier = container.read(nodesProvider.notifier);
      await notifier.refresh();
      expect(await notifier.testAllSpeeds(), isTrue);
      final state = container.read(nodesProvider);
      expect(state.speedTestKind, LatencyKind.direct);
      expect(state.speedTestedCount, 12);
      expect(state.nodes.every((n) => n.latencyMs != null), isTrue);
      // 直连同走 8 路池：超过旧上限 2、不超 8。
      expect(directProbe.maxConcurrent, lessThanOrEqualTo(8));
      expect(directProbe.maxConcurrent, greaterThan(2));
      // 每次探测收到的都是独立 5 秒超时（旧版 10 秒）。
      expect(directProbe.timeouts.length, 12);
      expect(
        directProbe.timeouts.every((t) => t == const Duration(seconds: 5)),
        isTrue,
      );
    });
  });

  test('刷新订阅：选中的节点还在就保留，不在了回落默认规则', () async {
    core.statusValue = CoreStatus.started;
    final notifier = await loadNodes();
    await notifier.autoSelect();
    expect(container.read(nodesProvider).selectedNodeName, '智利-直连');

    // 订阅更新后智利节点没了：回落到第一个直连节点。
    // 地址各不相同（多订阅合并按内容去重，同地址＋同 UUID 算同一条）。
    subscription.nodes = [
      _node('香港-中转', NodeSource.relay, address: '203.0.113.1'),
      _node('日本-直连', NodeSource.direct, address: '203.0.113.3'),
    ];
    await notifier.refresh();
    expect(container.read(nodesProvider).selectedNodeName, '日本-直连');

    // 订阅更新后智利节点还在：保留选中。
    subscription.nodes = _fiveNodes();
    await notifier.refresh();
    // 刷新后选中回落默认（日本没了？不，智利在列表里但 selected 被
    // 上次刷新改成了日本-直连，日本还在五节点里，所以保留日本）。
    expect(container.read(nodesProvider).selectedNodeName, '日本-直连');
  });

  group('单个测试 testSingleSpeed', () {
    test('只测一个节点：只改这一行的延迟，其他行不动、不重排', () async {
      core.statusValue = CoreStatus.started;
      final notifier = await loadNodes();
      final nodes = container.read(nodesProvider).nodes;
      final target = nodes.firstWhere((n) => n.name == '智利-直连');
      expect(await notifier.testSingleSpeed(target), isTrue);
      final state = container.read(nodesProvider);
      expect(state.nodes.map((n) => n.name).toList(), [
        '香港-中转',
        '智利-直连',
        '日本-直连',
        '坏节点-直连',
        'grpc-直连',
      ]);
      expect(state.nodes.firstWhere((n) => n.name == '智利-直连').latencyMs, 86);
      // 其他行没测过：延迟还是 null、没标失败。
      for (final n in state.nodes) {
        if (n.name == '智利-直连') continue;
        expect(n.latencyMs, isNull);
        expect(n.latencyFailed, isFalse);
      }
      expect(state.testingSingleNodeKey, isNull);
      expect(state.speedTestAt, isNotNull);
    });

    test('核心未启动（Windows）：单个测速走测量核心，不调主开关', () async {
      core.statusValue = CoreStatus.stopped;
      final notifier = await loadNodes();
      final nodes = container.read(nodesProvider).nodes;
      final target = nodes.firstWhere((n) => n.name == '智利-直连');
      expect(await notifier.testSingleSpeed(target), isTrue);
      final state = container.read(nodesProvider);
      expect(measurementOps.starts, 1);
      expect(measurementOps.disposes, 1);
      expect(core.startCalls, 0);
      expect(core.stopCalls, 0);
      expect(target.latencyMs, 86);
      expect(target.latencyFailed, isFalse);
      // 其他行没测过：延迟还是 null、没标失败。
      for (final n in state.nodes) {
        if (n.name == '智利-直连') continue;
        expect(n.latencyMs, isNull);
        expect(n.latencyFailed, isFalse);
      }
      expect(state.testingSingleNodeKey, isNull);
      expect(state.speedTestAt, isNotNull);
    });

    test('核心未启动（非 Windows）：单个测速走直连兜底，不调主开关', () async {
      isWindowsValue = false;
      core.statusValue = CoreStatus.stopped;
      final notifier = await loadNodes();
      final nodes = container.read(nodesProvider).nodes;
      final target = nodes.firstWhere((n) => n.name == '智利-直连');
      expect(await notifier.testSingleSpeed(target), isTrue);
      final state = container.read(nodesProvider);
      expect(delayHits, 0);
      expect(measurementOps.starts, 0);
      expect(core.startCalls, 0);
      expect(core.stopCalls, 0);
      expect(target.latencyMs, 64);
      expect(target.latencyKind, LatencyKind.direct);
      expect(target.latencyFailed, isFalse);
      expect(state.speedTestKind, LatencyKind.direct);
      expect(state.speedTestError, isNull);
      // 其他行没测过：延迟还是 null、没标失败。
      for (final n in state.nodes) {
        if (n.name == '智利-直连') continue;
        expect(n.latencyMs, isNull);
        expect(n.latencyFailed, isFalse);
      }
      expect(state.testingSingleNodeKey, isNull);
      expect(state.speedTestAt, isNotNull);
    });

    test('一键测速进行中：单个测试直接返回 false，不打架', () async {
      core.statusValue = CoreStatus.started;
      final notifier = await loadNodes();
      final nodes = container.read(nodesProvider).nodes;
      // 不 await：一键测速的同步段先把 testingSpeed 置 true，
      // 单个测试看到就直接返回。拿 API 是异步的，先让一轮微任务
      // 跑完、testingSpeed 置上，再去试单个测试。
      final allFuture = notifier.testAllSpeeds();
      await Future<void>.delayed(Duration.zero);
      expect(await notifier.testSingleSpeed(nodes.first), isFalse);
      await allFuture;
    });

    test('已有单节点在测：再点另一个直接返回 false', () async {
      core.statusValue = CoreStatus.started;
      final notifier = await loadNodes();
      final nodes = container.read(nodesProvider).nodes;
      final first = notifier.testSingleSpeed(nodes[0]);
      await Future<void>.delayed(Duration.zero);
      expect(await notifier.testSingleSpeed(nodes[1]), isFalse);
      await first;
    });

    test('测不到的节点标失败（配置里没有出站的 grpc 节点）', () async {
      core.statusValue = CoreStatus.started;
      final notifier = await loadNodes();
      final nodes = container.read(nodesProvider).nodes;
      final grpc = nodes.firstWhere((n) => n.name == 'grpc-直连');
      expect(await notifier.testSingleSpeed(grpc), isTrue);
      expect(grpc.latencyMs, isNull);
      expect(grpc.latencyFailed, isTrue);
    });
  });

  group('测速结果持久化（0.1.25）', () {
    SpeedResultStore store() => container.read(speedResultStoreProvider);

    test('落盘：测完重启（新 container）后刷新，延迟恢复回来', () async {
      core.statusValue = CoreStatus.started;
      final notifier = await loadNodes();
      expect(await notifier.testAllSpeeds(), isTrue);
      // 落盘的值：三个测通的节点各一条。
      final saved = await store().loadAll();
      expect(saved.length, 3);
      final byName = {
        for (final n in container.read(nodesProvider).nodes) n.name: n,
      };
      for (final name in ['香港-中转', '智利-直连', '日本-直连']) {
        final node = byName[name]!;
        final key = SpeedResultStore.keyFor(
          subscriptionId: node.subscriptionId,
          dedupKey: node.dedupKey,
        );
        expect(saved[key]?.latencyMs, node.latencyMs);
      }
      // 重启：dispose 旧 container，用同一套 overrides 建新的
      // （mock 偏好是全局的，落盘的值还在）。
      container.dispose();
      container = buildContainer();
      await container.read(nodesProvider.notifier).refresh();
      final restoredByName = {
        for (final n in container.read(nodesProvider).nodes) n.name: n,
      };
      expect(restoredByName['香港-中转']!.latencyMs, 300);
      expect(restoredByName['智利-直连']!.latencyMs, 86);
      expect(restoredByName['日本-直连']!.latencyMs, 210);
      expect(restoredByName['智利-直连']!.latencyAt, isNotNull);
      expect(restoredByName['坏节点-直连']!.latencyMs, isNull);
    });

    test('直连测到的延迟不落盘：重启/刷新后不恢复（0.1.31）', () async {
      isWindowsValue = false;
      core.statusValue = CoreStatus.stopped;
      final notifier = await loadNodes();
      expect(await notifier.testAllSpeeds(), isTrue);
      // 内存里有直连的数，落盘里一条没有。
      final byName = {
        for (final n in container.read(nodesProvider).nodes) n.name: n,
      };
      expect(byName['智利-直连']!.latencyMs, 64);
      expect(byName['智利-直连']!.latencyKind, LatencyKind.direct);
      expect(await store().loadAll(), isEmpty);
      // 重启＋刷新：直连数不恢复（只活在内存里），也不污染代理延迟。
      container.dispose();
      container = buildContainer();
      await container.read(nodesProvider.notifier).refresh();
      final restored = container.read(nodesProvider).nodes;
      expect(restored.length, 5);
      expect(restored.every((n) => n.latencyMs == null), isTrue);
    });

    test('过期：40 分钟前的结果恢复回来但算过期，自动选择重测', () async {
      core.statusValue = CoreStatus.started;
      // 先把智利写成 40 分钟前测的 10ms（当时最快）：刷新后恢复回来，
      // 但已过期，自动选择不能直接拿它选人。
      final chileKey = SpeedResultStore.keyFor(
        subscriptionId: 'primary',
        dedupKey: _fiveNodes()[1].dedupKey,
      );
      await store().save(
        chileKey,
        SpeedResult(
          latencyMs: 10,
          measuredAt: DateTime.now().subtract(const Duration(minutes: 40)),
        ),
      );
      final notifier = await loadNodes();
      final chile = container
          .read(nodesProvider)
          .nodes
          .firstWhere((n) => n.name == '智利-直连');
      expect(chile.latencyMs, 10);
      expect(SpeedResultStore.isFresh(chile.latencyAt), isFalse);
      expect(delayHits, 0);
      expect(await notifier.autoSelect(), isTrue);
      // 重测了（不是拿 10ms 直接选），新鲜结果里智利 86ms 最快。
      expect(delayHits, greaterThan(0));
      expect(container.read(nodesProvider).selectedNodeName, '智利-直连');
    });

    test('新结果覆盖旧值：再测一次，落盘的值跟着变', () async {
      core.statusValue = CoreStatus.started;
      final notifier = await loadNodes();
      expect(await notifier.testAllSpeeds(), isTrue);
      delays['香港-中转'] = 150;
      expect(await notifier.testAllSpeeds(), isTrue);
      final hongKong = container
          .read(nodesProvider)
          .nodes
          .firstWhere((n) => n.name == '香港-中转');
      expect(hongKong.latencyMs, 150);
      final saved = await store().loadAll();
      final key = SpeedResultStore.keyFor(
        subscriptionId: hongKong.subscriptionId,
        dedupKey: hongKong.dedupKey,
      );
      expect(saved[key]?.latencyMs, 150);
    });

    test('测失败不覆盖旧值：上次测通的结果留着', () async {
      core.statusValue = CoreStatus.started;
      final notifier = await loadNodes();
      expect(await notifier.testAllSpeeds(), isTrue);
      final chile = container
          .read(nodesProvider)
          .nodes
          .firstWhere((n) => n.name == '智利-直连');
      expect(chile.latencyMs, 86);
      // 让智利这次测不通（假服务器 503）。
      delays.remove('智利-直连');
      expect(await notifier.testSingleSpeed(chile), isTrue);
      expect(chile.latencyFailed, isTrue);
      expect(chile.latencyMs, isNull);
      final saved = await store().loadAll();
      final key = SpeedResultStore.keyFor(
        subscriptionId: chile.subscriptionId,
        dedupKey: chile.dedupKey,
      );
      expect(saved[key]?.latencyMs, 86);
    });

    test('清除缓存：连落盘的一起清掉', () async {
      core.statusValue = CoreStatus.started;
      final notifier = await loadNodes();
      expect(await notifier.testAllSpeeds(), isTrue);
      expect((await store().loadAll()).length, 3);
      notifier.clearSpeedResults();
      // clear() 的磁盘写是 fire-and-forget，等一拍再查。
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect((await store().loadAll()).isEmpty, isTrue);
      final state = container.read(nodesProvider);
      expect(state.nodes.every((n) => n.latencyMs == null), isTrue);
      expect(state.nodes.every((n) => n.latencyAt == null), isTrue);
    });

    test('键：同一节点在不同订阅里分开存，单节点走 single 前缀', () {
      final dedup = _fiveNodes()[1].dedupKey;
      final a = SpeedResultStore.keyFor(subscriptionId: 'a', dedupKey: dedup);
      final b = SpeedResultStore.keyFor(subscriptionId: 'b', dedupKey: dedup);
      final single = SpeedResultStore.keyFor(
        subscriptionId: null,
        dedupKey: dedup,
      );
      expect(a, isNot(b));
      expect(single.startsWith('single|'), isTrue);
    });

    test('过期判定：30 分钟内新鲜、31 分钟过期', () {
      final now = DateTime.now();
      expect(
        SpeedResultStore.isFresh(
          now.subtract(const Duration(minutes: 29)),
          now: now,
        ),
        isTrue,
      );
      expect(
        SpeedResultStore.isFresh(
          now.subtract(const Duration(minutes: 31)),
          now: now,
        ),
        isFalse,
      );
      expect(SpeedResultStore.isFresh(null, now: now), isFalse);
    });

    test('坏数据：坏 JSON 与超 7 天的条目被丢掉', () async {
      await testPrefs.setString(
        SpeedResultStore.resultsKey,
        '{"bad": "not-json-object}',
      );
      expect((await store().loadAll()).isEmpty, isTrue);
      await store().save(
        'old-key',
        SpeedResult(
          latencyMs: 99,
          measuredAt: DateTime.now().subtract(const Duration(days: 8)),
        ),
      );
      expect((await store().loadAll()).isEmpty, isTrue);
    });

    test('旧直连结果（direct: true）读出来就丢掉，不参与恢复与自动选择', () async {
      // 0.1.29：0.1.25 的 speed_results_v1 里可能有直连探测的假数，
      // 读出来直接丢掉，顺手重写落盘（下次读就没了）。
      final now = DateTime.now().millisecondsSinceEpoch;
      await testPrefs.setString(
        SpeedResultStore.resultsKey,
        '{"old-direct":{"ms":10,"at":$now,"direct":true},'
        '"good":{"ms":86,"at":$now}}',
      );
      final loaded = await store().loadAll();
      expect(loaded.length, 1);
      expect(loaded['good']?.latencyMs, 86);
      expect(loaded.containsKey('old-direct'), isFalse);
      // 落盘已重写：再读一次，旧直连那条也没了。
      final raw = testPrefs.getString(SpeedResultStore.resultsKey)!;
      expect(raw, isNot(contains('old-direct')));
    });
  });
}
