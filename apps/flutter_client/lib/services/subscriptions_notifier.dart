import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/core_provider.dart';
import '../core/singbox_core.dart';
import 'config_rebuild.dart';
import 'nodes_notifier.dart';
import 'subscription_store.dart';

/// 手动加订阅的结果（0.1.57）：
/// - `error`：添加本身失败的原因（给用户看的），成功时为 null；
/// - `rebuildFailed`：添加成功、但核心在跑时自动重建失败——节点已
///   在列表里，拨一次开关即可，调用方须提示用户、不要当成添加失败。
typedef AddSubscriptionResult = ({String? error, bool rebuildFailed});

/// 订阅列表的状态管理（多订阅管理页用）。
///
/// 只管订阅条目的增删改名与启用/停用；拉取与合并仍是
/// [NodesNotifier] 的事，改完列表后调一次它的 [NodesNotifier.refresh]
///（或单条 [NodesNotifier.refreshSubscription]），节点列表跟着变。
class SubscriptionsNotifier extends Notifier<List<SubscriptionEntry>> {
  @override
  List<SubscriptionEntry> build() => const [];

  Future<List<SubscriptionEntry>> _entries() async {
    final service = ref.read(subscriptionServiceProvider);
    final store = ref.read(subscriptionStoreProvider);
    final primaryUrl = await service.readSubscriptionUrl();
    return store.listSubscriptions(primaryUrl: primaryUrl);
  }

  /// 读最新列表（管理页打开时调一次）。
  Future<void> load() async {
    state = await _entries();
  }

  /// 手动加一条订阅：链接不对返回原因（给用户看的），成功返回 null。
  /// 加完立刻拉一次，节点列表里马上能看到新订阅的节点。
  ///
  /// 0.1.57：加完刷新后核心在跑时自动重建一次——新节点立刻进运行
  /// 配置，不用手动拨开关。重建必须在刷新完成、新节点已进
  /// nodesProvider 之后做（rebuild 读的就是 nodesState.nodes）。
  /// 核心没跑时不做：下次拨开关建配置时自然带上新节点。重建失败
  /// 不破坏新增流程（节点已在列表里），只把 rebuildFailed 置 true
  /// 交给调用方提示，拨一次开关即可。
  /// 0.1.58：新建前先拉一次、只取服务器文件名当新建条目的默认名
  /// （Content-Disposition 文件名去后缀；没有、或拉不到时回落域名）。
  /// 名字只在新建时用一次：之后刷新绝不改名（用户改过的名字更不能动）。
  /// 主订阅不动（主订阅的默认名仍是“主订阅”，不走这条路）。
  Future<AddSubscriptionResult> add(String url) async {
    final store = ref.read(subscriptionStoreProvider);
    final suggestedName = await _fetchSuggestedName(url);
    final result = await store.addCustom(url, suggestedName: suggestedName);
    if (result.error != null) {
      return (error: result.error, rebuildFailed: false);
    }
    await load();
    await ref.read(nodesProvider.notifier).refresh();
    final core = ref.read(coreServiceProvider);
    if (core.status != CoreStatus.started) {
      return (error: null, rebuildFailed: false);
    }
    final rebuilt = await rebuildConfigWithCurrentSettingsFromRef(ref);
    return (error: null, rebuildFailed: !rebuilt);
  }

  /// 拉一次订阅、只取服务器文件名当新建条目的默认名（0.1.58）。
  /// 只要名字，不要正文结果；拉不到（网络问题、链接失效、超时）
  /// 一律返回 null，调用方回落域名、不破坏新增流程。
  /// 总共最多等 5 秒：名字只是锦上添花，不能拖慢添加。
  Future<String?> _fetchSuggestedName(String url) async {
    try {
      final service = ref.read(subscriptionServiceProvider);
      final fetched = await service
          .fetch(url)
          .timeout(const Duration(seconds: 5));
      return fetched.suggestedName;
    } catch (_) {
      return null;
    }
  }

  /// 改名（主订阅与手动加的都支持；空名字返回 false）。
  Future<bool> rename(String id, String name) async {
    final store = ref.read(subscriptionStoreProvider);
    final ok = await store.rename(id, name);
    if (ok) await load();
    return ok;
  }

  /// 改一条手动加的订阅（链接＋名字，管理页“编辑”入口用）：
  /// 校验不过返回原因（没保存）；保存成功返回 null，调用方接着重拉。
  /// 主订阅不给改链接（链接由登录绑定管理），返回错误文案。
  Future<String?> edit(String id, String url, String name) async {
    final store = ref.read(subscriptionStoreProvider);
    final error = await store.updateCustom(id, url: url, name: name);
    if (error != null) return error;
    await load();
    return null;
  }

  /// 启用 / 停用；改完立刻重拉，节点列表跟着变。
  Future<bool> setEnabled(String id, bool enabled) async {
    final store = ref.read(subscriptionStoreProvider);
    final ok = await store.setEnabled(id, enabled);
    if (!ok) return false;
    await load();
    await ref.read(nodesProvider.notifier).refresh();
    return true;
  }

  /// 删除一条手动加的订阅（主订阅不给删，返回 false）；
  /// 删完立刻重拉，该订阅的节点不再显示。
  Future<bool> remove(String id) async {
    final store = ref.read(subscriptionStoreProvider);
    final ok = await store.removeCustom(id);
    if (!ok) return false;
    await load();
    await ref.read(nodesProvider.notifier).refresh();
    return true;
  }

  /// 只刷新一条订阅（管理页的单个刷新），返回是否拉成功。
  Future<bool> refreshOne(String id) =>
      ref.read(nodesProvider.notifier).refreshSubscription(id);

  /// 全部刷新。
  Future<void> refreshAll() =>
      ref.read(nodesProvider.notifier).refresh();
}

/// 订阅列表（管理页读它；节点拉取与合并仍走 [nodesProvider]）。
final subscriptionsProvider =
    NotifierProvider<SubscriptionsNotifier, List<SubscriptionEntry>>(
      SubscriptionsNotifier.new,
    );
