// 测速用的核心（0.1.29）：不管开关开不开，测速都走核心的真实端到端
// 拨测（Clash API delay），不再走直连探测。
//
// 结构：
// - [SpeedTestCoreReadiness] 纯决策：核心在跑且探活通过 → 用 live API；
//   核心没在跑 → Windows 起一个测量核心（见下），其他平台标失败；
//   核心在跑但探活失败 → 按探活原因标失败，不回落直连。
// - 测量核心（只在 Windows 上）：另起一个 sing-box 子进程（应用自带
//   的 sing-box.exe，不走 clash_sing_service、不碰主开关），配置用
//   当前配置去掉 TUN 入站（[buildMeasurementConfig]，纯函数）、
//   控制器换到空闲端口；测完杀掉进程、删掉临时配置，主开关状态
//   原样不动（不调 CoreService.start/stop、不开 TUN/系统代理）。
//   sing-box 的 mixed 入站只监听 127.0.0.1:2080，没人连它就不动
//   流量；TUN 入站是唯一会接管系统流量的入站，去掉它测量就不动
//   用户流量。
// - 移动端（Android/iOS）没有无副作用拉起的路：起核心＝起 VPN/隧道
//   ＝改流量走向，还可能弹 VPN 授权框；所以开关关着时测速不走这
//   里——测速入口（[NodesNotifier]）在拿到“核心未启动”这个原因时
//   改走直连拨测兜底（见 [DirectLatencyProbe]，只标“直连延迟”，
//   0.1.31），不再按失败标原因。
//
// 注入点：[MeasurementCoreOps]（生产走 Windows 子进程，测试走 fake）
// 与 [SpeedTestCore] 的 apiClientFactory；[SpeedTestCore] 只在
// Windows 上调 ops，其他平台不碰它。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:path/path.dart' as p;

import '../core/clash_api_client.dart';
import '../core/core_provider.dart';
import '../core/measurement_core_tracker.dart';
import '../core/singbox_core.dart';
import '../l10n/l10n.dart';

/// 测速 API 会话：测完须调 [release]（测量核心起过才真停，没起就是空操作）。
class SpeedTestApiSession {
  SpeedTestApiSession({required this.client, required this.release});

  /// 能测速的 Clash API 客户端。
  final ClashApiClient client;

  /// 释放会话（测量核心起过就停掉它、删掉临时配置；用 live API
  /// 时是空操作）。
  final Future<void> Function() release;
}

/// 测速 API 的来源（纯决策，见 [SpeedTestCoreReadiness.decide]）。
enum SpeedTestCoreAction {
  /// 核心在跑且探活通过：用 live API。
  useLiveApi,

  /// 核心没在跑：Windows 起测量核心。
  startMeasurement,

  /// 拿不到 API：按原因标失败，不回落直连探测。
  fail,
}

/// 测速 API 来源决策（纯逻辑，可单测）。
class SpeedTestCoreReadiness {
  /// 核心没在跑、移动端拉不起测量核心时的原因（0.1.31：测速入口
  /// 拿到这个原因改走直连拨测兜底，不按失败标原因——常量抽出来，
  /// 入口按它认，不按字面量字符串比对）。
  static String get coreNotStartedReason => tr('核心未启动，打开代理开关后再测速');

  /// 核心已启动、但控制接口活检不通时的原因（0.1.50）：启动探活
  /// 只在启动时跑一次，接口之后挂了旧标志看不出来；[SpeedTestCore]
  /// 发 live API 前先活检，不通就按 fail 回这个原因，不发死的
  /// 客户端。调用方拿到它不回落直连探测（只在
  /// [coreNotStartedReason] 时才回落）。
  static String get apiUnresponsiveReason =>
      tr('核心已启动但控制接口无响应，请重启应用或重新打开代理开关后重试');

  /// [status] 核心状态；[probeFailed]/[probeError] 启动探活位与原因；
  /// [isWindows] 平台。返回（动作，失败原因——fail 时才有）。
  static (SpeedTestCoreAction, String?) decide({
    required CoreStatus status,
    required bool probeFailed,
    required String? probeError,
    required bool canStartMeasurement,
  }) {
    if (status == CoreStatus.started && !probeFailed) {
      return (SpeedTestCoreAction.useLiveApi, null);
    }
    if (status == CoreStatus.started && probeFailed) {
      return (SpeedTestCoreAction.fail, probeError ?? tr('出站拨测失败'));
    }
    // 核心没在跑（stopped/starting/stopping/error 都按没在跑算）。
    if (canStartMeasurement) return (SpeedTestCoreAction.startMeasurement, null);
    return (SpeedTestCoreAction.fail, coreNotStartedReason);
  }
}

/// 测量配置（纯函数，可单测）：当前配置去掉 TUN 入站、控制器换地址。
/// 其余（出站、规则、DNS、mixed 入站）原样保留。`experimental` /
/// `clash_api` 不在时补一个（只为测速，不动原配置）。
String buildMeasurementConfig(
  String configJson, {
  required String controllerAddress,
}) {
  final config = jsonDecode(configJson) as Map<String, dynamic>;
  final inbounds = config['inbounds'];
  if (inbounds is List) {
    config['inbounds'] = inbounds
        .where((e) => e is! Map || e['type'] != 'tun')
        .toList();
  }
  final experimental = config['experimental'];
  if (experimental is Map<String, dynamic>) {
    final clashApi = experimental['clash_api'];
    if (clashApi is Map<String, dynamic>) {
      clashApi['external_controller'] = controllerAddress;
    } else {
      experimental['clash_api'] = {
        'external_controller': controllerAddress,
      };
    }
  } else {
    config['experimental'] = {
      'clash_api': {'external_controller': controllerAddress},
    };
  }
  return jsonEncode(config);
}

/// 测量核心的操作（生产走 Windows 子进程，测试走 fake）。
abstract class MeasurementCoreOps {
  /// 起一个测量核心；起不来返回 null。
  /// [configJson] 是当前生效的配置原文；[controllerAddress] 是
  /// 测量核心要监听的控制器地址（如 127.0.0.1:9091）。
  Future<MeasurementCoreHandle?> start({
    required String configJson,
    required String controllerAddress,
  });
}

/// 测量核心的句柄：控制器地址＋停掉它的方法。
class MeasurementCoreHandle {
  MeasurementCoreHandle({required this.baseUrl, required this.dispose});

  /// 控制器完整地址（如 http://127.0.0.1:9091）。
  final String baseUrl;

  /// 停掉测量核心（杀进程、删临时配置）；重复调是空操作。
  final Future<void> Function() dispose;
}

/// 桌面测量核心（Windows / macOS）：另起 sing-box 子进程
///（Windows 不走服务、macOS 不碰系统代理，都不碰主开关）。
class WindowsMeasurementCoreOps implements MeasurementCoreOps {
  @override
  Future<MeasurementCoreHandle?> start({
    required String configJson,
    required String controllerAddress,
  }) async {
    Directory? tmpDir;
    Process? process;
    try {
      final dir = await ProfileStorage().getStorageDirectory();
      // 文件名与插件的 WindowsConstants.singBoxFileName 同源（插件
      // 没把它 export 出来，这里写字面量；插件改名时这里要一起改）。
      final singBoxFileName = Platform.isMacOS ? 'sing-box' : 'sing-box.exe';
      final exe = File(p.join(dir.path, singBoxFileName));
      if (!await exe.exists()) return null;
      tmpDir = await Directory.systemTemp.createTemp(
        'zhexuexi-speed-test-',
      );
      final configFile = File(p.join(tmpDir.path, 'config.json'));
      await configFile.writeAsString(
        buildMeasurementConfig(
          configJson,
          controllerAddress: controllerAddress,
        ),
      );
      process = await Process.start(exe.path, [
        'run',
        '-c',
        configFile.path,
      ]);
      // 登记在册：应用退出（托盘完全退出 / 更新重启）时统一杀掉，
      // 不留孤儿占 2080（0.1.31；dispose 只覆盖正常测完的路）。
      MeasurementCoreTracker.track(process);
      // 子进程的输出不管也要排掉，不然管道满了会堵住它。
      unawaited(process.stdout.drain<void>());
      unawaited(process.stderr.drain<void>());
      // 等控制器起来（最多 10 秒）；起不来就杀掉、清掉、返回 null。
      if (!await _waitForController(controllerAddress)) {
        process.kill();
        await process.exitCode.catchError((_) => -1);
        await _deleteQuietly(tmpDir);
        return null;
      }
      var disposed = false;
      Future<void> dispose() async {
        if (disposed) return;
        disposed = true;
        process?.kill();
        await process?.exitCode.catchError((_) => -1);
        await _deleteQuietly(tmpDir);
      }

      return MeasurementCoreHandle(
        baseUrl: 'http://$controllerAddress',
        dispose: dispose,
      );
    } catch (_) {
      process?.kill();
      await process?.exitCode.catchError((_) => -1);
      await _deleteQuietly(tmpDir);
      return null;
    }
  }

  /// 删临时目录（失败就放着，系统临时目录会自己清）。
  static Future<void> _deleteQuietly(Directory? dir) async {
    if (dir == null) return;
    try {
      await dir.delete(recursive: true);
    } catch (_) {
      // 删不掉也不影响测速本身。
    }
  }

  /// 控制器就绪探测：GET /version 回 200 才算起来。
  Future<bool> _waitForController(String address) async {
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    final client = HttpClient();
    try {
      while (DateTime.now().isBefore(deadline)) {
        try {
          final request = await client
              .getUrl(Uri.parse('http://$address/version'))
              .timeout(const Duration(seconds: 1));
          final response = await request
              .close()
              .timeout(const Duration(seconds: 1));
          await response.drain<void>();
          if (response.statusCode == HttpStatus.ok) return true;
        } catch (_) {
          // 没起来就再等一拍。
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      return false;
    } finally {
      client.close();
    }
  }
}

/// 测速用的核心：给测速拿一个 Clash API 会话。
class SpeedTestCore {
  SpeedTestCore({
    required this._core,
    required this._liveApi,
    MeasurementCoreOps? ops,
    ClashApiClient Function(String baseUrl)? apiClientFactory,
    bool Function()? canStartMeasurement,
    // 0.1.50：live API 活检（默认对 127.0.0.1:9090/version 做一次
    // 短超时 ping）；测试可注入 fake，不碰真接口。
    Future<bool> Function()? liveApiProbe,
  }) : _ops = ops ?? WindowsMeasurementCoreOps(),
       _apiClientFactory =
           apiClientFactory ?? ((url) => ClashApiClient(baseUrl: url)),
       _canStartMeasurement = canStartMeasurement ??
            (() => Platform.isWindows || Platform.isMacOS),
       _liveApiProbe = liveApiProbe ?? (() => _liveApi().ping());

  final CoreService _core;
  final ClashApiClient Function() _liveApi;
  final Future<bool> Function() _liveApiProbe;
  final MeasurementCoreOps _ops;
  final ClashApiClient Function(String baseUrl) _apiClientFactory;
  final bool Function() _canStartMeasurement;

  /// 拿一个能测速的 Clash API 会话。
  ///
  /// 成功返回 (session, null)，调用方测完须调 session.release()；
  /// 拿不到返回 (null, 原因)，调用方把原因写进横幅、把目标节点
  /// 标失败，不回落直连探测。主开关状态原样不动（不调
  /// CoreService.start/stop）。
  Future<(SpeedTestApiSession?, String?)> ensureApi() async {
    final (action, reason) = SpeedTestCoreReadiness.decide(
      status: _core.status,
      probeFailed: _core.probeFailed,
      probeError: _core.lastProbeError,
      canStartMeasurement: _canStartMeasurement(),
    );
    switch (action) {
      case SpeedTestCoreAction.useLiveApi:
        // 0.1.50：启动探活只在核心启动时跑一次，接口之后挂了旧标志
        // 看不出来；先活检，确认接口还活着再发 live 客户端。不通
        // 就按 fail 回，不回落直连探测（调用方只在
        // coreNotStartedReason 时才回落）。
        if (!await _liveApiProbe()) {
          return (null, SpeedTestCoreReadiness.apiUnresponsiveReason);
        }
        return (
          SpeedTestApiSession(
            client: _liveApi(),
            release: () async {},
          ),
          null,
        );
      case SpeedTestCoreAction.fail:
        return (null, reason);
      case SpeedTestCoreAction.startMeasurement:
        final configJson = _core.currentConfigJson;
        if (configJson == null || configJson.trim().isEmpty) {
          return (null, tr('没有可用配置：请先拉取订阅生成配置再测速'));
        }
        final port = await _freePort();
        final controllerAddress = '127.0.0.1:$port';
        final handle = await _ops.start(
          configJson: configJson,
          controllerAddress: controllerAddress,
        );
        if (handle == null) {
          return (null, tr('测量核心启动失败，请打开代理开关后再测速'));
        }
        return (
          SpeedTestApiSession(
            client: _apiClientFactory(handle.baseUrl),
            release: handle.dispose,
          ),
          null,
        );
    }
  }

  /// 找一个空闲的本机端口（测量核心的控制器用；被抢占时起不来，
  /// [ensureApi] 会按失败处理，不炸）。
  Future<int> _freePort() async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    return port;
  }
}

/// 全项目共用的 [SpeedTestCore]（测速入口读它，不直接读核心状态）。
final speedTestCoreProvider = Provider<SpeedTestCore>((ref) {
  return SpeedTestCore(
    core: ref.read(coreServiceProvider),
    liveApi: () => ref.read(clashApiClientProvider),
  );
});
