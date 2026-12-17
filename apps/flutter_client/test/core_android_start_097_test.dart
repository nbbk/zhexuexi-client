// 0.1.97 定向测试：安卓 VpnService 式异步状态投递。
// startVpn()/stopVpn() 立即返回，状态事件稍后才到；
// 0.1.96 等「任意终态」会把启动前旧 stopped 误判为
// 启动失败（真机：运行中却弹「代理核心启动失败」）。
import 'dart:async';
import 'dart:io';

import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zhexuexi_client/core/clash_api_client.dart';
import 'package:zhexuexi_client/core/config_validator.dart';
import 'package:zhexuexi_client/core/geoip_database.dart';
import 'package:zhexuexi_client/core/node_model.dart';
import 'package:zhexuexi_client/core/routing_mode.dart';
import 'package:zhexuexi_client/core/singbox_core.dart';

class _AndroidPlugin extends FlutterSingBox {
  final _states = StreamController<ProxyState>.broadcast();
  final _logs = StreamController<List<ClientLog>>.broadcast();
  final calls = <String>[];
  ProxyState? nextStartOutcome;

  @override
  Stream<ProxyState> get proxyStateStream => _states.stream;
  @override
  Stream<List<ClientLog>> get logStream => _logs.stream;
  @override
  Future<void> init() async {}

  void _emitLater(ProxyState state) {
    unawaited(
      Future<void>.delayed(const Duration(milliseconds: 50), () {
        if (!_states.isClosed) _states.add(state);
      }),
    );
  }

  @override
  Future<void> startVpn() async {
    calls.add('start');
    // 安卓口径：立即返回，starting/started 稍后投递。
    _emitLater(const ProxyStarting());
    _emitLater(nextStartOutcome ?? const ProxyStarted());
    nextStartOutcome = null;
  }

  @override
  Future<void> stopVpn() async {
    calls.add('stop');
    _emitLater(const ProxyStopping());
    _emitLater(const ProxyStopped());
  }

  @override
  Future<void> serviceReload() async {
    calls.add('reload');
    _emitLater(const ProxyStarted());
  }
}

class _Validator implements ConfigValidator {
  @override
  Future<List<String>> validate(Map<String, dynamic> config) async => const [];
}

class _Geoip implements GeoipDatabase {
  @override
  Future<String> ensure() async => '/tmp/geoip.srs';
  @override
  Future<String> ensureGeosite() async => '/tmp/geosite.srs';
  @override
  Future<String?> existingPath() async => '/tmp/geoip.srs';
  @override
  Future<String?> existingGeositePath() async => '/tmp/geosite.srs';
}

class _Api extends ClashApiClient {
  @override
  Future<TrafficSample> trafficSample({
    Duration timeout = const Duration(seconds: 5),
  }) async => const TrafficSample(up: 0, down: 0);
  @override
  Future<ProxyDelayResult> proxyDelayDetailed(
    String proxyName, {
    Duration timeout = const Duration(seconds: 5),
    String url = ClashApiClient.speedTestUrl,
  }) async => const ProxyDelayResult(delay: 10);
}

Node _node() => Node(
  name: '甲',
  protocol: NodeProtocol.vless,
  address: '203.0.113.1',
  port: 443,
  source: NodeSource.direct,
  uuidOrPassword: '11111111-2222-3333-4444-555555555555',
  tls: true,
  sni: 'example.com',
);

void main() {
  late Directory tmp;
  late _AndroidPlugin plugin;
  late CoreService core;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('core097-');
    plugin = _AndroidPlugin();
    core = CoreService(
      plugin: plugin,
      validator: _Validator(),
      usingConfigPath: () async => '${tmp.path}/using_config.json',
      ensureSelectedProfile: (_) async {},
      clashApiClient: _Api(),
      geoipDatabase: _Geoip(),
      probeWarmup: Duration.zero,
      probeRetryDelay: Duration.zero,
      realTrafficProbe: () async => true,
      operationTimeout: const Duration(seconds: 2),
    );
    await core.init();
    await core.applyNodes([_node()], mode: RoutingMode.direct);
  });

  tearDown(() async {
    core.dispose();
    await tmp.delete(recursive: true);
  });

  test('安卓异步 started 事件不误报启动失败', () async {
    await core.start();
    expect(core.status, CoreStatus.started);
    expect(plugin.calls, ['start']);
  });

  test('安卓异步 stopped 事件后 stop 才返回', () async {
    await core.start();
    await core.stop();
    expect(core.status, CoreStatus.stopped);
    expect(plugin.calls, ['start', 'stop']);
  });

  test('安卓重复 start 同配置不重调插件不误报', () async {
    await core.start();
    await core.start();
    expect(core.status, CoreStatus.started);
    expect(plugin.calls.where((c) => c == 'start').length, 1);
  });

  test('安卓真启动失败仍准确报错', () async {
    plugin.nextStartOutcome = const ProxyStopped(errMessage: 'vpn denied');
    await expectLater(core.start(), throwsA(isA<StateError>()));
    expect(core.status, CoreStatus.error);
  });

  test('安卓开关反复切换不误报', () async {
    for (var i = 0; i < 3; i++) {
      await core.start();
      expect(core.status, CoreStatus.started);
      await core.stop();
      expect(core.status, CoreStatus.stopped);
    }
  });
}
