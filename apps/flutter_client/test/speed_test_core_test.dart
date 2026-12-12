// 0.1.29：测速核心的单测——测量配置变换、来源决策、ensureApi。
//
// 不碰真子进程、不碰真网络：核心与测量核心都用桩。
import 'dart:async';
import 'dart:convert';

import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zhexuexi_client/core/clash_api_client.dart';
import 'package:zhexuexi_client/core/singbox_core.dart';
import 'package:zhexuexi_client/services/speed_test_core.dart';

/// 插件 fake：只提供状态流，不碰平台通道。
class _FakePlugin extends FlutterSingBox {
  final _stateController = StreamController<ProxyState>.broadcast();

  @override
  Stream<ProxyState> get proxyStateStream => _stateController.stream;

  @override
  Stream<List<ClientLog>> get logStream =>
      Stream<List<ClientLog>>.empty();

  @override
  Future<void> init() async {}

  Future<void> close() => _stateController.close();
}

class _StubCore extends CoreService {
  _StubCore() : super(plugin: _FakePlugin());

  CoreStatus statusValue = CoreStatus.stopped;
  bool probeFailedValue = false;
  String? probeErrorValue;
  String? configJsonValue;

  @override
  CoreStatus get status => statusValue;

  @override
  bool get probeFailed => probeFailedValue;

  @override
  String? get lastProbeError => probeErrorValue;

  @override
  String? get currentConfigJson => configJsonValue;
}

class _FakeOps implements MeasurementCoreOps {
  int starts = 0;
  int disposes = 0;
  String? lastConfigJson;
  String? lastControllerAddress;
  bool failStart = false;

  @override
  Future<MeasurementCoreHandle?> start({
    required String configJson,
    required String controllerAddress,
  }) async {
    starts++;
    // 与真实现同款：记下来的是变换后的测量配置（去 TUN、换控制器）。
    lastConfigJson = buildMeasurementConfig(
      configJson,
      controllerAddress: controllerAddress,
    );
    lastControllerAddress = controllerAddress;
    if (failStart) return null;
    return MeasurementCoreHandle(
      baseUrl: 'http://127.0.0.1:1',
      dispose: () async {
        disposes++;
      },
    );
  }
}

const _sourceConfig = '''
{
  "inbounds": [
    {"type": "tun", "auto_route": true, "strict_route": true},
    {"type": "mixed", "listen": "127.0.0.1", "listen_port": 2080}
  ],
  "experimental": {
    "clash_api": {"external_controller": "127.0.0.1:9090"}
  },
  "outbounds": [{"type": "direct", "tag": "direct"}]
}
''';

void main() {
  group('buildMeasurementConfig', () {
    test('去 TUN 入站、控制器换地址、其余原样', () {
      final out = jsonDecode(
        buildMeasurementConfig(
          _sourceConfig,
          controllerAddress: '127.0.0.1:9091',
        ),
      ) as Map<String, dynamic>;
      final inbounds = out['inbounds'] as List;
      expect(inbounds.any((e) => e['type'] == 'tun'), isFalse);
      expect(inbounds.any((e) => e['type'] == 'mixed'), isTrue);
      expect(inbounds.length, 1);
      final experimental = out['experimental'] as Map;
      final clashApi = experimental['clash_api'] as Map;
      expect(clashApi['external_controller'], '127.0.0.1:9091');
      // 出站原样保留。
      expect((out['outbounds'] as List).length, 1);
    });

    test('没有 experimental 时补一个 clash_api', () {
      final out = jsonDecode(
        buildMeasurementConfig(
          '{"inbounds": [], "outbounds": []}',
          controllerAddress: '127.0.0.1:9091',
        ),
      ) as Map<String, dynamic>;
      final experimental = out['experimental'] as Map;
      final clashApi = experimental['clash_api'] as Map;
      expect(clashApi['external_controller'], '127.0.0.1:9091');
    });

    test('没有 inbounds 时不炸', () {
      final out = jsonDecode(
        buildMeasurementConfig(
          '{"outbounds": []}',
          controllerAddress: '127.0.0.1:9091',
        ),
      ) as Map<String, dynamic>;
      expect(out['outbounds'], isEmpty);
    });
  });

  group('SpeedTestCoreReadiness.decide', () {
    test('核心在跑且探活通过 → 用 live API', () {
      final (action, reason) = SpeedTestCoreReadiness.decide(
        status: CoreStatus.started,
        probeFailed: false,
        probeError: null,
        canStartMeasurement: true,
      );
      expect(action, SpeedTestCoreAction.useLiveApi);
      expect(reason, isNull);
    });

    test('核心在跑但探活失败 → 按探活原因标失败', () {
      final (action, reason) = SpeedTestCoreReadiness.decide(
        status: CoreStatus.started,
        probeFailed: true,
        probeError: '代理出站拨测失败：拨测超时（10 秒无响应）',
        canStartMeasurement: true,
      );
      expect(action, SpeedTestCoreAction.fail);
      expect(reason, '代理出站拨测失败：拨测超时（10 秒无响应）');
    });

    test('探活失败但没给原因 → 用默认原因', () {
      final (action, reason) = SpeedTestCoreReadiness.decide(
        status: CoreStatus.started,
        probeFailed: true,
        probeError: null,
        canStartMeasurement: true,
      );
      expect(action, SpeedTestCoreAction.fail);
      expect(reason, '出站拨测失败');
    });

    test('核心没在跑（Windows）→ 起测量核心', () {
      for (final status in [
        CoreStatus.stopped,
        CoreStatus.starting,
        CoreStatus.stopping,
        CoreStatus.error,
      ]) {
        final (action, reason) = SpeedTestCoreReadiness.decide(
          status: status,
          probeFailed: false,
          probeError: null,
          canStartMeasurement: true,
        );
        expect(action, SpeedTestCoreAction.startMeasurement);
        expect(reason, isNull);
      }
    });

    test('核心没在跑（非 Windows）→ 按失败标原因', () {
      final (action, reason) = SpeedTestCoreReadiness.decide(
        status: CoreStatus.stopped,
        probeFailed: false,
        probeError: null,
        canStartMeasurement: false,
      );
      expect(action, SpeedTestCoreAction.fail);
      expect(reason, '核心未启动，打开代理开关后再测速');
    });
  });

  group('SpeedTestCore.ensureApi', () {
    late _StubCore core;
    late _FakeOps ops;
    late ClashApiClient liveClient;
    late ClashApiClient factoryClient;

    setUp(() {
      core = _StubCore();
      ops = _FakeOps();
      liveClient = ClashApiClient(baseUrl: 'http://127.0.0.1:9090');
      factoryClient = ClashApiClient(baseUrl: 'http://127.0.0.1:9091');
    });

    SpeedTestCore build({required bool canStartMeasurement, bool liveApiOk = true}) =>
        SpeedTestCore(
          core: core,
          liveApi: () => liveClient,
          ops: ops,
          apiClientFactory: (_) => factoryClient,
          canStartMeasurement: () => canStartMeasurement,
          // 0.1.50：活检默认注入“通”（真接口 127.0.0.1:9090 在测试
          // 环境里不存在，默认真 ping 会把“核心在跑”的测试拖垮）；
          // 验活检本身的那一项单独传 false。
          liveApiProbe: () async => liveApiOk,
        );

    test('核心在跑：返回 live API，release 是空操作', () async {
      core.statusValue = CoreStatus.started;
      final (session, reason) = await build(canStartMeasurement: true).ensureApi();
      expect(reason, isNull);
      expect(session, isNotNull);
      expect(identical(session!.client, liveClient), isTrue);
      expect(ops.starts, 0);
      await session.release();
      expect(ops.disposes, 0);
    });

    test('核心在跑但活检不通：不发 live 客户端，返回控制接口无响应（0.1.50）', () async {
      core.statusValue = CoreStatus.started;
      final (session, reason) = await build(
        canStartMeasurement: true,
        liveApiOk: false,
      ).ensureApi();
      expect(session, isNull);
      expect(reason, SpeedTestCoreReadiness.apiUnresponsiveReason);
      expect(ops.starts, 0);
    });

    test('核心没在跑（Windows）：起测量核心，release 停掉它', () async {
      core.statusValue = CoreStatus.stopped;
      core.configJsonValue = _sourceConfig;
      final (session, reason) = await build(canStartMeasurement: true).ensureApi();
      expect(reason, isNull);
      expect(session, isNotNull);
      expect(identical(session!.client, factoryClient), isTrue);
      expect(ops.starts, 1);
      // 传给测量核心的是变换后的配置：TUN 去掉了，控制器是传进去的地址。
      final passedConfig =
          jsonDecode(ops.lastConfigJson!) as Map<String, dynamic>;
      final inbounds = passedConfig['inbounds'] as List;
      expect(inbounds.any((e) => e['type'] == 'tun'), isFalse);
      expect(ops.lastControllerAddress, startsWith('127.0.0.1:'));
      expect(ops.lastControllerAddress, isNot('127.0.0.1:9090'));
      await session.release();
      expect(ops.disposes, 1);
    });

    test('没有可用配置：测量核心不起，返回原因', () async {
      core.statusValue = CoreStatus.stopped;
      core.configJsonValue = null;
      final (session, reason) = await build(canStartMeasurement: true).ensureApi();
      expect(session, isNull);
      expect(reason, '没有可用配置：请先拉取订阅生成配置再测速');
      expect(ops.starts, 0);
    });

    test('测量核心起不来：返回原因', () async {
      core.statusValue = CoreStatus.stopped;
      core.configJsonValue = _sourceConfig;
      ops.failStart = true;
      final (session, reason) = await build(canStartMeasurement: true).ensureApi();
      expect(session, isNull);
      expect(reason, '测量核心启动失败，请打开代理开关后再测速');
      expect(ops.starts, 1);
    });

    test('核心没在跑（非 Windows）：不调 ops，直接返回原因', () async {
      core.statusValue = CoreStatus.stopped;
      core.configJsonValue = _sourceConfig;
      final (session, reason) = await build(canStartMeasurement: false).ensureApi();
      expect(session, isNull);
      expect(reason, '核心未启动，打开代理开关后再测速');
      expect(ops.starts, 0);
    });

    test('探活失败：不调 ops，直接返回探活原因', () async {
      core.statusValue = CoreStatus.started;
      core.probeFailedValue = true;
      core.probeErrorValue = '核心已启动但控制接口无响应';
      final (session, reason) = await build(canStartMeasurement: true).ensureApi();
      expect(session, isNull);
      expect(reason, '核心已启动但控制接口无响应');
      expect(ops.starts, 0);
    });
  });
}
