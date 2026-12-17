import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_sing_box/flutter_sing_box.dart';

import '../core/core_provider.dart';
import '../core/singbox_core.dart';
import 'lan_proxy_notifier.dart';
import 'settings_notifier.dart';

/// Windows 系统代理的应用层单点（0.1.88）。
///
/// 同步选点理由：插件在核心 started 时读 CsSettingsStorage 的
/// systemProxyEnabled/mixedPort 决定是否写注册表，所以应用层
/// 只需保证「设置变化时」与「核心启动前」两处把偏好与 mixed
/// 端口（lanProxyProvider.port，与配置 mixed 入站同一源）同步
/// 进去——main 的 ref.listen 覆盖前者（设置异步读回也会触发），
/// 首页/托盘启动前调 [syncWindowsSystemProxyPreference] 覆盖
/// 后者。不在 CoreService 里同步：核心层不该知道 Windows 注册
/// 表细节，且 applyNodes 的调用点本就齐备全部设置。
///
/// 核心在跑时切换开关走 [setWindowsSystemProxy] 立即
/// enable/disable 注册表；失败回滚偏好返回 false，调用方提示
/// 用户，不假勾。

/// 把当前偏好与 mixed 端口同步进插件存储（仅 Windows）。
void syncWindowsSystemProxyPreference(WidgetRef ref) {
  if (!Platform.isWindows) return;
  final storage = CsSettingsStorage();
  storage.systemProxyEnabled = ref.read(settingsProvider).systemProxy;
  storage.mixedPort = ref.read(lanProxyProvider).port;
}

/// 切换 Windows 系统代理偏好并立即生效（设置页开关与托盘
/// 「系统代理」共用）。
///
/// 核心在跑：开→enable 注册表指向 mixed 端口，关→disable
/// 恢复原设置；任一失败回滚偏好返回 false。核心没跑：只记
/// 偏好，下次启动 started 时插件按偏好应用。
/// [service] 可注入测试替身。
Future<bool> setWindowsSystemProxy(
  WidgetRef ref,
  bool value, {
  SystemProxyService? service,
}) async {
  if (!Platform.isWindows) return true;
  final settings = ref.read(settingsProvider.notifier);
  final prev = ref.read(settingsProvider).systemProxy;
  await settings.setSystemProxy(value);
  syncWindowsSystemProxyPreference(ref);
  if (ref.read(coreServiceProvider).status != CoreStatus.started) {
    return true;
  }
  final svc = service ?? SystemProxyService();
  final port = ref.read(lanProxyProvider).port;
  final ok = value ? await svc.enable(port) : await svc.disable(port: port);
  if (!ok) {
    await settings.setSystemProxy(prev);
    syncWindowsSystemProxyPreference(ref);
    return false;
  }
  return true;
}

/// 清理系统代理残留（0.1.92）：核心没跑但注册表仍指向本机
/// mixed 端口（异常退出/强杀留下的残留）时，disable 恢复原
/// 设置并把偏好置关反映意图——[setWindowsSystemProxy] 核心
/// 没跑时只记偏好、不动注册表，清残留必须走这里。恢复失败
/// 返回 false 且偏好不动（勾选仍显残留，不假关）。
/// [service] 可注入测试替身。
Future<bool> clearWindowsSystemProxyResidual(
  WidgetRef ref, {
  SystemProxyService? service,
}) async {
  if (!Platform.isWindows) return true;
  final svc = service ?? SystemProxyService();
  final ok = await svc.disable(port: ref.read(lanProxyProvider).port);
  if (!ok) return false;
  await ref.read(settingsProvider.notifier).setSystemProxy(false);
  syncWindowsSystemProxyPreference(ref);
  return true;
}

/// 回读注册表真实状态（托盘勾选用，不看偏好/标志）。
/// [service] 可注入测试替身。
Future<bool> windowsSystemProxyApplied(
  WidgetRef ref, {
  SystemProxyService? service,
}) {
  final svc = service ?? SystemProxyService();
  return svc.isApplied(ref.read(lanProxyProvider).port);
}
