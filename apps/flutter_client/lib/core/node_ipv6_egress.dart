import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 节点出口 IPv6 能力（0.1.46，P1-4：抄 Hiddify `verify_ipv6` +
/// `ipv6_by_outbound` 的思路，但上游 sing-box 1.14.4 没有 Hiddify
/// 的 fork 字段，只能用纯配置表达——见 [SingboxConfigBuilder.build]
/// 的 `nodeIPv6Egress` 参数）。
///
/// 探测的是**出口**能力（节点服务器能不能连 IPv6 目标），不是入站
/// 地址族：v4 入站的节点也可能有 v6 出口（如测试机 `-hy2-443-A`
/// 是 v4 入站，机器本身有 v6），反之 v6 入站的节点出口 v6 也可能
/// 是坏的。所以全部节点都探测，不只 v6 节点。
enum NodeIPv6Egress {
  /// 还没测过（或上次探测没得出结论，见探测规则）。
  unknown,

  /// 测过：该节点能连 IPv6 目标。
  hasIPv6,

  /// 测过：该节点连不上 IPv6 目标。
  noIPv6,
}

/// 一条探测结果：状态＋探测时间（毫秒时间戳）。
class NodeIPv6EgressRecord {
  const NodeIPv6EgressRecord({required this.status, required this.probedAt});

  factory NodeIPv6EgressRecord.fromJson(Map<String, dynamic> json) {
    final status = switch (json['s']) {
      'has' => NodeIPv6Egress.hasIPv6,
      'no' => NodeIPv6Egress.noIPv6,
      _ => NodeIPv6Egress.unknown,
    };
    final at = json['at'];
    return NodeIPv6EgressRecord(
      status: status,
      probedAt: at is int
          ? DateTime.fromMillisecondsSinceEpoch(at)
          : DateTime.fromMillisecondsSinceEpoch(0),
    );
  }

  final NodeIPv6Egress status;

  final DateTime probedAt;

  Map<String, dynamic> toJson() => {
    's': switch (status) {
      NodeIPv6Egress.hasIPv6 => 'has',
      NodeIPv6Egress.noIPv6 => 'no',
      NodeIPv6Egress.unknown => 'unknown',
    },
    'at': probedAt.millisecondsSinceEpoch,
  };
}

/// 逐节点出口 v6 探测结果的落盘（0.1.46，P1-4；0.1.47 升版到 v2）。
///
/// 按节点去重键（[Node.dedupKey]，内容键）存探测结果：测速通过后
/// 顺带探测一次写一条；重启后先沿用缓存（配置生成直接读它），下次
/// 测速时成功结论超过 24 小时才复测、失败结论每次测速都重测
/// （0.1.47，见 [NodesNotifier._probeIPv6Egress]）。存储走
/// SharedPreferences（与 [HopPortStore] 同款），单键
/// `node_ipv6_egress_v2` 存 JSON map（去重键→{s, at}）。读不到/
/// 读坏/写失败时按“未知”处理，不让存储故障影响启动与测速。
///
/// v2（0.1.47）：0.1.46 的探测地址 `ipv6.gstatic.com` 已死，
/// 它写下的 noIPv6 结论全是假阴性——升键后旧条目直接丢弃（不读
/// v1 的键），下次测速用新地址重测一次，不用用户手动清缓存。
class NodeIPv6EgressStore {
  NodeIPv6EgressStore({SharedPreferences? prefs}) : _prefsOverride = prefs;

  static const String _key = 'node_ipv6_egress_v2';

  /// 缓存有效期：超过这个时间，下次测速通过时复测一次。
  static const Duration cacheTtl = Duration(hours: 24);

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

  Future<Map<String, NodeIPv6EgressRecord>> readAll() async {
    try {
      final prefs = await _instance();
      if (prefs == null) return {};
      final raw = prefs.getString(_key);
      if (raw == null || raw.isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return {};
      final out = <String, NodeIPv6EgressRecord>{};
      for (final entry in decoded.entries) {
        final v = entry.value;
        if (v is Map<String, dynamic>) {
          out[entry.key] = NodeIPv6EgressRecord.fromJson(v);
        }
      }
      return out;
    } catch (_) {
      return {};
    }
  }

  /// 清掉全部探测结果（测试用；与 [SpeedResultStore.clear] 同款）。
  Future<void> clear() async {
    try {
      final prefs = await _instance();
      await prefs?.remove(_key);
    } catch (_) {}
  }

  /// 该节点缓存的结果是否还新鲜（未过期才不用复测）。
  static bool isFresh(NodeIPv6EgressRecord? record, DateTime now) {
    if (record == null) return false;
    if (record.status == NodeIPv6Egress.unknown) return false;
    return now.difference(record.probedAt) < cacheTtl;
  }

  /// 串行写：批量测速多路并发，读-改-写要排队，不然两路同时读到
  /// 同一份旧 map、后写的会把先写的盖掉（与测速结果落盘同一写法）。
  Future<void> _writeQueue = Future.value();

  Future<void> writeResult(
    String dedupKey,
    NodeIPv6Egress status, {
    DateTime? probedAt,
  }) {
    final record = NodeIPv6EgressRecord(
      status: status,
      probedAt: probedAt ?? DateTime.now(),
    );
    final task = _writeQueue.then((_) async {
      try {
        final prefs = await _instance();
        if (prefs == null) return;
        final all = await readAll();
        all[dedupKey] = record;
        await prefs.setString(
          _key,
          jsonEncode(all.map((k, v) => MapEntry(k, v.toJson()))),
        );
      } catch (_) {
        // 写盘失败不抛：内存里的结果照常显示，下次测速再写。
      }
    });
    _writeQueue = task.catchError((_) {});
    return task;
  }
}

/// 全项目共用一个实例（可注入 fake prefs 做测试，见 speed_result_store.dart
/// 的同款 provider）。
final nodeIPv6EgressStoreProvider = Provider<NodeIPv6EgressStore>(
  (ref) => NodeIPv6EgressStore(),
);
