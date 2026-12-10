// 0.1.48：两个详情弹窗的测试（首页“当前出口”弹窗＋节点协议圆圈弹窗）。
//
// 弹窗只读速查：标题是节点完整全名（允许换行、不省略）；出口 IP
// 从被点节点自己的服务器地址解析（直连解自己，中转解 -A 兄弟；
// 被点节点是当前选中节点且有有效自检结果时优先用实测）。
// UUID/密码不进弹窗。
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zhexuexi_client/core/node_ipv6_egress.dart';
import 'package:zhexuexi_client/core/node_model.dart';
import 'package:zhexuexi_client/features/nodes/nodes_page.dart';
import 'package:zhexuexi_client/services/egress_check.dart';
import 'package:zhexuexi_client/services/node_address_resolver.dart';
import 'package:zhexuexi_client/services/nodes_notifier.dart';
import 'package:zhexuexi_client/widgets/egress_detail_dialog.dart';
import 'package:zhexuexi_client/widgets/node_info_dialog.dart';

Node _node(
  String name, {
  String address = '166.0.17.193',
  int port = 443,
  NodeProtocol protocol = NodeProtocol.vless,
  String? subscriptionName,
  String? hopPorts,
  NodeIPv6Egress ipv6Egress = NodeIPv6Egress.unknown,
  int? latencyMs,
  bool latencyFailed = false,
  String? uuid,
}) {
  final node = Node(
    name: name,
    protocol: protocol,
    address: address,
    port: port,
    source: NodeSource.direct,
    uuidOrPassword: uuid ?? '11111111-2222-3333-4444-555555555555',
    subscriptionName: subscriptionName,
    hopPorts: hopPorts,
  );
  node.ipv6Egress = ipv6Egress;
  node.latencyMs = latencyMs;
  node.latencyFailed = latencyFailed;
  return node;
}

/// 最小桩 nodes notifier：状态直接给定，selectNode 只记调用。
class _StubNodesNotifier extends NodesNotifier {
  _StubNodesNotifier(this._state);

  final NodesState _state;
  final calls = <String>[];

  @override
  NodesState build() => _state;

  @override
  Future<void> refresh() async {}

  @override
  Future<bool> selectNode(
    Node node, {
    String? reason,
    bool auto = false,
  }) async {
    calls.add('select:${node.name}');
    return true;
  }
}

/// 固定返回给定自检状态的桩 notifier（弹窗读共享 provider 用）。
class _FakeEgressNotifier extends EgressCheckNotifier {
  _FakeEgressNotifier(this._state);

  final EgressCheckState _state;

  @override
  EgressCheckState build() => _state;
}

/// 固定返回给定自检结果的 fake 服务（provider 单元测试用）。
class _FakeEgressService extends EgressCheckService {
  _FakeEgressService(this._result);

  final EgressCheckResult _result;

  @override
  Future<EgressCheckResult> check({
    required bool coreRunning,
    int mixedPort = 2080,
    ({String username, String password})? proxyCredentials,
  }) async =>
      _result;
}

/// 挂起式 fake 服务：check() 返回的 Future 由测试手动完成
/// （测“检测中”状态用）。
class _GatedEgressService extends EgressCheckService {
  _GatedEgressService(this._gate);

  final Completer<EgressCheckResult> _gate;

  @override
  Future<EgressCheckResult> check({
    required bool coreRunning,
    int mixedPort = 2080,
    ({String username, String password})? proxyCredentials,
  }) =>
      _gate.future;
}
final _clipboardWrites = <String>[];

void _mockClipboardCapture() {
  _clipboardWrites.clear();
  TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      final args = call.arguments as Map<dynamic, dynamic>?;
      final text = args?['text'] as String?;
      if (text != null) _clipboardWrites.add(text);
    }
    if (call.method == 'Clipboard.getData') {
      return {'text': ''};
    }
    return null;
  });
}

void _unmockClipboard() {
  TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(SystemChannels.platform, null);
}

/// 直接以弹窗为 home 泵一个最小应用（不走点按路径；点按路径
/// 由节点页圆圈测试覆盖）。
Future<void> _pumpDialog(
  WidgetTester tester,
  Widget dialog, {
  NodesState? nodesState,
  EgressCheckState? egressState,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        if (nodesState != null)
          nodesProvider.overrideWith(() => _StubNodesNotifier(nodesState)),
        if (egressState != null)
          egressCheckProvider.overrideWith(
            () => _FakeEgressNotifier(egressState),
          ),
      ],
      child: MaterialApp(home: Scaffold(body: dialog)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  tearDown(_unmockClipboard);

  group('resolveNodeEgressIPs（0.1.48：出口 IP 解析器）', () {
    test('字面 v4 地址直接用，不解析', () async {
      final result = await resolveNodeEgressIPs('166.0.17.193');
      expect(result.ipv4, '166.0.17.193');
      expect(result.ipv6, isNull);
    });

    test('字面 v6 地址直接用，不解析', () async {
      final result =
          await resolveNodeEgressIPs('2602:f988:211:4ad::766');
      expect(result.ipv4, isNull);
      expect(result.ipv6, '2602:f988:211:4ad::766');
    });

    test('域名解析：A 与 AAAA 各取第一条', () async {
      Future<List<InternetAddress>> fakeLookup(String host) async => [
            InternetAddress('203.0.113.10'),
            InternetAddress('2001:db8::1'),
          ];
      final result = await resolveNodeEgressIPs(
        'example.com',
        lookup: fakeLookup,
      );
      expect(result.ipv4, '203.0.113.10');
      expect(result.ipv6, '2001:db8::1');
    });

    test('域名只有 v4：v6 显示无（null）', () async {
      Future<List<InternetAddress>> fakeLookup(String host) async => [
            InternetAddress('203.0.113.10'),
          ];
      final result = await resolveNodeEgressIPs(
        'example.com',
        lookup: fakeLookup,
      );
      expect(result.ipv4, '203.0.113.10');
      expect(result.ipv6, isNull);
    });

    test('解析失败不抛异常，返回空', () async {
      Future<List<InternetAddress>> fakeLookup(String host) async =>
          throw const SocketException('no route');
      final result = await resolveNodeEgressIPs(
        'example.com',
        lookup: fakeLookup,
      );
      expect(result.ipv4, isNull);
      expect(result.ipv6, isNull);
    });

    test('解析超时不抛异常，返回空', () async {
      Future<List<InternetAddress>> fakeLookup(String host) =>
          Completer<List<InternetAddress>>().future;
      final result = await resolveNodeEgressIPs(
        'example.com',
        lookup: fakeLookup,
        timeout: const Duration(milliseconds: 50),
      );
      expect(result.ipv4, isNull);
      expect(result.ipv6, isNull);
    });
  });

  group('egressCheckProvider（0.1.48：共享自检状态）', () {
    test('初始状态：没结果、没在检测', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final state = container.read(egressCheckProvider);
      expect(state.result, isNull);
      expect(state.nodeKey, isNull);
      expect(state.checking, isFalse);
    });

    test('egressResultValid：结果只对测出它时的节点有效', () {
      const result = EgressCheckResult(
        ipv4: '166.0.17.193',
        ipv6: null,
        viaTunnel: true,
      );
      expect(
        egressResultValid(
          const EgressCheckState(result: result, nodeKey: 'k1'),
          'k1',
        ),
        isTrue,
      );
      // 切节点后旧结果不复用。
      expect(
        egressResultValid(
          const EgressCheckState(result: result, nodeKey: 'k1'),
          'k2',
        ),
        isFalse,
      );
      // 没结果时无效。
      expect(
        egressResultValid(const EgressCheckState(), 'k1'),
        isFalse,
      );
    });

    test('check()：结果与当时选中的节点键一起落盘', () async {
      const result = EgressCheckResult(
        ipv4: '166.0.17.193',
        ipv6: '2602:f988:211:4ad::766',
        viaTunnel: true,
      );
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await container.read(egressCheckProvider.notifier).check(
            coreRunning: true,
            nodeKey: 'node-key-1',
            service: _FakeEgressService(result),
          );
      final state = container.read(egressCheckProvider);
      expect(state.result, result);
      expect(state.nodeKey, 'node-key-1');
      expect(state.checking, isFalse);
    });

    test('check()：检测中先清掉旧结果，checking 为 true', () async {
      const oldResult = EgressCheckResult(
        ipv4: '1.1.1.1',
        ipv6: null,
        viaTunnel: true,
      );
      const newResult = EgressCheckResult(
        ipv4: '166.0.17.193',
        ipv6: null,
        viaTunnel: true,
      );
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(egressCheckProvider.notifier);
      await notifier.check(
        coreRunning: true,
        nodeKey: 'k1',
        service: _FakeEgressService(oldResult),
      );
      expect(container.read(egressCheckProvider).result, oldResult);
      // 挂起第二次检测：进行中时旧结果已清、checking 为 true。
      final gate = Completer<EgressCheckResult>();
      final pending = notifier.check(
        coreRunning: true,
        nodeKey: 'k2',
        service: _GatedEgressService(gate),
      );
      expect(container.read(egressCheckProvider).result, isNull);
      expect(container.read(egressCheckProvider).checking, isTrue);
      gate.complete(newResult);
      await pending;
      expect(container.read(egressCheckProvider).result, newResult);
      expect(container.read(egressCheckProvider).nodeKey, 'k2');
      expect(container.read(egressCheckProvider).checking, isFalse);
    });

    test('check()：并发调用被忽略，不覆盖进行中的检测', () async {
      const firstResult = EgressCheckResult(
        ipv4: '166.0.17.193',
        ipv6: null,
        viaTunnel: true,
      );
      const secondResult = EgressCheckResult(
        ipv4: '9.9.9.9',
        ipv6: null,
        viaTunnel: true,
      );
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(egressCheckProvider.notifier);
      final gate = Completer<EgressCheckResult>();
      final first = notifier.check(
        coreRunning: true,
        nodeKey: 'k1',
        service: _GatedEgressService(gate),
      );
      // 第二次调用在检测进行中：直接返回，不覆盖。
      await notifier.check(
        coreRunning: true,
        nodeKey: 'k2',
        service: _FakeEgressService(secondResult),
      );
      expect(container.read(egressCheckProvider).checking, isTrue);
      gate.complete(firstResult);
      await first;
      expect(container.read(egressCheckProvider).result, firstResult);
      expect(container.read(egressCheckProvider).nodeKey, 'k1');
    });
  });

  group('EgressDetailDialog（0.1.48：首页出口弹窗）', () {
    const nodeName = '测试机-hy2-443-v6-A-一个很长很长的节点名字';
    late Node node;

    setUp(() {
      node = _node(nodeName);
    });

    testWidgets('没测过：写明先点卡片上的检测', (tester) async {
      await _pumpDialog(
        tester,
        const EgressDetailDialog(),
        nodesState: NodesState(
          nodes: [node],
          selectedNodeName: node.name,
        ),
        egressState: const EgressCheckState(),
      );
      expect(find.textContaining(nodeName), findsOneWidget);
      expect(find.text('还没检测，点卡片上的检测先测一次'), findsOneWidget);
      expect(find.text('无'), findsNothing);
    });

    testWidgets('有有效结果：全名＋两族 IP＋复制按钮', (tester) async {
      _mockClipboardCapture();
      await _pumpDialog(
        tester,
        const EgressDetailDialog(),
        nodesState: NodesState(
          nodes: [node],
          selectedNodeName: node.name,
        ),
        egressState: EgressCheckState(
          result: const EgressCheckResult(
            ipv4: '166.0.17.193',
            ipv6: '2602:f988:211:4ad::766',
            viaTunnel: true,
          ),
          nodeKey: node.dedupKey,
        ),
      );
      // 顶上是当前节点全名＋口径（允许换行、不省略）。
      expect(find.textContaining(nodeName), findsOneWidget);
      expect(find.textContaining('经隧道'), findsOneWidget);
      expect(find.text('166.0.17.193'), findsOneWidget);
      expect(find.text('2602:f988:211:4ad::766'), findsOneWidget);
      // 复制 v6：点第二个“复制”按钮，剪贴板拿到 v6 地址。
      await tester.tap(find.byTooltip('复制').at(1));
      await tester.pump();
      expect(_clipboardWrites, contains('2602:f988:211:4ad::766'));
      expect(find.text('已复制'), findsOneWidget);
    });

    testWidgets('没有的那族显示“无”，不给复制按钮', (tester) async {
      await _pumpDialog(
        tester,
        const EgressDetailDialog(),
        nodesState: NodesState(
          nodes: [node],
          selectedNodeName: node.name,
        ),
        egressState: EgressCheckState(
          result: const EgressCheckResult(
            ipv4: '166.0.17.193',
            ipv6: null,
            viaTunnel: true,
          ),
          nodeKey: node.dedupKey,
        ),
      );
      expect(find.text('166.0.17.193'), findsOneWidget);
      expect(find.text('无'), findsOneWidget);
      // 只有一个复制按钮（v4 的；v6 是“无”，不给）。
      expect(find.byTooltip('复制'), findsOneWidget);
    });

    testWidgets('切节点后旧结果不复用：按没测过处理', (tester) async {
      // other 必须用不同的 address：dedupKey 由协议/地址/端口/
      // UUID 算，名字不同不算——同地址同协议的两个节点 dedupKey
      // 相同，结果会被误判为有效。
      final other = _node('美国01-reality-443-A', address: '23.129.180.189');
      await _pumpDialog(
        tester,
        const EgressDetailDialog(),
        nodesState: NodesState(
          nodes: [node, other],
          selectedNodeName: other.name,
        ),
        egressState: EgressCheckState(
          result: const EgressCheckResult(
            ipv4: '166.0.17.193',
            ipv6: '2602:f988:211:4ad::766',
            viaTunnel: true,
          ),
          // 结果是给 node 测的，当前选中是 other。
          nodeKey: node.dedupKey,
        ),
      );
      expect(find.textContaining(other.name), findsOneWidget);
      expect(find.text('还没检测，点卡片上的检测先测一次'), findsOneWidget);
      expect(find.text('166.0.17.193'), findsNothing);
    });
  });

  group('NodeInfoDialog（0.1.48：节点详情弹窗）', () {
    testWidgets('直连字面 IP 节点：全名标题＋各行＋出口就是自己', (tester) async {
      final node = _node(
        '测试机-hy2-443-A-一个很长很长的节点名字',
        address: '166.0.17.193',
        protocol: NodeProtocol.hysteria2,
        subscriptionName: '测试订阅',
        hopPorts: '21000-30000',
        ipv6Egress: NodeIPv6Egress.hasIPv6,
        latencyMs: 128,
      );
      await _pumpDialog(
        tester,
        NodeInfoDialog(node: node),
        nodesState: NodesState(nodes: [node]),
      );
      // 标题就是节点完整全名（不截断）。
      expect(find.text(node.name), findsOneWidget);
      expect(find.text('Hysteria2'), findsOneWidget);
      expect(find.text('166.0.17.193'), findsWidgets);
      expect(find.text('443'), findsOneWidget);
      expect(find.text('128ms'), findsOneWidget);
      expect(find.text('IPv6 出口'), findsOneWidget);
      expect(find.text('有'), findsOneWidget);
      expect(find.text('测试订阅'), findsOneWidget);
      expect(find.text('21000-30000'), findsOneWidget);
      // UUID/密码不进弹窗。
      expect(
        find.textContaining('11111111-2222-3333-4444-555555555555'),
        findsNothing,
      );
      expect(find.textContaining('UUID'), findsNothing);
    });

    testWidgets('域名节点：解析中显示“检测中…”，解析完出两族', (tester) async {
      final node = _node(
        '测试机-hy2-443-A',
        address: 'hy2test.930327.xyz',
      );
      final gate =
          Completer<({String? ipv4, String? ipv6})>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            nodesProvider.overrideWith(
              () => _StubNodesNotifier(NodesState(nodes: [node])),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: NodeInfoDialog(
                node: node,
                resolveEgress: (_) => gate.future,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('出口 IP：检测中…'), findsOneWidget);
      gate.complete((ipv4: '166.0.17.193', ipv6: '2602:f988:211:4ad::766'));
      await tester.pumpAndSettle();
      expect(find.text('166.0.17.193'), findsWidgets);
      expect(find.text('2602:f988:211:4ad::766'), findsOneWidget);
      expect(find.text('出口 IP：检测中…'), findsNothing);
    });

    testWidgets('中转 B 条目：出口解析 -A 兄弟，服务器行仍是中转地址',
        (tester) async {
      final sibling = _node(
        '测试机-reality-443-A',
        address: '166.0.17.193',
      );
      final relay = _node(
        '测试机-reality-443-B',
        address: '154.37.217.135',
      );
      final resolved = <String>[];
      await _pumpDialog(
        tester,
        NodeInfoDialog(
          node: relay,
          resolveEgress: (address) async {
            resolved.add(address);
            return (ipv4: '166.0.17.193', ipv6: null);
          },
        ),
        nodesState: NodesState(nodes: [sibling, relay]),
      );
      // 出口解析的是 -A 兄弟的地址，不是中转地址。
      expect(resolved, ['166.0.17.193']);
      // 服务器地址那行仍写本条目自己的地址（中转地址）。
      expect(find.text('154.37.217.135'), findsOneWidget);
      // 出口行写落地的 IP，v6 没有显示“无”。
      expect(find.text('166.0.17.193'), findsWidgets);
      // 两个“无”：IPv6 入站（B 条目名字不含 -v6-、地址是 v4）
      // 与出口 IPv6（解析结果只有 v4）。
      expect(find.text('无'), findsNWidgets(2));
      expect(
        find.text('出口为落地节点 IP（由直连条目解析）'),
        findsOneWidget,
      );
    });

    testWidgets('中转 B 条目找不到 -A 兄弟：出口写未知，不切节点',
        (tester) async {
      final relay = _node(
        '测试机-reality-443-B',
        address: '154.37.217.135',
      );
      var resolveCalls = 0;
      await _pumpDialog(
        tester,
        NodeInfoDialog(
          node: relay,
          resolveEgress: (address) async {
            resolveCalls++;
            return (ipv4: '166.0.17.193', ipv6: null);
          },
        ),
        nodesState: NodesState(nodes: [relay]),
      );
      expect(resolveCalls, 0);
      expect(find.text('出口 IP：未知（无直连条目可查）'), findsOneWidget);
    });

    testWidgets('被点节点是当前选中节点且有有效自检：优先用实测，不解析',
        (tester) async {
      final node = _node('测试机-hy2-443-v6-A', address: 'hy2test.930327.xyz');
      var resolveCalls = 0;
      await _pumpDialog(
        tester,
        NodeInfoDialog(
          node: node,
          resolveEgress: (address) async {
            resolveCalls++;
            return (ipv4: '9.9.9.9', ipv6: null);
          },
        ),
        nodesState: NodesState(
          nodes: [node],
          selectedNodeName: node.name,
        ),
        egressState: EgressCheckState(
          result: const EgressCheckResult(
            ipv4: '166.0.17.193',
            ipv6: '2602:f988:211:4ad::766',
            viaTunnel: true,
          ),
          nodeKey: node.dedupKey,
        ),
      );
      expect(resolveCalls, 0);
      expect(find.text('166.0.17.193'), findsWidgets);
      expect(find.text('2602:f988:211:4ad::766'), findsOneWidget);
      // 实测结果优先，解析的假值没出现。
      expect(find.text('9.9.9.9'), findsNothing);
    });

    testWidgets('被点节点是当前选中节点但自检结果是旧节点的：回落解析',
        (tester) async {
      final node = _node('测试机-hy2-443-A', address: '166.0.17.193');
      // other 必须用不同的 address：dedupKey 由协议/地址/端口/
      // UUID 算，名字不同不算——同地址同协议的两个节点 dedupKey
      // 相同，旧结果会被误判为有效。
      final other = _node('美国01-reality-443-A', address: '23.129.180.189');
      var resolveCalls = 0;
      await _pumpDialog(
        tester,
        NodeInfoDialog(
          node: node,
          resolveEgress: (address) async {
            resolveCalls++;
            return (ipv4: address, ipv6: null);
          },
        ),
        nodesState: NodesState(
          nodes: [node, other],
          selectedNodeName: node.name,
        ),
        egressState: EgressCheckState(
          result: const EgressCheckResult(
            ipv4: '23.129.180.189',
            ipv6: null,
            viaTunnel: true,
          ),
          // 结果是给 other 测的，对当前选中节点无效。
          nodeKey: other.dedupKey,
        ),
      );
      expect(resolveCalls, 1);
      expect(find.text('166.0.17.193'), findsWidgets);
      expect(find.text('23.129.180.189'), findsNothing);
    });

    testWidgets('未测速／测速失败／无跳跃端口／手动添加的文案', (tester) async {
      final node = _node(
        '手动节点',
        address: '203.0.113.10',
        latencyFailed: true,
      );
      await _pumpDialog(
        tester,
        NodeInfoDialog(node: node),
        nodesState: NodesState(nodes: [node]),
      );
      expect(find.text('测速失败'), findsOneWidget);
      expect(find.text('未设置'), findsOneWidget);
      expect(find.text('未测'), findsOneWidget);
      expect(find.text('未命名订阅'), findsOneWidget);
    });
  });

  group('NodesPage 协议圆圈（0.1.48：点圆圈弹弹窗，不选中）', () {
    const longName = '美国01-hy2-443-v6-A-一个很长很长的节点名字';

    Future<_StubNodesNotifier> pumpPage(WidgetTester tester) async {
      final node = _node(
        longName,
        address: '23.129.180.189',
        protocol: NodeProtocol.hysteria2,
        subscriptionName: '测试订阅',
        latencyMs: 120,
      );
      final stub = _StubNodesNotifier(
        NodesState(
          nodes: [node],
          // 列表只在 loaded 时渲染；默认 initial 只出绑定表单。
          status: NodesStatus.loaded,
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [nodesProvider.overrideWith(() => stub)],
          child: const MaterialApp(
            home: Scaffold(body: NodesPage(appName: '哲学系')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // 分组默认折叠，先展开（组头带全角计数，如“测试订阅（1）”）。
      await tester.tap(find.text('测试订阅（1）'));
      await tester.pumpAndSettle();
      return stub;
    }

    testWidgets('点圆圈弹详情弹窗，不调用 selectNode', (tester) async {
      final stub = await pumpPage(tester);
      expect(find.text(longName), findsOneWidget);
      await tester.tap(find.byTooltip('查看节点详情'));
      await tester.pumpAndSettle();
      // 弹窗开了：服务器地址行只在弹窗里有。
      expect(find.text('服务器地址'), findsOneWidget);
      expect(find.text(longName), findsNWidgets(2));
      expect(stub.calls.where((c) => c.startsWith('select:')), isEmpty);
      // 关弹窗。
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(find.text('服务器地址'), findsNothing);
    });

    testWidgets('点行其他地方照常选节点', (tester) async {
      final stub = await pumpPage(tester);
      await tester.tap(find.text(longName));
      await tester.pumpAndSettle();
      expect(stub.calls, contains('select:$longName'));
    });
  });
}
