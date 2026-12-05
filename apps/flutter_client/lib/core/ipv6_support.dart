import 'dart:io';

import 'package:flutter/foundation.dart';

import 'node_model.dart';

/// IPv6 支持（0.1.41，③）。
///
/// 面板的 v6 链接用域名（域名＋AAAA 路线，不用字面量 IPv6），名字里带
/// `-v6-`（放 A/B 之前，如 `…-hy2-443-v6-A`）；字面量 IPv6 地址的
/// 链接地址本身含 `:`。所以“是不是 v6 节点”要两处都认：地址含 `:`，
/// 或名字含 `-v6-`。只认地址会漏掉面板出的全部 v6 链接（地址是域名）。

/// 该节点是不是 IPv6 节点（列表 v6 角标与无 v6 时隐藏共用同一判定）。
bool isIPv6Node(Node node) =>
    node.address.contains(':') || node.name.contains('-v6-');

/// 只保留与本机网络能力匹配的节点：本机无 IPv6 时藏起 v6 节点，
/// v4 节点不受影响；本机有 IPv6 时原样返回。
List<Node> filterIPv6Nodes(List<Node> nodes, bool hasIPv6) {
  if (hasIPv6) return nodes;
  return nodes.where((n) => !isIPv6Node(n)).toList();
}

/// 本机是否有可用的全局 IPv6 地址。
///
/// 判定：枚举 IPv6 网卡地址，有一条非回环、非链路本地（fe80::/10）
/// 的即算有。结果缓存一次，进程内不再重复枚举（网卡状态变化要重启
/// 客户端才重新检测）。失败（取不到网卡列表）按无 IPv6 算。
bool? _cachedHasIPv6;

Future<bool> deviceHasIPv6() async {
  final cached = _cachedHasIPv6;
  if (cached != null) return cached;
  final result = await _detectIPv6();
  _cachedHasIPv6 = result;
  return result;
}

Future<bool> _detectIPv6() async {
  try {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv6,
    );
    for (final interface in interfaces) {
      for (final address in interface.addresses) {
        if (address.type == InternetAddressType.IPv6 &&
            !address.isLoopback &&
            !address.isLinkLocal) {
          return true;
        }
      }
    }
  } catch (_) {
    return false;
  }
  return false;
}

/// 仅供测试：覆盖本机 IPv6 检测结果（设 null 恢复真实检测）。
@visibleForTesting
void debugSetIPv6Available(bool? value) {
  _cachedHasIPv6 = value;
}

/// 该地址是不是全局单播 IPv6 地址（0.1.46，P1-3）。
///
/// 只认 `2000::/3`（首字节 `001xxxxx`）：回环 `::1`、链路本地
/// `fe80::/10`、唯一本地地址 ULA `fc00::/7`（含 TUN 自己的
/// `fdfe:dcba:9876::1`）都不算——它们上不了公网，拿它们当“有 v6”
/// 会让客户端给没有公网 v6 的机器下发 v6 默认路由（见
/// [deviceHasGlobalIPv6]）。纯函数，可单测。
bool isGlobalIPv6Address(InternetAddress address) {
  if (address.type != InternetAddressType.IPv6) return false;
  final raw = address.rawAddress;
  if (raw.length != 16) return false;
  return (raw[0] & 0xE0) == 0x20;
}

/// 本机是否有可用的全局 IPv6 地址（0.1.46，P1-3：TUN v6 路由的
/// 开关就认这个，不认 [deviceHasIPv6]）。
///
/// 与 [deviceHasIPv6] 的区别：只认全局单播（见
/// [isGlobalIPv6Address]），并按名字跳过本客户端自己的 TUN 接口
/// `tun0`（它的 `fdfe:dcba:9876::1` 是 ULA，`2000::/3` 检查本身
/// 已排除，这里再按名字跳过是双保险）。结果同样缓存一次，进程内
/// 不再重复枚举；失败按无全局 IPv6 算。
bool? _cachedHasGlobalIPv6;

Future<bool> deviceHasGlobalIPv6() async {
  final cached = _cachedHasGlobalIPv6;
  if (cached != null) return cached;
  final result = await _detectGlobalIPv6();
  _cachedHasGlobalIPv6 = result;
  return result;
}

Future<bool> _detectGlobalIPv6() async {
  try {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv6,
    );
    for (final interface in interfaces) {
      if (interface.name == 'tun0') continue;
      for (final address in interface.addresses) {
        if (isGlobalIPv6Address(address)) return true;
      }
    }
  } catch (_) {
    return false;
  }
  return false;
}

/// 仅供测试：覆盖本机全局 IPv6 检测结果（设 null 恢复真实检测）。
@visibleForTesting
void debugSetGlobalIPv6Available(bool? value) {
  _cachedHasGlobalIPv6 = value;
}
