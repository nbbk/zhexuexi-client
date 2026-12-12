// 切片 2：CoreService 接线的回归测试。
//
// 插件、校验器、配置路径、建档案四处全部可注入 fake，不碰平台通道、
// 不碰 MMKV、不碰 path_provider；配置写临时目录。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zhexuexi_client/core/clash_api_client.dart';
import 'package:zhexuexi_client/core/config_validator.dart';
import 'package:zhexuexi_client/core/egress_ip_version.dart';
import 'package:zhexuexi_client/core/geoip_database.dart';
import 'package:zhexuexi_client/core/hop_ports.dart';
import 'package:zhexuexi_client/core/node_ipv6_egress.dart';
import 'package:zhexuexi_client/core/node_model.dart';
import 'package:zhexuexi_client/core/routing_mode.dart';
import 'package:zhexuexi_client/core/singbox_core.dart';
import 'package:zhexuexi_client/core/windows_port_owner.dart';

/// 插件 fake：只记调用、不碰平台通道，状态由测试手动推。
class _FakePlugin extends FlutterSingBox {
  final _stateController = StreamController<ProxyState>.broadcast();
  final _logController = StreamController<List<ClientLog>>.broadcast();
  int startCalls = 0;
  int stopCalls = 0;
  int reloadCalls = 0;

  @override
  Stream<ProxyState> get proxyStateStream => _stateController.stream;

  // 0.1.9：日志流也桩掉——真实现的 logStream 走 EventChannel，
  // 纯 test() 里 ServicesBinding 未初始化，listen 会抛错。
  @override
  Stream<List<ClientLog>> get logStream => _logController.stream;

  /// 置了以后 init() 抛它（0.1.19：模拟 Windows 资产缺失导致复制失败）。
  Object? initError;

  @override
  Future<void> init() async {
    if (initError != null) throw initError!;
  }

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
  Future<void> serviceReload() async {
    reloadCalls++;
    _stateController.add(const ProxyStarted());
  }

  @override
  Future<String> getSingBoxVersion() async => '1.14.4';

  void emit(ProxyState state) => _stateController.add(state);

  void emitLogs(List<ClientLog> logs) => _logController.add(logs);

  Future<void> close() async {
    await _stateController.close();
    await _logController.close();
  }
}

/// 端口归属 fake（0.1.31）：[owner] 是当前占着端口的进程；
/// killPid 成功时清掉它（模拟端口被释放），失败时留着。
class _FakePortOwner extends WindowsPortOwner {
  _FakePortOwner({this.owner, this.killSucceeds = true})
    : super(
        runner: (_, _) async => ProcessResult(0, 0, '', ''),
        isWindows: true,
      );

  PortOwner? owner;
  bool killSucceeds;
  int killCalls = 0;

  @override
  Future<PortOwner?> findOwner(int port) async => owner;

  @override
  Future<bool> killPid(int pid) async {
    killCalls++;
    if (killSucceeds) owner = null;
    return killSucceeds;
  }
}

/// 校验器 fake：按开关返回通过或固定错误。
class _FakeValidator implements ConfigValidator {
  List<String> errors = const [];

  @override
  Future<List<String>> validate(Map<String, dynamic> config) async => errors;
}

/// geoip 规则集 fake（0.1.36）：[path] 是 ensure() 返回的路径；[throwError]
/// 置了以后 ensure() 抛它（模拟资产缺失导致拷不出来）；[calls] 记
/// ensure() 调用次数。
class _FakeGeoipDatabase implements GeoipDatabase {
  /// 置了以后 ensure() 抛它。
  Object? throwError;

  /// 置了以后 ensureGeosite() 抛它（0.1.37）。
  Object? throwGeositeError;

  int calls = 0;

  /// ensureGeosite() 调用次数（0.1.37）。
  int geositeCalls = 0;

  @override
  Future<String> ensure() async {
    calls++;
    if (throwError != null) throw throwError!;
    return '/tmp/fake/geoip-cn.srs';
  }

  @override
  Future<String> ensureGeosite() async {
    geositeCalls++;
    if (throwGeositeError != null) throw throwGeositeError!;
    return '/tmp/fake/geosite-cn.srs';
  }

  @override
  Future<String?> existingPath() async => '/tmp/fake/geoip-cn.srs';

  @override
  Future<String?> existingGeositePath() async =>
      '/tmp/fake/geosite-cn.srs';
}

/// Clash API fake：trafficSample 按开关成功或抛错，不碰真网络；
/// proxyDelayDetailed 默认测通（123ms），按需改成失败；
/// [delayQueue] 非空时按顺序出队（模拟“首次超时、重试后通过”），
/// 空了回落到 [delayResult]（模拟“两次都失败”时重试也失败）。
/// 0.1.9 采样：[connectionEntries] 与两路 DNS 结果可注入；
/// [proxyDnsQueue] 非空时代理路 DNS 按顺序出队（模拟“通过→失败”
/// 的黑断翻转）。
class _FakeClashApi extends ClashApiClient {
  Object? error;
  ProxyDelayResult delayResult = const ProxyDelayResult(delay: 123);
  final List<ProxyDelayResult> delayQueue = [];
  int delayCalls = 0;
  // 0.1.50 活检：默认通；测试可关掉，模拟重建后接口没回来。
  bool pingResult = true;
  int pingCalls = 0;
  final List<String> delayTags = [];
  Duration? lastDelayTimeout;
  List<ConnectionEntry> connectionEntries = const [];
  DnsQueryResult directDnsResult = const DnsQueryResult(
    ok: true,
    latencyMs: 120,
  );
  DnsQueryResult proxyDnsResult = const DnsQueryResult(
    ok: true,
    latencyMs: 45,
  );
  final List<DnsQueryResult> proxyDnsQueue = [];

  @override
  Future<List<ConnectionEntry>> getConnectionEntries() async =>
      connectionEntries;

  @override
  Future<DnsQueryResult> queryDns(String name, {String type = 'A'}) async {
    if (name.contains('youtube')) {
      if (proxyDnsQueue.isNotEmpty) return proxyDnsQueue.removeAt(0);
      return proxyDnsResult;
    }
    return directDnsResult;
  }

  @override
  Future<TrafficSample> trafficSample({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (error != null) throw error!;
    return const TrafficSample(up: 0, down: 0);
  }

  @override
  Future<bool> ping({Duration timeout = const Duration(seconds: 2)}) async {
    pingCalls++;
    if (pingQueue.isNotEmpty) return pingQueue.removeAt(0);
    return pingResult;
  }

  @override
  Future<ProxyDelayResult> proxyDelayDetailed(
    String proxyName, {
    Duration timeout = const Duration(seconds: 5),
    String url = ClashApiClient.speedTestUrl,
  }) async {
    delayCalls++;
    delayTags.add(proxyName);
    lastDelayTimeout = timeout;
    if (delayAlwaysUnreachable) {
      return const ProxyDelayResult(
        failure: ProxyDelayFailure.apiUnreachable,
      );
    }
    if (delayQueue.isNotEmpty) return delayQueue.removeAt(0);
    return delayResult;
  }

  /// 0.1.51：就绪门要能模拟“旧进程还在应答、后来掉了、新进程
  /// 上来”的时序——ping 按队列回，队空了回 [pingResult]。
  final List<bool> pingQueue = [];

  /// 0.1.51：延迟拨测始终连不上（接口没起来），就绪门据此判
  /// apiNotBack。
  bool delayAlwaysUnreachable = false;

  String? get lastDelayTag => delayTags.isEmpty ? null : delayTags.last;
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

/// HY2 节点（0.1.42，②）：带或不带跳跃段由 [hopPorts] 定。
Node _hy2Node(String name, {String? hopPorts}) => Node(
  name: name,
  protocol: NodeProtocol.hysteria2,
  address: '203.0.113.1',
  port: 443,
  source: NodeSource.direct,
  uuidOrPassword: '11111111-2222-3333-4444-555555555555',
  tls: true,
  sni: 'example.com',
  alpn: 'h3',
  hopPorts: hopPorts,
);

/// 跳跃落盘 fake（0.1.42，②）：内存 map，不碰 SharedPreferences。
class _FakeHopPortStore extends HopPortStore {
  final map = <String, int>{};

  @override
  Future<Map<String, int>> readAll() async => Map.of(map);

  @override
  Future<int?> readPort(String dedupKey) async => map[dedupKey];

  @override
  Future<void> writePort(String dedupKey, int port) async {
    map[dedupKey] = port;
  }

  @override
  Future<void> clearPort(String dedupKey) async {
    map.remove(dedupKey);
  }
}

/// 探测结果落盘 fake（0.1.46，P1-4）：内存 map，不碰 SharedPreferences。
class _FakeIPv6EgressStore extends NodeIPv6EgressStore {
  final map = <String, NodeIPv6EgressRecord>{};

  @override
  Future<Map<String, NodeIPv6EgressRecord>> readAll() async => Map.of(map);

  @override
  Future<void> writeResult(
    String dedupKey,
    NodeIPv6Egress status, {
    DateTime? probedAt,
  }) async {
    map[dedupKey] = NodeIPv6EgressRecord(
      status: status,
      probedAt: probedAt ?? DateTime.now(),
    );
  }
}

/// 让广播流的事件送达监听方。
Future<void> _pumpEvents() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

void main() {
  late Directory tmpDir;
  late String configPath;
  late _FakePlugin plugin;
  late _FakeValidator validator;
  late _FakeClashApi fakeApi;
  late _FakeGeoipDatabase fakeGeoip;
  late List<String> ensureProfileCalls;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('core-service-test-');
    configPath = '${tmpDir.path}/using_config.json';
    plugin = _FakePlugin();
    validator = _FakeValidator();
    fakeApi = _FakeClashApi();
    fakeGeoip = _FakeGeoipDatabase();
    ensureProfileCalls = [];
  });

  tearDown(() async {
    await plugin.close();
    if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
  });

  // 探活的预热/重试等待默认传 0，让拨测类测试不用等真 2 秒；
  // 验预热本身的那一项单独传真值。真实流量复核默认注入“通”（测试
  // 环境没有真 mixed 入站，不注入就恒失败）；验复核本身的那一项
  // 单独传返回 false 的 fake。
  CoreService makeService({
    Duration probeWarmup = Duration.zero,
    Duration probeRetryDelay = Duration.zero,
    Future<bool> Function()? realTrafficProbe,
    Duration sampleInterval = const Duration(seconds: 20),
    WindowsPortOwner? portOwner,
    GeoipDatabase? geoipDatabase,
    HopPortStore? hopPortStore,
    NodeIPv6EgressStore? ipv6EgressStore,
    Duration delayGateTimeout = const Duration(seconds: 15),
    Duration delayGateSettleCap = const Duration(seconds: 3),
    int coreLogMaxLines = 1000,
  }) => CoreService(
    plugin: plugin,
    validator: validator,
    usingConfigPath: () async => configPath,
    ensureSelectedProfile: (path) async {
      ensureProfileCalls.add(path);
    },
    clashApiClient: fakeApi,
    probeWarmup: probeWarmup,
    probeRetryDelay: probeRetryDelay,
    realTrafficProbe: realTrafficProbe ?? () async => true,
    sampleInterval: sampleInterval,
    portOwner: portOwner,
    geoipDatabase: geoipDatabase ?? fakeGeoip,
    hopPortStore: hopPortStore,
    ipv6EgressStore: ipv6EgressStore,
    delayGateTimeout: delayGateTimeout,
    delayGateSettleCap: delayGateSettleCap,
    coreLogMaxLines: coreLogMaxLines,
  );

  group('applyNodes', () {
    test('停止时应用成功：写盘、不重载、记节点数', () async {
      final service = makeService();
      await service.init();
      final result = await service.applyNodes([_node('甲-直连')]);
      expect(result.ok, isTrue);
      expect(result.nodeCount, 1);
      expect(result.skipped, isEmpty);
      expect(plugin.reloadCalls, 0);

      final file = File(configPath);
      expect(await file.exists(), isTrue);
      final decoded = jsonDecode(await file.readAsString());
      expect(decoded, isA<Map<String, dynamic>>());
      expect((decoded['outbounds'] as List).length, 5);
      expect(service.currentConfigJson, isNotNull);
      expect(service.appliedNodeCount, 1);
      expect(service.lastAppliedAt, isNotNull);
      service.dispose();
    });

    test('校验失败：不写盘、不重载、返回原因', () async {
      validator.errors = ['dns.servers[0] 仍是 legacy address 写法'];
      final service = makeService();
      await service.init();
      final result = await service.applyNodes([_node('甲-直连')]);
      expect(result.ok, isFalse);
      expect(result.errors, ['dns.servers[0] 仍是 legacy address 写法']);
      expect(await File(configPath).exists(), isFalse);
      expect(plugin.reloadCalls, 0);
      expect(service.currentConfigJson, isNull);
      service.dispose();
    });

    test('已运行时应用成功：调一次重载', () async {
      final service = makeService();
      await service.init();
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      expect(service.status, CoreStatus.started);

      final result = await service.applyNodes([_node('甲-直连')]);
      expect(result.ok, isTrue);
      expect(plugin.reloadCalls, 1);
      service.dispose();
    });

    test('已运行时校验失败：旧文件不动、不重载、状态仍是已启动', () async {
      final service = makeService();
      await service.init();
      final first = await service.applyNodes([_node('甲-直连')]);
      expect(first.ok, isTrue);
      final oldContent = await File(configPath).readAsString();

      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      validator.errors = ['route 缺少 default_domain_resolver'];
      final second = await service.applyNodes([
        _node('甲-直连'),
        _node('乙-直连'),
      ]);
      expect(second.ok, isFalse);
      expect(await File(configPath).readAsString(), oldContent);
      expect(plugin.reloadCalls, 0);
      expect(service.status, CoreStatus.started);
      expect(service.appliedNodeCount, 1);
      service.dispose();
    });

    test('规则模式有节点：配置里写 route.rule_set 与 geosite-cn／geoip-cn 规则（0.1.36/0.1.37）', () async {
      final service = makeService();
      await service.init();
      final result = await service.applyNodes([_node('甲-直连')]);
      expect(result.ok, isTrue);
      expect(fakeGeoip.calls, 1);
      expect(fakeGeoip.geositeCalls, 1);
      final decoded =
          jsonDecode(await File(configPath).readAsString())
              as Map<String, dynamic>;
      final route = decoded['route'] as Map<String, dynamic>;
      expect(route['rule_set'], [
        {
          'tag': 'geosite-cn',
          'type': 'local',
          'format': 'binary',
          'path': '/tmp/fake/geosite-cn.srs',
        },
        {
          'tag': 'geoip-cn',
          'type': 'local',
          'format': 'binary',
          'path': '/tmp/fake/geoip-cn.srs',
        },
      ]);
      expect(route['final'], 'Proxy');
      final rules = (route['rules'] as List).cast<Map<String, dynamic>>();
      expect(rules.last, {
        'rule_set': 'geoip-cn',
        'outbound': 'direct',
      });
      expect(rules[rules.length - 2], {
        'rule_set': 'geosite-cn',
        'outbound': 'direct',
      });
      service.dispose();
    });

    test('geoip 规则集拷不出来：loud 失败、不写盘、不重载', () async {
      fakeGeoip.throwError = Exception('资产缺失');
      final service = makeService();
      await service.init();
      final result = await service.applyNodes([_node('甲-直连')]);
      expect(result.ok, isFalse);
      expect(result.errors.first, contains('geoip-cn.srs'));
      expect(await File(configPath).exists(), isFalse);
      expect(plugin.reloadCalls, 0);
      expect(service.currentConfigJson, isNull);
      service.dispose();
    });

    test('geosite 规则集拷不出来：loud 失败、不写盘、不重载（0.1.37）', () async {
      fakeGeoip.throwGeositeError = Exception('资产缺失');
      final service = makeService();
      await service.init();
      final result = await service.applyNodes([_node('甲-直连')]);
      expect(result.ok, isFalse);
      expect(result.errors.first, contains('geosite-cn.srs'));
      expect(await File(configPath).exists(), isFalse);
      expect(plugin.reloadCalls, 0);
      expect(service.currentConfigJson, isNull);
      service.dispose();
    });

    test('无节点与全局模式不碰 geoip／geosite 库', () async {
      final service = makeService();
      await service.init();
      final empty = await service.applyNodes([]);
      expect(empty.ok, isTrue);
      final global = await service.applyNodes(
        [_node('甲-直连')],
        mode: RoutingMode.global,
      );
      expect(global.ok, isTrue);
      expect(fakeGeoip.calls, 0);
      expect(fakeGeoip.geositeCalls, 0);
      service.dispose();
    });
  });

  group('rebuildConfigForProbe（0.1.47：探测模式重建；0.1.50：返回枚举、重建后等接口；0.1.51：延迟接口就绪门）', () {
    test('没 apply 过：直接 notNeeded，不重建', () async {
      final service = makeService();
      expect(
        await service.rebuildConfigForProbe('甲-直连'),
        ProbeRebuildResult.notNeeded,
      );
      service.dispose();
    });

    test('选中节点已标无 v6：临时重建成探测模式，探测状态记回 unknown', () async {
      final store = _FakeIPv6EgressStore();
      final service = makeService(ipv6EgressStore: store);
      await service.init();
      final node = _node('甲-直连');
      final applied = await service.applyNodes(
        [node],
        selectedNodeName: '甲-直连',
      );
      expect(applied.ok, isTrue);
      // 测速入口的顺序是“先写落盘、再请重建”：先把 noIPv6 写进落盘，
      // 模拟 0.1.46 探出来的结论。
      await store.writeResult(node.dedupKey, NodeIPv6Egress.noIPv6);
      expect(
        await service.rebuildIfSelectedEgressChanged(
          '甲-直连',
          NodeIPv6Egress.noIPv6,
        ),
        isTrue,
      );
      expect(service.lastSelectedNodeEgress, NodeIPv6Egress.noIPv6);
      // 批开始策略是 ipv4_only（因为选中节点被标无 v6），请核心
      // 重建成探测模式：放开 AAAA，好让 v6 探测跑起来。
      // 核心停着时只写盘、没重启，不等接口，直接 ready。
      expect(
        await service.rebuildConfigForProbe('甲-直连'),
        ProbeRebuildResult.ready,
      );
      // 探测模式下，选中节点的探测状态记回 unknown——批尾任何真实
      // 结论都会触发一次重建，把配置恢复成正确的样子。
      expect(service.lastSelectedNodeEgress, NodeIPv6Egress.unknown);
      service.dispose();
    });

    test('选中节点不是无 v6：不重建', () async {
      final store = _FakeIPv6EgressStore();
      final service = makeService(ipv6EgressStore: store);
      await service.init();
      final node = _node('甲-直连');
      final applied = await service.applyNodes(
        [node],
        selectedNodeName: '甲-直连',
      );
      expect(applied.ok, isTrue);
      await store.writeResult(node.dedupKey, NodeIPv6Egress.hasIPv6);
      expect(
        await service.rebuildIfSelectedEgressChanged(
          '甲-直连',
          NodeIPv6Egress.hasIPv6,
        ),
        isTrue,
      );
      // 选中节点有 v6，批开始策略不是“因为无 v6 才 ipv4_only”，
      // 不用探测模式。
      expect(
        await service.rebuildConfigForProbe('甲-直连'),
        ProbeRebuildResult.notNeeded,
      );
      service.dispose();
    });

    test('档位 auto 且还没测过：临时重建成探测模式，探测状态记成有 v6（0.1.60）', () async {
      final store = _FakeIPv6EgressStore();
      final service = makeService(ipv6EgressStore: store);
      await service.init();
      // 选中节点档位 auto、没测过：正常配置是 ipv4_only（未确认按
      // 只用 IPv4），探测发不出 AAAA。探测模式把选中节点当成有 v6
      //（不是 unknown——auto＋unknown 的决策还是 ipv4_only），
      // AAAA 才能发出去。
      final node = Node(
        name: '甲-直连',
        protocol: NodeProtocol.vless,
        address: '203.0.113.1',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: '11111111-2222-3333-4444-555555555555',
        tls: true,
        sni: 'example.com',
        egressIpVersion: EgressIpVersion.auto,
      );
      final applied = await service.applyNodes(
        [node],
        selectedNodeName: '甲-直连',
      );
      expect(applied.ok, isTrue);
      expect(service.lastSelectedNodeEgress, NodeIPv6Egress.unknown);
      // 核心停着时只写盘、没重启，不等接口，直接 ready。
      expect(
        await service.rebuildConfigForProbe('甲-直连'),
        ProbeRebuildResult.ready,
      );
      expect(service.lastSelectedNodeEgress, NodeIPv6Egress.hasIPv6);
      // 批尾恢复：量出有 v6 时覆写值与实测一致，不用再重建——
      // 探测模式的配置本身就是正确的 prefer_ipv6。
      expect(
        await service.rebuildIfSelectedEgressChanged(
          '甲-直连',
          NodeIPv6Egress.hasIPv6,
        ),
        isFalse,
      );
      // 量出无 v6 时要重建回 ipv4_only。
      expect(
        await service.rebuildIfSelectedEgressChanged(
          '甲-直连',
          NodeIPv6Egress.noIPv6,
        ),
        isTrue,
      );
      service.dispose();
    });

    test('档位 v4 且还没测过：不重建（0.1.60）', () async {
      final store = _FakeIPv6EgressStore();
      final service = makeService(ipv6EgressStore: store);
      await service.init();
      final node = Node(
        name: '甲-直连',
        protocol: NodeProtocol.vless,
        address: '203.0.113.1',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: '11111111-2222-3333-4444-555555555555',
        tls: true,
        sni: 'example.com',
        egressIpVersion: EgressIpVersion.v4,
      );
      final applied = await service.applyNodes(
        [node],
        selectedNodeName: '甲-直连',
      );
      expect(applied.ok, isTrue);
      // v4 档就是不要 v6，不探测、不重建。
      expect(
        await service.rebuildConfigForProbe('甲-直连'),
        ProbeRebuildResult.notNeeded,
      );
      service.dispose();
    });

    test('无档位且还没测过：临时重建成探测模式，探测状态记成有 v6（0.1.61 Bug 1）', () async {
      final store = _FakeIPv6EgressStore();
      final service = makeService(ipv6EgressStore: store);
      await service.init();
      // 无档位、没测过：正常配置是 ipv4_only（fail-closed），探测
      // 发不出 AAAA。探测模式把选中节点当成有 v6（与 auto 同款），
      // AAAA 才能发出去、量出真相；否则直连节点永远翻不了身用 v6。
      final node = Node(
        name: '甲-直连',
        protocol: NodeProtocol.vless,
        address: '203.0.113.1',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: '11111111-2222-3333-4444-555555555555',
        tls: true,
        sni: 'example.com',
        egressIpVersion: null,
      );
      final applied = await service.applyNodes(
        [node],
        selectedNodeName: '甲-直连',
      );
      expect(applied.ok, isTrue);
      expect(service.lastSelectedNodeEgress, NodeIPv6Egress.unknown);
      expect(
        await service.rebuildConfigForProbe('甲-直连'),
        ProbeRebuildResult.ready,
      );
      expect(service.lastSelectedNodeEgress, NodeIPv6Egress.hasIPv6);
      // 批尾恢复：量出有 v6 时覆写值与实测一致，不用再重建。
      expect(
        await service.rebuildIfSelectedEgressChanged(
          '甲-直连',
          NodeIPv6Egress.hasIPv6,
        ),
        isFalse,
      );
      // 量出无 v6 时要重建回 ipv4_only。
      expect(
        await service.rebuildIfSelectedEgressChanged(
          '甲-直连',
          NodeIPv6Egress.noIPv6,
        ),
        isTrue,
      );
      service.dispose();
    });

    test('档位 auto 但已探明有 v6：不重建（0.1.60）', () async {
      final store = _FakeIPv6EgressStore();
      final service = makeService(ipv6EgressStore: store);
      await service.init();
      final node = Node(
        name: '甲-直连',
        protocol: NodeProtocol.vless,
        address: '203.0.113.1',
        port: 443,
        source: NodeSource.direct,
        uuidOrPassword: '11111111-2222-3333-4444-555555555555',
        tls: true,
        sni: 'example.com',
        egressIpVersion: EgressIpVersion.auto,
      );
      final applied = await service.applyNodes(
        [node],
        selectedNodeName: '甲-直连',
      );
      expect(applied.ok, isTrue);
      await store.writeResult(node.dedupKey, NodeIPv6Egress.hasIPv6);
      expect(
        await service.rebuildIfSelectedEgressChanged(
          '甲-直连',
          NodeIPv6Egress.hasIPv6,
        ),
        isTrue,
      );
      // 已探明有 v6，批开始策略是 prefer_ipv6，本来就能发 AAAA，
      // 不用探测模式。
      expect(
        await service.rebuildConfigForProbe('甲-直连'),
        ProbeRebuildResult.notNeeded,
      );
      service.dispose();
    });

    test('核心在跑、重建后接口一直不回来：返回 apiNotBack（0.1.50）', () async {
      final store = _FakeIPv6EgressStore();
      final service = makeService(
        ipv6EgressStore: store,
        delayGateTimeout: const Duration(milliseconds: 300),
        delayGateSettleCap: const Duration(milliseconds: 50),
      );
      await service.init();
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      expect(service.status, CoreStatus.started);
      final node = _node('甲-直连');
      final applied = await service.applyNodes(
        [node],
        selectedNodeName: '甲-直连',
      );
      expect(applied.ok, isTrue);
      await store.writeResult(node.dedupKey, NodeIPv6Egress.noIPv6);
      expect(
        await service.rebuildIfSelectedEgressChanged(
          '甲-直连',
          NodeIPv6Egress.noIPv6,
        ),
        isTrue,
      );
      // 接口始终不通：重建本身成功（探测模式已写盘、记回 unknown），
      // 但等不到接口回来——调用方须按失败处理、恢复正常配置。
      // 0.1.51：/version 一直不通时就绪门连延迟拨测都不发（第二段
      // 只在 ping 通后才拨）。delayCalls 不能断言为 0：后台启动
      // 拨测（_verifyAfterStart）与门共用同一个 fake 接口，apply
      // 时已拨过 3 次；门没发过拨测由 ping 从没通上推出——第二段
      // 的拨测只在 ping 通后才发。ping 只门会调（启动拨测只调
      // delay），所以 pingCalls 是门的专属计数：第一段 1 次（掉线
      // 即停）＋第二段 2 次（300ms 预算、200ms 一拍）。
      fakeApi.pingResult = false;
      expect(
        await service.rebuildConfigForProbe('甲-直连'),
        ProbeRebuildResult.apiNotBack,
      );
      expect(fakeApi.pingCalls, 3);
      expect(service.lastSelectedNodeEgress, NodeIPv6Egress.unknown);
      service.dispose();
    });

    test('核心在跑、重建后接口回来：返回 ready', () async {
      final store = _FakeIPv6EgressStore();
      final service = makeService(
        ipv6EgressStore: store,
        delayGateTimeout: const Duration(seconds: 5),
        delayGateSettleCap: const Duration(milliseconds: 50),
      );
      await service.init();
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      expect(service.status, CoreStatus.started);
      final node = _node('甲-直连');
      final applied = await service.applyNodes(
        [node],
        selectedNodeName: '甲-直连',
      );
      expect(applied.ok, isTrue);
      await store.writeResult(node.dedupKey, NodeIPv6Egress.noIPv6);
      expect(
        await service.rebuildIfSelectedEgressChanged(
          '甲-直连',
          NodeIPv6Egress.noIPv6,
        ),
        isTrue,
      );
      // 0.1.51：就绪门不是“/version 通了就行”——必须先发一次真实
      // 延迟拨测（对 Proxy 默认出站、10 秒预算）拿到确定性结果。
      // ping 只门会调：第一段 1 次（通着，200ms 后到上限退出）＋
      // 第二段 1 次（通了就拨测、拿到 123 即 ready），共 2 次。
      // delayCalls 不断言精确值：后台启动拨测与门共用 fake 接口，
      // 次数含后台的；门拨过由 lastDelayTag／lastDelayTimeout 佐证。
      expect(
        await service.rebuildConfigForProbe('甲-直连'),
        ProbeRebuildResult.ready,
      );
      expect(fakeApi.pingCalls, 2);
      expect(fakeApi.lastDelayTag, '甲-直连');
      expect(fakeApi.lastDelayTimeout, const Duration(seconds: 10));
      service.dispose();
    });

    test('旧进程还在应答时不算就绪：ping 先通后断再通，延迟拨测后才 ready（0.1.51）', () async {
      // 0.1.50 的洞：重启是异步的，旧进程还在占着 9090 应答
      // /version 时轮询就返回 ready，批量 delay 调用正好撞上新旧
      // 交接全被拒。就绪门必须先看到接口掉线（旧进程走了），再等
      // 它回来、并用一次真实延迟拨测确认——光 ping 通不算数。
      final store = _FakeIPv6EgressStore();
      final service = makeService(
        ipv6EgressStore: store,
        delayGateTimeout: const Duration(seconds: 10),
        delayGateSettleCap: const Duration(seconds: 2),
      );
      await service.init();
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      expect(service.status, CoreStatus.started);
      final node = _node('甲-直连');
      final applied = await service.applyNodes(
        [node],
        selectedNodeName: '甲-直连',
      );
      expect(applied.ok, isTrue);
      await store.writeResult(node.dedupKey, NodeIPv6Egress.noIPv6);
      expect(
        await service.rebuildIfSelectedEgressChanged(
          '甲-直连',
          NodeIPv6Egress.noIPv6,
        ),
        isTrue,
      );
      // 时序：ping 通、通、断（旧进程走了）、通（新进程上来了）。
      fakeApi.pingQueue.addAll([true, true, false, true]);
      expect(
        await service.rebuildConfigForProbe('甲-直连'),
        ProbeRebuildResult.ready,
      );
      // 关键断言：门必须看到接口掉线再回来——ping 只门会调，4 次
      // 正好是第一段 3 次（通、通、断）＋第二段 1 次（通了拨测）。
      // 0.1.50 的轮询会在第 1 次 ping 通时就返回 ready（pingCalls
      // 会是 1），那正是本测试要堵的洞。delayCalls 不断言精确值
      // （后台启动拨测共用 fake 接口，见上一个测试的注释）。
      expect(fakeApi.pingCalls, 4);
      expect(fakeApi.lastDelayTag, '甲-直连');
      service.dispose();
    });

    test('延迟拨测始终连不上：ping 通但 delay 全是 apiUnreachable → apiNotBack（0.1.51）', () async {
      // /version 通不代表延迟接口能用：延迟拨测每次都连不上时，
      // 就绪门不能放行，调用方须恢复正常配置、整批按失败处理。
      final store = _FakeIPv6EgressStore();
      final service = makeService(
        ipv6EgressStore: store,
        delayGateTimeout: const Duration(milliseconds: 300),
        delayGateSettleCap: const Duration(milliseconds: 50),
      );
      await service.init();
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      expect(service.status, CoreStatus.started);
      final node = _node('甲-直连');
      final applied = await service.applyNodes(
        [node],
        selectedNodeName: '甲-直连',
      );
      expect(applied.ok, isTrue);
      await store.writeResult(node.dedupKey, NodeIPv6Egress.noIPv6);
      expect(
        await service.rebuildIfSelectedEgressChanged(
          '甲-直连',
          NodeIPv6Egress.noIPv6,
        ),
        isTrue,
      );
      fakeApi.delayAlwaysUnreachable = true;
      expect(
        await service.rebuildConfigForProbe('甲-直连'),
        ProbeRebuildResult.apiNotBack,
      );
      // ping 只门会调：第一段 1 次＋第二段 1 次（通了拨测、仍是
      // apiUnreachable，200ms 后到 300ms 预算退出），共 2 次。
      expect(fakeApi.pingCalls, 2);
      expect(fakeApi.delayCalls, greaterThan(0));
      expect(service.lastSelectedNodeEgress, NodeIPv6Egress.unknown);
      service.dispose();
    });

    test('延迟拨测回超时（拨号失败）也算就绪（0.1.51）', () async {
      // 确定性结果不只是“测到延迟”：服务器回了 408（该出站拨号
      // 超时）同样证明延迟接口在服务——只是该出站拨不通，批该跑还
      // 是跑，各节点按真实结果标。
      final store = _FakeIPv6EgressStore();
      final service = makeService(
        ipv6EgressStore: store,
        delayGateTimeout: const Duration(seconds: 5),
        delayGateSettleCap: const Duration(milliseconds: 50),
      );
      await service.init();
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      expect(service.status, CoreStatus.started);
      final node = _node('甲-直连');
      final applied = await service.applyNodes(
        [node],
        selectedNodeName: '甲-直连',
      );
      expect(applied.ok, isTrue);
      await store.writeResult(node.dedupKey, NodeIPv6Egress.noIPv6);
      expect(
        await service.rebuildIfSelectedEgressChanged(
          '甲-直连',
          NodeIPv6Egress.noIPv6,
        ),
        isTrue,
      );
      // 粘性改拨测结果（不用 delayQueue：队列会被重建里 applyNodes
      // 触发的后台启动拨测先消费掉，门拿到的就不是超时了；粘性值
      // 下门那次拨测必回超时）。门只在拨测后才返回 true，所以
      // ready 本身就证明门拨过且拿到的是这个确定性超时。
      fakeApi.delayResult = const ProxyDelayResult(
        failure: ProxyDelayFailure.timeout,
      );
      expect(
        await service.rebuildConfigForProbe('甲-直连'),
        ProbeRebuildResult.ready,
      );
      expect(fakeApi.pingCalls, 2);
      expect(fakeApi.lastDelayTag, '甲-直连');
      expect(fakeApi.lastDelayTimeout, const Duration(seconds: 10));
      service.dispose();
    });
  });

  group('rebuildIfSelectedEgressChanged（0.1.46，P1-4）', () {
    test('没 apply 过：直接 false，不重建', () async {
      final service = makeService();
      expect(
        await service.rebuildIfSelectedEgressChanged(
          '甲-直连',
          NodeIPv6Egress.hasIPv6,
        ),
        isFalse,
      );
      service.dispose();
    });

    test('选中节点状态变了才重建；没变/换名不重建', () async {
      final store = _FakeIPv6EgressStore();
      final service = makeService(ipv6EgressStore: store);
      await service.init();
      final node = _node('甲-直连');
      final applied = await service.applyNodes(
        [node],
        selectedNodeName: '甲-直连',
      );
      expect(applied.ok, isTrue);
      // apply 时落盘表还是空的：上次选中节点的探测状态是 unknown。
      expect(service.lastSelectedNodeEgress, NodeIPv6Egress.unknown);
      // 测速入口的顺序是“先写落盘、再请重建”（见 _probeIPv6Egress）：
      // 这里同样先把新状态写进落盘，再请重建——重建后记下的状态
      // 才与落盘一致，下次同状态不再重建。
      await store.writeResult(node.dedupKey, NodeIPv6Egress.hasIPv6);
      // unknown→hasIPv6：变了，重建成功。
      expect(
        await service.rebuildIfSelectedEgressChanged(
          '甲-直连',
          NodeIPv6Egress.hasIPv6,
        ),
        isTrue,
      );
      expect(service.lastSelectedNodeEgress, NodeIPv6Egress.hasIPv6);
      // 再传同样的状态：没变，不重建。
      expect(
        await service.rebuildIfSelectedEgressChanged(
          '甲-直连',
          NodeIPv6Egress.hasIPv6,
        ),
        isFalse,
      );
      // 名字对不上（不是上次 apply 的选中节点）：不重建。
      await store.writeResult(node.dedupKey, NodeIPv6Egress.noIPv6);
      expect(
        await service.rebuildIfSelectedEgressChanged(
          '乙-直连',
          NodeIPv6Egress.noIPv6,
        ),
        isFalse,
      );
      service.dispose();
    });
  });

  group('start / stop', () {
    test('没有配置时 start 直接报错，不调插件', () async {
      final service = makeService();
      await service.init();
      await expectLater(service.start(), throwsStateError);
      expect(plugin.startCalls, 0);
      expect(ensureProfileCalls, isEmpty);
      service.dispose();
    });

    test('有配置时 start 先建档案再启动', () async {
      final service = makeService();
      await service.init();
      await service.applyNodes([_node('甲-直连')]);
      await service.start();
      expect(ensureProfileCalls, [configPath]);
      expect(plugin.startCalls, 1);
      await _pumpEvents();
      expect(service.status, CoreStatus.started);
      service.dispose();
    });

    test('stop 调插件，状态流回落到已停止', () async {
      final service = makeService();
      await service.init();
      await service.applyNodes([_node('甲-直连')]);
      await service.start();
      await _pumpEvents();
      await service.stop();
      expect(plugin.stopCalls, 1);
      await _pumpEvents();
      expect(service.status, CoreStatus.stopped);
      expect(service.lastError, isNull);
      service.dispose();
    });

    test('init 时把磁盘上最后一份配置读回内存', () async {
      final first = makeService();
      await first.init();
      await first.applyNodes([_node('甲-直连'), _node('乙-中转')]);
      first.dispose();

      // 模拟 App 重启：新实例 init 后不用 applyNodes 也能 start。
      final second = makeService();
      await second.init();
      expect(second.currentConfigJson, isNotNull);
      await second.start();
      expect(plugin.startCalls, 1);
      second.dispose();
    });

    test('异常停止进 error 状态并记原因', () async {
      final service = makeService();
      await service.init();
      plugin.emit(const ProxyStopped(errMessage: '核心崩溃'));
      await _pumpEvents();
      expect(service.status, CoreStatus.error);
      expect(service.lastError, '核心崩溃');
      service.dispose();
    });
  });

  group('init 失败不静默（0.1.19）', () {
    test('init 抛错时状态流订阅已建：插件后续推状态，界面状态跟着变', () async {
      plugin.initError = Exception('复制 sing_box.exe 资源失败');
      final service = makeService();
      await expectLater(service.init(), throwsException);
      expect(service.initError, contains('复制 sing_box.exe 资源失败'));

      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      expect(service.status, CoreStatus.started);
      service.dispose();
    });

    test('init 失败后 start() 报初始化失败，不报“没有可用配置”', () async {
      plugin.initError = Exception('复制 sing_box.exe 资源失败');
      final service = makeService();
      await expectLater(service.init(), throwsException);
      // 配置本身是好的：init 失败不能拿“没有可用配置”来顶。
      await service.applyNodes([_node('甲-直连')]);
      expect(service.currentConfigJson, isNotNull);

      await expectLater(
        service.start(),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            allOf(contains('初始化失败'), contains('复制 sing_box.exe 资源失败')),
          ),
        ),
      );
      expect(plugin.startCalls, 0);
      service.dispose();
    });
  });

  group('updateSelectorDefault（切片 4）', () {
    Future<Map<String, dynamic>> readConfig() async {
      final decoded = jsonDecode(await File(configPath).readAsString());
      return decoded as Map<String, dynamic>;
    }

    String proxyDefault(Map<String, dynamic> config) {
      final outbounds = config['outbounds'] as List;
      final proxy = outbounds.cast<Map<String, dynamic>>().firstWhere(
        (ob) => ob['tag'] == 'Proxy',
      );
      return proxy['default'] as String;
    }

    test('只改 Proxy 的 default，不动其它字段、不重载', () async {
      final service = makeService();
      await service.init();
      final applied = await service.applyNodes([
        _node('甲-直连'),
        _node('乙-中转', source: NodeSource.relay),
      ]);
      expect(applied.ok, isTrue);
      expect(proxyDefault(await readConfig()), '甲-直连');

      expect(await service.updateSelectorDefault('乙-中转'), isTrue);
      final updated = await readConfig();
      expect(proxyDefault(updated), '乙-中转');
      // 其它字段原样：节点出站数、route、dns 都没动。
      expect((updated['outbounds'] as List).length, 6);
      expect(updated['route'], isNotNull);
      expect(updated['dns'], isNotNull);
      // 内存里的配置也跟着变，下次 start 读的就是新默认。
      expect(service.currentConfigJson, contains('"default":"乙-中转"'));
      expect(plugin.reloadCalls, 0);
      service.dispose();
    });

    test('没有配置、没有 Proxy 组、tag 不在成员里时返回 false', () async {
      final service = makeService();
      await service.init();
      // 还没 applyNodes，磁盘上没有配置。
      expect(await service.updateSelectorDefault('甲-直连'), isFalse);

      // 空节点配置里没有 Proxy 组。
      await service.applyNodes([]);
      expect(await service.updateSelectorDefault('甲-直连'), isFalse);

      // tag 不在 Proxy 成员里：不写盘。
      await service.applyNodes([_node('甲-直连')]);
      final before = await File(configPath).readAsString();
      expect(await service.updateSelectorDefault('不存在的节点'), isFalse);
      expect(await File(configPath).readAsString(), before);
      service.dispose();
    });
  });

  group('启动后 Clash API 校验（问题 6）', () {
    test('Started 后 /traffic 取到帧：保持 started，探活位不失败', () async {
      final service = makeService();
      await service.init();
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      // 校验是 fire-and-forget 的异步探活，等它跑完再断言。
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(service.status, CoreStatus.started);
      expect(service.lastError, isNull);
      expect(service.probeFailed, isFalse);
      service.dispose();
    });

    test('Started 后 /traffic 探不到：记探活失败，不翻 error', () async {
      fakeApi.error = TimeoutException('Clash API /traffic 超时无帧');
      final service = makeService();
      await service.init();
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      // 2026-11-26 二轮修复（方案 A）：核心在跑，控制接口无响应只记
      // 探活位，首页保持“运行中”＋拨测失败提示，不翻 error 闩锁。
      expect(service.status, CoreStatus.started);
      expect(service.probeFailed, isTrue);
      expect(service.lastProbeError, '核心已启动但控制接口无响应');
      expect(service.lastProbeAt, isNotNull);
      expect(service.lastError, isNull);
      service.dispose();
    });

    test('校验期间用户已停止：不记探活失败', () async {
      fakeApi.error = TimeoutException('Clash API /traffic 超时无帧');
      final service = makeService();
      await service.init();
      plugin.emit(const ProxyStarted());
      plugin.emit(const ProxyStopped());
      await _pumpEvents();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(service.status, CoreStatus.stopped);
      expect(service.probeFailed, isFalse);
      service.dispose();
    });

    test('Started 后 /traffic 取到帧且拨测通：保持 started', () async {
      final service = makeService();
      await service.init();
      await service.applyNodes([_node('甲-直连')]);
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(service.status, CoreStatus.started);
      expect(service.lastError, isNull);
      expect(fakeApi.lastDelayTag, '甲-直连');
      service.dispose();
    });

    test('Started 后 /traffic 取到帧但拨测失败：两次都失败才记探活失败', () async {
      // 2026-11-26 根因：DNS 全死时 /traffic 照常推 0/0 帧，首页
      // 显示“运行中”，实际没网络；拨测失败必须记下来。
      // 但一次失败不立刻记：先重试一次，仍失败才是真不通。
      // 二轮修复：记探活位、不翻 error（核心在跑，首页保持“运行中”）。
      fakeApi.delayResult = const ProxyDelayResult(
        failure: ProxyDelayFailure.failed,
      );
      final service = makeService();
      await service.init();
      await service.applyNodes([_node('甲-直连')]);
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(service.status, CoreStatus.started);
      expect(service.probeFailed, isTrue);
      expect(fakeApi.delayCalls, 2);
      expect(service.lastProbeError, contains('代理出站拨测失败'));
      expect(service.lastProbeError, contains('DNS 或节点不通'));
      expect(service.lastError, isNull);
      service.dispose();
    });

    test('拨测目标是默认出站；多入站节点直接拨钉死的入站 tag', () async {
      final service = makeService();
      await service.init();
      await service.applyNodes([
        _node('测试-reality-443'),
        _node('测试-hy2-443'),
      ]);
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(service.status, CoreStatus.started);
      // 0.1.45：默认是第一个直连入站自己的 tag `测试-reality-443`
      // （以前是组 tag `测试`，拨组返回组内当前选用入站的延迟）。
      // 拨什么就是什么，不再解到 members.first。
      expect(fakeApi.lastDelayTag, '测试-reality-443');
      expect(fakeApi.delayCalls, 1);
      service.dispose();
    });

    test('拨测预算是 10 秒', () async {
      final service = makeService();
      await service.init();
      await service.applyNodes([_node('甲-直连')]);
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(fakeApi.lastDelayTimeout, const Duration(seconds: 10));
      service.dispose();
    });

    test('首次拨测超时、重试后通过：保持 started，不翻 error', () async {
      fakeApi.delayQueue.addAll([
        const ProxyDelayResult(failure: ProxyDelayFailure.timeout),
        const ProxyDelayResult(delay: 456),
      ]);
      final service = makeService();
      await service.init();
      await service.applyNodes([_node('甲-直连')]);
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(service.status, CoreStatus.started);
      expect(service.lastError, isNull);
      expect(fakeApi.delayCalls, 2);
      service.dispose();
    });

    test('拨测超时两次都失败才记探活失败，原因写明已重试与下一步', () async {
      fakeApi.delayResult = const ProxyDelayResult(
        failure: ProxyDelayFailure.timeout,
      );
      final service = makeService();
      await service.init();
      await service.applyNodes([_node('甲-直连')]);
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(service.status, CoreStatus.started);
      expect(service.probeFailed, isTrue);
      expect(fakeApi.delayCalls, 2);
      expect(service.lastProbeError, contains('拨测超时'));
      expect(service.lastProbeError, contains('10 秒无响应，已重试一次'));
      expect(service.lastProbeError, contains('点「重新拨测」再试一次'));
      service.dispose();
    });

    test('重试期间保持 started，不闪 error', () async {
      fakeApi.delayResult = const ProxyDelayResult(
        failure: ProxyDelayFailure.failed,
      );
      final service = makeService(
        probeRetryDelay: const Duration(milliseconds: 500),
      );
      await service.init();
      await service.applyNodes([_node('甲-直连')]);
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      // 第一次拨测已失败、重试还没跑：仍是 started，不是 error。
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(fakeApi.delayCalls, 1);
      expect(service.status, CoreStatus.started);
      expect(service.probeFailed, isFalse);
      // 重试跑完仍失败：这时才记探活失败，状态仍是 started。
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(fakeApi.delayCalls, 2);
      expect(service.status, CoreStatus.started);
      expect(service.probeFailed, isTrue);
      service.dispose();
    });

    test('预热：取到 /traffic 帧后 2 秒内不拨测', () async {
      final service = makeService(
        probeWarmup: const Duration(seconds: 2),
      );
      await service.init();
      await service.applyNodes([_node('甲-直连')]);
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(fakeApi.delayCalls, 0);
      expect(service.status, CoreStatus.started);
      await Future<void>.delayed(const Duration(seconds: 2));
      expect(fakeApi.delayCalls, 1);
      expect(service.status, CoreStatus.started);
      service.dispose();
    });

    test('探活失败后 retryProbe 成功：清掉 probeFailed，状态不动', () async {
      fakeApi.delayResult = const ProxyDelayResult(
        failure: ProxyDelayFailure.failed,
      );
      final service = makeService();
      await service.init();
      await service.applyNodes([_node('甲-直连')]);
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(service.status, CoreStatus.started);
      expect(service.probeFailed, isTrue);

      // 节点恢复后点“重新拨测”：只重跑探活，不停核心、不重建配置。
      fakeApi.delayResult = const ProxyDelayResult(delay: 200);
      await service.retryProbe();
      expect(service.status, CoreStatus.started);
      expect(service.probeFailed, isFalse);
      expect(service.lastProbeError, isNull);
      service.dispose();
    });

    test('retryProbe：核心没在跑时不拨测', () async {
      final service = makeService();
      await service.init();
      await service.applyNodes([_node('甲-直连')]);
      await service.retryProbe();
      expect(fakeApi.delayCalls, 0);
      expect(service.probeFailed, isFalse);
      service.dispose();
    });

    test('新一轮 Started：清掉上一轮的 _lastError 与探活失败', () async {
      fakeApi.delayResult = const ProxyDelayResult(
        failure: ProxyDelayFailure.failed,
      );
      final service = makeService();
      await service.init();
      await service.applyNodes([_node('甲-直连')]);
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(service.probeFailed, isTrue);
      // 上一轮异常停止：记 error。
      plugin.emit(const ProxyStopped(errMessage: '核心崩溃'));
      await _pumpEvents();
      expect(service.status, CoreStatus.error);
      expect(service.lastError, '核心崩溃');
      // 新一轮启动：上一轮的原因与探活失败都清掉（拨测已恢复，
      // 新一轮校验通过，不再把旧失败带回来）。
      fakeApi.delayResult = const ProxyDelayResult(delay: 200);
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      expect(service.status, CoreStatus.started);
      expect(service.lastError, isNull);
      expect(service.probeFailed, isFalse);
      service.dispose();
    });

    test('probeStream：探活失败与恢复都推事件', () async {
      fakeApi.delayResult = const ProxyDelayResult(
        failure: ProxyDelayFailure.failed,
      );
      final service = makeService();
      await service.init();
      final seen = <ProbeState>[];
      final sub = service.probeStream.listen(seen.add);
      await service.applyNodes([_node('甲-直连')]);
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(seen.last.failed, isTrue);
      expect(seen.last.error, contains('代理出站拨测失败'));
      fakeApi.delayResult = const ProxyDelayResult(delay: 200);
      await service.retryProbe();
      // 广播流事件是异步投递：等一个微任务再读，不然 seen 里还是旧事件。
      await _pumpEvents();
      expect(seen.last.failed, isFalse);
      await sub.cancel();
      service.dispose();
    });

    test('0.1.3：delay 通但真实流量不通：只记探活失败，不翻 error', () async {
      // D 路修复 2 的核心场景：0.1.2 的 delay 拨测直拨出站，DNS
      // 全死时它照常通；经 mixed 入站的真实流量复核才抓得到。
      fakeApi.delayResult = const ProxyDelayResult(delay: 200);
      final service = makeService(realTrafficProbe: () async => false);
      await service.init();
      await service.applyNodes([_node('甲-直连')]);
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(service.status, CoreStatus.started);
      expect(service.probeFailed, isTrue);
      expect(service.lastProbeError, contains('真实流量不通'));
      expect(service.lastProbeError, contains('DNS 或路由可能有问题'));
      service.dispose();
    });
  });

  group('0.1.9：采样时序', () {
    test('启动后按间隔采样：行含相对秒数、两路 DNS、出站聚合', () async {
      fakeApi.connectionEntries = const [
        ConnectionEntry(
          chains: ['美国01-hy2-443-A', '美国01', 'Proxy'],
          upload: 1000,
          download: 2000,
        ),
        ConnectionEntry(
          chains: ['美国01-hy2-443-A', '美国01', 'Proxy'],
          upload: 500,
          download: 700,
        ),
        ConnectionEntry(chains: ['direct'], upload: 10, download: 20),
      ];
      final service = makeService(
        sampleInterval: const Duration(milliseconds: 100),
      );
      await service.init();
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      await Future<void>.delayed(const Duration(milliseconds: 350));
      expect(service.samplingTimeline.length, greaterThanOrEqualTo(2));
      final row = service.samplingTimeline.first;
      expect(row, startsWith('+'));
      expect(row, contains('直连DNS 通过 120ms'));
      expect(row, contains('代理DNS 通过 45ms'));
      expect(row, contains('连接 3条'));
      expect(row, contains('美国01-hy2-443-A：2条'));
      expect(row, contains('direct：1条'));
      expect(service.blackoutAt, isNull);
      service.dispose();
    });

    test('代理路 DNS 通过变失败的那次采样标疑似黑断，之后不再重复标', () async {
      fakeApi.connectionEntries = const [];
      // 前两轮通过，第三轮起失败。
      fakeApi.proxyDnsQueue.addAll([
        const DnsQueryResult(ok: true, latencyMs: 40),
        const DnsQueryResult(ok: true, latencyMs: 42),
        const DnsQueryResult(ok: false, error: 'DNS Rcode 2'),
        const DnsQueryResult(ok: false, error: 'DNS Rcode 2'),
      ]);
      final service = makeService(
        sampleInterval: const Duration(milliseconds: 100),
      );
      await service.init();
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      await Future<void>.delayed(const Duration(milliseconds: 550));
      final marked = service.samplingTimeline
          .where((row) => row.contains('疑似黑断'))
          .toList();
      expect(marked.length, 1);
      expect(marked.first, contains('代理DNS 失败'));
      expect(service.blackoutAt, isNotNull);
      service.dispose();
    });

    test('代理路 DNS 从没通过过：失败不标黑断', () async {
      fakeApi.connectionEntries = const [];
      fakeApi.proxyDnsResult = const DnsQueryResult(
        ok: false,
        error: 'DNS Rcode 2',
      );
      final service = makeService(
        sampleInterval: const Duration(milliseconds: 100),
      );
      await service.init();
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(service.samplingTimeline, isNotEmpty);
      expect(
        service.samplingTimeline.any((row) => row.contains('疑似黑断')),
        isFalse,
      );
      expect(service.blackoutAt, isNull);
      service.dispose();
    });

    test('核心停即清空时序与黑断标记', () async {
      fakeApi.connectionEntries = const [];
      final service = makeService(
        sampleInterval: const Duration(milliseconds: 100),
      );
      await service.init();
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(service.samplingTimeline, isNotEmpty);
      plugin.emit(const ProxyStopped());
      await _pumpEvents();
      expect(service.samplingTimeline, isEmpty);
      expect(service.blackoutAt, isNull);
      service.dispose();
    });

    test('核心日志：logStream 进结构化环形缓冲，诊断尾巴只取最近 50 行', () async {
      final service = makeService(coreLogMaxLines: 3);
      await service.init();
      final batches = <List<CoreLogEntry>>[];
      final sub = service.coreLogStream.listen(batches.add);
      plugin.emitLogs(const [
        ClientLog(level: 4, message: 'first'),
        ClientLog(level: 3, message: 'second'),
        ClientLog(level: 2, message: 'third'),
        ClientLog(level: 4, message: 'fourth'),
      ]);
      await _pumpEvents();
      // 环形缓冲上限 3：最旧一行被截掉，序号仍单调。
      expect(service.coreLogEntries.map((e) => e.message), [
        'second',
        'third',
        'fourth',
      ]);
      expect(service.coreLogEntries.map((e) => e.sequence), [1, 2, 3]);
      expect(batches.single.length, 4);
      expect(service.coreLogTail.first, contains('[Warn] second'));
      expect(service.coreLogTail.last, contains('[Info] fourth'));
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      // 新一轮启动清掉上一轮日志（与采样时序同规则）。
      expect(service.coreLogEntries, isEmpty);
      expect(service.coreLogTail, isEmpty);
      await sub.cancel();
      service.dispose();
    });
  });

  group('0.1.10：采样 TUN 证据', () {
    test('TUN 流按 tcp/udp 分上下行，只发不收单独计数', () async {
      // 0.1.9 死态的特征：Proxy 流 ↑4.9KB ↓0B（只发不收）。
      // 采样行要直接印出来：tcp 只发不收、udp 有下行 → TCP 回包断；
      // 两者都只发不收 → TUN 回包全断；两者都有下行 → 回包通。
      fakeApi.connectionEntries = const [
        ConnectionEntry(
          chains: ['美国01-reality-443-A', '美国01', 'Proxy'],
          upload: 4900,
          download: 0,
          network: 'tcp',
          inboundType: 'tun',
        ),
        ConnectionEntry(
          chains: ['direct'],
          upload: 100,
          download: 397000,
          network: 'tcp',
          inboundType: 'tun',
        ),
        ConnectionEntry(
          chains: ['direct'],
          upload: 50,
          download: 200,
          network: 'udp',
          inboundType: 'tun',
        ),
        // mixed 入站是本机探针，不算进 TUN 段。
        ConnectionEntry(
          chains: ['direct'],
          upload: 10,
          download: 20,
          network: 'tcp',
          inboundType: 'mixed',
        ),
      ];
      final service = makeService(
        sampleInterval: const Duration(milliseconds: 100),
      );
      await service.init();
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(service.samplingTimeline, isNotEmpty);
      final row = service.samplingTimeline.first;
      expect(row, contains('TUN tcp：2条'));
      expect(row, contains('↓387.7KB'));
      expect(row, contains('udp：1条'));
      expect(row, contains('只发不收：1条'));
      service.dispose();
    });

    test('无 TUN 流时印 TUN 无连接，不影响出站聚合', () async {
      fakeApi.connectionEntries = const [
        ConnectionEntry(chains: ['direct'], upload: 10, download: 20),
      ];
      final service = makeService(
        sampleInterval: const Duration(milliseconds: 100),
      );
      await service.init();
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(service.samplingTimeline, isNotEmpty);
      final row = service.samplingTimeline.first;
      expect(row, contains('TUN 无连接'));
      expect(row, contains('direct：1条'));
      service.dispose();
    });
  });

  group('bind 失败诊断与回收（0.1.31）', () {
    // 用户 0.1.30 真机原报错：2080 被旧 sing-box 占着。
    const bindError =
        'start failed: sing-box exited: exit status 1; recent output: '
        'FATAL[0000] start service: start inbound: start inbound/mixed[mixed-in]: '
        'listen tcp 127.0.0.1:2080: bind: Only one usage of each socket address '
        '(protocol/network address/port) is normally permitted.';

    /// 等条件成立（最长 [timeout]），不等就失败——诊断是异步跑的
    ///（查端口＋等 1 秒＋重试），不能只 pump 两拍。
    Future<void> waitFor(
      bool Function() condition, {
      Duration timeout = const Duration(seconds: 6),
    }) async {
      final deadline = DateTime.now().add(timeout);
      while (!condition()) {
        if (DateTime.now().isAfter(deadline)) {
          fail('条件在 ${timeout.inSeconds} 秒内没成立');
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }

    Future<CoreService> startedService({
      WindowsPortOwner? portOwner,
    }) async {
      final service = makeService(portOwner: portOwner);
      await service.init();
      final applied = await service.applyNodes([_node('甲-直连')]);
      expect(applied.ok, isTrue);
      await service.start();
      await _pumpEvents();
      expect(service.status, CoreStatus.started);
      return service;
    }

    test('占着 2080 的是自家旧 sing-box：回收后自动再起一次', () async {
      final owner = _FakePortOwner(
        owner: const PortOwner(pid: 999, imageName: 'sing-box.exe'),
      );
      final service = await startedService(portOwner: owner);
      final startCallsBefore = plugin.startCalls;
      plugin.emit(const ProxyStopped(errMessage: bindError));
      // 不断言中间的 error 状态：诊断是 unawaited 异步跑的，它调
      // stopVpn 那一下会把状态先翻成 stopped，中间态竞态、不断言。
      // 也不能直接等 started：emit 是异步送达，刚 emit 完状态还是
      // 上一轮的 started，会假阳性。先等 stopCalls==1（诊断已开始
      // 的稳定信号），再等回收完回到 started。
      await waitFor(() => plugin.stopCalls == 1);
      await waitFor(() => service.status == CoreStatus.started);
      // 诊断跑完：stopVpn 停过一次、按 PID 杀过一次、又起了一次。
      expect(plugin.stopCalls, 1);
      expect(owner.killCalls, 1);
      expect(plugin.startCalls, startCallsBefore + 1);
      expect(service.lastError, isNull);
      service.dispose();
    });

    test('占着 2080 的是别的程序：报进程名、不回收、不重试', () async {
      final owner = _FakePortOwner(
        owner: const PortOwner(pid: 111, imageName: 'nginx.exe'),
      );
      final service = await startedService(portOwner: owner);
      final startCallsBefore = plugin.startCalls;
      plugin.emit(const ProxyStopped(errMessage: bindError));
      await waitFor(
        () =>
            service.lastError != null &&
            service.lastError!.contains('nginx.exe'),
      );
      expect(service.lastError, contains('PID 111'));
      expect(service.lastError, contains('请先关掉它'));
      expect(plugin.stopCalls, 0);
      expect(owner.killCalls, 0);
      expect(plugin.startCalls, startCallsBefore);
      service.dispose();
    });

    test('回收失败（杀不掉）：报手动处理办法、不无限重试', () async {
      final owner = _FakePortOwner(
        owner: const PortOwner(pid: 999, imageName: 'sing-box.exe'),
        killSucceeds: false,
      );
      final service = await startedService(portOwner: owner);
      final startCallsBefore = plugin.startCalls;
      plugin.emit(const ProxyStopped(errMessage: bindError));
      await waitFor(
        () =>
            service.lastError != null &&
            service.lastError!.contains('taskkill'),
      );
      expect(service.lastError, contains('PID 999'));
      expect(plugin.startCalls, startCallsBefore);
      service.dispose();
    });

    test('不是 bind 报错：不诊断、原样保留', () async {
      final owner = _FakePortOwner(
        owner: const PortOwner(pid: 999, imageName: 'sing-box.exe'),
      );
      final service = await startedService(portOwner: owner);
      plugin.emit(const ProxyStopped(errMessage: '核心崩溃'));
      await _pumpEvents();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(service.lastError, '核心崩溃');
      expect(plugin.startCalls, 1);
      expect(owner.killCalls, 0);
      service.dispose();
    });
  });

  group('0.1.42，②：端口跳跃重试', () {
    // 跳跃重试的拨测链比普通探活长（重建＋重载＋再拨），等 500ms 再断言。
    Future<void> waitHop() async {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }

    Map<String, dynamic> hy2Outbound() {
      final decoded =
          jsonDecode(File(configPath).readAsStringSync())
              as Map<String, dynamic>;
      final outbounds = decoded['outbounds'] as List;
      return (outbounds.cast<Map<String, dynamic>>()).firstWhere(
        (ob) => ob['type'] == 'hysteria2',
      );
    }

    test('拨测失败换端口后通：重建一次、落盘端口、探活清掉', () async {
      fakeApi.delayQueue.addAll([
        const ProxyDelayResult(failure: ProxyDelayFailure.timeout),
        const ProxyDelayResult(failure: ProxyDelayFailure.timeout),
      ]);
      final store = _FakeHopPortStore();
      final service = makeService(hopPortStore: store);
      await service.init();
      final node = _hy2Node('甲-hy2-443-A', hopPorts: '21000-30000');
      final seen = <ProbeState>[];
      final sub = service.probeStream.listen(seen.add);
      await service.applyNodes([node]);
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      await waitHop();
      expect(service.status, CoreStatus.started);
      expect(service.probeFailed, isFalse);
      // 只换了一次端口（第 3 次拨测就通了）。
      expect(plugin.reloadCalls, 1);
      expect(fakeApi.delayCalls, 3);
      // 落盘端口在段内、不是主端口；配置里的出站用的就是它。
      final port = store.map[node.dedupKey];
      expect(port, isNotNull);
      expect(port!, greaterThanOrEqualTo(21000));
      expect(port, lessThanOrEqualTo(30000));
      expect(port, isNot(443));
      expect(hy2Outbound()['server_port'], port);
      // 重试时探活流推过换端口提示（不是静默重建）。
      expect(seen.any((s) => s.hopStatus != null), isTrue);
      expect(
        seen.firstWhere((s) => s.hopStatus != null).hopStatus,
        contains('正在尝试跳跃端口 $port'),
      );
      await sub.cancel();
      service.dispose();
    });

    test('3 次都失败：重建 3 次、报“已尝试 4 个端口”', () async {
      fakeApi.delayResult = const ProxyDelayResult(
        failure: ProxyDelayFailure.failed,
      );
      final store = _FakeHopPortStore();
      final service = makeService(hopPortStore: store);
      await service.init();
      final node = _hy2Node('甲-hy2-443-A', hopPorts: '21000-30000');
      await service.applyNodes([node]);
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      await waitHop();
      expect(service.status, CoreStatus.started);
      expect(service.probeFailed, isTrue);
      expect(service.lastProbeError, contains('已尝试 4 个端口'));
      // 主端口拨测 2 次＋3 次跳跃各拨 1 次；每次跳跃都重建一次。
      expect(fakeApi.delayCalls, 5);
      expect(plugin.reloadCalls, 3);
      // 3 个跳跃端口各不相同、都在段内。
      expect(store.map.length, 1);
      final port = store.map[node.dedupKey]!;
      expect(port, greaterThanOrEqualTo(21000));
      expect(port, lessThanOrEqualTo(30000));
      service.dispose();
    });

    test('再 start 一轮：跳跃预算清零，又能换 3 次端口', () async {
      fakeApi.delayResult = const ProxyDelayResult(
        failure: ProxyDelayFailure.failed,
      );
      final store = _FakeHopPortStore();
      final service = makeService(hopPortStore: store);
      await service.init();
      final node = _hy2Node('甲-hy2-443-A', hopPorts: '21000-30000');
      await service.applyNodes([node]);
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      await waitHop();
      expect(plugin.reloadCalls, 3);
      expect(service.probeFailed, isTrue);
      // 新一轮显式启动：预算清零（不是沿用上一轮已用完的 3 次）。
      await service.start();
      await waitHop();
      expect(plugin.reloadCalls, 6);
      expect(service.probeFailed, isTrue);
      service.dispose();
    });

    test('非跳跃节点不重试：VLESS 与无段 HY2 都只记拨测失败', () async {
      fakeApi.delayResult = const ProxyDelayResult(
        failure: ProxyDelayFailure.failed,
      );
      final store = _FakeHopPortStore();
      final service = makeService(hopPortStore: store);
      await service.init();
      await service.applyNodes([_node('甲-直连')]);
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      await waitHop();
      expect(service.probeFailed, isTrue);
      expect(service.lastProbeError, contains('代理出站拨测失败'));
      expect(plugin.reloadCalls, 0);
      expect(store.map, isEmpty);
      service.dispose();

      // 无段 HY2 同样不重试。
      final service2 = makeService(hopPortStore: store);
      await service2.init();
      await service2.applyNodes([_hy2Node('乙-hy2-443-A')]);
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      await waitHop();
      expect(service2.probeFailed, isTrue);
      expect(plugin.reloadCalls, 0);
      expect(store.map, isEmpty);
      service2.dispose();
    });

    test('拨测通过时不换端口：落盘为空、配置走主端口', () async {
      final store = _FakeHopPortStore();
      final service = makeService(hopPortStore: store);
      await service.init();
      final node = _hy2Node('甲-hy2-443-A', hopPorts: '21000-30000');
      await service.applyNodes([node]);
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      await waitHop();
      expect(service.probeFailed, isFalse);
      expect(plugin.reloadCalls, 0);
      expect(store.map, isEmpty);
      expect(hy2Outbound()['server_port'], 443);
      service.dispose();
    });

    test('落盘端口下次生成即用（只在失败时换）', () async {
      fakeApi.delayQueue.addAll([
        const ProxyDelayResult(failure: ProxyDelayFailure.timeout),
        const ProxyDelayResult(failure: ProxyDelayFailure.timeout),
      ]);
      final store = _FakeHopPortStore();
      final service = makeService(hopPortStore: store);
      await service.init();
      final node = _hy2Node('甲-hy2-443-A', hopPorts: '21000-30000');
      await service.applyNodes([node]);
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      await waitHop();
      expect(service.probeFailed, isFalse);
      final port = store.map[node.dedupKey]!;
      service.dispose();

      // 新 service、同一份落盘：生成时直接用落盘端口，不回主端口。
      final service2 = makeService(hopPortStore: store);
      await service2.init();
      await service2.applyNodes([node]);
      expect(hy2Outbound()['server_port'], port);
      service2.dispose();
    });

    test('多入站节点（0.1.45）：默认是 VLESS 入站时不替 HY2 成员跳端口', () async {
      fakeApi.delayQueue.addAll([
        const ProxyDelayResult(failure: ProxyDelayFailure.timeout),
        const ProxyDelayResult(failure: ProxyDelayFailure.timeout),
      ]);
      final store = _FakeHopPortStore();
      final service = makeService(hopPortStore: store);
      await service.init();
      final vless = _node('甲-reality-443-A');
      final hy2 = _hy2Node('甲-hy2-443-A', hopPorts: '21000-30000');
      await service.applyNodes([vless, hy2]);
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      await waitHop();
      // 0.1.45：默认出站就是钉死的 VLESS 入站，拨测失败也只关它自己
      // 的事——以前组 tag 回落会替组内 HY2 成员换端口（VLESS 不通
      // 换 HY2 端口救不了它，还白白烧掉跳跃预算、重载一次配置）。
      expect(service.probeFailed, isTrue);
      expect(plugin.reloadCalls, 0);
      expect(store.map[hy2.dedupKey], isNull);
      service.dispose();
    });

    test('默认是 HY2 入站时跳跃照常（0.1.45：probeTag 就是它自己的 tag）', () async {
      fakeApi.delayQueue.addAll([
        const ProxyDelayResult(failure: ProxyDelayFailure.timeout),
        const ProxyDelayResult(failure: ProxyDelayFailure.timeout),
      ]);
      final store = _FakeHopPortStore();
      final service = makeService(hopPortStore: store);
      await service.init();
      final vless = _node('甲-reality-443-A');
      final hy2 = _hy2Node('甲-hy2-443-A', hopPorts: '21000-30000');
      // HY2 在前：默认出站就是它自己的 tag，第一轮直接命中，
      // 不需要以前的组 tag 回落。
      await service.applyNodes([hy2, vless]);
      plugin.emit(const ProxyStarted());
      await _pumpEvents();
      await waitHop();
      expect(service.probeFailed, isFalse);
      expect(plugin.reloadCalls, 1);
      final port = store.map[hy2.dedupKey];
      expect(port, isNotNull);
      expect(hy2Outbound()['server_port'], port);
      service.dispose();
    });
  });
}
