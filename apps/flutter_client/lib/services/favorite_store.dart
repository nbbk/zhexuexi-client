import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/node_model.dart';

/// 一条收藏记录（落盘用；0.1.93）。
///
/// 身份键是节点原始去重键的 SHA-256 哈希：[Node.dedupKey] 由
/// 协议/地址/端口/UUID 或密码等拼成、含凭证明文，绝不原样
/// 落盘；哈希后只够匹配、反查不出凭证。订阅 id 一并存，
/// 匹配时先认「订阅＋哈希」、再按纯哈希兜底（同一节点在
/// 多个订阅里内容相同、来源订阅停用后另一条顶上时收藏
/// 不丢，见 [matchFavoriteNodes]）。
class FavoriteRecord {
  const FavoriteRecord({
    required this.subscriptionId,
    required this.keyHash,
    required this.favoritedAt,
  });

  factory FavoriteRecord.fromJson(Map<String, dynamic> json) => FavoriteRecord(
    subscriptionId: json['sub'] as String?,
    keyHash: json['key'] as String? ?? '',
    favoritedAt: DateTime.fromMillisecondsSinceEpoch(json['at'] as int? ?? 0),
  );

  /// 节点来自哪个订阅（收藏当时那条的订阅 id；单节点为
  /// `single_nodes`，老数据/无来源为 null）。
  final String? subscriptionId;

  /// 原始去重键（`originDedupKey ?? dedupKey`）的 SHA-256
  /// 十六进制哈希，不含凭证明文。
  final String keyHash;

  /// 收藏时间。收藏组内顺序按收藏先后排（新收藏在后），
  /// 不做手动排序——收藏本就是精选的几个，直接看收藏组。
  final DateTime favoritedAt;

  Map<String, dynamic> toJson() => {
    'sub': subscriptionId,
    'key': keyHash,
    'at': favoritedAt.millisecondsSinceEpoch,
  };
}

/// 节点的收藏身份哈希：认原始键（本地编辑改了地址/端口后
/// [Node.originDedupKey] 还指着订阅原文那条，收藏不丢；
/// 改名不进去重键，天然不受影响）。
/// 0.1.95 性能：按节点实例缓存（[Expando] 弱引用，节点被
/// 刷新换掉后缓存自动释放）——原来每读一次算一次 SHA-256，
/// 节点页每行星标 select、整页收藏组匹配都要逐节点算，
/// 94 个节点一帧算上百遍；节点的键字段全是 final，
/// 同一实例哈希恒定，缓存不改变结果。
final Expando<String> _favoriteKeyHashCache = Expando<String>();

String favoriteKeyHash(Node node) => _favoriteKeyHashCache[node] ??= sha256
    .convert(utf8.encode(node.originDedupKey ?? node.dedupKey))
    .toString();

/// 节点当前是不是收藏（任一记录订阅＋哈希对上，或纯哈希
/// 对上——兜底口径与 [matchFavoriteNodes] 一致，星标显示
/// 与收藏组出现必须同口径，不能一处有一处没有）。
bool isFavoriteNode(List<FavoriteRecord> records, Node node) {
  final hash = favoriteKeyHash(node);
  return records.any((r) => r.keyHash == hash);
}

/// 把收藏记录匹配到当前节点列表（纯逻辑，可单测）：
/// 按记录顺序（收藏先后，新收藏在后）逐条找节点——先按
/// 「订阅＋哈希」精确匹配，找不到再按纯哈希兜底（同内容
/// 节点换了来源订阅顶上来时仍认）。同一节点只出现一次；
/// 记录对应的节点当前不在列表里（订阅删节点/停用/拉取
/// 失败）时跳过显示、记录保留，节点回来自动恢复。
List<Node> matchFavoriteNodes(List<FavoriteRecord> records, List<Node> nodes) {
  final hashes = {for (final node in nodes) node: favoriteKeyHash(node)};
  final used = <Node>{};
  final out = <Node>[];
  for (final record in records) {
    Node? hit;
    for (final node in nodes) {
      if (used.contains(node)) continue;
      if (record.subscriptionId == node.subscriptionId &&
          record.keyHash == hashes[node]) {
        hit = node;
        break;
      }
    }
    if (hit == null) {
      for (final node in nodes) {
        if (used.contains(node)) continue;
        if (record.keyHash == hashes[node]) {
          hit = node;
          break;
        }
      }
    }
    if (hit != null) {
      used.add(hit);
      out.add(hit);
    }
  }
  return out;
}

/// 收藏记录的持久化（0.1.93）：全部记录存一个键（有序
/// JSON 数组，顺序即收藏组内顺序）。记录不自动清理——
/// 节点消失后记录留着、回来自动恢复（与本地改名覆盖
/// 同口径）；退出登录/清绑定不清收藏（重新绑定同账号
/// 节点回来即恢复，换账号旧键匹配不上自然不显示）。
class FavoriteStore {
  FavoriteStore({SharedPreferences? prefs}) : _prefsOverride = prefs;

  final SharedPreferences? _prefsOverride;

  /// 全部收藏记录的键。
  static const String favoritesKey = 'node_favorites_v1';

  Future<SharedPreferences> get _prefsInstance async =>
      _prefsOverride ?? await SharedPreferences.getInstance();

  /// 读全部记录（坏 JSON/坏条目直接跳过，不炸）。
  Future<List<FavoriteRecord>> load() async {
    final prefs = await _prefsInstance;
    final raw = prefs.getString(favoritesKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      final out = <FavoriteRecord>[];
      for (final item in decoded) {
        if (item is! Map<String, dynamic>) continue;
        try {
          final record = FavoriteRecord.fromJson(item);
          if (record.keyHash.isEmpty) continue;
          out.add(record);
        } catch (_) {
          // 坏条目跳过，其余照常。
        }
      }
      return out;
    } catch (_) {
      return [];
    }
  }

  /// 整份写回（收藏/取消后调）。
  Future<void> save(List<FavoriteRecord> records) async {
    final prefs = await _prefsInstance;
    await prefs.setString(
      favoritesKey,
      jsonEncode([for (final r in records) r.toJson()]),
    );
  }
}

/// 全项目共用一个实例（可注入 fake prefs 做测试）。
final favoriteStoreProvider = Provider<FavoriteStore>((ref) => FavoriteStore());

/// 收藏状态：记录列表（顺序即收藏组内顺序，新收藏在后）。
/// 启动时异步读落盘，读到之前为空（收藏组晚一帧出现，
/// 不阻塞节点列表）；收藏/取消立即更新内存再落盘。
class FavoritesNotifier extends Notifier<List<FavoriteRecord>> {
  Future<void>? _loadFuture;

  @override
  List<FavoriteRecord> build() {
    _loadFuture = Future.microtask(_load);
    return const [];
  }

  Future<void> _load() async {
    final records = await ref.read(favoriteStoreProvider).load();
    if (records.isNotEmpty) state = records;
  }

  /// 收藏/取消收藏一个节点，返回切换后的收藏态。
  /// 取消时删掉所有认这个节点的记录（精确与兜底同口径，
  /// 免得删了精确那条、兜底那条还让星标留着）。
  Future<bool> toggle(Node node) async {
    // 先等落盘记录读完再切换：不然启动瞬间收藏会把旧
    // 记录整份盖掉。
    await _loadFuture;
    final hash = favoriteKeyHash(node);
    final existing = state.where((r) => r.keyHash == hash).toList();
    final List<FavoriteRecord> next;
    final bool favorited;
    if (existing.isNotEmpty) {
      next = state.where((r) => r.keyHash != hash).toList();
      favorited = false;
    } else {
      next = [
        ...state,
        FavoriteRecord(
          subscriptionId: node.subscriptionId,
          keyHash: hash,
          favoritedAt: DateTime.now(),
        ),
      ];
      favorited = true;
    }
    state = next;
    await ref.read(favoriteStoreProvider).save(next);
    return favorited;
  }
}

/// 收藏记录（节点页收藏组、托盘置顶、首页弹窗共用）。
final favoritesProvider =
    NotifierProvider<FavoritesNotifier, List<FavoriteRecord>>(
      FavoritesNotifier.new,
    );
