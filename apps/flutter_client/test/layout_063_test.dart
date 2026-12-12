// 0.1.63 布局回归测试：栏下 16、底栏不盖内容、无顶部空占位、
// 节点页搜索框与底行固定。
//
// 锚点（390×844 窄屏、白天主题；0.1.63 探针实测）：
// - 工具栏 56＋搜索 Padding 16 → 搜索框顶 y=72
//   （0.1.62 是 152：AppBar 高被 double-count，首卡顶被顶到 152、
//   留出 72dp 空地——本测试锁死 72，防回归）；
// - 栏底 56＋136=192，栏下 SizedBox 8，组头 Padding 顶 8 →
//   首组标题文字顶 y=208（栏底 192＋16）；
// - 底行固定在 CustomScrollView 下方，只在 loaded 态出现，滚动不动。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zhexuexi_client/core/app_theme.dart';
import 'package:zhexuexi_client/core/node_model.dart';
import 'package:zhexuexi_client/features/nodes/nodes_page.dart';
import 'package:zhexuexi_client/features/nodes/subscriptions_page.dart';
import 'package:zhexuexi_client/services/nodes_notifier.dart';
import 'package:zhexuexi_client/services/subscription_store.dart';
import 'package:zhexuexi_client/services/subscriptions_notifier.dart';
import 'package:zhexuexi_client/widgets/glass_card.dart';
import 'package:zhexuexi_client/widgets/liquid_glass.dart';

class _StubNodesNotifier extends NodesNotifier {
  _StubNodesNotifier(this._state);

  final NodesState _state;

  @override
  NodesState build() => _state;

  @override
  Future<void> refresh() async {}
}

Node _node(String name, String subId, String subName) => Node(
  name: name,
  protocol: NodeProtocol.vless,
  address: '203.0.113.10',
  port: 443,
  source: NodeSource.direct,
  uuidOrPassword: '11111111-2222-3333-4444-555555555555',
  tls: true,
  subscriptionId: subId,
  subscriptionName: subName,
);

List<Node> _nodes(int count, String subId, String subName) => [
  for (var i = 1; i <= count; i++) _node('$subName-节点$i', subId, subName),
];

Future<void> _pumpNodes(WidgetTester tester, NodesState state) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [nodesProvider.overrideWith(() => _StubNodesNotifier(state))],
      child: MaterialApp(
        theme: AppThemes.night.themeData,
        home: const Scaffold(body: NodesPage(appName: '哲学系')),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _searchField() => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.hintText == '搜索节点',
);

class _StubSubscriptionsNotifier extends SubscriptionsNotifier {
  @override
  List<SubscriptionEntry> build() => const [];

  @override
  Future<void> load() async {}
}

class _StubNodesNotifierForSubs extends NodesNotifier {
  @override
  NodesState build() => const NodesState();

  @override
  Future<void> refresh() async {}

  @override
  Future<bool> refreshSubscription(String id) async => true;
}

Future<void> _pumpSubs(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        subscriptionsProvider.overrideWith(() => _StubSubscriptionsNotifier()),
        nodesProvider.overrideWith(() => _StubNodesNotifierForSubs()),
      ],
      child: const MaterialApp(home: SubscriptionsPage()),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('节点页布局（0.1.63）', () {
    testWidgets('搜索框顶在 72（工具栏 56＋16），不是 0.1.62 的 152', (tester) async {
      await _pumpNodes(
        tester,
        NodesState(
          nodes: _nodes(3, 'sub-a', '订阅A'),
          status: NodesStatus.loaded,
        ),
      );
      // 0.1.69：搜索默认收起，点右上角搜索图标展开后输入框才出现。
      await tester.tap(find.byTooltip('搜索节点'));
      await tester.pumpAndSettle();
      final top = tester.getTopLeft(_searchField()).dy;
      expect(top, closeTo(72, 1));
    });

    testWidgets('栏底高度：收起 48、展开 136（0.1.69 搜索折叠）', (tester) async {
      await _pumpNodes(
        tester,
        NodesState(
          nodes: _nodes(3, 'sub-a', '订阅A'),
          status: NodesStatus.loaded,
        ),
      );
      // 收起：栏底只有按钮行 48。
      final bar = tester.widget<SliverAppBar>(find.byType(SliverAppBar));
      expect(bar.bottom?.preferredSize.height, 48);
      // 展开：栏底 = 搜索 88（16＋56＋16）＋按钮行 48 = 136；与
      // _nodesHeaderBottomHeight（136）一致，改常量不同步改测试即红。
      await tester.tap(find.byTooltip('搜索节点'));
      await tester.pumpAndSettle();
      final bottom = find.ancestor(
        of: _searchField(),
        matching: find.byType(PreferredSize),
      );
      expect(bottom, findsOneWidget);
      expect(tester.widget<PreferredSize>(bottom).preferredSize.height, 136);
    });

    testWidgets('首组标题在栏下（390 宽时顶在 210，搜索收起后栏底 104），栏下无空占位', (tester) async {
      await _pumpNodes(
        tester,
        NodesState(
          nodes: _nodes(3, 'sub-a', '订阅A'),
          status: NodesStatus.loaded,
        ),
      );
      // 组合：栏底 104（工具栏 56＋收起栏底 48）＋SizedBox 8＋
      // 测速口径提示块 86（390 宽换行后）＋组头 Padding 顶 12 = 210。
      // 提示文案换行数随宽度变，这个数只在 390 宽下成立；关键是标题
      // 在栏下、不重叠、不是 0.1.62 的 152＋72 空占位。
      final top = tester.getTopLeft(find.text('订阅A（3）')).dy;
      expect(top, closeTo(210, 2));
    });

    testWidgets('滚动后搜索框与底行不动（pinned 栏底＋固定底行）', (tester) async {
      await _pumpNodes(
        tester,
        NodesState(
          nodes: [..._nodes(10, 'sub-a', '订阅A'), ..._nodes(10, 'sub-b', '订阅B')],
          status: NodesStatus.loaded,
        ),
      );
      await tester.tap(find.text('订阅A（10）'));
      await tester.pumpAndSettle();
      // 0.1.69：搜索默认收起，先点右上角搜索图标展开再量。
      await tester.tap(find.byTooltip('搜索节点'));
      await tester.pumpAndSettle();
      final searchTopBefore = tester.getTopLeft(_searchField()).dy;
      final refreshTopBefore = tester.getTopLeft(find.text('刷新')).dy;
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(_searchField()).dy, searchTopBefore);
      expect(tester.getTopLeft(find.text('刷新')).dy, refreshTopBefore);
    });

    testWidgets('底行不盖列表：滚到底后最后一行完整在底行之上', (tester) async {
      await _pumpNodes(
        tester,
        NodesState(
          nodes: [..._nodes(10, 'sub-a', '订阅A'), ..._nodes(10, 'sub-b', '订阅B')],
          status: NodesStatus.loaded,
        ),
      );
      await tester.tap(find.text('订阅A（10）'));
      await tester.pumpAndSettle();
      // 滚到底：大步拖动（搜索框 TextField 自带一个 Scrollable，
      // scrollUntilVisible 不指定 scrollable 会撞上多个；直接拖
      // CustomScrollView，拖过头自动夹在底端）。
      for (var i = 0; i < 3; i++) {
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -800));
        await tester.pumpAndSettle();
      }
      await tester.pumpAndSettle();
      final lastRowBottom = tester
          .getBottomRight(
            find.ancestor(
              of: find.text('订阅A-节点10'),
              matching: find.byType(GlassCard),
            ),
          )
          .dy;
      final bottomRowTop = tester.getTopLeft(find.text('刷新')).dy;
      expect(lastRowBottom, lessThanOrEqualTo(bottomRowTop + 1));
    });
  });

  group('订阅管理页布局（0.1.63）', () {
    testWidgets('添加卡顶在 72（工具栏 56＋16），且在 pinned 栏底里', (tester) async {
      await _pumpSubs(tester);
      final addField = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '粘贴完整订阅链接（如机场订阅）',
      );
      expect(addField, findsOneWidget);
      // 卡顶 = 工具栏 56＋外层 Padding 顶 16；输入框本身在卡内边距
      // （spacingSm=12）之下，不直接断输入框顶。
      final cardTop = tester
          .getTopLeft(
            find.ancestor(of: addField, matching: find.byType(GlassCard)),
          )
          .dy;
      expect(cardTop, closeTo(72, 1));
      // 添加卡是 pinned SliverAppBar 的栏底后代——滚不走。
      expect(
        find.ancestor(
          of: addField,
          matching: find.byType(LiquidGlassSliverAppBar),
        ),
        findsOneWidget,
      );
    });
  });
}
