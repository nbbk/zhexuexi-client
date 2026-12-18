// 0.1.101：多订阅同名节点六卡跟随导入订阅，不串主订阅。
import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zhexuexi_client/core/node_model.dart';
import 'package:zhexuexi_client/core/userinfo.dart';
import 'package:zhexuexi_client/services/nodes_notifier.dart';
import 'package:zhexuexi_client/services/subscription_parser.dart';
import 'package:zhexuexi_client/services/subscription_service.dart';
import 'package:zhexuexi_client/services/subscription_store.dart';

Node _node(String subId, String subName, String address) => Node(
  name: '美国01-直连',
  protocol: NodeProtocol.vless,
  address: address,
  port: 443,
  uuidOrPassword: '11111111-2222-3333-4444-555555555555',
  tls: true,
  sni: 'example.com',
  source: NodeSource.direct,
  subscriptionId: subId,
  subscriptionName: subName,
);

void main() {
  _restartRestoreTest();
  final primary = _node('primary', '主订阅', '203.0.113.1');
  final imported = _node('custom_1', '导入订阅', '203.0.113.2');
  final converted = _node('custom_2', '转换订阅', '203.0.113.3');
  final primaryInfo = SubscriptionUserinfo.parse(
    'upload=100; download=200; total=1000; expire=1893456000',
  );
  final importedInfo = SubscriptionUserinfo.parse(
    'upload=1073741824; download=1073741824; total=10737418240; '
    'expire=1893456000',
  );
  NodesState state(String? subId) => NodesState(
    nodes: [primary, imported, converted],
    userinfo: primaryInfo,
    status: NodesStatus.loaded,
    selectedNodeName: '美国01-直连',
    selectedSubscriptionId: subId,
    subscriptionSummaries: [
      SubscriptionSummary(
        id: 'primary',
        name: '主订阅',
        isPrimary: true,
        enabled: true,
        nodeCount: 1,
        userinfo: primaryInfo,
      ),
      SubscriptionSummary(
        id: 'custom_1',
        name: '导入订阅',
        isPrimary: false,
        enabled: true,
        nodeCount: 1,
        userinfo: importedInfo,
      ),
      const SubscriptionSummary(
        id: 'custom_2',
        name: '转换订阅',
        isPrimary: false,
        enabled: true,
        nodeCount: 1,
      ),
    ],
  );

  test('同名节点选导入订阅：六卡显示导入订阅数据', () {
    final s = state('custom_1');
    expect(s.selectedNode?.subscriptionId, 'custom_1');
    expect(s.homeTraffic.userinfo?.used, 2147483648);
    expect(s.homeTraffic.subscriptionName, '导入订阅');
    expect(s.isSelectedNode(imported), isTrue);
    expect(s.isSelectedNode(primary), isFalse);
  });

  test('同名节点选主订阅：六卡显示主订阅数据', () {
    final s = state('primary');
    expect(s.homeTraffic.userinfo?.used, 300);
    expect(s.homeTraffic.isPrimary, isTrue);
  });

  test('转换订阅无流量统计保持现状：不冒充主订阅', () {
    final s = state('custom_2');
    expect(s.homeTraffic.userinfo, isNull);
    expect(s.homeTraffic.subscriptionName, '转换订阅');
  });
}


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
  }) async => _map.remove(key);
}

/// 第一条订阅立即返回，第二条（导入）挂起后才返回同名节点。
class _TwoSubService extends SubscriptionService {
  final gate = Completer<void>();
  @override
  Future<String?> readSubscriptionUrl() async => null;
  @override
  Future<NodeListResult> fetchNodes({required String subscriptionUrl}) async {
    final imported = subscriptionUrl.contains('imported');
    if (imported) await gate.future;
    return NodeListResult(
      nodes: [
        Node(
          name: '美国01-直连',
          protocol: NodeProtocol.vless,
          address: imported ? '203.0.113.2' : '203.0.113.1',
          port: 443,
          uuidOrPassword: '11111111-2222-3333-4444-555555555555',
          tls: true,
          sni: 'example.com',
          source: NodeSource.direct,
        ),
      ],
      failedCount: 0,
      userinfo: SubscriptionUserinfo(
        upload: imported ? 2000 : 100,
        download: 0,
        total: imported ? 10000 : 1000,
        expire: 1893456000,
      ),
      format: SubscriptionFormat.singbox,
    );
  }
}

void _restartRestoreTest() {
  test('重启恢复：导入订阅晚到齐也恢复上次选中，六卡跟随', () async {
    final service = _TwoSubService();
    final store = SubscriptionStore(storage: _FakeSecureStorage());
    await store.addCustom('https://sub.example.com/first');
    final added = await store.addCustom('https://sub.example.com/imported');
    final importedId = added.entry!.id;
    // 上次退出选的是导入订阅的同名节点。
    SharedPreferences.setMockInitialValues({
      'selected_node_v1': jsonEncode({
        'sub': importedId,
        'key': 'vless|203.0.113.2|443|'
            '11111111-2222-3333-4444-555555555555|example.com|tcp|||||||',
        'name': '美国01-直连',
      }),
    });
    final container = ProviderContainer(
      overrides: [
        subscriptionServiceProvider.overrideWithValue(service),
        subscriptionStoreProvider.overrideWithValue(store),
      ],
    );
    addTearDown(container.dispose);
    final refresh = container.read(nodesProvider.notifier).refresh();
    // 第一条先到齐：默认选中它（导入还没回来）。
    for (var i = 0; i < 200; i++) {
      if (container.read(nodesProvider).nodes.isNotEmpty) break;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(container.read(nodesProvider).nodes, isNotEmpty);
    // 导入订阅到齐：恢复上次选中，不被先到的默认锁死。
    service.gate.complete();
    await refresh;
    final state = container.read(nodesProvider);
    expect(state.selectedSubscriptionId, importedId);
    expect(state.selectedNode?.address, '203.0.113.2');
    expect(state.homeTraffic.userinfo?.used, 2000);
  });
}
