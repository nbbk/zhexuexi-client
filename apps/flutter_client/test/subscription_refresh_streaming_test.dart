// 0.1.31：订阅逐条独立刷新（③）的回归测试。
//
// 用户 2026-12-01 真机报：订阅刷新变慢——以前最多几秒，现在转几十秒
// 才成功。根因已定：refresh() 对各条订阅 Future.wait 并行拉、整批
// 完才出结果，一条慢的（第三方订阅 susb.cccloud.cf）把整批拖住了，
// 我们的订阅本身不慢。
// 修法：每条拉完自己的节点就立即重建一次状态（_rebuildIncremental，
// 串行链防互相覆盖），慢的/失败的那条只影响自己。
//
// 测试：两条自定义订阅——快的立刻回节点、慢的永不返回；注入短总闸。
// 断言快的节点在中间态已出现、且当时 refresh() 还没结束（慢的总闸
// 没到）；最终态快节点在、慢的那条记“网络不通，稍后重试”。
// widget 级再断我的页：慢的那条挂起时点刷新，快的那条新节点先出来、
// 按钮仍显示“刷新中…”，走过总闸后按钮恢复、慢的那条记错。
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' as mui;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zhexuexi_client/core/node_model.dart';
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

const _fastUrl = 'https://fast.example.com/sub_fast';
const _slowUrl = 'https://slow.example.com/sub_slow';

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

Node _node(String name, String address) => Node(
  name: name,
  protocol: NodeProtocol.vless,
  address: address,
  port: 443,
  source: NodeSource.direct,
);

/// 两速订阅服务：快的立刻回节点（名字按 [fastRound] 换，证明是新结果
/// 不是旧缓存），慢的挂起时永不返回（黑洞）。
class _TwoSpeedService extends SubscriptionService {
  bool hangSlow = false;
  int fastRound = 1;

  @override
  Future<String?> readSubscriptionUrl() async => null;

  @override
  Future<NodeListResult> fetchNodes({required String subscriptionUrl}) {
    if (subscriptionUrl == _slowUrl) {
      if (hangSlow) return Completer<NodeListResult>().future;
      return Future.value(
        NodeListResult(
          nodes: [_node('慢节点-第1轮', '203.0.113.2')],
          failedCount: 0,
          userinfo: null,
          format: SubscriptionFormat.singbox,
        ),
      );
    }
    return Future.value(
      NodeListResult(
        nodes: [_node('快节点-第$fastRound轮', '203.0.113.1')],
        failedCount: 0,
        userinfo: null,
        format: SubscriptionFormat.singbox,
      ),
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
  Future<String> defaultPanelDomain() async => 'ccpanel.jiankong.cf';

  @override
  Future<void> logout() async {}
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  /// 两条自定义订阅（快＋慢）＋短总闸的 container。
  Future<(ProviderContainer, _TwoSpeedService)> buildContainer() async {
    final service = _TwoSpeedService();
    final store = SubscriptionStore(storage: _FakeSecureStorage());
    await store.addCustom(_fastUrl);
    await store.addCustom(_slowUrl);
    final container = ProviderContainer(
      overrides: [
        subscriptionServiceProvider.overrideWithValue(service),
        subscriptionStoreProvider.overrideWithValue(store),
        // 注入短总闸（500ms）：不断言 60 秒本身，只证明慢的那条
        // 拖不住整批、最终按总闸记错。
        nodesProvider.overrideWith(
          () => NodesNotifier(fetchGate: const Duration(milliseconds: 500)),
        ),
      ],
    );
    return (container, service);
  }

  group('逐条独立刷新（notifier 级）', () {
    test('慢的那条挂起时，快的那条先出来、整批不等慢的', () async {
      final (container, service) = await buildContainer();
      addTearDown(container.dispose);
      service.hangSlow = true;

      // 记下 refresh() 过程中的每一个状态。
      final states = <NodesState>[];
      container.listen(nodesProvider, (prev, next) => states.add(next));

      var refreshDone = false;
      final refreshFuture = container
          .read(nodesProvider.notifier)
          .refresh()
          .then((_) => refreshDone = true);

      // 等快节点出现（中间态）：最多等 2 秒，每 10ms 看一眼。
      var foundFast = false;
      for (var i = 0; i < 200; i++) {
        if (states.any(
          (s) => s.nodes.any((n) => n.name == '快节点-第1轮'),
        )) {
          foundFast = true;
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(foundFast, isTrue, reason: '快的节点应在中间态先出来');
      // 快节点出来时慢的那条还没到总闸（500ms），refresh() 不应已结束。
      expect(
        refreshDone,
        isFalse,
        reason: '一条慢的不能拖住整批：快节点出来时 refresh() 还没结束才对',
      );

      await refreshFuture;
      final state = container.read(nodesProvider);
      expect(state.status, NodesStatus.loaded);
      expect(state.nodes.any((n) => n.name == '快节点-第1轮'), isTrue);
      // 慢的那条只影响自己：摘要里记网络错，节点数 0。
      final slowSummary = state.subscriptionSummaries.firstWhere(
        (s) => s.nodeCount == 0 && s.errorMessage != null,
      );
      expect(slowSummary.errorMessage, '网络不通，稍后重试');
      // 快的那条摘要正常：1 个节点、无错。
      final fastSummary = state.subscriptionSummaries.firstWhere(
        (s) => s.nodeCount == 1,
      );
      expect(fastSummary.errorMessage, isNull);
    });

    test('两条都快时一次刷新全出来', () async {
      final (container, _) = await buildContainer();
      addTearDown(container.dispose);
      await container.read(nodesProvider.notifier).refresh();
      final state = container.read(nodesProvider);
      expect(state.status, NodesStatus.loaded);
      expect(
        state.nodes.map((n) => n.name).toSet(),
        {'快节点-第1轮', '慢节点-第1轮'},
      );
      expect(state.subscriptionSummaries.every((s) => s.errorMessage == null), isTrue);
    });
  });

  group('逐条独立刷新（我的页 widget 级）', () {
    testWidgets('慢的那条挂起时点刷新：快的新节点先出来、按钮仍转', (
      tester,
    ) async {
      final service = _TwoSpeedService();
      final store = SubscriptionStore(storage: _FakeSecureStorage());
      await store.addCustom(_fastUrl);
      await store.addCustom(_slowUrl);
      final container = ProviderContainer(
        overrides: [
          subscriptionServiceProvider.overrideWithValue(service),
          subscriptionStoreProvider.overrideWithValue(store),
          // 真 notifier 的 refresh 路径还会读单节点 store 与节点改动
          // store，默认走真 flutter_secure_storage（MethodChannel）——
          // testWidgets 的 FakeAsync 里这路调用等不到回包，会把测试
          // 卡死；这里用假存储盖掉，只测刷新逻辑本身（0.1.30 的教训）。
          singleNodeStoreProvider.overrideWithValue(
            SingleNodeStore(storage: _FakeSecureStorage()),
          ),
          nodeOverrideStoreProvider.overrideWithValue(
            NodeOverrideStore(storage: _FakeSecureStorage()),
          ),
          nodesProvider.overrideWith(
            () => NodesNotifier(fetchGate: const Duration(milliseconds: 500)),
          ),
          announcementServiceProvider.overrideWithValue(
            _FakeAnnouncementService(),
          ),
          subscriptionAutoRefreshProvider.overrideWithValue(
            _FakeAutoRefresh(),
          ),
          authProvider.overrideWith(() => _StubAuthNotifier()),
        ],
      );
      addTearDown(container.dispose);
      // 先拉一次成功进 loaded（快慢两条都不挂起）。
      await container.read(nodesProvider.notifier).refresh();
      expect(container.read(nodesProvider).status, NodesStatus.loaded);
      expect(
        container.read(nodesProvider).nodes.map((n) => n.name).toSet(),
        {'快节点-第1轮', '慢节点-第1轮'},
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          // 刷新成功后 _onRefresh 会弹 SnackBar（“订阅已更新”）：
          // 用 material_ui 的 MaterialApp＋Scaffold（真应用同款，
          // 自带 material_ui 的 ScaffoldMessenger）；Flutter 的
          // MaterialApp/Scaffold 在这里接不住 material_ui 的 SnackBar
          //（me_page_test 同款写法）。
          child: mui.MaterialApp(
            home: mui.Scaffold(body: const MePage(appName: '哲学系')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('刷新订阅'), findsOneWidget);

      // 再点一次：这回慢的那条挂起，快的那条换名（第 2 轮）。
      service.hangSlow = true;
      service.fastRound = 2;
      await tester.tap(find.text('刷新订阅'));
      await tester.pump();
      expect(find.text('刷新中…'), findsOneWidget);
      // 假时钟走 100ms（还没到 500ms 总闸）：快的那条新节点已出来
      // （第 2 轮的名字，证明是新结果不是旧缓存），按钮仍在转。
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(
        container.read(nodesProvider).nodes.any((n) => n.name == '快节点-第2轮'),
        isTrue,
      );
      expect(find.text('刷新中…'), findsOneWidget);
      // 假时钟走过总闸：刷新结束，按钮恢复；慢的那条记网络错。
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(find.text('刷新订阅'), findsOneWidget);
      expect(find.text('刷新中…'), findsNothing);
      final state = container.read(nodesProvider);
      expect(state.nodes.any((n) => n.name == '快节点-第2轮'), isTrue);
      expect(
        state.subscriptionSummaries.any(
          (s) => s.errorMessage == '网络不通，稍后重试',
        ),
        isTrue,
      );
    });
  });
}
