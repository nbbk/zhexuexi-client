// ignore_for_file: deprecated_member_use
// 0.1.96 定向测试：核心启停串行队列、is running 自恢复、
// TUN 重建 bind 占用恢复、看门狗代次、托盘重启两项。
import 'dart:async';
import 'dart:io';

import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tray_manager/legacy.dart';
import 'package:window_manager/legacy.dart';
import 'package:zhexuexi_client/core/clash_api_client.dart';
import 'package:zhexuexi_client/core/config_validator.dart';
import 'package:zhexuexi_client/core/geoip_database.dart';
import 'package:zhexuexi_client/core/node_model.dart';
import 'package:zhexuexi_client/core/routing_mode.dart';
import 'package:zhexuexi_client/core/singbox_core.dart';
import 'package:zhexuexi_client/services/windows_tray_controller.dart';

class _FakePlugin extends FlutterSingBox {
  final _states = StreamController<ProxyState>.broadcast();
  final _logs = StreamController<List<ClientLog>>.broadcast();
  final calls = <String>[];
  final startOutcomes = <ProxyState>[];
  final reloadOutcomes = <ProxyState>[];
  Duration delay = Duration.zero;

  @override
  Stream<ProxyState> get proxyStateStream => _states.stream;
  @override
  Stream<List<ClientLog>> get logStream => _logs.stream;
  @override
  Future<void> init() async {}
  @override
  Future<void> startVpn() async {
    calls.add('start');
    await Future<void>.delayed(delay);
    _states.add(
      startOutcomes.isEmpty ? const ProxyStarted() : startOutcomes.removeAt(0),
    );
  }

  @override
  Future<void> stopVpn() async {
    calls.add('stop');
    await Future<void>.delayed(delay);
    _states.add(const ProxyStopped());
  }

  @override
  Future<void> serviceReload() async {
    calls.add('reload');
    await Future<void>.delayed(delay);
    _states.add(
      reloadOutcomes.isEmpty
          ? const ProxyStarted()
          : reloadOutcomes.removeAt(0),
    );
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

class _WindowOps implements TrayWindowOps {
  @override
  void addListener(WindowListener listener) {}
  @override
  Future<void> ensureInitialized() async {}
  @override
  Future<void> setPreventClose(bool value) async {}
  @override
  Future<void> hide() async {}
  @override
  Future<void> show() async {}
  @override
  Future<void> focus() async {}
  @override
  Future<void> destroy() async {}
}

class _TrayOps implements TrayIconOps {
  Menu? menu;
  @override
  void addListener(TrayListener listener) {}
  @override
  Future<void> setIcon(String assetPath) async {}
  @override
  Future<void> setToolTip(String toolTip) async {}
  @override
  Future<void> setTitle(String title) async {}
  @override
  Future<void> setContextMenu(Menu m) async => menu = m;
  @override
  Future<void> popUpContextMenu() async {}
  @override
  Future<void> destroy() async {}
}

void main() {
  late Directory tmp;
  late _FakePlugin plugin;
  late CoreService core;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('core096-');
    plugin = _FakePlugin();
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

  test('快速连点 start/stop/start 串行执行不失败', () async {
    plugin.delay = const Duration(milliseconds: 30);
    final ops = [core.start(), core.stop(), core.start()];
    await Future.wait(ops);
    expect(core.status, CoreStatus.started);
    expect(plugin.calls, ['start', 'stop', 'start']);
  });

  test('重复 start 同配置只调一次插件', () async {
    await core.start();
    await core.start();
    expect(core.status, CoreStatus.started);
    expect(plugin.calls.where((c) => c == 'start').length, 1);
  });

  test('start 报 singbox is running 时重载恢复成功', () async {
    plugin.startOutcomes.add(
      const ProxyStopped(errMessage: 'start failed: singbox is running'),
    );
    await core.start();
    expect(core.status, CoreStatus.started);
    expect(plugin.calls, ['start', 'reload']);
  });

  test('TUN 重建 bind 占用时停净再启恢复', () async {
    await core.start();
    plugin.reloadOutcomes.add(
      const ProxyStopped(
        errMessage: 'listen tcp 127.0.0.1:49914: bind: address already in use',
      ),
    );
    final result = await core.applyNodes(
      [_node()],
      mode: RoutingMode.direct,
      tunEnabled: true,
    );
    expect(result.ok, isTrue);
    expect(core.status, CoreStatus.started);
    expect(plugin.calls, ['start', 'reload', 'stop', 'start']);
  });

  test('系统代理/TUN 反复重建配置不变不重载、变了才重载', () async {
    await core.start();
    await core.applyNodes([_node()], mode: RoutingMode.direct);
    expect(plugin.calls.where((c) => c == 'reload').length, 0);
    await core.applyNodes([_node()], mode: RoutingMode.direct, tunEnabled: true);
    await core.applyNodes([_node()], mode: RoutingMode.direct);
    expect(plugin.calls.where((c) => c == 'reload').length, 2);
    expect(core.status, CoreStatus.started);
  });

  test('看门狗旧代次不拉起已被手动停的核心', () async {
    await core.start();
    final generation = core.operationGeneration;
    await core.stop();
    await core.start(isRetry: true, expectedGeneration: generation);
    expect(core.status, CoreStatus.stopped);
  });

  test('托盘重启核心与重启客户端两项可见可分发', () async {
    final tray = _TrayOps();
    final c = DesktopTrayController(
      windowOps: _WindowOps(),
      trayOps: tray,
      isWindows: () => true,
      isMacOS: () => false,
      exitProcess: (_) {},
    );
    final hits = <String>[];
    c.onRestartCore = () async => hits.add('core');
    c.onRestartClient = () async => hits.add('client');
    await c.init();
    c.updateState(const TrayMenuState(proxyRunning: true));
    final items = c.buildMenu().items!;
    MenuItem item(String key) => items.firstWhere((i) => i.key == key);
    expect(item(DesktopTrayController.restartCoreKey).disabled, isFalse);
    expect(item(DesktopTrayController.restartClientKey).disabled, isFalse);
    item(DesktopTrayController.restartCoreKey).onClick?.call(
      item(DesktopTrayController.restartCoreKey),
    );
    await Future<void>.delayed(Duration.zero);
    item(DesktopTrayController.restartClientKey).onClick?.call(
      item(DesktopTrayController.restartClientKey),
    );
    await Future<void>.delayed(Duration.zero);
    expect(hits, ['core', 'client']);
  });
}
