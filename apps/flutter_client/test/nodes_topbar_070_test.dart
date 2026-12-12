// 0.1.70 节点页顶部两项：
// 1. 一键测速／自动选择改小，与搜索图标同一行（按钮在图标左边），
//    原来按钮行占的高度还给节点列表（窄屏收起时无栏底、展开栏底 88）。
// 2. 测试信息段（测速口径/上次测速那段）平时不显示、不占高度；
//    测速时显示，测完 6 秒后顺滑收起；6 秒内重测保持显示、计时重置。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zhexuexi_client/core/app_theme.dart';
import 'package:zhexuexi_client/core/node_model.dart';
import 'package:zhexuexi_client/features/nodes/nodes_page.dart';
import 'package:zhexuexi_client/services/nodes_notifier.dart';

class _StubNodesNotifier extends NodesNotifier {
  _StubNodesNotifier(this._state);

  final NodesState _state;

  @override
  NodesState build() => _state;

  @override
  Future<void> refresh() async {}

  void setTesting(bool testing) {
    state = state.copyWith(
      testingSpeed: testing,
      speedTestedCount: testing ? 1 : 3,
      speedTestTotal: 3,
    );
  }
}

Node _node(int i) => Node(
  name: '订阅A-节点$i',
  protocol: NodeProtocol.vless,
  address: '203.0.113.10',
  port: 443,
  source: NodeSource.direct,
  uuidOrPassword: '11111111-2222-3333-4444-555555555555',
  tls: true,
  subscriptionId: 'sub-a',
  subscriptionName: '订阅A',
);

NodesState _state({bool testing = false}) => NodesState(
  nodes: [_node(1), _node(2), _node(3)],
  status: NodesStatus.loaded,
  testingSpeed: testing,
  speedTestedCount: testing ? 1 : 0,
  speedTestTotal: testing ? 3 : 0,
);

Future<_StubNodesNotifier> _pump(
  WidgetTester tester,
  NodesState state, {
  Size size = const Size(390, 844),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final stub = _StubNodesNotifier(state);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [nodesProvider.overrideWith(() => stub)],
      child: MaterialApp(
        theme: AppThemes.night.themeData,
        home: const Scaffold(body: NodesPage(appName: '哲学系')),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return stub;
}

double _hintHeight(WidgetTester tester) {
  // 测试信息段的动画容器（高度随显示/隐藏动画走，隐藏时为 0）。
  return tester.getSize(find.byType(TweenAnimationBuilder<double>, skipOffstage: false)).height;
}

void main() {
  testWidgets('窄屏：小按钮与搜索图标同一行，收起无栏底、展开栏底 88', (tester) async {
    await _pump(tester, _state());
    expect(tester.takeException(), isNull);
    final speed = tester.getCenter(find.text('一键测速'));
    final auto = tester.getCenter(find.text('自动选择').first);
    final search = tester.getCenter(find.byTooltip('搜索节点'));
    // 同一行：三者中心 y 一致；顺序：一键测速 < 自动选择 < 搜索图标。
    expect(speed.dy, closeTo(search.dy, 2));
    expect(auto.dy, closeTo(search.dy, 2));
    expect(speed.dx, lessThan(auto.dx));
    expect(auto.dx, lessThan(search.dx));
    // 改小：按钮高不超过 36（原来整行 48 触摸目标）。
    final button = find.ancestor(
      of: find.text('一键测速'),
      matching: find.byType(OutlinedButton),
    );
    expect(tester.getSize(button).height, lessThanOrEqualTo(36));
    // 标题还在，不被挤掉。
    expect(find.text('哲学系'), findsOneWidget);
    // 收起：无栏底，高度还给列表。
    final bar = tester.widget<SliverAppBar>(find.byType(SliverAppBar));
    expect(bar.bottom, isNull);
    // 展开：栏底只剩搜索框 88，搜索框顶仍在 72，按钮仍与叉图标同行。
    await tester.tap(find.byTooltip('搜索节点'));
    await tester.pumpAndSettle();
    final bottom = find.ancestor(
      of: find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '搜索节点',
      ),
      matching: find.byType(PreferredSize),
    );
    expect(tester.widget<PreferredSize>(bottom).preferredSize.height, 88);
    final speed2 = tester.getCenter(find.text('一键测速'));
    final close = tester.getCenter(find.byTooltip('关闭搜索'));
    expect(speed2.dy, closeTo(close.dy, 2));
    expect(speed2.dx, lessThan(close.dx));
  });

  testWidgets('宽屏：小按钮与搜索图标同一行排在右上角', (tester) async {
    await _pump(tester, _state(), size: const Size(1024, 768));
    expect(tester.takeException(), isNull);
    final speed = tester.getCenter(find.text('一键测速'));
    final auto = tester.getCenter(find.text('自动选择').first);
    final search = tester.getCenter(find.byTooltip('搜索节点'));
    expect(speed.dy, closeTo(search.dy, 2));
    expect(auto.dy, closeTo(search.dy, 2));
    expect(speed.dx, lessThan(auto.dx));
    expect(auto.dx, lessThan(search.dx));
    expect(search.dx, greaterThan(900));
  });

  testWidgets('测试信息段：平时隐藏不占高，测时显示，测完 6 秒后收起', (tester) async {
    final stub = await _pump(tester, _state());
    expect(_hintHeight(tester), 0);
    // 开始测速：顺滑展开。
    stub.setTesting(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(_hintHeight(tester), greaterThan(40));
    // 测完：留 6 秒。
    stub.setTesting(false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 5500));
    await tester.pump(const Duration(milliseconds: 400));
    expect(_hintHeight(tester), greaterThan(40));
    // 过 6 秒：顺滑收起回 0。
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 400));
    expect(_hintHeight(tester), 0);
  });

  testWidgets('测试信息段：6 秒内重测保持显示、计时重置', (tester) async {
    final stub = await _pump(tester, _state());
    stub.setTesting(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(_hintHeight(tester), greaterThan(40));
    stub.setTesting(false);
    await tester.pump(const Duration(seconds: 4));
    // 6 秒内又开始测：保持显示。
    stub.setTesting(true);
    await tester.pump(const Duration(seconds: 4));
    expect(_hintHeight(tester), greaterThan(40));
    // 这轮测完重新计 6 秒。
    stub.setTesting(false);
    await tester.pump(const Duration(milliseconds: 5900));
    expect(_hintHeight(tester), greaterThan(40));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 400));
    expect(_hintHeight(tester), 0);
  });

  testWidgets('进页面时正在测速：测试信息段直接显示', (tester) async {
    final stub = await _pump(tester, _state(testing: true));
    expect(_hintHeight(tester), greaterThan(40));
    // 收尾：测完并走完 6 秒，不留 pending timer。
    stub.setTesting(false);
    await tester.pump(const Duration(seconds: 7));
    await tester.pump(const Duration(milliseconds: 400));
    expect(_hintHeight(tester), 0);
  });
}
