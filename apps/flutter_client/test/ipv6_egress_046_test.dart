// 0.1.46：三项出口 v6 优化的回归测试——
// ① P1-3 本机无公网 v6 时不建 v6 路由（isGlobalIPv6Address＋
//    TUN route_address）；② P1-4 逐节点探测出口 v6 能力并缓存
//    （DNS 决议顺序＋v6 拒绝规则＋落盘）；③ P2-5 出口优先开关
//    （EgressPreference）＋应用内查 IP 自检（EgressCheckService）。
// 0.1.47 在此基础上改：开关改四档真覆盖（默认“跟随节点”）、
// 自检改走核心、探测改备用池（v4/v6 双池）＋失败不再锁死。
// 本文件只测纯函数与自检服务；测速入口的探测行为（v4 测通后顺带
// 测 v6、池子切换、超时不写、ipv4_only 时探测模式重建、状态变了
// 重建）在 speed_test_test.dart 里测（要真假 Clash API 服务器）；
// 核心侧“状态变了才重建”在 core_service_test.dart 里测（要
// applyNodes 真写盘）。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zhexuexi_client/core/egress_ip_version.dart';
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

  /// 0.1.47：自检经核心时要设 findProxy（走 mixed 入站），fake
  /// 记下来供断言；没设时为 null（直连）。authenticateProxy 同理
  /// （局域网代理鉴权开着时才设）。注意：这版 SDK 的 HttpClient
  /// 里 findProxy/authenticateProxy 只有 setter（没有 getter、
  /// 没有 HttpClientFindProxy/HttpClientAuthenticateProxy 这两个
  /// typedef），所以这里用原始函数类型、getter 不加 @override
  /// （只是测试断言用的额外成员）。
  String Function(Uri)? findProxySet;
  Future<bool> Function(String host, int port, String scheme, String? realm)?
  authenticateProxySet;

  @override
  set findProxy(String Function(Uri)? value) => findProxySet = value;

  String Function(Uri)? get findProxy => findProxySet;

  @override
  set authenticateProxy(
    Future<bool> Function(String host, int port, String scheme, String? realm)?
    value,
  ) => authenticateProxySet = value;

  Future<bool> Function(String host, int port, String scheme, String? realm)?
  get authenticateProxy => authenticateProxySet;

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

  group('EgressPreference（P2-5；0.1.47 四档）', () {
    test('四档 key/label 与 fromKey 回落', () {
      expect(EgressPreference.ipv4Only.key, 'ipv4_only');
      expect(EgressPreference.ipv4Only.label, '关闭（仅 IPv4）');
      expect(EgressPreference.followNode.key, 'follow_node');
      expect(EgressPreference.followNode.label, '跟随节点');
      expect(EgressPreference.preferIPv4.key, 'prefer_ipv4');
      expect(EgressPreference.preferIPv4.label, 'IPv4 优先');
      expect(EgressPreference.preferIPv6.key, 'prefer_ipv6');
      expect(EgressPreference.preferIPv6.label, 'IPv6 优先');
      expect(EgressPreference.fromKey('ipv4_only'), EgressPreference.ipv4Only);
      expect(
        EgressPreference.fromKey('follow_node'),
        EgressPreference.followNode,
      );
      expect(
        EgressPreference.fromKey('prefer_ipv6'),
        EgressPreference.preferIPv6,
      );
      // 未知 key 与 null 都回落默认跟随节点，不抛错。
      expect(
        EgressPreference.fromKey('bogus'),
        EgressPreference.followNode,
      );
      expect(EgressPreference.fromKey(null), EgressPreference.followNode);
    });
  });

  group('dnsStrategyForSelection 决议顺序（0.1.46；0.1.47 改真覆盖）', () {
    late List<Node> nodes;

    setUp(() {
      nodes = [_v4Node(), _v6Node()];
    });

    ({String strategy, DnsStrategySource source}) decision(
      String? selected, {
      EgressPreference preference = EgressPreference.followNode,
      Map<String, NodeIPv6Egress> egress = const {},
    }) => SingboxConfigBuilder.dnsStrategyForSelection(
      nodes,
      selected,
      egressPreference: preference,
      nodeIPv6Egress: egress,
    );

    String strategy(
      String? selected, {
      EgressPreference preference = EgressPreference.followNode,
      Map<String, NodeIPv6Egress> egress = const {},
    }) => decision(
      selected,
      preference: preference,
      egress: egress,
    ).strategy;

    test('1. 出口优先“关闭”一律 ipv4_only，哪怕选中 v6 入站', () {
      final d = decision(
        '测试机-hy2-443-v6-A',
        preference: EgressPreference.ipv4Only,
      );
      expect(d.strategy, 'ipv4_only');
      expect(d.source, DnsStrategySource.disabled);
      expect(
        strategy(null, preference: EgressPreference.ipv4Only),
        'ipv4_only',
      );
    });

    test('2. 选中节点已知无 v6 出口 → ipv4_only，与开关无关', () {
      final egress = {
        _v6Node().dedupKey: NodeIPv6Egress.noIPv6,
      };
      final d = decision(
        '测试机-hy2-443-v6-A',
        preference: EgressPreference.preferIPv6,
        egress: egress,
      );
      expect(d.strategy, 'ipv4_only');
      expect(d.source, DnsStrategySource.forcedNoIPv6);
      // 同一个 v6 节点，探测结果是 hasIPv6 时仍跟节点族走。
      final has = {_v6Node().dedupKey: NodeIPv6Egress.hasIPv6};
      expect(
        strategy('测试机-hy2-443-v6-A', egress: has),
        'prefer_ipv6',
      );
    });

    test('3. 显式优先档是真覆盖：选中了节点也生效', () {
      // v6 入站上点“IPv4 优先” → prefer_ipv4（0.1.46 里这档选了
      // 节点后不起作用，节点族赢了）。
      final d4 = decision(
        '测试机-hy2-443-v6-A',
        preference: EgressPreference.preferIPv4,
      );
      expect(d4.strategy, 'prefer_ipv4');
      expect(d4.source, DnsStrategySource.preference);
      // v4 入站上点“IPv6 优先” → prefer_ipv6。
      final d6 = decision(
        '测试机-hy2-443-A',
        preference: EgressPreference.preferIPv6,
      );
      expect(d6.strategy, 'prefer_ipv6');
      expect(d6.source, DnsStrategySource.preference);
    });

    test('4. 默认档“跟随节点”：v6 入站跟节点族走；v4 入站没测过时 fail-closed（0.1.61）', () {
      // 0.1.61 改动：v4 入站没测过时不再是 prefer_ipv4（仍回 AAAA，
      // 安卓 Chrome 先试 v6 撞上没 v6 的出口而死、不回落），改成
      // ipv4_only（fail-closed，不发 AAAA）；v6 入站与探明有 v6
      // 的 v4 入站不变。
      final d4 = decision('测试机-hy2-443-A');
      expect(d4.strategy, 'ipv4_only');
      expect(d4.source, DnsStrategySource.followNode);
      final d6 = decision('测试机-hy2-443-v6-A');
      expect(d6.strategy, 'prefer_ipv6');
      expect(d6.source, DnsStrategySource.followNode);
      // v4 入站但探测出有 v6 出口：DNS 仍是 prefer_ipv4（族决定
      // 先试哪个，探测只决定要不要 ipv4_only）。
      final has = {_v4Node().dedupKey: NodeIPv6Egress.hasIPv6};
      expect(strategy('测试机-hy2-443-A', egress: has), 'prefer_ipv4');
    });

    test('5. 没选中节点时按出口优先开关', () {
      expect(strategy(null), 'prefer_ipv4');
      expect(
        decision(null).source,
        DnsStrategySource.followNode,
      );
      expect(
        strategy(null, preference: EgressPreference.preferIPv6),
        'prefer_ipv6',
      );
      expect(
        decision(null, preference: EgressPreference.preferIPv6).source,
        DnsStrategySource.preference,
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

  group('dnsStrategyForSelection 入站出口 IP 版本档位（0.1.60）', () {
    Node egressNode(String name, EgressIpVersion? version) => Node(
      name: name,
      protocol: NodeProtocol.hysteria2,
      address: '203.0.113.1',
      port: 443,
      source: NodeSource.direct,
      uuidOrPassword: 'example-hy2-password',
      tls: true,
      sni: 'example.com',
      alpn: 'h3',
      egressIpVersion: version,
    );

    ({String strategy, DnsStrategySource source}) decision(
      List<Node> nodes,
      String? selected, {
      EgressPreference preference = EgressPreference.followNode,
      Map<String, NodeIPv6Egress> egress = const {},
    }) => SingboxConfigBuilder.dnsStrategyForSelection(
      nodes,
      selected,
      egressPreference: preference,
      nodeIPv6Egress: egress,
    );

    test('fromKey：只认 auto/v4/v6，其余回 null（不当成 auto）', () {
      expect(EgressIpVersion.fromKey('auto'), EgressIpVersion.auto);
      expect(EgressIpVersion.fromKey('v4'), EgressIpVersion.v4);
      expect(EgressIpVersion.fromKey('v6'), EgressIpVersion.v6);
      // 未知值与 null 都回 null（没有档位），不回落成 auto——
      // 老面板／第三方订阅不带字段时必须走老行为，不能悄悄收紧。
      expect(EgressIpVersion.fromKey('bogus'), isNull);
      expect(EgressIpVersion.fromKey(''), isNull);
      expect(EgressIpVersion.fromKey(null), isNull);
      expect(EgressIpVersion.auto.key, 'auto');
      expect(EgressIpVersion.v4.key, 'v4');
      expect(EgressIpVersion.v6.key, 'v6');
    });

    test('v4 档 → ipv4_only，压过全局“IPv6 优先”', () {
      final nodes = [egressNode('美国01-reality-443-A', EgressIpVersion.v4)];
      final d = decision(
        nodes,
        '美国01-reality-443-A',
        preference: EgressPreference.preferIPv6,
      );
      expect(d.strategy, 'ipv4_only');
      expect(d.source, DnsStrategySource.egressIpVersion);
    });

    test('v6 档 → ipv6_only，压过全局“IPv4 优先”', () {
      final nodes = [egressNode('美国01-reality-443-A', EgressIpVersion.v6)];
      final d = decision(
        nodes,
        '美国01-reality-443-A',
        preference: EgressPreference.preferIPv4,
      );
      expect(d.strategy, 'ipv6_only');
      expect(d.source, DnsStrategySource.egressIpVersion);
    });

    test('auto 档：未确认 → ipv4_only；探明有 v6 → prefer_ipv6；探明无 v6 → ipv4_only（forcedNoIPv6）', () {
      final node = egressNode(
        '美国01-reality-443-A',
        EgressIpVersion.auto,
      );
      final nodes = [node];
      // 没测过（unknown）：fail-closed，只用 IPv4。
      final unconfirmed = decision(nodes, '美国01-reality-443-A');
      expect(unconfirmed.strategy, 'ipv4_only');
      expect(unconfirmed.source, DnsStrategySource.egressIpVersion);
      // 探明有 v6：用 v6（prefer_ipv6，v4 回落仍走同一条上游）。
      final has = decision(
        nodes,
        '美国01-reality-443-A',
        egress: {node.dedupKey: NodeIPv6Egress.hasIPv6},
      );
      expect(has.strategy, 'prefer_ipv6');
      expect(has.source, DnsStrategySource.egressIpVersion);
      // 探明无 v6：ipv4_only，来源是实测结论（forcedNoIPv6）。
      final no = decision(
        nodes,
        '美国01-reality-443-A',
        egress: {node.dedupKey: NodeIPv6Egress.noIPv6},
      );
      expect(no.strategy, 'ipv4_only');
      expect(no.source, DnsStrategySource.forcedNoIPv6);
    });

    test('v6 档撞上实测无 v6 → ipv4_only（信实测，不信断言）', () {
      final node = egressNode(
        '美国01-reality-443-A',
        EgressIpVersion.v6,
      );
      final d = decision(
        [node],
        '美国01-reality-443-A',
        egress: {node.dedupKey: NodeIPv6Egress.noIPv6},
      );
      expect(d.strategy, 'ipv4_only');
      expect(d.source, DnsStrategySource.forcedNoIPv6);
    });

    test('全局“关闭”压过 v6 档；没带档位的节点走老顺序', () {
      final v6 = egressNode('美国01-reality-443-A', EgressIpVersion.v6);
      final d = decision(
        [v6],
        '美国01-reality-443-A',
        preference: EgressPreference.ipv4Only,
      );
      expect(d.strategy, 'ipv4_only');
      expect(d.source, DnsStrategySource.disabled);
      // 没带档位：默认档跟节点族走，但 v4 入站没测过时 fail-closed
      // 成 ipv4_only（0.1.61 Bug 1），不再是 0.1.47 的 prefer_ipv4。
      final plain = egressNode('美国01-reality-443-A', null);
      final d2 = decision([plain], '美国01-reality-443-A');
      expect(d2.strategy, 'ipv4_only');
      expect(d2.source, DnsStrategySource.followNode);
      // 没带档位＋显式优先档仍是真覆盖。
      final d3 = decision(
        [plain],
        '美国01-reality-443-A',
        preference: EgressPreference.preferIPv6,
      );
      expect(d3.strategy, 'prefer_ipv6');
      expect(d3.source, DnsStrategySource.preference);
    });

    test('selectedNodeEgressIpVersion：没选中／不在列表／没带档位时回 null', () {
      final nodes = [egressNode('美国01-reality-443-A', EgressIpVersion.v4)];
      expect(
        SingboxConfigBuilder.selectedNodeEgressIpVersion(nodes, null),
        isNull,
      );
      expect(
        SingboxConfigBuilder.selectedNodeEgressIpVersion(nodes, '不存在的节点'),
        isNull,
      );
      expect(
        SingboxConfigBuilder.selectedNodeEgressIpVersion(
          [egressNode('美国01-reality-443-A', null)],
          '美国01-reality-443-A',
        ),
        isNull,
      );
      expect(
        SingboxConfigBuilder.selectedNodeEgressIpVersion(
          nodes,
          '美国01-reality-443-A',
        ),
        EgressIpVersion.v4,
      );
    });
  });

  group('dnsStrategyForSelection 无档位 fail-closed（0.1.61 Bug 1）', () {
    Node plainNode(String name) => Node(
      name: name,
      protocol: NodeProtocol.hysteria2,
      address: '203.0.113.1',
      port: 443,
      source: NodeSource.direct,
      uuidOrPassword: 'example-hy2-password',
      tls: true,
      sni: 'example.com',
      alpn: 'h3',
      // 不带 egressIpVersion：面板 1.4.99 的 sing-box JSON 渲染
      // （singboxOutboundFromLink）没把链接上的 egress_ip_version
      // 写进出站，客户端拉 ?format=singbox 拿到的就是 null。
      egressIpVersion: null,
    );

    ({String strategy, DnsStrategySource source}) decision(
      List<Node> nodes,
      String? selected, {
      EgressPreference preference = EgressPreference.followNode,
      Map<String, NodeIPv6Egress> egress = const {},
    }) => SingboxConfigBuilder.dnsStrategyForSelection(
      nodes,
      selected,
      egressPreference: preference,
      nodeIPv6Egress: egress,
    );

    test('无档位 v4 节点＋没测过 → ipv4_only（fail-closed，不发 AAAA）', () {
      // 根因：没档位时老行为是 prefer_ipv4，仍回 AAAA；安卓 Chrome
      // 拿到 AAAA 先试 v6，撞上没 v6 的上游而死、不回落 v4，浏览全灭；
      // 测延迟走 sing-box 自身拨号、优先 v4，能通。没证明有 v6 之前
      // 不发 AAAA（与 auto 未确认同款 fail-closed）。
      final node = plainNode('美国01-reality-443-A');
      final d = decision([node], '美国01-reality-443-A');
      expect(d.strategy, 'ipv4_only');
      expect(d.source, DnsStrategySource.followNode);
    });

    test('无档位 v4 节点＋探明有 v6 → prefer_ipv4（族决定，不变）', () {
      final node = plainNode('美国01-reality-443-A');
      final d = decision(
        [node],
        '美国01-reality-443-A',
        egress: {node.dedupKey: NodeIPv6Egress.hasIPv6},
      );
      expect(d.strategy, 'prefer_ipv4');
      expect(d.source, DnsStrategySource.followNode);
    });

    test('无档位 v4 节点＋探明无 v6 → ipv4_only（forcedNoIPv6，不变）', () {
      final node = plainNode('美国01-reality-443-A');
      final d = decision(
        [node],
        '美国01-reality-443-A',
        egress: {node.dedupKey: NodeIPv6Egress.noIPv6},
      );
      expect(d.strategy, 'ipv4_only');
      expect(d.source, DnsStrategySource.forcedNoIPv6);
    });

    test('无档位 v6 节点＋没测过 → prefer_ipv6（-v6 链接本身就是 v6，不变）', () {
      final node = plainNode('测试机-hy2-443-v6-A');
      final d = decision([node], '测试机-hy2-443-v6-A');
      expect(d.strategy, 'prefer_ipv6');
      expect(d.source, DnsStrategySource.followNode);
    });

    test('无档位＋显式优先档仍是真覆盖（用户点的档不受 fail-closed 影响）', () {
      final node = plainNode('美国01-reality-443-A');
      final d6 = decision(
        [node],
        '美国01-reality-443-A',
        preference: EgressPreference.preferIPv6,
      );
      expect(d6.strategy, 'prefer_ipv6');
      expect(d6.source, DnsStrategySource.preference);
      final d4 = decision(
        [node],
        '美国01-reality-443-A',
        preference: EgressPreference.preferIPv4,
      );
      expect(d4.strategy, 'prefer_ipv4');
      expect(d4.source, DnsStrategySource.preference);
    });
  });

  group('build：入站档位与 v6 拒绝规则（0.1.60）', () {
    Node egressNode(String name, EgressIpVersion? version) => Node(
      name: name,
      protocol: NodeProtocol.hysteria2,
      address: '203.0.113.1',
      port: 443,
      source: NodeSource.direct,
      uuidOrPassword: 'example-hy2-password',
      tls: true,
      sni: 'example.com',
      alpn: 'h3',
      egressIpVersion: version,
    );

    bool hasV6Reject(Map<String, dynamic> config) => _routeRules(
      config,
    ).any((r) => r['action'] == 'reject' && r['ip_version'] == 6);

    test('v4 档：DNS ipv4_only＋拒绝规则在首位', () {
      final node = egressNode('美国01-reality-443-A', EgressIpVersion.v4);
      final result = SingboxConfigBuilder.build(
        [node],
        selectedNodeName: '美国01-reality-443-A',
      );
      expect(_dnsStrategy(result.config), 'ipv4_only');
      expect(
        _routeRules(result.config)[0],
        {'ip_version': 6, 'action': 'reject'},
      );
    });

    test('v6 档：DNS ipv6_only＋不写拒绝规则（v6 要能流过去）', () {
      final node = egressNode('美国01-reality-443-A', EgressIpVersion.v6);
      final result = SingboxConfigBuilder.build(
        [node],
        selectedNodeName: '美国01-reality-443-A',
      );
      expect(_dnsStrategy(result.config), 'ipv6_only');
      expect(hasV6Reject(result.config), isFalse);
    });

    test('auto 档：未确认时 ipv4_only＋拒绝规则；探明有 v6 后 prefer_ipv6＋不写拒绝规则', () {
      final node = egressNode(
        '美国01-reality-443-A',
        EgressIpVersion.auto,
      );
      final unconfirmed = SingboxConfigBuilder.build(
        [node],
        selectedNodeName: '美国01-reality-443-A',
      );
      expect(_dnsStrategy(unconfirmed.config), 'ipv4_only');
      expect(hasV6Reject(unconfirmed.config), isTrue);
      final has = SingboxConfigBuilder.build(
        [node],
        selectedNodeName: '美国01-reality-443-A',
        nodeIPv6Egress: {node.dedupKey: NodeIPv6Egress.hasIPv6},
      );
      expect(_dnsStrategy(has.config), 'prefer_ipv6');
      expect(hasV6Reject(has.config), isFalse);
    });

    test('无档位 v4 节点＋没测过：DNS ipv4_only＋拒绝规则在首位（0.1.61 Bug 1）', () {
      // 面板 JSON 不带档位时，build 也要 fail-closed：只回 A、
      // v6 在握手前就 reject，浏览器立刻回落 v4。
      final node = egressNode('美国01-reality-443-A', null);
      final result = SingboxConfigBuilder.build(
        [node],
        selectedNodeName: '美国01-reality-443-A',
      );
      expect(_dnsStrategy(result.config), 'ipv4_only');
      expect(
        _routeRules(result.config)[0],
        {'ip_version': 6, 'action': 'reject'},
      );
    });

    test('无档位 v4 节点＋探明有 v6：DNS prefer_ipv4＋不写拒绝规则', () {
      final node = egressNode('美国01-reality-443-A', null);
      final result = SingboxConfigBuilder.build(
        [node],
        selectedNodeName: '美国01-reality-443-A',
        nodeIPv6Egress: {node.dedupKey: NodeIPv6Egress.hasIPv6},
      );
      expect(_dnsStrategy(result.config), 'prefer_ipv4');
      expect(hasV6Reject(result.config), isFalse);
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

  group('EgressCheckService（P2-5；0.1.47 改走核心）', () {
    test('核心在跑：走 mixed 入站查节点出口，viaTunnel 为 true', () async {
      final fake = _FakeHttpClient({
        EgressCheckService.ipv4Url: _FakeHttpResponse(200, '203.0.113.9\n'),
        EgressCheckService.ipv6Url: _FakeHttpResponse(200, '2001:db8::9'),
      });
      final service = EgressCheckService(httpClientFactory: () => fake);
      final result = await service.check(coreRunning: true);
      expect(result.ipv4, '203.0.113.9');
      expect(result.ipv6, '2001:db8::9');
      expect(result.viaTunnel, isTrue);
      // 经核心：findProxy 设成了本地 mixed 入站（默认 2080）。
      expect(fake.findProxy, isNotNull);
      expect(fake.findProxy!(Uri.parse(EgressCheckService.ipv4Url)), contains('127.0.0.1:2080'));
    });

    test('核心在跑＋指定端口：走该端口的 mixed 入站', () async {
      final fake = _FakeHttpClient({
        EgressCheckService.ipv4Url: _FakeHttpResponse(200, '203.0.113.9'),
        EgressCheckService.ipv6Url: _FakeHttpResponse(200, '2001:db8::9'),
      });
      final service = EgressCheckService(httpClientFactory: () => fake);
      final result = await service.check(coreRunning: true, mixedPort: 18080);
      expect(result.ipv4, '203.0.113.9');
      expect(result.viaTunnel, isTrue);
      expect(
        fake.findProxy!(Uri.parse(EgressCheckService.ipv4Url)),
        contains('127.0.0.1:18080'),
      );
    });

    test('核心没跑：直连检测，viaTunnel 为 false、不设代理', () async {
      final fake = _FakeHttpClient({
        EgressCheckService.ipv4Url: _FakeHttpResponse(200, '203.0.113.9\n'),
        EgressCheckService.ipv6Url: _FakeHttpResponse(200, '2001:db8::9'),
      });
      final service = EgressCheckService(httpClientFactory: () => fake);
      final result = await service.check(coreRunning: false);
      expect(result.ipv4, '203.0.113.9');
      expect(result.ipv6, '2001:db8::9');
      expect(result.viaTunnel, isFalse);
      expect(fake.findProxy, isNull);
    });

    test('核心在跑＋鉴权：设了 authenticateProxy（局域网代理鉴权）', () async {
      final fake = _FakeHttpClient({
        EgressCheckService.ipv4Url: _FakeHttpResponse(200, '203.0.113.9'),
        EgressCheckService.ipv6Url: _FakeHttpResponse(200, '2001:db8::9'),
      });
      final service = EgressCheckService(httpClientFactory: () => fake);
      final result = await service.check(
        coreRunning: true,
        proxyCredentials: (username: 'u', password: 'p'),
      );
      expect(result.viaTunnel, isTrue);
      expect(fake.authenticateProxy, isNotNull);
    });

    test('v6 那路失败：v6 显示“无”（null），v4 结果不受影响', () async {
      final service = EgressCheckService(
        httpClientFactory: () => _FakeHttpClient({
          EgressCheckService.ipv4Url: _FakeHttpResponse(200, '203.0.113.9'),
          EgressCheckService.ipv6Url: _FakeHttpThrow(),
        }),
      );
      final result = await service.check(coreRunning: true);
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
      final result = await service.check(coreRunning: true);
      expect(result.ipv4, isNull);
      expect(result.ipv6, isNull);
    });
  });

  group('EgressCheckNotifier（0.1.51：自检前把选择器对齐到界面选中节点）', () {
    EgressCheckService serviceWithOrder(List<String> order) {
      return EgressCheckService(
        httpClientFactory: () {
          order.add('fetch');
          return _FakeHttpClient({
            EgressCheckService.ipv4Url:
                _FakeHttpResponse(200, '203.0.113.9'),
            EgressCheckService.ipv6Url: _FakeHttpResponse(200, '2001:db8::9'),
          });
        },
      );
    }

    test('核心在跑：先对齐选择器、再 fetch，顺序不能反', () async {
      final order = <String>[];
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(egressCheckProvider.notifier);
      await notifier.check(
        coreRunning: true,
        nodeKey: 'k',
        service: serviceWithOrder(order),
        selectedNodeTag: '甲-直连',
        alignSelector: (tag) async {
          order.add('align:$tag');
          return true;
        },
      );
      // 对齐必须发生在第一次 fetch 之前——不然自检量的是选择器
      // 旧值（别的节点的出口）。
      expect(order.first, 'align:甲-直连');
      expect(order.where((e) => e == 'fetch').length, 2);
      final state = container.read(egressCheckProvider);
      expect(state.result?.ipv4, '203.0.113.9');
      expect(state.result?.ipv6, '2001:db8::9');
      expect(state.result?.viaTunnel, isTrue);
      expect(state.nodeKey, 'k');
    });

    test('对齐失败（抛错）也不阻塞检测', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(egressCheckProvider.notifier);
      await notifier.check(
        coreRunning: true,
        nodeKey: 'k',
        service: serviceWithOrder([]),
        selectedNodeTag: '甲-直连',
        alignSelector: (tag) async => throw StateError('模拟对齐失败'),
      );
      final state = container.read(egressCheckProvider);
      expect(state.result?.ipv4, '203.0.113.9');
      expect(state.checking, isFalse);
    });

    test('核心没跑：不对齐（直连检测没有选择器可同步）', () async {
      final aligned = <String>[];
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(egressCheckProvider.notifier);
      await notifier.check(
        coreRunning: false,
        nodeKey: 'k',
        service: serviceWithOrder([]),
        selectedNodeTag: '甲-直连',
        alignSelector: (tag) async {
          aligned.add(tag);
          return true;
        },
      );
      expect(aligned, isEmpty);
      expect(
        container.read(egressCheckProvider).result?.viaTunnel,
        isFalse,
      );
    });

    test('没传 tag：不对齐', () async {
      final aligned = <String>[];
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(egressCheckProvider.notifier);
      await notifier.check(
        coreRunning: true,
        nodeKey: 'k',
        service: serviceWithOrder([]),
        alignSelector: (tag) async {
          aligned.add(tag);
          return true;
        },
      );
      expect(aligned, isEmpty);
      expect(
        container.read(egressCheckProvider).result?.ipv4,
        '203.0.113.9',
      );
    });
  });
}
