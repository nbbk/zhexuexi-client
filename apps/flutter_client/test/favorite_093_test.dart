// 节点收藏（0.1.93）：哈希键落盘、两段匹配、消失保留、
// 托盘独立「收藏」子菜单、节点页收藏组置顶。
// 不做拖动排序：顺序按收藏先后（新收藏在后）。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zhexuexi_client/core/app_theme.dart';
import 'package:zhexuexi_client/core/node_model.dart';
import 'package:zhexuexi_client/features/nodes/nodes_page.dart';
import 'package:zhexuexi_client/services/favorite_store.dart';
import 'package:zhexuexi_client/services/nodes_notifier.dart';
import 'package:zhexuexi_client/services/windows_tray_controller.dart';

Node _node(
  String name, {
  String? sub = 'primary',
  String address = 'example.com',
  int port = 443,
  String uuid = 'uuid-1',
  String? originDedupKey,
}) => Node(
  name: name,
  protocol: NodeProtocol.vless,
  address: address,
  port: port,
  source: NodeSource.direct,
  uuidOrPassword: uuid,
  subscriptionId: sub,
  subscriptionName: sub == 'primary' ? '主订阅' : '其它订阅',
  originDedupKey: originDedupKey,
);

class _StubNodesNotifier extends NodesNotifier {
  _StubNodesNotifier(this._state);
  final NodesState _state;
  @override
  NodesState build() => _state;
  @override
  Future<void> refresh() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('FavoriteStore / 匹配（0.1.93）', () {
    late SharedPreferences prefs;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
    });

    test('落盘只存哈希，不含 UUID 明文；读回顺序不变', () async {
      final store = FavoriteStore(prefs: prefs);
      final a = _node('甲', uuid: 'secret-uuid-a');
      final b = _node('乙', address: 'b.example.com', uuid: 'secret-uuid-b');
      await store.save([
        FavoriteRecord(
          subscriptionId: a.subscriptionId,
          keyHash: favoriteKeyHash(a),
          favoritedAt: DateTime(2026, 12, 17, 12),
        ),
        FavoriteRecord(
          subscriptionId: b.subscriptionId,
          keyHash: favoriteKeyHash(b),
          favoritedAt: DateTime(2026, 12, 17, 12, 1),
        ),
      ]);
      final raw = prefs.getString(FavoriteStore.favoritesKey)!;
      expect(raw.contains('secret-uuid'), isFalse);
      expect(raw.contains('example.com'), isFalse);
      final loaded = await store.load();
      expect(loaded.map((r) => r.keyHash), [
        favoriteKeyHash(a),
        favoriteKeyHash(b),
      ]);
    });

    test('toggle 收藏/取消并落盘；重启读回', () async {
      final container = ProviderContainer(
        overrides: [
          favoriteStoreProvider.overrideWithValue(
            FavoriteStore(prefs: prefs),
          ),
        ],
      );
      addTearDown(container.dispose);
      final node = _node('甲');
      expect(await container.read(favoritesProvider.notifier).toggle(node),
          isTrue);
      expect(isFavoriteNode(container.read(favoritesProvider), node), isTrue);
      // 模拟重启：新 container 同一份 prefs。
      final container2 = ProviderContainer(
        overrides: [
          favoriteStoreProvider.overrideWithValue(
            FavoriteStore(prefs: prefs),
          ),
        ],
      );
      addTearDown(container2.dispose);
      container2.read(favoritesProvider);
      await Future<void>.delayed(Duration.zero);
      expect(
        isFavoriteNode(container2.read(favoritesProvider), node),
        isTrue,
      );
      expect(
        await container.read(favoritesProvider.notifier).toggle(node),
        isFalse,
      );
      expect(container.read(favoritesProvider), isEmpty);
    });

    test('匹配：收藏先后顺序、消失跳过保留、回来恢复、纯键兜底', () {
      final a = _node('甲');
      final b = _node('乙', address: 'b.example.com', uuid: 'uuid-2');
      final records = [
        FavoriteRecord(
          subscriptionId: b.subscriptionId,
          keyHash: favoriteKeyHash(b),
          favoritedAt: DateTime(2026, 12, 17),
        ),
        FavoriteRecord(
          subscriptionId: a.subscriptionId,
          keyHash: favoriteKeyHash(a),
          favoritedAt: DateTime(2026, 12, 17, 1),
        ),
      ];
      // 顺序按记录（收藏先后），不按列表顺序。
      expect(matchFavoriteNodes(records, [a, b]), [b, a]);
      // 甲消失：只显示乙，记录不删；甲回来自动恢复。
      expect(matchFavoriteNodes(records, [b]), [b]);
      expect(records.length, 2);
      expect(matchFavoriteNodes(records, [a, b]), [b, a]);
      // 同内容换订阅顶上：纯键兜底仍认。
      final aOtherSub = _node('甲', sub: 'custom_x');
      expect(matchFavoriteNodes(records, [aOtherSub, b]), [b, aOtherSub]);
      expect(isFavoriteNode(records, aOtherSub), isTrue);
    });

    test('本地编辑改地址后凭 originDedupKey 收藏不丢', () {
      final original = _node('甲');
      final edited = _node(
        '甲改名',
        address: 'moved.example.com',
        originDedupKey: original.dedupKey,
      );
      final records = [
        FavoriteRecord(
          subscriptionId: 'primary',
          keyHash: favoriteKeyHash(original),
          favoritedAt: DateTime(2026, 12, 17),
        ),
      ];
      expect(matchFavoriteNodes(records, [edited]), [edited]);
    });
  });

  group('托盘收藏子菜单（0.1.93）', () {
    DesktopTrayController controller(TrayMenuState state) {
      final c = DesktopTrayController(
        isWindows: () => true,
        isMacOS: () => false,
      );
      c.updateState(state);
      return c;
    }

    TrayNodeItem item(int i, String name, {bool checked = false}) =>
        TrayNodeItem(
          index: i,
          name: name,
          protocolLabel: 'VLESS',
          checked: checked,
          latencyMs: 42,
        );

    test('空收藏显示收藏子菜单含置灰提示，节点菜单原样（0.1.94）', () {
      final menu = controller(
        TrayMenuState(nodes: [item(0, '甲'), item(1, '乙')]),
      ).buildMenu();
      final keys = menu.items!.map((e) => e.key).toList();
      expect(keys.contains(DesktopTrayController.favoritesKey), isTrue);
      expect(keys.contains(DesktopTrayController.nodesKey), isTrue);
      final fav = menu.items!.firstWhere(
        (e) => e.key == DesktopTrayController.favoritesKey,
      );
      expect(fav.submenu!.items!.single.label, '暂无收藏节点');
      expect(fav.submenu!.items!.single.disabled, isTrue);
    });

    test('有收藏显示独立子菜单，打勾与延迟同口径，原节点菜单不变', () {
      final menu = controller(
        TrayMenuState(
          nodes: [item(0, '甲'), item(1, '乙', checked: true)],
          favoriteNodes: [item(1, '乙', checked: true)],
        ),
      ).buildMenu();
      final fav = menu.items!.firstWhere(
        (e) => e.key == DesktopTrayController.favoritesKey,
      );
      expect(fav.label, '收藏');
      final favItems = fav.submenu!.items!;
      expect(favItems.length, 1);
      expect(favItems.single.label, contains('乙'));
      expect(favItems.single.label, contains('42ms'));
      expect(favItems.single.checked, isTrue);
      // 原节点子菜单仍含全部节点、顺序不变。
      final nodesMenu = menu.items!.firstWhere(
        (e) => e.key == DesktopTrayController.nodesKey,
      );
      final labels = nodesMenu.submenu!.items!
          .map((e) => e.label ?? '')
          .join('|');
      expect(labels, contains('甲'));
      expect(labels, contains('乙'));
      expect(labels.indexOf('甲') < labels.indexOf('乙'), isTrue);
    });
  });

  group('节点页收藏组（0.1.93）', () {
    testWidgets('收藏组置顶默认展开，原组保留，空收藏不显示', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final a = _node('甲节点');
      final b = _node('乙节点', address: 'b.example.com', uuid: 'uuid-2');
      final store = FavoriteStore(prefs: prefs);
      await store.save([
        FavoriteRecord(
          subscriptionId: b.subscriptionId,
          keyHash: favoriteKeyHash(b),
          favoritedAt: DateTime(2026, 12, 17),
        ),
      ]);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            nodesProvider.overrideWith(
              () => _StubNodesNotifier(
                NodesState(
                  status: NodesStatus.loaded,
                  nodes: [a, b],
                  
                ),
              ),
            ),
            favoriteStoreProvider.overrideWithValue(store),
          ],
          child: MaterialApp(
            theme: AppThemes.night.themeData,
            home: const Scaffold(body: NodesPage(appName: '哲学系')),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      // 收藏组头在订阅组头之前，默认展开能看到乙节点。
      expect(find.text('收藏（1）'), findsOneWidget);
      expect(find.text('乙节点'), findsOneWidget);
      final favY = tester.getTopLeft(find.text('收藏（1）')).dy;
      final subY = tester.getTopLeft(find.textContaining('主订阅')).dy;
      expect(favY < subY, isTrue);
    });
  });
}
