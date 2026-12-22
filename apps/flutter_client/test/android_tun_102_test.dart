// 0.1.102 定向测试：Android TUN DNS 接管、选中身份贯穿配置、
// 诊断聚合/脱敏，以及 macOS/Windows 配置不变。
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zhexuexi_client/core/clash_api_client.dart';
import 'package:zhexuexi_client/core/egress_ip_version.dart';
import 'package:zhexuexi_client/core/node_model.dart';
import 'package:zhexuexi_client/core/routing_mode.dart';
import 'package:zhexuexi_client/core/singbox_config.dart';
import 'package:zhexuexi_client/features/nodes/nodes_page.dart';
import 'package:zhexuexi_client/services/diagnostics_service.dart';
import 'package:zhexuexi_client/services/nodes_notifier.dart';

Node _node(
  String name, {
  String address = '203.0.113.10',
  String? subscriptionId,
  EgressIpVersion? egressIpVersion,
}) => Node(
  name: name,
  protocol: NodeProtocol.vless,
  address: address,
  port: 443,
  source: NodeSource.direct,
  uuidOrPassword: '11111111-2222-3333-4444-555555555555',
  tls: true,
  sni: 'example.com',
  subscriptionId: subscriptionId,
  egressIpVersion: egressIpVersion,
);

Map<String, dynamic> _tun(SingboxConfigResult result) =>
    (result.config['inbounds'] as List).firstWhere(
      (inbound) => (inbound as Map)['type'] == 'tun',
    ) as Map<String, dynamic>;

List<Map<String, dynamic>> _rules(SingboxConfigResult result) =>
    ((result.config['route'] as Map)['rules'] as List)
        .cast<Map<String, dynamic>>();

class _RefreshStub extends NodesNotifier {
  int refreshCalls = 0;
  Completer<void>? gate;

  @override
  NodesState build() => NodesState(
    nodes: [_node('节点甲', subscriptionId: 'sub-a')],
    status: NodesStatus.loaded,
    lastUpdated: DateTime(2026, 12, 22, 12),
  );

  @override
  Future<void> refresh() async {
    refreshCalls++;
    state = state.copyWith(refreshing: true, errorMessage: null);
    final currentGate = gate;
    if (currentGate != null) await currentGate.future;
    state = state.copyWith(
      refreshing: false,
      errorMessage: null,
      lastUpdated: DateTime(2026, 12, 22, 12, refreshCalls),
    );
  }
}

void main() {
  group('Android TUN DNS（0.1.102）', () {
    test('显式 dns_mode hijack，53 接管在 v6 reject 前', () {
      final result = SingboxConfigBuilder.build(
        [_node('节点甲')],
        mode: RoutingMode.rule,
        selectedNodeName: '节点甲',
        tunEnabled: true,
        androidTun: true,
        geoipDbPath: '/tmp/geoip-cn.srs',
        geositeDbPath: '/tmp/geosite-cn.srs',
      );
      expect(_tun(result)['dns_mode'], 'hijack');
      expect(_tun(result)['interface_name'], 'tun0');
      final rules = _rules(result);
      expect(rules[0], {'port': 53, 'action': 'hijack-dns'});
      expect(rules[1], {'ip_version': 6, 'action': 'reject'});
      expect(
        rules.any((rule) => rule['network'] == 'udp' && rule['port'] == 443),
        isFalse,
        reason: 'QUIC 阻断永不加回',
      );
    });

    test('全局模式同样接管 53，final 仍为 Proxy', () {
      final result = SingboxConfigBuilder.build(
        [_node('节点甲')],
        mode: RoutingMode.global,
        selectedNodeName: '节点甲',
        tunEnabled: true,
        androidTun: true,
      );
      expect(_rules(result).first, {'port': 53, 'action': 'hijack-dns'});
      expect((result.config['route'] as Map)['final'], 'Proxy');
    });

    test('非 Android TUN 不写 dns_mode 与 53 接管（Windows 不变）', () {
      final result = SingboxConfigBuilder.build([
        _node('节点甲'),
      ], tunEnabled: true);
      expect(_tun(result).containsKey('dns_mode'), isFalse);
      expect(_tun(result)['interface_name'], 'tun0');
      expect(
        _rules(result).any((rule) => rule['action'] == 'hijack-dns'),
        isFalse,
      );
    });

    test('macOS TUN 不变：utun 自动命名、protocol dns 首条、无 dns_mode', () {
      final result = SingboxConfigBuilder.build(
        [_node('节点甲')],
        tunEnabled: true,
        macosTun: true,
      );
      expect(_tun(result).containsKey('interface_name'), isFalse);
      expect(_tun(result).containsKey('dns_mode'), isFalse);
      final rules = _rules(result);
      final dnsIndex = rules.indexWhere((rule) => rule['protocol'] == 'dns');
      expect(rules[dnsIndex], {'protocol': 'dns', 'action': 'hijack-dns'});
      expect(
        rules.any((rule) => rule['port'] == 53),
        isFalse,
        reason: 'Android 的 port 53 规则不能串到 macOS',
      );
    });
  });

  group('选中身份贯穿配置（0.1.102）', () {
    test('同名节点按订阅 ID+内容键选 selector 与 DNS 档位', () {
      final first = _node(
        '同名节点',
        address: '203.0.113.10',
        subscriptionId: 'sub-a',
        egressIpVersion: EgressIpVersion.v4,
      );
      final second = _node(
        '同名节点',
        address: '203.0.113.11',
        subscriptionId: 'sub-b',
        egressIpVersion: EgressIpVersion.v6,
      );
      final result = SingboxConfigBuilder.build(
        [first, second],
        selectedNodeName: second.name,
        selectedSubscriptionId: second.subscriptionId,
        selectedNodeKey: second.dedupKey,
        tunEnabled: true,
        androidTun: true,
      );
      expect(result.selectedTag, '同名节点 (2)');
      final selector = (result.config['outbounds'] as List).firstWhere(
        (outbound) => (outbound as Map)['tag'] == 'Proxy',
      ) as Map;
      expect(selector['default'], '同名节点 (2)');
      expect((result.config['dns'] as Map)['strategy'], 'ipv6_only');
    });

    test('无身份时保持旧的名字匹配', () {
      final result = SingboxConfigBuilder.build([
        _node('节点甲', subscriptionId: 'sub-a'),
        _node('节点乙', address: '203.0.113.11', subscriptionId: 'sub-b'),
      ], selectedNodeName: '节点乙');
      expect(result.selectedTag, '节点乙');
    });
  });

  group('诊断聚合与脱敏（0.1.102）', () {
    test('连接聚合只给分类计数，不含域名与目的 IP', () {
      final summary = summarizeDiagnosticConnections(const [
        ConnectionEntry(
          chains: ['节点甲', 'Proxy'],
          upload: 10,
          download: 0,
          network: 'udp',
          inboundType: 'tun',
          destinationPort: 53,
          destinationIpVersion: 4,
          destinationIsPrivate: false,
          hasHost: true,
          ruleKind: 'dns',
        ),
        ConnectionEntry(
          chains: ['direct'],
          upload: 10,
          download: 20,
          network: 'tcp',
          inboundType: 'tun',
          destinationPort: 443,
          destinationIpVersion: 4,
          destinationIsPrivate: false,
          hasHost: true,
          ruleKind: 'geosite-cn',
        ),
      ]);
      expect(summary, contains('TUN UDP 1'));
      expect(summary, contains('端口 53 1'));
      expect(summary, contains('直连 1'));
      expect(summary, contains('代理 1'));
      expect(summary, contains('只发不收 1'));
      expect(summary, isNot(contains('example.com')));
      expect(summary, isNot(contains('203.0.113')));
    });

    test('日志脱敏 URL、IP 与长令牌，保留节点名', () {
      final text = redactDiagnosticText(
        '节点甲 https://sub.example.com/abcdefghijklmnopqrstuvwxyz0123456789 '
        '203.0.113.10:443 [2001:db8::1] token_abcdefghijklmnopqrstuvwxyz012345',
      );
      expect(text, contains('节点甲'));
      expect(text, isNot(contains('sub.example.com')));
      expect(text, isNot(contains('203.0.113.10')));
      expect(text, isNot(contains('2001:db8')));
      expect(text, isNot(contains('abcdefghijklmnopqrstuvwxyz')));
    });
  });

  testWidgets('节点页底行刷新：点下变刷新中、完成有提示、连点不重复', (tester) async {
    final stub = _RefreshStub();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [nodesProvider.overrideWith(() => stub)],
        child: const MaterialApp(
          home: Scaffold(body: NodesPage(appName: '哲学系')),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    // initState 的首次 refresh 已被 stub 记录；清零后只测手动点击。
    stub.refreshCalls = 0;
    stub.gate = Completer<void>();

    await tester.tap(find.text('刷新'));
    await tester.pump();
    expect(find.text('刷新中…'), findsOneWidget);
    expect(stub.refreshCalls, 1);

    await tester.tap(find.text('刷新中…'));
    await tester.pump();
    expect(stub.refreshCalls, 1, reason: '刷新中禁用，连点不重复拉');

    stub.gate!.complete();
    stub.gate = null;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('刷新'), findsOneWidget);
    expect(find.text('刷新完成'), findsOneWidget);
    ScaffoldMessenger.of(tester.element(find.text('刷新完成'))).clearSnackBars();
    await tester.pumpAndSettle();

    await tester.tap(find.text('刷新'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(stub.refreshCalls, 2, reason: '完成后可再次刷新，不卡死');
  });
}
