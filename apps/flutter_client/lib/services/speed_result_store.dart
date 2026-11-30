import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 一条测速结果（落盘用；0.1.29：只有代理延迟一种口径，
/// [SpeedResult.direct] 已删）。
class SpeedResult {
  const SpeedResult({required this.latencyMs, required this.measuredAt});

  factory SpeedResult.fromJson(Map<String, dynamic> json) => SpeedResult(
        latencyMs: json['ms'] as int,
        measuredAt: DateTime.fromMillisecondsSinceEpoch(json['at'] as int),
      );

  /// 延迟（毫秒）。
  final int latencyMs;

  /// 测到的时间。
  final DateTime measuredAt;

  Map<String, dynamic> toJson() => {
        'ms': latencyMs,
        'at': measuredAt.millisecondsSinceEpoch,
      };
}

/// 测速结果的持久化（0.1.25，六项优化第⑤项）。
///
/// 只存“最近一次测通”的结果：测失败不写（上次的好结果留着），测通了
/// 就覆盖。键是“订阅 id＋节点去重键”——同一节点在不同订阅里分开存
/// （订阅 id 不同键就不同），手动加的单节点订阅 id 为 null、走
/// 'single' 前缀。全部结果存在一个键里（一个 JSON 对象），不给每个
/// 节点各占一个键。
class SpeedResultStore {
  SpeedResultStore({SharedPreferences? prefs}) : _prefsOverride = prefs;

  final SharedPreferences? _prefsOverride;

  /// 全部结果的键。
  static const String resultsKey = 'speed_results_v1';

  /// 过期窗口：超过这个时长的结果灰显（节点页只读，不再当新鲜延迟用）。
  ///
  /// 定 30 分钟的依据：后台重测每 5 分钟一轮（仅自动选择＋已连接时），
  /// 30 分钟＝6 轮重测的宽限——自动选择开着时结果永远在 5 分钟内，
  /// 不会灰；手动测完 30 分钟内仍算新鲜；超过 30 分钟基本是上个时段
  /// 或上次打开 App 的结果，该灰了。
  static const Duration staleAfter = Duration(minutes: 30);

  /// 最长保留 7 天：再老的结果读出来也直接丢掉，不占地方。
  static const Duration maxAge = Duration(days: 7);

  /// 这个时间点的结果还新鲜吗（null＝没测过，按不新鲜算）。
  static bool isFresh(DateTime? measuredAt, {DateTime? now}) {
    if (measuredAt == null) return false;
    return (now ?? DateTime.now()).difference(measuredAt) <= staleAfter;
  }

  /// 测速结果的键：订阅 id（单节点为 'single'）＋节点去重键。
  static String keyFor({
    required String? subscriptionId,
    required String dedupKey,
  }) => '${subscriptionId ?? 'single'}|$dedupKey';

  Future<SharedPreferences> get _prefsInstance async =>
      _prefsOverride ?? await SharedPreferences.getInstance();

  /// 读全部结果（坏 JSON/坏条目直接跳过，不炸；超过 7 天的顺手清掉；
  /// 0.1.29：旧直连结果（`direct: true`，直连探测的假数）丢掉，
  /// 不再参与自动选择与恢复显示，顺手重写落盘）。
  Future<Map<String, SpeedResult>> loadAll({DateTime? now}) async {
    final prefs = await _prefsInstance;
    final raw = prefs.getString(resultsKey);
    if (raw == null || raw.isEmpty) return {};
    Map<String, dynamic> decoded;
    try {
      decoded = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
    final current = now ?? DateTime.now();
    final out = <String, SpeedResult>{};
    var pruned = false;
    for (final entry in decoded.entries) {
      final value = entry.value;
      if (value is! Map<String, dynamic>) {
        pruned = true;
        continue;
      }
      // 旧直连结果是直连探测的数，不能当代理延迟用，直接丢掉。
      if (value['direct'] == true) {
        pruned = true;
        continue;
      }
      try {
        final result = SpeedResult.fromJson(value);
        if (current.difference(result.measuredAt) > maxAge) {
          pruned = true;
          continue;
        }
        out[entry.key] = result;
      } catch (_) {
        pruned = true;
      }
    }
    if (pruned) {
      await _write(out);
    }
    return out;
  }

  /// 存一条结果（测通时调；失败不调，上次的好结果留着）。
  Future<void> save(String key, SpeedResult result) async {
    final all = await loadAll();
    all[key] = result;
    await _write(all);
  }

  /// 全部清掉（设置页“清除缓存”）。
  Future<void> clear() async {
    final prefs = await _prefsInstance;
    await prefs.remove(resultsKey);
  }

  Future<void> _write(Map<String, SpeedResult> all) async {
    final prefs = await _prefsInstance;
    await prefs.setString(
      resultsKey,
      jsonEncode(all.map((k, v) => MapEntry(k, v.toJson()))),
    );
  }
}

/// 全项目共用一个实例（可注入 fake prefs 做测试，见 speed_test_test.dart）。
final speedResultStoreProvider = Provider<SpeedResultStore>(
  (ref) => SpeedResultStore(),
);
