import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppLifecycleState;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:flutter_sing_box/flutter_sing_box_platform_interface.dart';
import 'package:path_provider/path_provider.dart';

import '../core/core_provider.dart';
import '../core/singbox_core.dart';
import 'lan_proxy_notifier.dart';
import 'settings_notifier.dart';

/// macOS 系统代理/TUN 的应用层单点（0.1.89，与 Windows
/// windows_system_proxy.dart 同口径）。
///
/// 同步选点理由：插件 startVpn 时读 CsSettingsStorage 的
/// systemProxyEnabled 决定是否写系统代理、读配置里的 tun
/// 入站决定核心以 root 拉起还是子进程直跑，所以应用层只需
/// 保证「设置变化时」与「核心启动前」把系统代理偏好同步
/// 进去（main 的 ref.listen＋首页/托盘启动前调用）；TUN
/// 偏好经配置生成调用点的 effectiveTunEnabled 进配置。
/// 核心在跑时切换系统代理开关走 [setMacosSystemProxy]
/// 立即 enable/disable，失败回滚偏好，不假勾。

/// 把当前系统代理偏好与 mixed 端口同步进插件存储（仅 macOS）。
void syncMacosSystemProxyPreference(WidgetRef ref) {
  if (!Platform.isMacOS) return;
  final storage = CsSettingsStorage();
  storage.systemProxyEnabled = ref.read(settingsProvider).systemProxy;
  storage.mixedPort = ref.read(lanProxyProvider).port;
}

Future<MacosSystemProxyService> _service() async {
  final dir = await getApplicationSupportDirectory();
  return MacosSystemProxyService(storageDir: dir.path);
}

/// 切换 macOS 系统代理偏好并立即生效（设置页开关与状态栏
/// 「系统代理」共用，0.1.89 起与 TUN 独立开关）。
///
/// 核心在跑：开→enable 指向 mixed 端口（含 bypass 清单），
/// 关→disable 恢复原设置；任一失败回滚偏好返回 false。
/// 核心没跑：只记偏好，下次启动按偏好应用。[service] 可
/// 注入测试替身。
Future<bool> setMacosSystemProxy(
  WidgetRef ref,
  bool value, {
  MacosSystemProxyService? service,
}) async {
  if (!Platform.isMacOS) return true;
  final settings = ref.read(settingsProvider.notifier);
  final prev = ref.read(settingsProvider).systemProxy;
  await settings.setSystemProxy(value);
  syncMacosSystemProxyPreference(ref);
  if (ref.read(coreServiceProvider).status != CoreStatus.started) {
    return true;
  }
  final svc = service ?? await _service();
  final lan = ref.read(lanProxyProvider);
  final creds = lan.authCredentials;
  final result = value
      ? await svc.enable(
          port: lan.port,
          username: creds?.username,
          password: creds?.password,
        )
      : await svc.disable(port: lan.port);
  if (result != MacosProxyResult.ok) {
    await settings.setSystemProxy(prev);
    syncMacosSystemProxyPreference(ref);
    return false;
  }
  return true;
}

/// 清理系统代理残留（0.1.92，与 Windows
/// clearWindowsSystemProxyResidual 同口径）：核心没跑但
/// networksetup 仍指向本机 mixed 端口时，disable 恢复原设置
/// 并把偏好置关反映意图——[setMacosSystemProxy] 核心没跑时
/// 只记偏好、不动系统设置，清残留必须走这里。恢复失败返回
/// false 且偏好不动（勾选仍显残留，不假关）。[service] 可
/// 注入测试替身。
Future<bool> clearMacosSystemProxyResidual(
  WidgetRef ref, {
  MacosSystemProxyService? service,
}) async {
  if (!Platform.isMacOS) return true;
  final svc = service ?? await _service();
  final result = await svc.disable(port: ref.read(lanProxyProvider).port);
  if (result != MacosProxyResult.ok) return false;
  await ref.read(settingsProvider.notifier).setSystemProxy(false);
  syncMacosSystemProxyPreference(ref);
  return true;
}

/// 回读系统代理真实状态（状态栏勾选用，不看偏好/标志）。
Future<bool> macosSystemProxyApplied(
  WidgetRef ref, {
  MacosSystemProxyService? service,
}) async {
  final svc = service ?? await _service();
  return svc.isApplied(ref.read(lanProxyProvider).port);
}

/// 卸载特权助手（0.1.89，设置页入口）：先停核心（在跑时），
/// 恢复系统代理与 DNS，再一次授权删 plist/脚本/数据目录。
/// 卸载后下次开关会重新弹窗安装。返回分型结果，调用方按
/// 型提示（取消/授权失败/其他）。
Future<MacosProxyResult> uninstallMacosHelper(
  WidgetRef ref, {
  MacosSystemProxyService? service,
}) async {
  if (!Platform.isMacOS) return MacosProxyResult.failed;
  final core = ref.read(coreServiceProvider);
  if (core.status == CoreStatus.started || core.status == CoreStatus.starting) {
    await core.stop();
  }
  final svc = service ?? await _service();
  await svc.disable(port: ref.read(lanProxyProvider).port);
  await svc.restoreDns();
  return svc.uninstallHelper();
}

/// 网络切换/睡眠唤醒守卫（0.1.89）。
///
/// 选型记录：connectivity_plus 已是依赖（订阅自动更新在
/// 用），它的 onConnectivityChanged 在 Wi-Fi 切换/唤醒重连
/// 时触发；AppLifecycleListener resumed 覆盖睡眠唤醒；
/// 两者都可能漏（插拔网线但连接类型没变、唤醒时网络没
/// 变），再加 60 秒周期校验兜底——只在核心在跑时真正
/// 回读（插件 handleNetworkChange 内部判状态，没跑直接
/// 返回），每次校验是几次 networksetup 读命令，不做
/// 高频轮询。Verge 的 SCDynamicStore 监听要原生代码，
/// 本版不引入。触发做 2 秒防抖，网络抖动不连环重写。
class MacosNetworkGuard {
  MacosNetworkGuard({
    required this.onTrigger,
    this.debounce = const Duration(seconds: 2),
  });

  final Future<void> Function() onTrigger;
  final Duration debounce;
  Timer? _debounceTimer;
  Timer? _periodicTimer;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  AppLifecycleListener? _lifecycle;

  /// 请求一次守卫校验（防抖合并）。
  void schedule() {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounce, () => unawaited(onTrigger()));
  }

  void start() {
    _connectivitySub = Connectivity().onConnectivityChanged.listen(
      (_) => schedule(),
      onError: (_) {},
    );
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        if (state == AppLifecycleState.resumed) schedule();
      },
    );
    _periodicTimer = Timer.periodic(
      const Duration(seconds: 60),
      (_) => unawaited(onTrigger()),
    );
  }

  void dispose() {
    _debounceTimer?.cancel();
    _periodicTimer?.cancel();
    unawaited(_connectivitySub?.cancel());
    _lifecycle?.dispose();
  }
}

/// 守卫单例（main 在 macOS 启动时接）：触发即调插件平台
/// 实现的 handleNetworkChange（核心没跑时内部直接返回）。
MacosNetworkGuard createMacosNetworkGuard() => MacosNetworkGuard(
  onTrigger: () async {
    final platform = FlutterSingBoxPlatform.instance;
    if (platform is FlutterSingBoxMacOS) {
      await platform.handleNetworkChange();
    }
  },
);
