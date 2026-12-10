// 0.1.30：订阅刷新卡死回归测试。
//
// 用户 2026-11-30 真机报：我的页“订阅更新”一直显示“刷新中…”
// （上次更新 22:08，8 分钟没动）。
// 根因：订阅拉取的 Dio 只设了 send/receive 超时各 15 秒，没设
// connectTimeout（Dio 5 不设就是不限时），TCP 建连被黑洞时
// fetchNodes 永不返回，refresh() 不结束，按钮 finally 里的复位
// 跑不到。
// 修法：两处 Dio GET 补 connectTimeout 15 秒＋单条拉取 60 秒总闸
// （fetchNodes 内一道、_fetchIntoCache 整条链一道）。
//
// 测试不用真实黑洞地址 10.255.255.1（沙箱网络不可靠、真等 15 秒
// 太慢）：永不返回的拦截器就是黑洞的等价物——Dio 层收不到任何响应。
import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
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

const _url =
    'https://example.com/x9f2/sub_0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
const _customUrl = 'https://example.com/custom/sub_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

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

/// 记下每次请求的 options 再按给定正文回 200 的假 Dio。
Dio _captureDio(List<RequestOptions> seen, String body) {
  final dio = Dio();
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        seen.add(options);
        handler.resolve(
          Response<String>(
            requestOptions: options,
            statusCode: 200,
            data: body,
            headers: Headers.fromMap({}),
          ),
        );
      },
    ),
  );
  return dio;
}

/// 黑洞 Dio：请求进来就不再回（拦截器永不 resolve/reject），
///
/// 等价于 TCP 建连被黑洞——Dio 层收不到任何响应。
Dio _blackholeDio() {
  final dio = Dio();
  dio.interceptors.add(
    InterceptorsWrapper(onRequest: (options, handler) {
      // 故意不调 handler：请求永远挂起。
    }),
  );
  return dio;
}

/// 可翻转的订阅服务：不挂时返回空节点成功，挂起时永不返回。
class _FlippableService extends SubscriptionService {
  bool hang = false;

  @override
  Future<String?> readSubscriptionUrl() async => null;

  @override
  Future<NodeListResult> fetchNodes({required String subscriptionUrl}) {
    if (hang) return Completer<NodeListResult>().future;
    return Future.value(
      const NodeListResult(
        nodes: [],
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

  group('Dio 超时口径', () {
    test('fetch() 的 options 带 connectTimeout 5 秒', () async {
      final seen = <RequestOptions>[];
      final body = await File('test/fixtures/singbox_137.json').readAsString();
      final service = SubscriptionService(
        dio: _captureDio(seen, body),
        storage: _FakeSecureStorage(),
      );
      await service.fetch(_url);
      expect(seen, hasLength(1));
      // 0.1.31：15 秒 → 5 秒（健康建连 <1 秒；单格式卡住时 5 秒断开）。
      expect(seen.first.connectTimeout, const Duration(seconds: 5));
      expect(seen.first.sendTimeout, const Duration(seconds: 15));
      expect(seen.first.receiveTimeout, const Duration(seconds: 15));
    });

    test('fetchNodes() 的 options 带 connectTimeout 5 秒', () async {
      final seen = <RequestOptions>[];
      final body = await File('test/fixtures/singbox_137.json').readAsString();
      final service = SubscriptionService(
        dio: _captureDio(seen, body),
        storage: _FakeSecureStorage(),
      );
      final result = await service.fetchNodes(subscriptionUrl: _url);
      expect(result.nodes.length, 4);
      expect(seen, hasLength(1));
      expect(seen.first.connectTimeout, const Duration(seconds: 5));
    });

    test('默认总闸是 60 秒', () {
      expect(
        SubscriptionService().fetchNodesTimeout,
        const Duration(seconds: 60),
      );
    });

    test('黑洞 Dio：fetchNodes 在总闸内抛网络错，不无限等', () async {
      final service = SubscriptionService(
        dio: _blackholeDio(),
        storage: _FakeSecureStorage(),
        // 注入短总闸：不断言 60 秒本身，只证明总闸会触发。
        fetchNodesTimeout: const Duration(milliseconds: 200),
      );
      final stopwatch = Stopwatch()..start();
      await expectLater(
        () => service.fetchNodes(subscriptionUrl: _url),
        throwsA(
          isA<SubscriptionException>()
              .having((e) => e.kind, 'kind', SubscriptionErrorKind.network)
              .having((e) => e.message, 'message', '网络不通，稍后重试'),
        ),
      );
      stopwatch.stop();
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 5)));
    });
  });

  group('NodesNotifier.refresh 总闸', () {
    test('某条订阅挂起时 refresh() 仍在限时内结束、记网络错', () async {
      final service = _FlippableService()..hang = true;
      final store = SubscriptionStore(storage: _FakeSecureStorage());
      await store.addCustom(_customUrl);
      final container = ProviderContainer(
        overrides: [
          subscriptionServiceProvider.overrideWithValue(service),
          subscriptionStoreProvider.overrideWithValue(store),
          // 注入短总闸：不断言 60 秒本身，只证明总闸会触发。
          nodesProvider.overrideWith(
            () => NodesNotifier(fetchGate: const Duration(milliseconds: 300)),
          ),
        ],
      );
      addTearDown(container.dispose);
      final stopwatch = Stopwatch()..start();
      await container.read(nodesProvider.notifier).refresh();
      stopwatch.stop();
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 5)));
      final state = container.read(nodesProvider);
      expect(state.status, isNot(NodesStatus.loading));
      expect(state.errorMessage, '网络不通，稍后重试');
    });
  });

  group('我的页刷新按钮复位', () {
    testWidgets('订阅挂起时点刷新：按钮先转、随后恢复成“刷新订阅”', (
      tester,
    ) async {
      final service = _FlippableService();
      final store = SubscriptionStore(storage: _FakeSecureStorage());
      await store.addCustom(_customUrl);
      final container = ProviderContainer(
        overrides: [
          subscriptionServiceProvider.overrideWithValue(service),
          subscriptionStoreProvider.overrideWithValue(store),
          // 真 notifier 的 refresh 路径还会读单节点 store 与节点改动
          // store，默认走真 flutter_secure_storage（MethodChannel）——
          // testWidgets 的 FakeAsync 里这路调用等不到回包，会把测试
          // 卡死在第一次 refresh（探针已定位：A2 之后无 A3）；
          // 这里用假存储盖掉，只测刷新逻辑本身。
          singleNodeStoreProvider.overrideWithValue(
            SingleNodeStore(storage: _FakeSecureStorage()),
          ),
          nodeOverrideStoreProvider.overrideWithValue(
            NodeOverrideStore(storage: _FakeSecureStorage()),
          ),
          nodesProvider.overrideWith(
            () => NodesNotifier(fetchGate: const Duration(milliseconds: 300)),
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
      // 先拉一次成功进 loaded（不然我的页守着 initial 不让点刷新）。
      await container.read(nodesProvider.notifier).refresh();
      expect(container.read(nodesProvider).status, NodesStatus.loaded);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: MePage(appName: '哲学系'))),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('刷新订阅'), findsOneWidget);

      // 再点一次，这回订阅挂起（黑洞）。
      service.hang = true;
      await tester.tap(find.text('刷新订阅'));
      await tester.pump();
      expect(find.text('刷新中…'), findsOneWidget);
      // 假时钟走过总闸：刷新结束，按钮恢复（不再是“刷新中…”）。
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(find.text('刷新订阅'), findsOneWidget);
      expect(find.text('刷新中…'), findsNothing);
    });
  });
}
