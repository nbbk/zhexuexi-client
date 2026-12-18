// 0.1.98 定向测试：打开客户端即显示订阅节点与订阅信息。
//
// 根因：0.1.95 tab 懒构建后节点页不在启动时构建，它 initState
// 里的 refresh() 不再触发；启动只剩 24 小时自动更新，0.1.96 的
// 落盘缓存秒开也挂在 refresh() 里——打开客户端首页六卡与节点
// 列表空白，点一下节点页才显示（三端同症）。
// 修法：main 启动即 refresh()（先显缓存、后台刷新）；notifier
// 合并并发 refresh 成一轮（启动/自动更新/节点页首次进入/手动）。
//
// 本测试按 main 的启动口径直接调 refresh()，不进节点页：
// 缓存节点与 userinfo 在网络回来前就进状态，刷新后更新为新值；
// 并发 refresh 只拉一轮，完成后下一次照常拉。
import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zhexuexi_client/core/node_model.dart';
import 'package:zhexuexi_client/core/userinfo.dart';
import 'package:material_ui/material_ui.dart' as mui;
import 'package:zhexuexi_client/features/me/me_page.dart';
import 'package:zhexuexi_client/services/announcement_service.dart';
import 'package:zhexuexi_client/services/auth_notifier.dart';
import 'package:zhexuexi_client/services/node_override_store.dart';
import 'package:zhexuexi_client/services/nodes_notifier.dart';
import 'package:zhexuexi_client/services/single_node_store.dart';
import 'package:zhexuexi_client/services/subscription_auto_refresh.dart';
import 'package:zhexuexi_client/services/subscription_parser.dart';
import 'package:zhexuexi_client/services/subscription_service.dart';
import 'package:zhexuexi_client/services/subscription_store.dart';

const _url = 'https://sub.example.com/sub_test';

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

/// 可挂起的订阅服务：fetchCount 记拉取轮数，gate 非空时等它完成。
class _GatedService extends SubscriptionService {
  int fetchCount = 0;
  Completer<void>? gate;
  String nodeName = '新节点';
  int usedBytes = 200;

  @override
  Future<String?> readSubscriptionUrl() async => null;

  @override
  Future<NodeListResult> fetchNodes({required String subscriptionUrl}) async {
    fetchCount++;
    final g = gate;
    if (g != null) await g.future;
    return NodeListResult(
      nodes: [
        Node(
          name: nodeName,
          protocol: NodeProtocol.vless,
          address: '203.0.113.9',
          port: 443,
          source: NodeSource.direct,
        ),
      ],
      failedCount: 0,
      userinfo: SubscriptionUserinfo(
        upload: usedBytes,
        download: 0,
        total: 1000,
        expire: 1893456000,
      ),
      format: SubscriptionFormat.singbox,
    );
  }
}

class _FakeAnnouncementService extends AnnouncementService {
  @override
  Future<String?> fetchNotice() async => null;

  @override
  Future<List<Announcement>> fetchAnnouncements() async => const [];
}

class _FakeAutoRefresh extends SubscriptionAutoRefresh {
  @override
  Future<bool> maybeRefresh({
    required Future<void> Function() refresh,
    required bool Function() didSucceed,
    required bool hasBinding,
  }) async => false;

  @override
  Future<void> markRefreshed() async {}
}

class _StubAuthNotifier extends AuthNotifier {
  @override
  AuthState build() => const AuthState(username: 'tester');

  @override
  Future<void> restore() async {}

  @override
  Future<String> defaultPanelDomain() async => 'panel.example.com';

  @override
  Future<void> logout() async {}
}

Future<void> _waitFor(bool Function() condition) async {
  for (var i = 0; i < 200; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('等待条件超时');
}

void main() {
  test('启动 refresh：网络回来前先显缓存节点与订阅信息，回来后更新', () async {
    final service = _GatedService()..gate = Completer<void>();
    final store = SubscriptionStore(storage: _FakeSecureStorage());
    final added = await store.addCustom(_url);
    final entryId = added.entry!.id;
    // 落盘缓存（0.1.96 格式）：缓存节点＋userinfo 已用 100/总量 1000。
    SharedPreferences.setMockInitialValues({
      'subscription_nodes_cache_v1': jsonEncode({
        entryId: {
          'nodes': [
            {
              'name': '缓存节点',
              'protocol': 'vless',
              'address': '203.0.113.8',
              'port': 443,
              'source': 'direct',
              'subscriptionId': entryId,
              'subscriptionName': added.entry!.name,
            },
          ],
          'failedCount': 0,
          'format': 'singbox',
          'lastUpdated': 1766000000000,
          'userinfo': {
            'upload': 100,
            'download': 0,
            'total': 1000,
            'expire': 1893456000,
          },
        },
      }),
    });
    final container = ProviderContainer(
      overrides: [
        subscriptionServiceProvider.overrideWithValue(service),
        subscriptionStoreProvider.overrideWithValue(store),
      ],
    );
    addTearDown(container.dispose);

    // main 启动口径：不进节点页，直接 refresh()，不等待网络。
    var refreshDone = false;
    final refreshFuture = container
        .read(nodesProvider.notifier)
        .refresh()
        .then((_) => refreshDone = true);

    // 网络还没回来：缓存节点与订阅信息已进状态（首页六卡数据源）。
    await _waitFor(
      () => container
          .read(nodesProvider)
          .nodes
          .any((n) => n.name == '缓存节点'),
    );
    final cached = container.read(nodesProvider);
    expect(refreshDone, isFalse, reason: '缓存应在网络刷新完成前先显示');
    expect(cached.status, NodesStatus.loaded);
    expect(cached.subscriptionSummaries.single.userinfo?.upload, 100);
    expect(cached.homeTraffic.userinfo?.total, 1000);

    // 网络回来：更新为新节点与新用量。
    service.gate!.complete();
    await refreshFuture;
    final updated = container.read(nodesProvider);
    expect(updated.nodes.map((n) => n.name), ['新节点']);
    expect(updated.subscriptionSummaries.single.userinfo?.upload, 200);
  });

  test('并发 refresh 合并成一轮，完成后下一次照常拉', () async {
    SharedPreferences.setMockInitialValues({});
    final service = _GatedService()..gate = Completer<void>();
    final store = SubscriptionStore(storage: _FakeSecureStorage());
    await store.addCustom(_url);
    final container = ProviderContainer(
      overrides: [
        subscriptionServiceProvider.overrideWithValue(service),
        subscriptionStoreProvider.overrideWithValue(store),
      ],
    );
    addTearDown(container.dispose);
    final notifier = container.read(nodesProvider.notifier);

    // 启动刷新＋自动更新＋节点页首次进入同时触发：只拉一轮。
    final futures = [notifier.refresh(), notifier.refresh(), notifier.refresh()];
    await _waitFor(() => service.fetchCount > 0);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(service.fetchCount, 1);
    service.gate!.complete();
    await Future.wait(futures);
    expect(container.read(nodesProvider).nodes.single.name, '新节点');

    // 完成后手动刷新照常再拉一轮。
    service.gate = null;
    service.nodeName = '第二轮节点';
    await notifier.refresh();
    expect(service.fetchCount, 2);
    expect(container.read(nodesProvider).nodes.single.name, '第二轮节点');
  });

  test('无缓存启动：先 loading，网络回来后节点与信息出现', () async {
    SharedPreferences.setMockInitialValues({});
    final service = _GatedService()..gate = Completer<void>();
    final store = SubscriptionStore(storage: _FakeSecureStorage());
    await store.addCustom(_url);
    final container = ProviderContainer(
      overrides: [
        subscriptionServiceProvider.overrideWithValue(service),
        subscriptionStoreProvider.overrideWithValue(store),
      ],
    );
    addTearDown(container.dispose);

    final refreshFuture = container.read(nodesProvider.notifier).refresh();
    await _waitFor(
      () => container.read(nodesProvider).status == NodesStatus.loading,
    );
    service.gate!.complete();
    await refreshFuture;
    final state = container.read(nodesProvider);
    expect(state.status, NodesStatus.loaded);
    expect(state.nodes.single.name, '新节点');
    expect(state.homeTraffic.userinfo?.upload, 200);
  });

  testWidgets('我的页刷新入口：状态未加载（initial）时点刷新先加载，不误报先绑定', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final service = _GatedService();
    final store = SubscriptionStore(storage: _FakeSecureStorage());
    await store.addCustom(_url);
    final container = ProviderContainer(
      overrides: [
        subscriptionServiceProvider.overrideWithValue(service),
        subscriptionStoreProvider.overrideWithValue(store),
        singleNodeStoreProvider.overrideWithValue(
          SingleNodeStore(storage: _FakeSecureStorage()),
        ),
        nodeOverrideStoreProvider.overrideWithValue(
          NodeOverrideStore(storage: _FakeSecureStorage()),
        ),
        announcementServiceProvider.overrideWithValue(
          _FakeAnnouncementService(),
        ),
        subscriptionAutoRefreshProvider.overrideWithValue(_FakeAutoRefresh()),
        authProvider.overrideWith(() => _StubAuthNotifier()),
      ],
    );
    addTearDown(container.dispose);
    // 启动加载还没跑：状态停在 initial（用户真机：我的页显未绑定）。
    expect(container.read(nodesProvider).status, NodesStatus.initial);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: mui.MaterialApp(
          home: mui.Scaffold(body: const MePage(appName: '哲学系')),
        ),
      ),
    );
    await tester.pump();
    await tester.ensureVisible(find.text('刷新订阅'));
    await tester.pump();
    await tester.tap(find.text('刷新订阅'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();

    expect(find.text('请先绑定订阅'), findsNothing);
    expect(container.read(nodesProvider).status, NodesStatus.loaded);
    expect(container.read(nodesProvider).nodes.single.name, '新节点');
    expect(find.text('未绑定订阅'), findsNothing);
  });
}
