// 切片 1：节点页 widget 测试（分组、搜索、解析失败提示、绑定入口）。
//
// 节点行新布局（2026-11-26）：卡片里只有协议圆圈＋名称单行＋延迟芯片，
// 不再显示地址行、“使用中”角标、“明文”角标；选中态只看边框＋背景。
// 0.1.61：行尾铅笔已去掉，编辑走长按／右键菜单（编辑／测速／删除／
// 复制链接）；名称单行硬截断（clip，不加省略号）。
//
// 不碰真面板：nodesProvider 用桩 notifier 覆盖，状态直接给定。
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zhexuexi_client/core/app_theme.dart';
import 'package:zhexuexi_client/core/node_model.dart';
import 'package:zhexuexi_client/features/nodes/nodes_page.dart';
import 'package:zhexuexi_client/services/nodes_notifier.dart';
import 'package:zhexuexi_client/services/subscription_parser.dart';
import 'package:flutter/foundation.dart';

class _StubNodesNotifier extends NodesNotifier {
  _StubNodesNotifier(this._state);

  final NodesState _state;
  final calls = <String>[];

  @override
  NodesState build() => _state;

  @override
  Future<void> refresh() async {
    // 桩：保持给定状态，不真拉订阅。
  }

  @override
  Future<void> bindAndRefresh(String link) async {
    calls.add('bind:$link');
  }

  @override
  Future<bool> testAllSpeeds({bool forceRetest = false}) async {
    calls.add('test');
    return true;
  }

  /// testGroupSpeeds 被调了几次，以及最后一次测的组 key 与节点
  /// （0.1.15 组头测速测试用）。
  int testGroupCalls = 0;
  String? lastGroupKey;
  List<Node> lastGroupNodes = [];

  /// testGroupSpeeds 测到后给该组节点写的延迟。
  int groupLatencyMs = 77;

  /// testGroupSpeeds 的门：设了就等它完成才回（测“测速中…”用），
  /// 不设就立即完成。
  Completer<bool>? testGroupGate;

  @override
  Future<bool> testGroupSpeeds(
    String groupKey,
    List<Node> groupNodes, {
    bool forceRetest = false,
  }) async {
    testGroupCalls++;
    lastGroupKey = groupKey;
    lastGroupNodes = groupNodes;
    state = state.copyWith(testingSpeed: true, testingGroupKey: groupKey);
    if (testGroupGate != null) {
      final ok = await testGroupGate!.future;
      state = state.copyWith(testingSpeed: false, testingGroupKey: null);
      if (!ok) return false;
    }
    final nodes = state.nodes;
    for (final node in groupNodes) {
      node.latencyMs = groupLatencyMs;
      // 0.1.25：桩模拟“刚测到”的结果，时间一起写（不然界面判过期变灰）。
      node.latencyAt = DateTime.now();
      node.latencyFailed = false;
      node.latencyFailureReason = null;
    }
    state = state.copyWith(
      nodes: List.of(nodes),
      testingSpeed: false,
      testingGroupKey: null,
    );
    return true;
  }

  /// refreshSubscription 被调了几次、最后一次刷的订阅 id
  /// （0.1.23 组头更新测试用）。
  int refreshSubCalls = 0;
  String? lastRefreshId;

  /// refreshSubscription 的门：设了就等它完成才回（测“更新中…”用），
  /// 不设就立即完成。
  Completer<bool>? refreshSubGate;

  /// refreshSubscription 的返回值（默认 true；设 false 测失败提示）。
  bool refreshSubResult = true;

  @override
  Future<bool> refreshSubscription(String id) async {
    refreshSubCalls++;
    lastRefreshId = id;
    if (refreshSubGate != null) {
      return refreshSubGate!.future;
    }
    return refreshSubResult;
  }

  /// autoSelect 最后一次传的组 key（0.1.49：null＝顶部自动选择）。
  String? lastAutoSelectGroupKey;

  @override
  Future<bool> autoSelect({String? groupKey}) async {
    calls.add('auto');
    lastAutoSelectGroupKey = groupKey;
    return true;
  }

  @override
  void cancelSpeedTest() {
    calls.add('cancel');
  }

  @override
  Future<bool> selectNode(
    Node node, {
    String? reason,
    bool auto = false,
  }) async {
    calls.add('select:${node.name}');
    return true;
  }

  /// testSingleSpeed 被调了几次（0.1.61 长按菜单“测速”测试用）。
  @override
  Future<bool> testSingleSpeed(Node node) async {
    calls.add('speed:${node.name}');
    return true;
  }

  /// removeSingleNode 被调了几次、返回值（0.1.61 长按菜单“删除”
  /// 测试用；默认 true，设 false 测删除失败提示）。
  bool removeSingleResult = true;

  @override
  Future<bool> removeSingleNode(Node node) async {
    calls.add('delete:${node.name}');
    return removeSingleResult;
  }
}

Node _node(
  String name,
  NodeSource source, {
  bool plain = false,
  String address = '203.0.113.10',
  NodeProtocol protocol = NodeProtocol.vless,
  String? subscriptionId,
  String? subscriptionName,
}) {
  return Node(
    name: name,
    protocol: protocol,
    address: address,
    port: 443,
    source: source,
    uuidOrPassword: '11111111-2222-3333-4444-555555555555',
    tls: !plain,
    isPlainText: plain,
    subscriptionId: subscriptionId,
    subscriptionName: subscriptionName,
  );
}

/// 展开页面上指定标题的订阅分组（默认全部折叠，节点行要先展开才可见）。
Future<void> _expandGroup(WidgetTester tester, String header) async {
  await tester.tap(find.text(header));
  await tester.pumpAndSettle();
}

Future<_StubNodesNotifier> _pumpPage(
  WidgetTester tester,
  NodesState state, {
  ThemeData? theme,
}) async {
  final stub = _StubNodesNotifier(state);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [nodesProvider.overrideWith(() => stub)],
      child: MaterialApp(
        theme: theme,
        home: const Scaffold(body: NodesPage(appName: '哲学系')),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return stub;
}

/// 伪造剪贴板内容：mock 住平台通道的 Clipboard.getData，
/// 让“粘贴”按钮读到给定文本。真实 Clipboard.setData 在测试环境里
/// 不返回（会一直挂起），所以不直接用它。
void _mockClipboard(String text) {
  TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') {
          return {'text': text};
        }
        return null;
      });
}

void _unmockClipboard() {
  TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(SystemChannels.platform, null);
}

void main() {
  testWidgets('节点列表：按订阅分组，不同订阅的节点不混在一起', (tester) async {
    await _pumpPage(
      tester,
      NodesState(
        nodes: [
          _node(
            '香港-中转',
            NodeSource.relay,
            address: '203.0.113.11',
            subscriptionId: 'sub-a',
            subscriptionName: '订阅A',
          ),
          _node(
            '智利-直连',
            NodeSource.direct,
            address: '203.0.113.12',
            subscriptionId: 'sub-b',
            subscriptionName: '订阅B',
          ),
          _node(
            '日本-直连',
            NodeSource.direct,
            plain: true,
            address: '203.0.113.13',
            subscriptionId: 'sub-a',
            subscriptionName: '订阅A',
          ),
        ],
        status: NodesStatus.loaded,
      ),
    );
    // 组头显示订阅名，不再按 A 组/B 组（直连/中转）分。
    expect(find.text('订阅A（2）'), findsOneWidget);
    expect(find.text('订阅B（1）'), findsOneWidget);
    expect(find.text('A 组（2）'), findsNothing);
    expect(find.text('B 组（1）'), findsNothing);
    expect(find.text('中转节点'), findsNothing);
    expect(find.text('直连节点'), findsNothing);
    // 默认全部折叠：组头可见，节点行还没渲染出来。
    expect(find.text('香港-中转'), findsNothing);
    expect(find.text('智利-直连'), findsNothing);
    expect(find.text('共 3 个节点'), findsOneWidget);
    // 展开订阅A：只看到 A 的两个节点，B 的节点仍藏着。
    await _expandGroup(tester, '订阅A（2）');
    expect(find.text('香港-中转'), findsOneWidget);
    expect(find.text('日本-直连'), findsOneWidget);
    expect(find.text('智利-直连'), findsNothing);
    // 再展开订阅B：三个节点都可见。
    await _expandGroup(tester, '订阅B（1）');
    expect(find.text('智利-直连'), findsOneWidget);
    expect(find.text('未测速'), findsNWidgets(3));
    // 明文只在详情页里写，行上不再标角标。
    expect(find.text('明文'), findsNothing);
  });

  testWidgets('twin 四节点：同一订阅一组 4 个，不再分 A/B 组', (tester) async {
    await _pumpPage(
      tester,
      NodesState(
        nodes: [
          _node(
            '测试机-reality-443-A',
            NodeSource.direct,
            address: '203.0.113.21',
            subscriptionId: 'sub-main',
            subscriptionName: '主订阅',
          ),
          _node(
            '测试机-reality-443-B',
            NodeSource.relay,
            address: '203.0.113.22',
            subscriptionId: 'sub-main',
            subscriptionName: '主订阅',
          ),
          _node(
            '测试机-hy2-443-A',
            NodeSource.direct,
            address: '203.0.113.23',
            subscriptionId: 'sub-main',
            subscriptionName: '主订阅',
          ),
          _node(
            '测试机-hy2-443-B',
            NodeSource.relay,
            address: '203.0.113.24',
            subscriptionId: 'sub-main',
            subscriptionName: '主订阅',
          ),
        ],
        status: NodesStatus.loaded,
      ),
    );
    expect(find.text('主订阅（4）'), findsOneWidget);
    expect(find.text('A 组（2）'), findsNothing);
    expect(find.text('B 组（2）'), findsNothing);
    expect(find.text('直连节点（4）'), findsNothing);
  });

  testWidgets('分组默认折叠：点组头展开，再点收起', (tester) async {
    await _pumpPage(
      tester,
      NodesState(
        nodes: [
          _node(
            '智利-直连',
            NodeSource.direct,
            address: '203.0.113.31',
            subscriptionId: 'sub-a',
            subscriptionName: '订阅A',
          ),
        ],
        status: NodesStatus.loaded,
      ),
    );
    expect(find.text('订阅A（1）'), findsOneWidget);
    expect(find.text('智利-直连'), findsNothing);
    await _expandGroup(tester, '订阅A（1）');
    expect(find.text('智利-直连'), findsOneWidget);
    // 再点一次组头收起：节点行不渲染，组头还在。
    await _expandGroup(tester, '订阅A（1）');
    expect(find.text('智利-直连'), findsNothing);
    expect(find.text('订阅A（1）'), findsOneWidget);
  });

  testWidgets('手动添加的单节点自成一组，组头显示“手动添加”', (tester) async {
    await _pumpPage(
      tester,
      NodesState(
        nodes: [
          _node(
            '手动节点',
            NodeSource.direct,
            address: '203.0.113.41',
            subscriptionId: 'single_nodes',
            subscriptionName: '手动添加',
          ),
          _node(
            '智利-直连',
            NodeSource.direct,
            address: '203.0.113.42',
            subscriptionId: 'sub-a',
            subscriptionName: '订阅A',
          ),
        ],
        status: NodesStatus.loaded,
      ),
    );
    expect(find.text('手动添加（1）'), findsOneWidget);
    expect(find.text('订阅A（1）'), findsOneWidget);
    await _expandGroup(tester, '手动添加（1）');
    expect(find.text('手动节点'), findsOneWidget);
    expect(find.text('智利-直连'), findsNothing);
  });

  testWidgets('订阅名缺失时组头回落订阅 id；两者都没有时显示“未分组”', (tester) async {
    await _pumpPage(
      tester,
      NodesState(
        nodes: [
          _node(
            '无名订阅节点',
            NodeSource.direct,
            address: '203.0.113.51',
            subscriptionId: 'sub-no-name',
          ),
          _node('老数据节点', NodeSource.direct, address: '203.0.113.52'),
        ],
        status: NodesStatus.loaded,
      ),
    );
    expect(find.text('sub-no-name（1）'), findsOneWidget);
    expect(find.text('未分组（1）'), findsOneWidget);
  });

  testWidgets('节点行左侧圆圈放协议简称：VLESS 显示 VL，Hysteria2 显示 HY2', (tester) async {
    await _pumpPage(
      tester,
      NodesState(
        nodes: [
          _node(
            '测试机-reality-443-B',
            NodeSource.relay,
            address: 'cp.jiankong.cf',
          ),
          _node(
            '测试机-hy2-443-A',
            NodeSource.direct,
            protocol: NodeProtocol.hysteria2,
          ),
        ],
        status: NodesStatus.loaded,
      ),
    );
    // 默认折叠，先展开分组再看行。
    await _expandGroup(tester, '未分组（2）');
    expect(find.text('VL'), findsOneWidget);
    expect(find.text('HY2'), findsOneWidget);
    // 没有旗标也没有 globe 图标（国旗显示已去掉）。
    expect(find.text('🇭🇰'), findsNothing);
  });

  testWidgets('协议全名与地址行不在卡片上：简称在圆圈，全名只在详情页', (tester) async {
    await _pumpPage(
      tester,
      NodesState(
        nodes: [
          _node(
            '测试机-hy2-443-A',
            NodeSource.direct,
            protocol: NodeProtocol.hysteria2,
          ),
        ],
        status: NodesStatus.loaded,
      ),
    );
    // 默认折叠，先展开分组再看行。
    await _expandGroup(tester, '未分组（1）');
    // 圆圈里是简称 HY2，卡片上不再有协议全名与地址行。
    expect(find.text('HY2'), findsOneWidget);
    expect(find.text('Hysteria2'), findsNothing);
    expect(find.text('203.0.113.10:443 · Hysteria2'), findsNothing);
    expect(find.text('203.0.113.10:443'), findsNothing);
  });

  testWidgets('解析失败 N 个：显示提示横条，其余节点正常列出', (tester) async {
    await _pumpPage(
      tester,
      NodesState(
        nodes: [_node('智利-直连', NodeSource.direct)],
        failedCount: 2,
        status: NodesStatus.loaded,
      ),
    );
    expect(find.textContaining('解析失败 2 个节点'), findsOneWidget);
    // 默认折叠，先展开分组再看行。
    await _expandGroup(tester, '未分组（1）');
    expect(find.text('智利-直连'), findsOneWidget);
  });

  testWidgets('搜索框按名字过滤', (tester) async {
    await _pumpPage(
      tester,
      NodesState(
        nodes: [
          _node('香港-中转', NodeSource.relay),
          _node('智利-直连', NodeSource.direct),
        ],
        status: NodesStatus.loaded,
      ),
    );
    // 0.1.69：搜索默认收起，点右上角搜索图标展开后再输入。
    await tester.tap(find.byTooltip('搜索节点'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '香港');
    await tester.pumpAndSettle();
    // 搜索后组头只剩 1 个（默认折叠，先展开再看行）。
    expect(find.text('未分组（1）'), findsOneWidget);
    await _expandGroup(tester, '未分组（1）');
    expect(find.text('香港-中转'), findsOneWidget);
    expect(find.text('智利-直连'), findsNothing);
  });

  testWidgets('未绑定：显示粘贴订阅/节点链接入口与扫码入口', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await _pumpPage(tester, const NodesState(status: NodesStatus.initial));
    expect(find.text('粘贴订阅链接或单条节点链接'), findsOneWidget);
    expect(find.text('添加'), findsOneWidget);
    expect(find.text('扫码添加'), findsOneWidget);
    expect(find.text('绑定订阅后这里会列出节点'), findsOneWidget);
  });

  testWidgets('失败：显示原因与重新拉取按钮', (tester) async {
    await _pumpPage(
      tester,
      const NodesState(
        status: NodesStatus.error,
        errorMessage: '订阅链接已失效，请重新导入最新链接，或联系管理员在面板里轮换一次',
      ),
    );
    expect(find.text('订阅链接已失效，请重新导入最新链接，或联系管理员在面板里轮换一次'), findsOneWidget);
    expect(find.text('重新拉取'), findsOneWidget);
  });

  testWidgets('一键测速与自动选择按钮可用，点了调对应方法', (tester) async {
    final stub = await _pumpPage(
      tester,
      NodesState(
        nodes: [_node('智利-直连', NodeSource.direct)],
        status: NodesStatus.loaded,
      ),
    );
    await tester.tap(find.text('一键测速'));
    await tester.pumpAndSettle();
    expect(stub.calls, contains('test'));
    await tester.tap(find.text('自动选择').first);
    await tester.pumpAndSettle();
    expect(stub.calls, contains('auto'));
    // 顶部是全局：组 key 传 null。
    expect(stub.lastAutoSelectGroupKey, isNull);
  });

  testWidgets('组头“自动选择”：点后调 autoSelect 并传该组 key', (tester) async {
    final stub = await _pumpPage(
      tester,
      NodesState(
        nodes: [_node('智利-直连', NodeSource.direct)],
        status: NodesStatus.loaded,
      ),
    );
    // 组头一直可见（折叠时也显示），不用先展开。
    await tester.tap(find.text('自动选择').last);
    await tester.pumpAndSettle();
    expect(stub.calls, contains('auto'));
    // 该节点没订阅 id/名，分组键是 ''。
    expect(stub.lastAutoSelectGroupKey, '');
  });

  testWidgets('测速结果：测到的延迟数字本身是绿色，失败的只显示红色圆点', (tester) async {
    final fast = _node('智利-直连', NodeSource.direct)
      ..latencyMs = 86
      ..latencyAt = DateTime.now();
    final bad = _node('坏节点-直连', NodeSource.direct)
      ..latencyFailed = true
      ..latencyFailureReason = '超时不可达';
    await _pumpPage(
      tester,
      NodesState(nodes: [fast, bad], status: NodesStatus.loaded),
    );
    // 默认折叠，先展开分组再看行。
    await _expandGroup(tester, '未分组（2）');
    // 通了：延迟数字本身用绿色（白天 #157347），不再是灰字。
    final okText = tester.widget<Text>(find.text('86ms'));
    expect(okText.style?.color, const Color(0xFF157347));
    // 不通：不再写“测速失败”四个字，只显示一个红色圆点。
    expect(find.text('测速失败'), findsNothing);
    final errorColor = Theme.of(tester.element(find.text('86ms')))
        .colorScheme
        .error;
    final redDot = find.byWidgetPredicate(
      (w) =>
          w is Container &&
          w.decoration is BoxDecoration &&
          (w.decoration as BoxDecoration).shape == BoxShape.circle &&
          (w.decoration as BoxDecoration).color == errorColor,
    );
    expect(redDot, findsOneWidget);
    // 失败原因仍在 tooltip 与长按说明里。
    expect(find.byTooltip('测速失败：超时不可达，点一下重测'), findsOneWidget);
    expect(find.text('未测速'), findsNothing);
  });

  testWidgets('测速结果（夜晚主题）：延迟数字用夜晚可读的浅绿', (tester) async {
    final fast = _node('智利-直连', NodeSource.direct)
      ..latencyMs = 86
      ..latencyAt = DateTime.now();
    await _pumpPage(
      tester,
      NodesState(nodes: [fast], status: NodesStatus.loaded),
      theme: AppThemes.night.themeData,
    );
    // 默认折叠，先展开分组再看行。
    await _expandGroup(tester, '未分组（1）');
    final okText = tester.widget<Text>(find.text('86ms'));
    expect(okText.style?.color, const Color(0xFF4ADE80));
  });

  testWidgets('过期灰显（0.1.25）：40 分钟前的延迟灰字，tooltip 写多久前测的', (tester) async {
    final stale = _node('智利-直连', NodeSource.direct)
      ..latencyMs = 86
      ..latencyAt = DateTime.now().subtract(const Duration(minutes: 40));
    final fresh = _node('日本-直连', NodeSource.direct)
      ..latencyMs = 120
      ..latencyAt = DateTime.now();
    await _pumpPage(
      tester,
      NodesState(nodes: [stale, fresh], status: NodesStatus.loaded),
    );
    await _expandGroup(tester, '未分组（2）');
    // 过期的灰字（次要文字色），不是绿色。
    final staleText = tester.widget<Text>(find.text('86ms'));
    expect(
      staleText.style?.color,
      appThemeTokensOf(tester.element(find.text('86ms'))).secondaryText,
    );
    // 新鲜的还是绿色。
    final freshText = tester.widget<Text>(find.text('120ms'));
    expect(freshText.style?.color, const Color(0xFF157347));
    // tooltip 写明多久前测的、已过期。
    expect(find.byTooltip('40分钟前测的延迟（已过期），点一下重测'), findsOneWidget);
  });

  testWidgets('选中节点不挪位置：只变选中态，顺序保持原样，不再写“使用中”', (tester) async {
    await _pumpPage(
      tester,
      NodesState(
        nodes: [
          _node('日本-直连', NodeSource.direct, address: '203.0.113.61'),
          _node('智利-直连', NodeSource.direct, address: '203.0.113.62'),
        ],
        status: NodesStatus.loaded,
        selectedNodeName: '智利-直连',
      ),
    );
    // 选中态只看边框＋背景，不再写“使用中”三个字。
    expect(find.text('使用中'), findsNothing);
    // 默认折叠，先展开分组再看顺序。
    await _expandGroup(tester, '未分组（2）');
    // 列表顺序保持原样：日本仍在智利前面，选中不置顶、不重排。
    final texts = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data ?? '')
        .toList();
    expect(texts.indexOf('日本-直连') < texts.indexOf('智利-直连'), isTrue);
  });

  testWidgets('节点行：只有名称一行，超长名硬截断、不折行、不加省略号（0.1.61）', (tester) async {
    const longName = '美国01-reality-443-这是一个很长很长的节点名字';
    await _pumpPage(
      tester,
      NodesState(
        nodes: [_node(longName, NodeSource.direct)],
        status: NodesStatus.loaded,
      ),
    );
    // 默认折叠，先展开分组再看行。
    await _expandGroup(tester, '未分组（1）');
    final nameText = tester.widget<Text>(find.text(longName));
    expect(nameText.maxLines, 1);
    // 0.1.61 纠正：截断到哪就是哪，不加省略号（省略号本身也占空间）。
    expect(nameText.overflow, TextOverflow.clip);
    // 行里没有地址文本，也没有“使用中”。
    expect(find.textContaining('203.0.113.10'), findsNothing);
    expect(find.text('使用中'), findsNothing);
    // 0.1.61：行尾铅笔已去掉，编辑走长按菜单。
    expect(find.byTooltip('查看详情与编辑'), findsNothing);
  });

  testWidgets('选中行有边框与背景色，未选中行没有', (tester) async {
    await _pumpPage(
      tester,
      NodesState(
        nodes: [
          _node('智利-直连', NodeSource.direct),
          _node('日本-直连', NodeSource.direct),
        ],
        status: NodesStatus.loaded,
        selectedNodeName: '智利-直连',
      ),
    );
    // 默认折叠，先展开分组再看行。
    await _expandGroup(tester, '未分组（2）');
    final context = tester.element(find.text('智利-直连'));
    final primary = Theme.of(context).colorScheme.primary;
    bool hasSelectedBorder(Widget widget) {
      if (widget is AnimatedContainer) {
        final decoration = widget.decoration;
        if (decoration is BoxDecoration) {
          final border = decoration.border;
          if (border is Border) {
            return border.top.color == primary &&
                decoration.color == primary.withValues(alpha: 0.08);
          }
        }
      }
      return false;
    }

    expect(find.byWidgetPredicate(hasSelectedBorder), findsOneWidget);
  });

  testWidgets('长按菜单（0.1.61）：长按出菜单，标题是完整节点名，四项都在，不选中节点', (tester) async {
    final stub = await _pumpPage(
      tester,
      NodesState(
        nodes: [
          _node('智利-直连', NodeSource.direct),
          _node('日本-直连', NodeSource.direct),
        ],
        status: NodesStatus.loaded,
        selectedNodeName: '日本-直连',
      ),
    );
    // 默认折叠，先展开分组再长按。
    await _expandGroup(tester, '未分组（2）');
    // 长按没选中的那一行：菜单出来，选中态不许动（锁死：长按过程
    // 中不触发选择，松开后只出菜单、节点保持原选中不变）。
    await tester.longPress(find.text('智利-直连'));
    await tester.pumpAndSettle();
    // 标题栏是完整节点名（行里一个、菜单标题栏里一个，共两个）。
    expect(find.text('智利-直连'), findsNWidgets(2));
    expect(find.text('编辑'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('node-menu-speed')),
      findsOneWidget,
    );
    expect(find.text('删除'), findsOneWidget);
    expect(find.text('复制链接'), findsOneWidget);
    expect(stub.calls, isNot(contains('select:智利-直连')));
    // 选中态还是日本-直连（桩的 selectNode 只记调用不改状态，
    // 这里锁的是“没调 select”——状态没变是它的直接后果）。
    expect(stub.calls.where((c) => c.startsWith('select:')), isEmpty);
  });

  testWidgets('右键菜单（0.1.61）：右键出菜单，同样不选中节点', (tester) async {
    final stub = await _pumpPage(
      tester,
      NodesState(
        nodes: [_node('智利-直连', NodeSource.direct)],
        status: NodesStatus.loaded,
      ),
    );
    await _expandGroup(tester, '未分组（1）');
    await tester.tap(
      find.text('智利-直连'),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    expect(find.text('编辑'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('node-menu-speed')),
      findsOneWidget,
    );
    expect(stub.calls.where((c) => c.startsWith('select:')), isEmpty);
  });

  testWidgets('长按菜单“编辑”：进详情页，不选中节点（0.1.61，取代铅笔）', (tester) async {
    final stub = await _pumpPage(
      tester,
      NodesState(
        nodes: [_node('智利-直连', NodeSource.direct)],
        status: NodesStatus.loaded,
      ),
    );
    await _expandGroup(tester, '未分组（1）');
    await tester.longPress(find.text('智利-直连'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('node-menu-edit')));
    await tester.pumpAndSettle();
    expect(find.text('设为当前节点'), findsOneWidget);
    expect(stub.calls, isNot(contains('select:智利-直连')));
  });

  testWidgets('长按菜单“测速”：只测这一个节点，不选中（0.1.61）', (tester) async {
    final stub = await _pumpPage(
      tester,
      NodesState(
        nodes: [_node('智利-直连', NodeSource.direct)],
        status: NodesStatus.loaded,
      ),
    );
    await _expandGroup(tester, '未分组（1）');
    await tester.longPress(find.text('智利-直连'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('node-menu-speed')));
    await tester.pumpAndSettle();
    expect(stub.calls, contains('speed:智利-直连'));
    expect(stub.calls, isNot(contains('select:智利-直连')));
  });

  testWidgets('长按菜单“复制链接”：拼好的链接进剪贴板（0.1.61）', (tester) async {
    String? clipboardText;
    TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboardText = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    try {
      await _pumpPage(
        tester,
        NodesState(
          nodes: [_node('智利-直连', NodeSource.direct)],
          status: NodesStatus.loaded,
        ),
      );
      await _expandGroup(tester, '未分组（1）');
      await tester.longPress(find.text('智利-直连'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('node-menu-copy')));
      await tester.pumpAndSettle();
      expect(clipboardText, startsWith('vless://'));
      // 名字在链接 # 后面是百分号编码的（中文），直接比对不到原名；
      // 解析回来再比对（与 node_link_builder_test 的往返口径一致）。
      final back = parseNodeLink(clipboardText!);
      expect(back, isNotNull);
      expect(back!.name, '智利-直连');
      expect(back.protocol, NodeProtocol.vless);
      expect(find.text('已复制'), findsOneWidget);
    } finally {
      _unmockClipboard();
    }
  });

  testWidgets('长按菜单“删除”：订阅节点不能单独删，只提示不调删除（0.1.61）', (tester) async {
    final stub = await _pumpPage(
      tester,
      NodesState(
        nodes: [_node('智利-直连', NodeSource.direct)],
        status: NodesStatus.loaded,
      ),
    );
    await _expandGroup(tester, '未分组（1）');
    await tester.longPress(find.text('智利-直连'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('node-menu-delete')));
    await tester.pumpAndSettle();
    expect(stub.calls.where((c) => c.startsWith('delete:')), isEmpty);
    expect(find.text('订阅里的节点不能单独删除，删订阅请去订阅页操作'), findsOneWidget);
  });

  testWidgets('长按菜单“删除”：单节点二次确认后删除（0.1.61）', (tester) async {
    final stub = await _pumpPage(
      tester,
      NodesState(
        nodes: [
          _node(
            '手动节点-A',
            NodeSource.direct,
            subscriptionId: 'single_nodes',
            subscriptionName: '手动添加',
          ),
        ],
        status: NodesStatus.loaded,
      ),
    );
    await _expandGroup(tester, '手动添加（1）');
    await tester.longPress(find.text('手动节点-A'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('node-menu-delete')));
    await tester.pumpAndSettle();
    // 二次确认：先弹“删除这个节点？”。
    expect(find.text('删除这个节点？'), findsOneWidget);
    expect(stub.calls.where((c) => c.startsWith('delete:')), isEmpty);
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();
    expect(stub.calls, contains('delete:手动节点-A'));
    expect(find.text('已删除「手动节点-A」'), findsOneWidget);
  });

  testWidgets('测速中：一键测速按钮变“取消 x/y”且可用，点了取消测速', (tester) async {
    final stub = await _pumpPage(
      tester,
      NodesState(
        nodes: [_node('智利-直连', NodeSource.direct)],
        status: NodesStatus.loaded,
        testingSpeed: true,
        speedTestedCount: 1,
        speedTestTotal: 3,
      ),
    );
    expect(find.text('取消 1/3'), findsOneWidget);
    final cancelButton = tester.widget<OutlinedButton>(
      find.ancestor(
        of: find.text('取消 1/3'),
        matching: find.byType(OutlinedButton),
      ),
    );
    expect(cancelButton.onPressed, isNotNull);
    await tester.tap(find.text('取消 1/3'));
    await tester.pumpAndSettle();
    expect(stub.calls, contains('cancel'));
  });

  testWidgets('选择原因与测速失败原因常驻显示', (tester) async {
    await _pumpPage(
      tester,
      NodesState(
        nodes: [_node('智利-直连', NodeSource.direct)],
        status: NodesStatus.loaded,
        speedTestError: '核心未启动，先在首页打开开关再测速',
        selectionReason: '已选 智利-直连：延迟最低 86ms（共测 1 个，0 个失败）',
      ),
    );
    expect(find.text('核心未启动，先在首页打开开关再测速'), findsOneWidget);
    expect(find.textContaining('已选 智利-直连'), findsOneWidget);
  });

  testWidgets('直连测速后横幅写直连延迟、讲清开开关后再测为代理延迟', (tester) async {
    final node = _node('智利-直连', NodeSource.direct)
      ..latencyMs = 64
      ..latencyKind = LatencyKind.direct
      ..latencyAt = DateTime.now();
    await _pumpPage(
      tester,
      NodesState(
        nodes: [node],
        status: NodesStatus.loaded,
        speedTestAt: DateTime.now(),
        speedTestKind: LatencyKind.direct,
      ),
    );
    expect(find.textContaining('直连延迟'), findsOneWidget);
    expect(find.textContaining('开开关后再测为代理延迟'), findsOneWidget);
    // 直连那轮的横幅不写“代理延迟（走核心的真实端到端拨测）”那句。
    expect(find.textContaining('走核心的真实端到端拨测'), findsNothing);
  });

  testWidgets('代理测速后横幅写代理延迟', (tester) async {
    final node = _node('智利-直连', NodeSource.direct)
      ..latencyMs = 86
      ..latencyKind = LatencyKind.proxy
      ..latencyAt = DateTime.now();
    await _pumpPage(
      tester,
      NodesState(
        nodes: [node],
        status: NodesStatus.loaded,
        speedTestAt: DateTime.now(),
        speedTestKind: LatencyKind.proxy,
      ),
    );
    expect(find.textContaining('代理延迟'), findsOneWidget);
    expect(find.textContaining('直连延迟'), findsNothing);
  });

  testWidgets('没测过时横幅讲清两种口径', (tester) async {
    await _pumpPage(
      tester,
      NodesState(
        nodes: [_node('智利-直连', NodeSource.direct)],
        status: NodesStatus.loaded,
      ),
    );
    expect(find.textContaining('移动端走直连拨测'), findsOneWidget);
    expect(find.textContaining('直连延迟，仅供参考'), findsOneWidget);
  });

  testWidgets('点一行选中该节点', (tester) async {
    final stub = await _pumpPage(
      tester,
      NodesState(
        nodes: [
          _node('智利-直连', NodeSource.direct),
          _node('日本-直连', NodeSource.direct),
        ],
        status: NodesStatus.loaded,
      ),
    );
    // 默认折叠，先展开分组再点行。
    await _expandGroup(tester, '未分组（2）');
    await tester.tap(find.text('日本-直连'));
    await tester.pumpAndSettle();
    expect(stub.calls, contains('select:日本-直连'));
  });

  group('粘贴按钮', () {
    const primaryLink =
        'https://example.com/x9f2/sub_0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

    // 测试里伪造剪贴板：这台机器上的 flutter_tester 不响应真实剪贴板
    // 通道（Clipboard.setData 会一直挂起），所以用 mock 通道返回值；
    // 正式代码走的仍是 Clipboard.getData，不改。
    setUp(() => addTearDown(_unmockClipboard));

    testWidgets('未绑定：点“粘贴”把剪贴板内容（去首尾空白）填进输入框', (tester) async {
      _mockClipboard('  $primaryLink\n');
      await _pumpPage(tester, const NodesState(status: NodesStatus.initial));
      expect(find.text('粘贴'), findsOneWidget);
      await tester.tap(find.text('粘贴'));
      await tester.pumpAndSettle();
      // 0.1.69：搜索默认收起，页上只剩粘贴框一个 TextField（以前搜索框
      // 占 index 0、粘贴框是 at(1)）；按 hint 找粘贴框，不依赖下标。
      final field = tester.widget<TextField>(
        find.byWidgetPredicate(
          (w) =>
              w is TextField &&
              w.decoration?.hintText == '粘贴订阅链接或单条节点链接',
        ),
      );
      expect(field.controller?.text, primaryLink);
      expect(field.keyboardType, TextInputType.url);
    });

    testWidgets('未绑定：粘贴后点“添加”走 handleContent（绑定主订阅）', (tester) async {
      _mockClipboard(primaryLink);
      final stub = await _pumpPage(
        tester,
        const NodesState(status: NodesStatus.initial),
      );
      await tester.tap(find.text('粘贴'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加'));
      await tester.pumpAndSettle();
      expect(stub.calls, contains('bind:$primaryLink'));
      expect(find.text('已绑定订阅'), findsOneWidget);
    });

    testWidgets('失败态：粘贴框独立，点“粘贴”填入后点“添加”走失败态的框', (tester) async {
      _mockClipboard(primaryLink);
      final stub = await _pumpPage(
        tester,
        const NodesState(
          status: NodesStatus.error,
          errorMessage: '订阅链接已失效，请重新导入最新链接，或联系管理员在面板里轮换一次',
        ),
      );
      await tester.tap(find.text('粘贴'));
      await tester.pumpAndSettle();
      // 0.1.69：搜索默认收起，页上只剩粘贴框一个 TextField；按 hint 找。
      final field = tester.widget<TextField>(
        find.byWidgetPredicate(
          (w) =>
              w is TextField &&
              w.decoration?.hintText == '粘贴订阅链接或单条节点链接',
        ),
      );
      expect(field.controller?.text, primaryLink);
      await tester.tap(find.text('添加'));
      await tester.pumpAndSettle();
      expect(stub.calls, contains('bind:$primaryLink'));
    });

    testWidgets('添加节点弹窗：点“粘贴”把剪贴板内容填进弹窗输入框', (tester) async {
      const nodeLink =
          'vless://11111111-2222-3333-4444-555555555555@203.0.113.1:443'
          '?encryption=none&security=reality'
          '&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
          '&sid=abcdef01&sni=www.microsoft.com&fp=chrome&type=tcp'
          '&flow=xtls-rprx-vision#测试机-reality-443-A';
      _mockClipboard(nodeLink);
      await _pumpPage(
        tester,
        NodesState(
          nodes: [_node('智利-直连', NodeSource.direct)],
          status: NodesStatus.loaded,
        ),
      );
      await tester.tap(find.text('添加节点'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('粘贴'));
      await tester.pumpAndSettle();
      final field = tester.widget<TextField>(find.byType(TextField).last);
      expect(field.controller?.text, nodeLink);
    });

    // 0.1.15：节点页组头“测速”按钮（照抄首页节点弹窗组头的做法）。
    group('组头测速', () {
      /// 两组：订阅 A（2 个节点）＋订阅 B（1 个节点）。
      NodesState twoGroupsState() => NodesState(
        nodes: [
          _node(
            'A1',
            NodeSource.direct,
            subscriptionId: 'sub-a',
            subscriptionName: '订阅A',
          ),
          _node(
            'A2',
            NodeSource.direct,
            subscriptionId: 'sub-a',
            subscriptionName: '订阅A',
          ),
          _node(
            'B1',
            NodeSource.direct,
            subscriptionId: 'sub-b',
            subscriptionName: '订阅B',
          ),
        ],
        status: NodesStatus.loaded,
      );

      testWidgets('组头有“测速”按钮：每组一个，点后只测该组', (tester) async {
        final stub = await _pumpPage(tester, twoGroupsState());
        expect(find.text('测速'), findsNWidgets(2));

        // 点第一组（订阅 A）的“测速”：只调该组，另一组不动。
        await tester.tap(find.text('测速').first);
        await tester.pumpAndSettle();
        expect(stub.testGroupCalls, 1);
        expect(stub.lastGroupKey, 'sub-a');
        expect(stub.lastGroupNodes.map((n) => n.name), ['A1', 'A2']);

        // A 组节点出了延迟，B 组还是“未测速”。
        await _expandGroup(tester, '订阅A（2）');
        expect(find.text('77ms'), findsNWidgets(2));
        await _expandGroup(tester, '订阅B（1）');
        expect(find.text('未测速'), findsOneWidget);
      });

      testWidgets('点组头“测速”不触发展开/收起', (tester) async {
        final stub = await _pumpPage(tester, twoGroupsState());
        await tester.tap(find.text('测速').first);
        await tester.pumpAndSettle();
        expect(stub.testGroupCalls, 1);
        // 两组都还是折叠的：节点行没渲染出来。
        expect(find.text('A1'), findsNothing);
        expect(find.text('B1'), findsNothing);
      });

      testWidgets('组测速进行中：该组按钮变“测速中…”，另一组按钮禁用', (tester) async {
        final stub = await _pumpPage(tester, twoGroupsState());
        stub.testGroupGate = Completer<bool>();
        await tester.tap(find.text('测速').first);
        await tester.pump();
        await tester.pump();
        expect(find.text('测速中…'), findsOneWidget);
        // 剩下那个“测速”是 B 组的（已禁用）：再点不重复测。
        expect(find.text('测速'), findsOneWidget);
        await tester.tap(find.text('测速'));
        await tester.pump();
        expect(stub.testGroupCalls, 1);

        stub.testGroupGate!.complete(true);
        await tester.pumpAndSettle();
        expect(find.text('测速'), findsNWidgets(2));
        expect(find.text('测速中…'), findsNothing);
      });

      testWidgets('一键测速进行中时组头“测速”禁用，不重复测', (tester) async {
        final state = twoGroupsState();
        final stub = await _pumpPage(
          tester,
          state.copyWith(testingSpeed: true),
        );
        await tester.tap(find.text('测速').first);
        await tester.pump();
        expect(stub.testGroupCalls, 0);
        // 点禁用的“测速”不会重复测，但手势会落到外层 InkWell 上把
        // 组展开（与首页节点弹窗组头同一做法：按钮在 InkWell 里，
        // 禁用时不吃手势）；行入场动画的延时要跑完，末尾 pumpAndSettle
        // 清掉，否则测试框架报 Timer 挂起。
        expect(find.text('A1'), findsOneWidget);
        await tester.pumpAndSettle();
      });
    });

    // 0.1.23：节点页组头“更新”按钮（照抄组头测速的模式）。
    group('组头更新', () {
      /// 四组：订阅 A（2 个节点）＋订阅 B（1 个节点）＋手动单节点组
      /// （1 个节点）＋未分组（1 个节点，无订阅信息）。
      NodesState fourGroupsState() => NodesState(
        nodes: [
          _node(
            'A1',
            NodeSource.direct,
            subscriptionId: 'sub-a',
            subscriptionName: '订阅A',
          ),
          _node(
            'A2',
            NodeSource.direct,
            subscriptionId: 'sub-a',
            subscriptionName: '订阅A',
          ),
          _node(
            'B1',
            NodeSource.direct,
            subscriptionId: 'sub-b',
            subscriptionName: '订阅B',
          ),
          _node(
            '手1',
            NodeSource.direct,
            subscriptionId: 'single_nodes',
            subscriptionName: '手动添加',
          ),
          _node('散1', NodeSource.direct),
        ],
        status: NodesStatus.loaded,
      );

      testWidgets('组头有“更新”按钮：只有订阅组有，点后只刷该组', (tester) async {
        final stub = await _pumpPage(tester, fourGroupsState());
        // 四组里只有两个订阅组有“更新”，手动单节点组与未分组组没有。
        expect(find.text('更新'), findsNWidgets(2));

        await tester.tap(find.text('更新').first);
        await tester.pumpAndSettle();
        expect(stub.refreshSubCalls, 1);
        expect(stub.lastRefreshId, 'sub-a');
      });

      testWidgets('点组头“更新”不触发展开/收起', (tester) async {
        final stub = await _pumpPage(tester, fourGroupsState());
        await tester.tap(find.text('更新').first);
        await tester.pumpAndSettle();
        expect(stub.refreshSubCalls, 1);
        // 四组都还是折叠的：节点行没渲染出来。
        expect(find.text('A1'), findsNothing);
        expect(find.text('B1'), findsNothing);
        expect(find.text('手1'), findsNothing);
        expect(find.text('散1'), findsNothing);
      });

      testWidgets('更新进行中：该组按钮变“更新中…”、该组“测速”禁用', (tester) async {
        final stub = await _pumpPage(tester, fourGroupsState());
        stub.refreshSubGate = Completer<bool>();
        await tester.tap(find.text('更新').first);
        await tester.pump();
        await tester.pump();
        expect(find.text('更新中…'), findsOneWidget);
        // A 组正在更新，它的“测速”已禁用：再点不重复测。
        await tester.tap(find.text('测速').first);
        await tester.pump();
        expect(stub.testGroupCalls, 0);
        // 另一组（B 组）的“更新”不受影响，仍可点。
        await tester.tap(find.text('更新').first);
        await tester.pump();
        expect(stub.refreshSubCalls, 2);
        expect(stub.lastRefreshId, 'sub-b');

        stub.refreshSubGate!.complete(true);
        await tester.pumpAndSettle();
        expect(find.text('更新'), findsNWidgets(2));
        expect(find.text('更新中…'), findsNothing);
      });

      testWidgets('测速中时组头“更新”禁用，不重复刷', (tester) async {
        final state = fourGroupsState();
        final stub = await _pumpPage(
          tester,
          state.copyWith(testingSpeed: true),
        );
        await tester.tap(find.text('更新').first);
        await tester.pump();
        expect(stub.refreshSubCalls, 0);
        // 点禁用的“更新”不会重复刷，但手势会落到外层 InkWell 上把
        // 组展开（与组头“测速”同一做法）；行入场动画的延时要跑完，
        // 末尾 pumpAndSettle 清掉，否则测试框架报 Timer 挂起。
        expect(find.text('A1'), findsOneWidget);
        await tester.pumpAndSettle();
      });

      testWidgets('更新失败弹 SnackBar 提示', (tester) async {
        final stub = await _pumpPage(tester, fourGroupsState());
        stub.refreshSubResult = false;
        await tester.tap(find.text('更新').first);
        await tester.pumpAndSettle();
        expect(stub.refreshSubCalls, 1);
        expect(find.text('「订阅A」刷新失败，原因见列表'), findsOneWidget);
      });
    });
  });
}
