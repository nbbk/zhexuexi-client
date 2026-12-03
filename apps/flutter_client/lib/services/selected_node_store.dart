import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 上次手动/自动选中的节点（落盘用；0.1.38）。
///
/// 为什么要单独存一份选择，而不是只靠核心配置里的 selector `default`
/// 字段：`selectNode` 切节点时确实会把 `default` 写进磁盘配置，但
/// 下次启动时配置是重新生成的——生成时拿的是内存里的
/// `selectedNodeName`，重启后它是 null，生成器按默认规则（第一个
/// 直连节点）写 `default`，把磁盘上旧的 `default` 盖掉。所以重启后
/// 界面与核心都回到第一个节点（用户 2026-12-03 报）。这份记录在
/// 订阅刷新重建列表时读出来恢复选中（见 [NodesNotifier]），节点
/// 不在了再回落默认规则。
class SelectedNode {
  const SelectedNode({
    required this.subscriptionId,
    required this.dedupKey,
    required this.name,
  });

  factory SelectedNode.fromJson(Map<String, dynamic> json) =>
      SelectedNode(
        subscriptionId: json['sub'] as String?,
        dedupKey: json['key'] as String? ?? '',
        name: json['name'] as String? ?? '',
      );

  /// 节点来自哪个订阅（主订阅 `primary`、手动加的 `custom_…`、
  /// 单节点 `single_nodes`；老数据没有就是 null）。
  final String? subscriptionId;

  /// 节点去重键（内容键，见 [Node.dedupKey]）：同一节点在不同订阅里
  /// 内容相同键也相同，所以恢复时先按订阅＋去重键认，再按名字认。
  final String dedupKey;

  /// 节点名：恢复时去重键对不上的回落（节点被本地改动过、地址/端口
  /// 变了去重键就变了，名字多半还在），也方便调试时一眼看出存的是谁。
  final String name;

  Map<String, dynamic> toJson() => {
        'sub': subscriptionId,
        'key': dedupKey,
        'name': name,
      };
}

/// 上次选中节点的持久化（0.1.38，用户报“重启后总回到第一个节点”）。
///
/// 只存一条记录（一个 JSON 对象），不给每个节点各占一个键——选中
/// 永远只有一个。键是“订阅 id＋节点去重键＋名字”（见 [SelectedNode]）：
/// 多订阅并存时同名节点分得开（订阅 id 不同），订阅刷新后节点还在
/// 就恢复、没了就回落默认。自动选择选中的也存（不然重启后恢复的
/// 会是更早的手动选择，等于在自动模式下硬塞回手动节点）。
/// 存的是节点标识，不含 UUID/密码，放 SharedPreferences 没问题。
class SelectedNodeStore {
  SelectedNodeStore({SharedPreferences? prefs}) : _prefsOverride = prefs;

  final SharedPreferences? _prefsOverride;

  /// 上次选中节点的键。
  static const String selectionKey = 'selected_node_v1';

  Future<SharedPreferences> get _prefsInstance async =>
      _prefsOverride ?? await SharedPreferences.getInstance();

  /// 读上次选中的节点（没有、坏 JSON、名字空了都按没有算，不炸）。
  Future<SelectedNode?> load() async {
    final prefs = await _prefsInstance;
    final raw = prefs.getString(selectionKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final selected = SelectedNode.fromJson(decoded);
      if (selected.name.isEmpty) return null;
      return selected;
    } catch (_) {
      return null;
    }
  }

  /// 存一次选中（选节点成功时调；失败不调，上次的好记录留着）。
  Future<void> save(SelectedNode selected) async {
    final prefs = await _prefsInstance;
    await prefs.setString(selectionKey, jsonEncode(selected.toJson()));
  }

  /// 全部清掉（退出登录/换绑时调：别让新账号继承旧账号的选中）。
  Future<void> clear() async {
    final prefs = await _prefsInstance;
    await prefs.remove(selectionKey);
  }
}

/// 全项目共用一个实例（可注入 fake prefs 做测试，见 selected_node_test.dart）。
final selectedNodeStoreProvider = Provider<SelectedNodeStore>(
  (ref) => SelectedNodeStore(),
);
