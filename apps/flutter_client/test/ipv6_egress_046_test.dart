// 0.1.46：三项出口 v6 优化的回归测试——
// ① P1-3 本机无公网 v6 时不建 v6 路由（isGlobalIPv6Address＋
//    TUN route_address）；② P1-4 逐节点探测出口 v6 能力并缓存
//    （DNS 决议顺序＋v6 拒绝规则＋落盘）；③ P2-5 三档出口优先开关
//    （EgressPreference）＋应用内查 IP 自检（EgressCheckService）。
//
// 测速入口的探测行为（v4 测通后顺带测 v6、超时不写、ipv4_only 时
// 跳过、状态变了重建）在 speed_test_test.dart 里测（要真假 Clash
// API 服务器）；核心侧“状态变了才重建”在 core_service_test.dart
// 里测（要 applyNodes 真写盘）。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zhexuexi_client/core/egress_preference.dart';
import 'package:zhexuexi_client/core/ipv6_support.dart';
import 'package:zhexuexi_client/core/node_ipv6_egress.dart';
import 'package:zhexuexi_client/core/node_model.dart';
import 'package:zhexuexi_client/core/routing_mode.dart';
import 'package:zhexuexi_client/core/singbox_config.dart';
import 'package:zhexuexi_client/services/egress_check.dart';

Node _v4Node() => Node(
  name: '测试机-hy2-443-A',
  protocol: NodeProtocol.hysteria2,
  address: '203.0.113.1',
  port: 443,
  source: NodeSource.direct,
  uuidOrPassword: 'example-hy2-password',
  tls: true,
  sni: 'example.com',
  alpn: 'h3',
);

Node _v6Node() => Node(
  name: '测试机-hy2-443-v6-A',
  protocol: NodeProtocol.hysteria2,
  address: 'hy2test.930327.xyz',
  port: 443,
  source: NodeSource.direct,
  uuidOrPassword: 'example-hy2-password',
  tls: true,
  sni: 'example.com',
  alpn: 'h3',
);

Map<String, dynamic> _tunInbound(Map<String, dynamic> config) {
  final inbounds = config['inbounds'] as List;
  return inbounds.cast<Map<String, dynamic>>().firstWhere(
    (i) => i['type'] == 'tun',
  );
}

List<Map<String, dynamic>> _routeRules(Map<String, dynamic> config) {
  final route = config['route'] as Map<String, dynamic>;
  return (route['rules'] as List).cast<Map<String, dynamic>>();
}

String _dnsStrategy(Map<String, dynamic> config) =>
    (config['dns'] as Map<String, dynamic>)['strategy'] as String;

/// HttpClient 桩：按 URL 给响应（状态码＋body），或抛错。
/// 没实现的成员走 noSuchMethod（测试只调 getUrl/close）。
class _FakeHttpClient implements HttpClient {
  _FakeHttpClient(this._responses);

  final Map<String, _FakeHttpResponse> _responses;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    final response = _responses[url.toString()];
    if (response is _FakeHttpThrow) throw const SocketException('no route');
    return _FakeHttpRequest(response ?? _FakeHttpResponse(404, ''));
  }

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpRequest implements HttpClientRequest {
  _FakeHttpRequest(this._response);

  final HttpClientResponse _response;

  @override
  Future<HttpClientResponse> close() async => _response;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpResponse extends Stream<List<int>>
    implements HttpClientResponse {
  _FakeHttpResponse(this.statusCode, this.body);

  @override
  final int statusCode;

  final String body;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.value(utf8.encode(body)).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// 标记“这次请求抛错”（连不上／DNS 失败）。
class _FakeHttpThrow extends _FakeHttpResponse {
  _FakeHttpThrow() : super(0, '');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('isGlobalIPv6Address（P1-3）', () {
    test('只认 2000::/3：全局单播 true，其余 false', () {
      expect(
        isGlobalIPv6Address(InternetAddress('2001:db8::1')),
        isTrue,
      );
      expect(
        isGlobalIPv6Address(InternetAddress('2602:f7a3:0:900::a')),
        isTrue,
      );
      // 回环、链路本地、ULA（含 TUN 自己的 fdfe:dcba:9876::1）
      // 都不算全局——拿它们当“有 v6”会给无公网 v6 的机器下发
      // v6 默认路由。
      expect(isGlobalIPv6Address(InternetAddress('::1')), isFalse);
      expect(isGlobalIPv6Address(InternetAddress('fe80::1')), isFalse);
      expect(isGlobalIPv6Address(InternetAddress('fc00::1')), isFalse);
      expect(
        isGlobalIPv6Address(InternetAddress('fdfe:dcba:9876::1')),
        isFalse,
      );
      // IPv4 地址不是 IPv6。
      expect(
        isGlobalIPv6Address(InternetAddress('203.0.113.1')),
        isFalse,
      );
    });
  });

  group('EgressPreference（P2-5）', () {
    test('三档 key/label 与 fromKey 回落', () {
      expect(EgressPreference.ipv4Only.key, 'ipv4_only');
      expect(EgressPreference.ipv4Only.label, '关闭（仅 IPv4）');
      expect(EgressPreference.preferIPv4.key, 'prefer_ipv4');
      expect(EgressPreference.preferIPv4.label, '开启，IPv4 优先');
      expect(EgressPreference.preferIPv6.key, 'prefer_ipv6');
      expect(EgressPreference.preferIPv6.label, '开启，IPv6 优先');
      expect(EgressPreference.fromKey('ipv4_only'), EgressPreference.ipv4Only);
      expect(
        EgressPreference.fromKey('prefer_ipv6'),
        EgressPreference.preferIPv6,
      );
      // 未知 key 与 null 都回落默认 IPv4 优先，不抛错。
      expect(
        EgressPreference.fromKey('bogus'),
        EgressPreference.preferIPv4,
      );
      expect(EgressPreference.fromKey(null), EgressPreference.preferIPv4);
    });
  });

  group('dnsStrategyForSelection 决议顺序（0.1.46）', () {
    late List<Node> nodes;

    setUp(() {
      nodes = [_v4Node(), _v6Node()];
    });

    String strategy(
      String? selected, {
      EgressPreference preference = EgressPreference.preferIPv4,
      Map<String, NodeIPv6Egress> egress = const {},
    }) => SingboxConfigBuilder.dnsStrategyForSelection(
      nodes,
      selected,
      egressPreference: preference,
      nodeIPv6Egress: egress,
    );

    test('1. 出口优先“关闭”一律 ipv4_only，哪怕选中 v6 入站', () {
      expect(
        strategy('测试机-hy2-443-v6-A', preference: EgressPreference.ipv4Only),
        'ipv4_only',
      );
      expect(
        strategy(null, preference: EgressPreference.ipv4Only),
        'ipv4_only',
      );
    });

    test('2. 选中节点已知无 v6 出口 → ipv4_only，与开关无关', () {
      final egress = {
        _v6Node().dedupKey: NodeIPv6Egress.noIPv6,
      };
      expect(
        strategy(
          '测试机-hy2-443-v6-A',
          preference: EgressPreference.preferIPv6,
          egress: egress,
        ),
        'ipv4_only',
      );
      // 同一个 v6 节点，探测结果是 hasIPv6 时仍跟节点族走。
      final has = {_v6Node().dedupKey: NodeIPv6Egress.hasIPv6};
      expect(
        strategy('测试机-hy2-443-v6-A', egress: has),
        'prefer_ipv6',
      );
    });

    test('3. 选中节点有 v6 或未知时跟节点族走', () {
      expect(strategy('测试机-hy2-443-A'), 'prefer_ipv4');
      expect(strategy('测试机-hy2-443-v6-A'), 'prefer_ipv6');
      // v4 入站但探测出有 v6 出口：DNS 仍是 prefer_ipv4（族决定
      // 先试哪个，探测只决定要不要 ipv4_only）。
      final has = {_v4Node().dedupKey: NodeIPv6Egress.hasIPv6};
      expect(strategy('测试机-hy2-443-A', egress: has), 'prefer_ipv4');
    });

    test('4. 没选中节点时按出口优先开关', () {
      expect(strategy(null), 'prefer_ipv4');
      expect(
        strategy(null, preference: EgressPreference.preferIPv6),
        'prefer_ipv6',
      );
    });

    test('selectedNodeIPv6Egress：没选中、没测过时回 unknown', () {
      expect(
        SingboxConfigBuilder.selectedNodeIPv6Egress(nodes, null, {}),
        NodeIPv6Egress.unknown,
      );
      expect(
        SingboxConfigBuilder.selectedNodeIPv6Egress(
          nodes,
          '测试机-hy2-443-A',
          {},
        ),
        NodeIPv6Egress.unknown,
      );
      expect(
        SingboxConfigBuilder.selectedNodeIPv6Egress(
          nodes,
          '测试机-hy2-443-A',
          {_v4Node().dedupKey: NodeIPv6Egress.noIPv6},
        ),
        NodeIPv6Egress.noIPv6,
      );
    });
  });

  group('build：TUN route_address（P1-3）', () {
    test('本机无全局 v6：只写 v4 两段路由，TUN 地址仍是双段', () {
      final result = SingboxConfigBuilder.build(
        [_v4Node()],
        tunEnabled: true,
        hostHasGlobalIPv6: false,
      );
      final tun = _tunInbound(result.config);
      expect(tun['route_address'], ['0.0.0.0/1', '128.0.0.0/1']);
      // 地址不删：只断路由不删地址，v6 流量仍进隧道，不绕过隧道
      // 走物理网卡直连（Nyanpasu 教训）。
      expect(tun['address'], ['172.19.0.1/30', 'fdfe:dcba:9876::1/126']);
    });

    test('本机有全局 v6：不写 route_address（默认 ::/0 生效）', () {
      final result = SingboxConfigBuilder.build(
        [_v4Node()],
        tunEnabled: true,
        hostHasGlobalIPv6: true,
      );
      expect(_tunInbound(result.config).containsKey('route_address'), isFalse);
    });

    test('出口优先“关闭”：有全局 v6 也不下发 v6 路由', () {
      final result = SingboxConfigBuilder.build(
        [_v4Node()],
        tunEnabled: true,
        hostHasGlobalIPv6: true,
        egressPreference: EgressPreference.ipv4Only,
      );
      expect(
        _tunInbound(result.config)['route_address'],
        ['0.0.0.0/1', '128.0.0.0/1'],
      );
    });
  });

  group('build：v6 拒绝规则（P1-4）', () {
    test('选中节点已知无 v6：规则[0] 是 reject，DNS 是 ipv4_only', () {
      final v6 = _v6Node();
      final result = SingboxConfigBuilder.build(
        [_v4Node(), v6],
        selectedNodeName: '测试机-hy2-443-v6-A',
        nodeIPv6Egress: {v6.dedupKey: NodeIPv6Egress.noIPv6},
      );
      final rules = _routeRules(result.config);
      expect(rules[0], {'ip_version': 6, 'action': 'reject'});
      // 拒绝规则在 sniff 之前：sniff 会先读域名，读完才匹配后面
      // 的规则，放后面就拦不住（0.1.43 全断的机理）。
      expect(rules[1]['action'], 'sniff');
      expect(_dnsStrategy(result.config), 'ipv4_only');
    });

    test('选中节点有 v6 或未知：不写拒绝规则', () {
      final v6 = _v6Node();
      final has = SingboxConfigBuilder.build(
        [_v4Node(), v6],
        selectedNodeName: '测试机-hy2-443-v6-A',
        nodeIPv6Egress: {v6.dedupKey: NodeIPv6Egress.hasIPv6},
      );
      expect(
        _routeRules(has.config).any(
          (r) => r['action'] == 'reject' && r['ip_version'] == 6,
        ),
        isFalse,
      );
      final unknown = SingboxConfigBuilder.build(
        [_v4Node(), v6],
        selectedNodeName: '测试机-hy2-443-v6-A',
      );
      expect(
        _routeRules(unknown.config).any(
          (r) => r['action'] == 'reject' && r['ip_version'] == 6,
        ),
        isFalse,
      );
    });

    test('出口优先“关闭”：没选中节点也写拒绝规则', () {
      final result = SingboxConfigBuilder.build(
        [_v4Node()],
        egressPreference: EgressPreference.ipv4Only,
      );
      expect(
        _routeRules(result.config)[0],
        {'ip_version': 6, 'action': 'reject'},
      );
      expect(_dnsStrategy(result.config), 'ipv4_only');
    });

    test('直连模式：选中已知无 v6 的节点也不拦（没有代理出站）', () {
      final v6 = _v6Node();
      final result = SingboxConfigBuilder.build(
        [_v4Node(), v6],
        mode: RoutingMode.direct,
        selectedNodeName: '测试机-hy2-443-v6-A',
        nodeIPv6Egress: {v6.dedupKey: NodeIPv6Egress.noIPv6},
      );
      expect(
        _routeRules(result.config).any(
          (r) => r['action'] == 'reject' && r['ip_version'] == 6,
        ),
        isFalse,
      );
    });

    test('没有节点：不写拒绝规则', () {
      final result = SingboxConfigBuilder.build(
        [],
        egressPreference: EgressPreference.ipv4Only,
      );
      expect(
        _routeRules(result.config).any(
          (r) => r['action'] == 'reject' && r['ip_version'] == 6,
        ),
        isFalse,
      );
    });
  });

  group('NodeIPv6EgressStore（P1-4）', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('writeResult/readAll 往返：状态＋时间都在', () async {
      final store = NodeIPv6EgressStore();
      final at = DateTime(2026, 12, 6, 1, 30);
      await store.writeResult('key-a', NodeIPv6Egress.hasIPv6, probedAt: at);
      await store.writeResult('key-b', NodeIPv6Egress.noIPv6, probedAt: at);
      final all = await store.readAll();
      expect(all['key-a']!.status, NodeIPv6Egress.hasIPv6);
      expect(all['key-a']!.probedAt, at);
      expect(all['key-b']!.status, NodeIPv6Egress.noIPv6);
      // 读不到/读坏时按空表处理，不抛。
      SharedPreferences.setMockInitialValues({'node_ipv6_egress_v1': 'bad'});
      expect(await NodeIPv6EgressStore().readAll(), isEmpty);
    });

    test('isFresh：24 小时内新鲜，过期/unknown/null 都不新鲜', () {
      final now = DateTime(2026, 12, 6, 12);
      expect(
        NodeIPv6EgressStore.isFresh(
          NodeIPv6EgressRecord(
            status: NodeIPv6Egress.hasIPv6,
            probedAt: now.subtract(const Duration(hours: 23)),
          ),
          now,
        ),
        isTrue,
      );
      expect(
        NodeIPv6EgressStore.isFresh(
          NodeIPv6EgressRecord(
            status: NodeIPv6Egress.hasIPv6,
            probedAt: now.subtract(const Duration(hours: 25)),
          ),
          now,
        ),
        isFalse,
      );
      expect(
        NodeIPv6EgressStore.isFresh(
          NodeIPv6EgressRecord(
            status: NodeIPv6Egress.unknown,
            probedAt: now,
          ),
          now,
        ),
        isFalse,
      );
      expect(NodeIPv6EgressStore.isFresh(null, now), isFalse);
    });

    test('fromJson：非法状态回 unknown，缺时间回 epoch 0', () {
      final record = NodeIPv6EgressRecord.fromJson({'s': 'bogus'});
      expect(record.status, NodeIPv6Egress.unknown);
      expect(
        record.probedAt,
        DateTime.fromMillisecondsSinceEpoch(0),
      );
      expect(
        NodeIPv6EgressRecord.fromJson({
          's': 'has',
          'at': 1000,
        }).status,
        NodeIPv6Egress.hasIPv6,
      );
    });
  });

  group('EgressCheckService（P2-5）', () {
    test('两路都通：分别显示两族出口，viaTunnel 原样传', () async {
      final service = EgressCheckService(
        httpClientFactory: () => _FakeHttpClient({
          EgressCheckService.ipv4Url: _FakeHttpResponse(200, '203.0.113.9\n'),
          EgressCheckService.ipv6Url: _FakeHttpResponse(200, '2001:db8::9'),
        }),
      );
      final viaTunnel = await service.check(tunEnabled: true);
      expect(viaTunnel.ipv4, '203.0.113.9');
      expect(viaTunnel.ipv6, '2001:db8::9');
      expect(viaTunnel.viaTunnel, isTrue);
      final direct = await service.check(tunEnabled: false);
      expect(direct.viaTunnel, isFalse);
    });

    test('v6 那路失败：v6 显示“无”（null），v4 结果不受影响', () async {
      final service = EgressCheckService(
        httpClientFactory: () => _FakeHttpClient({
          EgressCheckService.ipv4Url: _FakeHttpResponse(200, '203.0.113.9'),
          EgressCheckService.ipv6Url: _FakeHttpThrow(),
        }),
      );
      final result = await service.check(tunEnabled: true);
      expect(result.ipv4, '203.0.113.9');
      expect(result.ipv6, isNull);
    });

    test('两路都失败：两族都是 null（界面显示“无”）', () async {
      final service = EgressCheckService(
        httpClientFactory: () => _FakeHttpClient({
          EgressCheckService.ipv4Url: _FakeHttpResponse(404, ''),
          EgressCheckService.ipv6Url: _FakeHttpResponse(404, ''),
        }),
      );
      final result = await service.check(tunEnabled: true);
      expect(result.ipv4, isNull);
      expect(result.ipv6, isNull);
    });
  });
}
