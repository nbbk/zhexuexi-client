// 0.1.78 英文/布局四修（用户真机报）：
// 1. 节点页底行英文不撑高（按钮缩短＋摘要一行省略号）；
// 2. 节点页顶栏标题测速中仍可见（文案缩短＋按钮区限宽缩放）；
// 3. 主订阅默认名英文显示 Main subscription（用户改名不动）；
// 4. 核心日志 ANSI 颜色码入缓冲前剥掉。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zhexuexi_client/core/app_theme.dart';
import 'package:zhexuexi_client/core/node_model.dart';
import 'package:zhexuexi_client/core/singbox_core.dart';
import 'package:zhexuexi_client/features/nodes/nodes_page.dart';
import 'package:zhexuexi_client/l10n/l10n.dart';
import 'package:zhexuexi_client/services/nodes_notifier.dart';
import 'package:zhexuexi_client/services/subscription_store.dart';

class _StubNodesNotifier extends NodesNotifier {
  _StubNodesNotifier(this._state);

  final NodesState _state;

  @override
  NodesState build() => _state;

  @override
  Future<void> refresh() async {}
}

Node _node(int i) => Node(
  name: '美国01-reality-443-A$i',
  protocol: NodeProtocol.vless,
  address: '203.0.113.10',
  port: 443,
  source: NodeSource.direct,
  uuidOrPassword: '11111111-2222-3333-4444-555555555555',
  tls: true,
  subscriptionId: SubscriptionEntry.primaryId,
  subscriptionName: SubscriptionEntry.primaryDefaultName,
);

Future<void> _pump(
  WidgetTester tester,
  NodesState state, {
  required AppLocale locale,
}) async {
  setAppLocale(locale);
  addTearDown(() => setAppLocale(AppLocale.zh));
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        nodesProvider.overrideWith(() => _StubNodesNotifier(state)),
      ],
      child: MaterialApp(
        theme: AppThemes.night.themeData,
        home: const Scaffold(body: NodesPage(appName: '哲学系')),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

NodesState _state({bool testing = false}) => NodesState(
  nodes: [for (var i = 0; i < 96; i++) _node(i)],
  status: NodesStatus.loaded,
  lastUpdated: DateTime(2026, 12, 13, 3, 29),
  testingSpeed: testing,
  speedTestedCount: testing ? 12 : 0,
  speedTestTotal: testing ? 96 : 0,
);

void main() {
  testWidgets('英文节点页：顶栏标题在、底行一行不撑高、组头主订阅译名', (
    tester,
  ) async {
    await _pump(tester, _state(), locale: AppLocale.en);
    expect(tester.takeException(), isNull);
    // 顶栏：标题与缩短后的英文按钮同行可见。
    expect(find.text('哲学系'), findsOneWidget);
    expect(tester.getSize(find.text('哲学系')).width, greaterThan(40));
    expect(find.text('Test all'), findsOneWidget);
    expect(find.text('Auto-select'), findsWidgets);
    // 组头：主订阅默认名译成 Main subscription，无中文残留。
    expect(find.textContaining('Main subscription'), findsOneWidget);
    expect(find.textContaining('主订阅'), findsNothing);
    // 底行：摘要一行、按钮缩短、三者同高一行。
    final summary = find.textContaining('96 nodes');
    expect(summary, findsOneWidget);
    expect(tester.getSize(summary).height, lessThan(20));
    for (final label in ['Refresh', 'Add', 'Manage']) {
      expect(find.text(label), findsOneWidget);
      expect(
        tester.getCenter(find.text(label)).dy,
        closeTo(tester.getCenter(summary).dy, 2),
      );
    }
  });

  testWidgets('中文节点页测速中：标题仍可见，按钮文案已缩短', (tester) async {
    await _pump(tester, _state(testing: true), locale: AppLocale.zh);
    expect(tester.takeException(), isNull);
    expect(find.text('哲学系'), findsOneWidget);
    expect(tester.getSize(find.text('哲学系')).width, greaterThan(40));
    expect(find.text('取消 12/96'), findsOneWidget);
    expect(find.text('自动选择'), findsWidgets);
    // 底行中文文案不变。
    expect(find.textContaining('共 96 个节点'), findsOneWidget);
    expect(find.text('添加节点'), findsOneWidget);
    expect(find.text('管理订阅'), findsOneWidget);
  });

  test('主订阅默认名显示名：英文译、中文原样、用户改名不动', () {
    addTearDown(() => setAppLocale(AppLocale.zh));
    setAppLocale(AppLocale.en);
    expect(
      subscriptionDisplayName('主订阅', isPrimary: true),
      'Main subscription',
    );
    expect(
      subscriptionDisplayName('自家面板', isPrimary: true),
      'Main subscription',
    );
    expect(subscriptionDisplayName('我的订阅', isPrimary: true), '我的订阅');
    // 手动加的订阅就算叫主订阅也不是系统默认名，不译。
    expect(subscriptionDisplayName('主订阅', isPrimary: false), '主订阅');
    expect(
      subscriptionDisplayName('手动添加', isPrimary: false),
      'Added manually',
    );
    setAppLocale(AppLocale.zh);
    expect(subscriptionDisplayName('主订阅', isPrimary: true), '主订阅');
  });

  test('ANSI 颜色码剥离：显示与复制都干净', () {
    const raw =
        '\x1B[31mERROR\x1B[0m[0917] [\x1B[38;5;84m2347795859\x1B[0m '
        '636ms] connection: download closed';
    expect(
      stripAnsiEscapes(raw),
      'ERROR[0917] [2347795859 636ms] connection: download closed',
    );
    // OSC 序列与无转义文本。
    expect(stripAnsiEscapes('\x1B]0;title\x07hello'), 'hello');
    expect(stripAnsiEscapes('plain [31m text'), 'plain [31m text');
  });
}
