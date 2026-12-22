import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/core_provider.dart';
import '../core/singbox_core.dart';
import 'custom_rules_notifier.dart';
import 'lan_proxy_notifier.dart';
import 'nodes_notifier.dart';
import 'routing_mode_notifier.dart';
import 'settings_notifier.dart';

/// 用当前全部设置重建配置并写盘（核心在跑时重载，短暂断开 1-2 秒，
/// 与 TUN 切换、模式切换同一行为）。
///
/// 调用点：局域网代理的开关/端口/鉴权改动（设置页与首页格子共用）。
/// 模式切换与切节点不走这里——它们要传自己的 mode/节点，仍直接调
/// [CoreService.applyNodes]，但也要把局域网代理的四个值带上
/// （不带就回落默认值，等于悄悄关了局域网代理）。
///
/// 有节点时才写配置；没节点时只记偏好、返回 true（下次生成配置时
/// 生效，与 TUN 开关同一口径）。校验失败或重载抛错返回 false，
/// 调用方回滚偏好。
Future<bool> rebuildConfigWithCurrentSettings(WidgetRef ref) =>
    _rebuild(ref.read);

/// 与 [rebuildConfigWithCurrentSettings] 同一实现，供 Notifier
/// 调用点用（0.1.57 新增订阅后自动重建）：Notifier 的 ref 是
/// [Ref]、不是 [WidgetRef]，两边读法一样，只差入口类型。
Future<bool> rebuildConfigWithCurrentSettingsFromRef(Ref ref) =>
    _rebuild(ref.read);

Future<bool> _rebuild(
  T Function<T>(ProviderListenable<T> provider) read,
) async {
  final nodesState = read(nodesProvider);
  if (nodesState.nodes.isEmpty) return true;
  final lan = read(lanProxyProvider);
  final creds = lan.authCredentials;
  read(lanProxyProvider.notifier).setSwitching(true);
  try {
    final result = await read(coreServiceProvider).applyNodes(
      nodesState.nodes,
      mode: read(routingModeProvider).mode,
      selectedNodeName: nodesState.selectedNodeName,
      selectedSubscriptionId: nodesState.selectedSubscriptionId,
      selectedNodeKey: nodesState.selectedNodeKey,
      // 自动选择状态照常带上（0.1.45 follow-up：策略跟选中节点走，
      // autoSelect 只保留透传）。
      autoSelect: nodesState.autoSelectEnabled,
      // 出口优先同样带上（0.1.46，P2-5；0.1.47 默认档改成“跟随节点”）：
      // 不带就回落默认 `跟随节点`，等于悄悄改了用户的开关。
      egressPreference: read(settingsProvider).egressPreference,
      customRules: read(customRulesProvider.notifier).activeRules,
      tunEnabled: effectiveTunEnabled(
        isMacOS: Platform.isMacOS,
        settings: read(settingsProvider),
      ),
      lanProxy: lan.enabled,
      lanProxyPort: lan.port,
      lanProxyUsername: creds?.username,
      lanProxyPassword: creds?.password,
    );
    return result.ok;
  } catch (_) {
    return false;
  } finally {
    read(lanProxyProvider.notifier).setSwitching(false);
  }
}
