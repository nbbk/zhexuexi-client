// 上次选中节点的持久化（0.1.38）：重启后恢复上次选的节点，
// 而不是回到第一个节点（用户 2026-12-03 报）。
//
// 不碰真核心与真密钥库：核心用桩（状态停着，updateSelectorDefault
// 只记调用），订阅用桩（按地址给节点列表），安全存储用内存 fake，
// 地址用 SharedPreferences mock。重启＝dispose 旧 container、
// 用同一套 overrides 建新的，mock 偏好是全局的、落盘的值还在
// （0.1.25 测速结果持久化同款模拟法）。
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zhexuexi_client/core/core_provider.dart';
import 'package:zhexuexi_client/core/node_model.dart';
import 'package:zhexuexi_client/core/singbox_core.dart';
import 'package:zhexuexi_client/services/node_override_store.dart';
import 'package:zhexuexi_client/services/nodes_notifier.dart';
import 'package:zhexuexi_client/services/selected_node_store.dart';
import 'package:zhexuexi_client/services/single_node_store.dart';
import 'package:zhexuexi_client/services/speed_result_store.dart';
import 'package:zhexuexi_client/services/subscription_parser.dart';
import 'package:zhexuexi_client/services/subscription_service.dart';
import 'package:zhexuexi_client/services/subscription_store.dart';

/// 插件 fake：只提供状态流，不碰平台通道。
class _FakePlugin extends FlutterSingBox {
  final _stateController = StreamController<ProxyState>.broadcast();

  @override
  Stream<ProxyState> get proxyStateStream => _stateController.stream;

  @override
  Stream<List<ClientLog>> get logStream => Stream<List<ClientLog>>.empty();

  @override
  Future<void> init() async {}

  Future<void> close() => _stateController.close();
}

/// 核心桩：状态停着，updateSelectorDefault 只记调用。
class _StubCoreService extends CoreService {
  _StubCoreService() : super(plugin: _FakePlugin());

  CoreStatus statusValue = CoreStatus.stopped;

  @override
  CoreStatus get status => statusValue;

  final List<String> persistedTags = [];

  @override
  Future<bool> updateSelectorDefault(String tag) async {
    persistedTags.add(tag);
    return true;
  }
}

/// 假安全存储：内存 Map，不碰真密钥库的 MethodChannel。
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

/// 订阅桩：按完整地址给节点列表，不拉网络、不碰密钥库。
class _StubSubscriptionService extends SubscriptionService {
  _StubSubscriptionService({FlutterSecureStorage? storage})
    : super(storage: storage ?? _FakeSecureStorage());

  String? primaryUrl;
  final Map<String, NodeListResult> results = {};

  @override
  Future<String?> readSubscriptionUrl() async => primaryUrl;

  @override
  Future<NodeListResult> fetchNodes({
    required String subscriptionUrl,
  }) async {
    final result = results[subscriptionUrl];
    if (result == null) {
      throw const SubscriptionException(
        kind: SubscriptionErrorKind.network,
        message: '网络不通，检查订阅地址',
      );
    }
    return result;
  }
}

Node _node(
  String name, {
  String address = '203.0.113.1',
  NodeSource source = NodeSource.direct,
}) => Node(
  name: name,
  protocol: NodeProtocol.vless,
  address: address,
  port: 443,
  source: source,
  uuidOrPassword: '11111111-2222-3333-4444-555555555555',
  tls: true,
);

NodeListResult _result(List<Node> nodes) => NodeListResult(
  nodes: nodes,
  failedCount: 0,
  userinfo: null,
  format: SubscriptionFormat.singbox,
);

const _primaryUrl = 'https://example.com/sub';
const _customUrl = 'https://airport.example.com/sub/abcdef123456';

/// 三个节点：香港-中转在前，默认规则（第一个直连）是智利-直连。
List<Node> _threeNodes() => [
  _node('香港-中转', address: '203.0.113.1', source: NodeSource.relay),
  _node('智利-直连', address: '203.0.113.2'),
  _node('日本-直连', address: '203.0.113.3'),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  late _FakeSecureStorage storage;
  late _StubSubscriptionService service;
  late _StubCoreService core;
  late SharedPreferences testPrefs;
  late ProviderContainer container;

  /// 建一个 container（setUp 与“重启”测试共用：重启＝dispose 旧的、
  /// 用同一套 overrides 建新的，mock 偏好是全局的、落盘的值还在）。
  ProviderContainer buildContainer() => ProviderContainer(
    overrides: [
      subscriptionServiceProvider.overrideWithValue(service),
      coreServiceProvider.overrideWithValue(core),
      subscriptionStoreProvider.overrideWithValue(
        SubscriptionStore(storage: storage, prefs: testPrefs),
      ),
      singleNodeStoreProvider.overrideWithValue(
        SingleNodeStore(storage: storage),
      ),
      nodeOverrideStoreProvider.overrideWithValue(
        NodeOverrideStore(storage: storage),
      ),
      selectedNodeStoreProvider.overrideWithValue(
        SelectedNodeStore(prefs: testPrefs),
      ),
      speedResultStoreProvider.overrideWithValue(
        SpeedResultStore(prefs: testPrefs),
      ),
    ],
  );

  /// 重启模拟：dispose 旧 container，用同一套桩建新的；
  /// 订阅桩的节点列表沿用（调用方可先改 service.results 再重启）。
  /// tearDown 里 dispose 的是 late 变量 container，重启后指向新的，
  /// 这里不用再注册。
  Future<ProviderContainer> restart() async {
    container.dispose();
    container = buildContainer();
    return container;
  }

  Future<void> refresh() async {
    await container.read(nodesProvider.notifier).refresh();
  }

  setUp(() async {
    storage = _FakeSecureStorage();
    service = _StubSubscriptionService(storage: storage)
      ..primaryUrl = _primaryUrl
      ..results[_primaryUrl] = _result(_threeNodes());
    core = _StubCoreService();
    testPrefs = await SharedPreferences.getInstance();
    await SelectedNodeStore(prefs: testPrefs).clear();
    await SpeedResultStore(prefs: testPrefs).clear();
    container = buildContainer();
    addTearDown(container.dispose);
  });

  group('SelectedNodeStore', () {
    test('存取往返：订阅 id＋去重键＋名字都在', () async {
      final store = SelectedNodeStore(prefs: testPrefs);
      final node = _node('日本-直连', address: '203.0.113.3');
      await store.save(
        SelectedNode(
          subscriptionId: 'primary',
          dedupKey: node.dedupKey,
          name: node.name,
        ),
      );
      final loaded = await store.load();
      expect(loaded, isNotNull);
      expect(loaded!.subscriptionId, 'primary');
      expect(loaded.dedupKey, node.dedupKey);
      expect(loaded.name, '日本-直连');
    });

    test('没有记录时读到 null', () async {
      expect(
        await SelectedNodeStore(prefs: testPrefs).load(),
        isNull,
      );
    });

    test('存坏的 JSON 按没有记录算', () async {
      await testPrefs.setString(SelectedNodeStore.selectionKey, 'not json');
      expect(
        await SelectedNodeStore(prefs: testPrefs).load(),
        isNull,
      );
    });

    test('clear 后读到 null', () async {
      final store = SelectedNodeStore(prefs: testPrefs);
      await store.save(
        const SelectedNode(
          subscriptionId: 'primary',
          dedupKey: 'k',
          name: '日本-直连',
        ),
      );
      await store.clear();
      expect(await store.load(), isNull);
    });
  });

  group('NodesNotifier 选中持久化（0.1.38）', () {
    test('手动选节点 → 重启 → 恢复上次选的，不是第一个', () async {
      await refresh();
      // 默认是第一个直连（智利-直连），先确认默认规则本身没变。
      expect(
        container.read(nodesProvider).selectedNode?.name,
        '智利-直连',
      );
      final japan = container
          .read(nodesProvider)
          .nodes
          .firstWhere((n) => n.name == '日本-直连');
      expect(
        await container.read(nodesProvider.notifier).selectNode(japan),
        isTrue,
      );
      expect(
        container.read(nodesProvider).selectedNode?.name,
        '日本-直连',
      );

      await restart();
      await refresh();
      // 重启后第一轮刷新：落盘的选中恢复回来，不回落默认规则。
      expect(
        container.read(nodesProvider).selectedNode?.name,
        '日本-直连',
      );
    });

    test('保存的节点不在新列表里 → 回落第一个直连', () async {
      await refresh();
      final japan = container
          .read(nodesProvider)
          .nodes
          .firstWhere((n) => n.name == '日本-直连');
      await container.read(nodesProvider.notifier).selectNode(japan);
      // 订阅变了：日本-直连被删了。
      service.results[_primaryUrl] = _result([
        _node('香港-中转', address: '203.0.113.1', source: NodeSource.relay),
        _node('智利-直连', address: '203.0.113.2'),
      ]);

      await restart();
      await refresh();
      expect(
        container.read(nodesProvider).selectedNode?.name,
        '智利-直连',
      );
    });

    test('订阅刷新后节点还在 → 保持选中，不回落默认', () async {
      await refresh();
      final japan = container
          .read(nodesProvider)
          .nodes
          .firstWhere((n) => n.name == '日本-直连');
      await container.read(nodesProvider.notifier).selectNode(japan);
      await refresh();
      expect(
        container.read(nodesProvider).selectedNode?.name,
        '日本-直连',
      );
    });

    test('单条订阅刷新不丢已保存的选择', () async {
      await refresh();
      final japan = container
          .read(nodesProvider)
          .nodes
          .firstWhere((n) => n.name == '日本-直连');
      await container.read(nodesProvider.notifier).selectNode(japan);
      expect(
        await container
            .read(nodesProvider.notifier)
            .refreshSubscription(SubscriptionEntry.primaryId),
        isTrue,
      );
      expect(
        container.read(nodesProvider).selectedNode?.name,
        '日本-直连',
      );
    });

    test('自动选择的节点也落盘：重启后恢复自动选的，不是旧手动选择', () async {
      await refresh();
      final chile = container
          .read(nodesProvider)
          .nodes
          .firstWhere((n) => n.name == '智利-直连');
      await container.read(nodesProvider.notifier).selectNode(chile);
      // 自动选择选中日本-直连（模拟 autoSelect 的结果：auto 标记为真）。
      final japan = container
          .read(nodesProvider)
          .nodes
          .firstWhere((n) => n.name == '日本-直连');
      expect(
        await container
            .read(nodesProvider.notifier)
            .selectNode(japan, auto: true),
        isTrue,
      );
      expect(container.read(nodesProvider).autoSelectEnabled, isTrue);

      await restart();
      await refresh();
      // 恢复的是自动选的日本-直连，不是之前手动选的智利-直连；
      // 自动选择开关本身不持久化（现有行为），重启后是关着的。
      expect(
        container.read(nodesProvider).selectedNode?.name,
        '日本-直连',
      );
      expect(container.read(nodesProvider).autoSelectEnabled, isFalse);
    });

    test('多订阅同名节点：记录按订阅＋去重键存，恢复后选中名字不变', () async {
      final store = container.read(subscriptionStoreProvider);
      final custom = (await store.addCustom(_customUrl)).entry!;
      service.results[_customUrl] = _result([
        _node('香港', address: '203.0.113.11'),
      ]);
      service.results[_primaryUrl] = _result([
        _node('香港', address: '203.0.113.1'),
        _node('智利-直连', address: '203.0.113.2'),
      ]);
      await refresh();
      final nodes = container.read(nodesProvider).nodes;
      expect(nodes.where((n) => n.name == '香港').length, 2);
      final customHongKong = nodes.firstWhere(
        (n) => n.name == '香港' && n.subscriptionId == custom.id,
      );
      expect(
        await container
            .read(nodesProvider.notifier)
            .selectNode(customHongKong),
        isTrue,
      );
      // 落盘的记录认得出是手动加订阅那条（订阅 id＋去重键），不是主订阅那条。
      final saved = await SelectedNodeStore(prefs: testPrefs).load();
      expect(saved?.subscriptionId, custom.id);
      expect(saved?.name, '香港');
      expect(saved?.dedupKey, customHongKong.dedupKey);

      await restart();
      await refresh();
      // 恢复回来的是“香港”，不是默认的第一个直连（智利-直连）。
      // 注意：同名节点跨订阅时名字状态分不出两条，恢复后取第一条同名
      // 节点——这是名字状态的既有限制（会话内手动点第二条同名节点也
      // 一样：selectedNodeName 只有一个名字，getter 取第一条），
      // 不是本次恢复的回落；去重键一级的匹配在上面那步已验证。
      expect(
        container.read(nodesProvider).selectedNode?.name,
        '香港',
      );
    });

    test('改名后重启：选中跟着新名字走', () async {
      await refresh();
      final japan = container
          .read(nodesProvider)
          .nodes
          .firstWhere((n) => n.name == '日本-直连');
      await container.read(nodesProvider.notifier).selectNode(japan);
      expect(
        await container.read(nodesProvider.notifier).updateNodeOverride(
          japan,
          {'name': '日本-改名'},
        ),
        isNull,
      );
      expect(
        container.read(nodesProvider).selectedNode?.name,
        '日本-改名',
      );

      await restart();
      await refresh();
      expect(
        container.read(nodesProvider).selectedNode?.name,
        '日本-改名',
      );
    });

    test('退出登录清掉落盘的选中', () async {
      await refresh();
      final japan = container
          .read(nodesProvider)
          .nodes
          .firstWhere((n) => n.name == '日本-直连');
      await container.read(nodesProvider.notifier).selectNode(japan);
      expect(
        await SelectedNodeStore(prefs: testPrefs).load(),
        isNotNull,
      );
      await container.read(nodesProvider.notifier).clear();
      expect(
        await SelectedNodeStore(prefs: testPrefs).load(),
        isNull,
      );
    });
  });
}
