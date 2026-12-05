import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

/// 端口跳跃（0.1.42，②）。
///
/// 服务端（面板 1.4.76＋agent 0.1.16）已落地：节点守主端口 443 不变，
/// iptables/nft 把一段 UDP 端口 DNAT 到主端口；客户端只在 443 不通时
/// 换段内随机端口重连。sing-box 1.14.4 的出站 schema 本身没有端口
/// 跳跃字段，跳跃只能客户端侧做（出站仍写单个 `server_port`）。
///
/// 下发格式（与面板/ agent 对齐，见 kit-236
/// `panel/node_backend_sub.go:285、303` 与 agent `hop.go:47`）：
/// 订阅链接 HY2/TUIC 直连 -A 链接（以及 -v6-A）带查询参数
/// `hop_ports=21000-30000`（URL 转义过），空就不带；中转 -B 链接
/// 不带。订阅 JSON 里每条入站也有 `hop_ports` 字段，sing-box JSON
/// 出站同样带一份。参数名统一是 `hop_ports`。
///
/// 校验口径与面板 `config.go:272 parseHopPorts` 一字不差：
/// `lo-hi`、起止都在 1–65535 内、起始 < 结束、跨度 ≤10000；
/// 不合规的当作没有跳跃段（节点照常用主端口，不丢节点）。
/// agent 的 `parseHopPorts` 只宽不严（允许 lo==hi、不设跨度上限），
/// 客户端按面板的严口径认——面板只会下发合规的段。

/// 解析端口段：合规返回 `(lo, hi)`，否则 null。
(int, int)? parseHopPorts(String? value) {
  if (value == null) return null;
  final parts = value.trim().split('-');
  if (parts.length != 2) return null;
  final lo = int.tryParse(parts[0].trim());
  final hi = int.tryParse(parts[1].trim());
  if (lo == null || hi == null) return null;
  if (lo < 1 || hi > 65535 || lo >= hi) return null;
  if (hi - lo > 10000) return null;
  return (lo, hi);
}

/// 归一化端口段：合规返回 `lo-hi`，否则 null（解析器三路共用）。
String? normalizeHopPorts(String? value) {
  final range = parseHopPorts(value);
  if (range == null) return null;
  return '${range.$1}-${range.$2}';
}

/// 在段内随机挑一个端口；[exclude] 里的端口不挑（已试过的主端口与
/// 跳跃端口）。段内端口全被排除时返回 null（调用方不再重试）。
int? pickHopPort(
  (int, int) range, {
  Set<int> exclude = const {},
  Random? random,
}) {
  final lo = range.$1;
  final hi = range.$2;
  final span = hi - lo + 1;
  if (span <= exclude.length) {
    // 段内能挑的端口已全试过（段极窄时才可能，如 443-444）。
    if (span <= 0) return null;
    for (var p = lo; p <= hi; p++) {
      if (!exclude.contains(p)) return p;
    }
    return null;
  }
  final rng = random ?? Random();
  var port = lo + rng.nextInt(span);
  // 排除集很小（最多主端口＋3 次跳跃），循环重试足够。
  while (exclude.contains(port)) {
    port = lo + rng.nextInt(span);
  }
  return port;
}

/// “当前选中端口”的落盘（0.1.42，②）。
///
/// 按节点去重键（[Node.dedupKey]，内容键）存跳跃端口：只在拨测失败
/// 换端口时写，平时不写；下次生成配置时读出来，HY2/TUIC 出站的
/// `server_port` 就用它，不再回主端口——避免每次 build 都换端口，
/// 导致测速/诊断看到的端口与实际不一致。
///
/// 存储走 SharedPreferences（与 SelectedNodeStore 同款），单键
/// `hop_ports_v1` 存 JSON map（去重键→端口）。读不到/读坏/写失败
/// 时按“没有落盘端口”处理，不让存储故障影响启动（applyNodes 绝不
/// 因为这份存储抛错）。
class HopPortStore {
  HopPortStore({SharedPreferences? prefs}) : _prefsOverride = prefs;

  static const String _key = 'hop_ports_v1';

  final SharedPreferences? _prefsOverride;
  SharedPreferences? _prefs;

  Future<SharedPreferences?> _instance() async {
    if (_prefsOverride != null) return _prefsOverride;
    try {
      _prefs ??= await SharedPreferences.getInstance();
    } catch (_) {
      return null;
    }
    return _prefs;
  }

  Future<Map<String, int>> readAll() async {
    try {
      final prefs = await _instance();
      if (prefs == null) return {};
      final raw = prefs.getString(_key);
      if (raw == null || raw.isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return {};
      final out = <String, int>{};
      for (final entry in decoded.entries) {
        final v = entry.value;
        if (v is int && v >= 1 && v <= 65535) out[entry.key] = v;
      }
      return out;
    } catch (_) {
      return {};
    }
  }

  Future<int?> readPort(String dedupKey) async {
    final all = await readAll();
    return all[dedupKey];
  }

  Future<void> writePort(String dedupKey, int port) async {
    try {
      final prefs = await _instance();
      if (prefs == null) return;
      final all = await readAll();
      all[dedupKey] = port;
      await prefs.setString(_key, jsonEncode(all));
    } catch (_) {
      // 写盘失败不抛：下次启动仍走主端口，跳跃重试本身不受影响
      //（本次重建用的就是新端口，只是没落盘）。
    }
  }

  Future<void> clearPort(String dedupKey) async {
    try {
      final prefs = await _instance();
      if (prefs == null) return;
      final all = await readAll();
      if (all.remove(dedupKey) == null) return;
      await prefs.setString(_key, jsonEncode(all));
    } catch (_) {
      // 同 writePort：清不掉也不抛。
    }
  }
}
