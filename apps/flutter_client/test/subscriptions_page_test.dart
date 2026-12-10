// 订阅管理页 widget 测试：顶部粘贴框的“粘贴”按钮、
// 每条订阅的“编辑”菜单（编辑订阅／复制链接／删除订阅）与编辑弹窗。
//
// 不碰真面板：粘贴测试里 subscriptionsProvider 与 nodesProvider
// 都用桩覆盖，添加只记调用、不发请求；菜单测试用真
// SubscriptionsNotifier（内存安全存储＋订阅桩），只记
// nodesProvider 的 refreshSubscription 调用。
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zhexuexi_client/features/nodes/subscriptions_page.dart';
import 'package:zhexuexi_client/services/nodes_notifier.dart';
import 'package:zhexuexi_client/services/subscription_service.dart';
import 'package:zhexuexi_client/services/subscription_store.dart';
import 'package:zhexuexi_client/services/subscriptions_notifier.dart';

class _FakeSecureStorage extends FlutterSecureStorage {
  final _map = <String, String>{};

  @override
  Future<String?> read({
    required String key,
    AndroidOptions? aOptions,
    AppleOptions? iOptions,
    LinuxOptions? lOptions,
    WindowsOptions? wOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
  }) async => _map[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    AndroidOptions? aOptions,
    AppleOptions? iOptions,
    LinuxOptions? lOptions,
    WindowsOptions? wOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
  }) async {
    if (value == null) {
      _map.remove(key);
    } else {
      _map[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    AndroidOptions? aOptions,
    AppleOptions? iOptions,
    LinuxOptions? lOptions,
    WindowsOptions? wOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
  }) async {
    _map.remove(key);
  }
}

/// 订阅桩：只给主订阅地址，拉节点不在这里做（管理页只记刷新调用）。
class _StubSubscriptionService extends SubscriptionService {
  String? primaryUrl;

  @override
  Future<String?> readSubscriptionUrl() async => primaryUrl;
}

class _StubSubscriptionsNotifier extends SubscriptionsNotifier {
  final calls = <String>[];

  @override
  List<SubscriptionEntry> build() => const [];

  @override
  Future<void> load() async {}

  @override
  Future<AddSubscriptionResult> add(String url) async {
    calls.add('add:$url');
    return (error: null, rebuildFailed: false);
  }
}

class _StubNodesNotifier extends NodesNotifier {
  /// refreshSubscription 被调的订阅 id 列表（0.1.23 菜单测试用）。
  final refreshSubCalls = <String>[];

  @override
  NodesState build() => const NodesState();

  @override
  Future<void> refresh() async {}

  @override
  Future<bool> refreshSubscription(String id) async {
    refreshSubCalls.add(id);
    return true;
  }
}

Future<_StubSubscriptionsNotifier> _pumpPage(WidgetTester tester) async {
  final subsStub = _StubSubscriptionsNotifier();
  final nodesStub = _StubNodesNotifier();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        subscriptionsProvider.overrideWith(() => subsStub),
        nodesProvider.overrideWith(() => nodesStub),
      ],
      child: const MaterialApp(home: SubscriptionsPage()),
    ),
  );
  await tester.pumpAndSettle();
  return subsStub;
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

/// 录下 Clipboard.setData 写进剪贴板的内容（“复制链接”测试用），
/// getData 仍返回空。
final _clipboardWrites = <String>[];

void _mockClipboardCapture() {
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

const _primaryUrl =
    'https://example.com/x9f2/sub_0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
const _customUrl = 'https://airport.example.com/sub/abcdef123456';

/// 搭一个带两条订阅的管理页（主订阅＋一条手动加的），用真
/// SubscriptionsNotifier（内存安全存储＋订阅桩），nodesProvider 用桩
/// 只记 refreshSubscription 调用。
Future<({ _StubNodesNotifier nodes, SubscriptionStore store })>
_pumpPageWithEntries(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  final storage = _FakeSecureStorage();
  final store = SubscriptionStore(storage: storage);
  await store.addCustom(_customUrl);
  final service = _StubSubscriptionService()..primaryUrl = _primaryUrl;
  final nodesStub = _StubNodesNotifier();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        subscriptionServiceProvider.overrideWithValue(service),
        subscriptionStoreProvider.overrideWithValue(store),
        nodesProvider.overrideWith(() => nodesStub),
      ],
      child: const MaterialApp(home: SubscriptionsPage()),
    ),
  );
  await tester.pumpAndSettle();
  return (nodes: nodesStub, store: store);
}

/// 按输入框的提示文字找字段（编辑弹窗里链接与名字两个字段）。
Finder _fieldByHint(String hint) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.hintText == hint,
);

void main() {
  setUp(() {
    _clipboardWrites.clear();
    addTearDown(_unmockClipboard);
  });

  testWidgets('点“粘贴”把剪贴板内容（去首尾空白）填进输入框', (tester) async {
    const link = 'https://airport.example.com/sub/abcdef123456';
    _mockClipboard('  $link  ');
    await _pumpPage(tester);
    expect(find.text('粘贴'), findsOneWidget);
    await tester.tap(find.text('粘贴'));
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(find.byType(TextField).first);
    expect(field.controller?.text, link);
    expect(field.keyboardType, TextInputType.url);
  });

  testWidgets('粘贴后点“添加订阅”提交，去首尾空白后的链接', (tester) async {
    const link = 'https://airport.example.com/sub/abcdef123456';
    _mockClipboard(link);
    final subsStub = await _pumpPage(tester);
    await tester.tap(find.text('粘贴'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加订阅'));
    await tester.pumpAndSettle();
    expect(subsStub.calls, ['add:$link']);
    expect(find.text('已添加订阅'), findsOneWidget);
  });

  testWidgets('剪贴板是空的：点“粘贴”提示，不动输入框', (tester) async {
    _mockClipboard('   ');
    await _pumpPage(tester);
    await tester.tap(find.text('粘贴'));
    await tester.pumpAndSettle();
    expect(find.text('剪贴板是空的，先复制订阅链接再粘贴'), findsOneWidget);
    final field = tester.widget<TextField>(find.byType(TextField).first);
    expect(field.controller?.text, '');
  });

  // 0.1.23：每条订阅“刷新”独立按钮＋“编辑”弹出菜单。
  group('编辑菜单与编辑弹窗', () {
    testWidgets('点“编辑”弹出菜单：主订阅两项，手动加的三项', (tester) async {
      await _pumpPageWithEntries(tester);
      // 主订阅是第一条。
      await tester.tap(find.text('编辑').first);
      await tester.pumpAndSettle();
      expect(find.text('改名'), findsOneWidget);
      expect(find.text('复制链接'), findsOneWidget);
      expect(find.text('编辑订阅'), findsNothing);
      expect(find.text('删除订阅'), findsNothing);

      // 点菜单外的地方关掉，再开手动加那条的菜单。
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      // 0.1.62：管理页顶部留出玻璃栏高＋16，第二条的“编辑”在 600 高视口下
      // 被顶到列表可视区外（列表裁剪后点不到），先滚到可见再点；真机列表
      // 本来就能滚到它。
      await tester.ensureVisible(find.text('编辑').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑').last);
      await tester.pumpAndSettle();
      expect(find.text('编辑订阅'), findsOneWidget);
      expect(find.text('复制链接'), findsOneWidget);
      expect(find.text('删除订阅'), findsOneWidget);
      expect(find.text('改名'), findsNothing);
    });

    testWidgets('菜单“复制链接”：复制该条订阅的链接并弹“已复制”', (
      tester,
    ) async {
      _mockClipboardCapture();
      await _pumpPageWithEntries(tester);
      // 0.1.62：管理页顶部留出玻璃栏高＋16，第二条的“编辑”在 600 高视口下
      // 被顶到列表可视区外（列表裁剪后点不到），先滚到可见再点；真机列表
      // 本来就能滚到它。
      await tester.ensureVisible(find.text('编辑').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('复制链接'));
      await tester.pumpAndSettle();
      expect(_clipboardWrites, [_customUrl]);
      expect(find.text('已复制'), findsOneWidget);
    });

    testWidgets('菜单“编辑订阅”：改链接＋改名保存后重拉该条', (tester) async {
      final page = await _pumpPageWithEntries(tester);
      final customId = (await page.store.listCustom()).first.id;
      // 0.1.62：管理页顶部留出玻璃栏高＋16，第二条的“编辑”在 600 高视口下
      // 被顶到列表可视区外（列表裁剪后点不到），先滚到可见再点；真机列表
      // 本来就能滚到它。
      await tester.ensureVisible(find.text('编辑').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑订阅'));
      await tester.pumpAndSettle();
      await tester.enterText(
        _fieldByHint('订阅链接'),
        'https://new.example.com/sub/abc123',
      );
      await tester.enterText(_fieldByHint('订阅名字'), '新名字');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      // 保存后自动重拉该条。
      expect(page.nodes.refreshSubCalls, [customId]);
      // 链接与名字都改了，列表跟着变。
      final updated = (await page.store.listCustom()).first;
      expect(updated.url, 'https://new.example.com/sub/abc123');
      expect(updated.name, '新名字');
      expect(find.text('新名字'), findsOneWidget);
      expect(find.text('new.example.com'), findsOneWidget);
    });

    testWidgets('编辑弹窗：链接为空/重复、名字为空时不保存并提示', (
      tester,
    ) async {
      final page = await _pumpPageWithEntries(tester);
      // 0.1.62：管理页顶部留出玻璃栏高＋16，第二条的“编辑”在 600 高视口下
      // 被顶到列表可视区外（列表裁剪后点不到），先滚到可见再点；真机列表
      // 本来就能滚到它。
      await tester.ensureVisible(find.text('编辑').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑订阅'));
      await tester.pumpAndSettle();
      // 链接为空。
      await tester.enterText(_fieldByHint('订阅链接'), '');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('订阅链接不能为空'), findsOneWidget);
      // 与主订阅的链接重复。
      await tester.enterText(_fieldByHint('订阅链接'), _primaryUrl);
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('这个订阅已经加过了'), findsOneWidget);
      // 名字为空。
      await tester.enterText(
        _fieldByHint('订阅链接'),
        'https://new.example.com/sub/abc123',
      );
      await tester.enterText(_fieldByHint('订阅名字'), '');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('订阅名字不能为空'), findsOneWidget);
      // 弹窗还在、没保存、没重拉。
      expect(find.text('编辑订阅'), findsOneWidget);
      expect(page.nodes.refreshSubCalls, isEmpty);
      final unchanged = (await page.store.listCustom()).first;
      expect(unchanged.url, _customUrl);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text('编辑订阅'), findsNothing);
    });

    testWidgets('刷新按钮仍在原位可用', (tester) async {
      final page = await _pumpPageWithEntries(tester);
      expect(find.text('刷新'), findsNWidgets(2));
      await tester.tap(find.text('刷新').first);
      await tester.pumpAndSettle();
      expect(page.nodes.refreshSubCalls, [SubscriptionEntry.primaryId]);
    });
  });
}
