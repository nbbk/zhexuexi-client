import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/clash_api_client.dart';
import '../core/core_provider.dart';
import '../core/egress_ip_version.dart';
import '../core/egress_preference.dart';
import '../core/ipv6_support.dart';
import '../core/node_ipv6_egress.dart';
import '../core/node_model.dart';
import '../core/singbox_config.dart';
import '../core/singbox_core.dart';
import '../core/userinfo.dart';
import 'direct_latency_probe.dart';
import 'favorite_store.dart';
import 'remote_config_notifier.dart';
import 'node_override_store.dart';
import 'selected_node_store.dart';
import 'settings_notifier.dart';
import 'single_node_store.dart';
import 'speed_result_store.dart';
import 'speed_test_core.dart';
import 'subscription_parser.dart';
import 'subscription_service.dart';
import 'subscription_store.dart';
import '../l10n/l10n.dart';

/// 订阅服务（可注入 fake 做测试）。
final subscriptionServiceProvider = Provider<SubscriptionService>(
  (ref) => SubscriptionService(),
);

/// 节点列表状态。
enum NodesStatus {
  /// 未绑定订阅。
  initial,

  /// 正在拉取。
  loading,

  /// 已拉到节点（可能为 0 个，见 [NodesState.nodes]）。
  loaded,

  /// 拉取失败（见 [NodesState.errorMessage]）。
  error,
}

class NodesState {
  const NodesState({
    this.nodes = const [],
    this.failedCount = 0,
    this.userinfo,
    this.status = NodesStatus.initial,
    this.errorMessage,
    this.lastUpdated,
    this.format,
    this.selectedNodeName,
    this.selectedSubscriptionId,
    this.selectedNodeKey,
    this.testingSpeed = false,
    this.speedTestedCount = 0,
    this.speedTestTotal = 0,
    this.speedTestError,
    this.selectionReason,
    this.speedTestAt,
    this.speedTestKind,
    this.speedTestDirectFallback = false,
    this.autoSelectEnabled = false,
    this.autoSelectGroupKey,
    this.autoSelecting = false,
    this.addressNotice,
    this.subscriptionSummaries = const [],
    this.testingSingleNodeKey,
    this.testingGroupKey,
    this.refreshing = false,
  });

  /// 节点列表。
  final List<Node> nodes;

  /// 解析失败的节点个数。
  final int failedCount;

  /// 流量与到期（中转口径；没有 userinfo 头时为 null）。
  final SubscriptionUserinfo? userinfo;

  final NodesStatus status;

  /// 失败时的提示（给用户看的，不含技术细节）。
  final String? errorMessage;

  /// 上次成功更新的时间。
  final DateTime? lastUpdated;

  /// 最终生效的订阅格式。
  final SubscriptionFormat? format;

  /// 当前选中的节点名（selector `Proxy` 的当前出站）。
  /// null 表示还没选过，界面按默认规则（第一个直连节点，没有时
  /// 第一个）显示；节点刷新后若名字还在就保留，不在了回落默认。
  final String? selectedNodeName;

  /// 当前选中节点所属订阅 id（0.1.101）：多订阅同名节点只按
  /// 名字认会串到排在前面的主订阅，首页六卡随之只显主订阅；
  /// 选中判定先按订阅 id＋名字。null 为旧状态/未选。
  final String? selectedSubscriptionId;

  /// 当前选中节点内容键（0.1.101）：刷新后按订阅＋内容键
  /// 保留选中，改名也不丢；节点消失才回退。
  final String? selectedNodeKey;

  /// 是否正在测速。
  final bool testingSpeed;

  /// 本轮测速已测完的节点数（进度显示“测速中 X/Y”用）。
  final int speedTestedCount;

  /// 本轮测速的总节点数。
  final int speedTestTotal;

  /// 测速失败时的提示（如测速本身没跑起来）；单节点测速失败不走这里，
  /// 只标该节点（[Node.latencyFailed]＋[Node.latencyFailureReason]）。
  final String? speedTestError;

  /// 最近一次选择的解释（自动选择：选了谁、为什么；手动选择：
  /// 选了谁）。给用户看的，不含技术细节。
  final String? selectionReason;

  /// 上次测速完成的时间。
  final DateTime? speedTestAt;

  /// 上次测速的口径（代理延迟 / 直连延迟；没测过时为 null，
  /// 节点页横幅按它写“上次测速 … · 代理延迟/直连延迟”）。
  /// 直连测完再开开关测代理时会被代理那轮盖掉。
  final LatencyKind? speedTestKind;

  /// 上次测速是不是回落到直连测的（0.1.53）：核心没起来时批量走
  /// `_testDirectBatch`，横幅不能只写“直连延迟”——要写明“核心未
  /// 启动，本次为直连测量”，让用户看得出这次测的根本不是代理延迟。
  /// 代理测速／未测过时为 false。
  final bool speedTestDirectFallback;

  /// 是否开着自动选择：用户点过“自动选择”后为 true，手动点节点
  /// 后为 false。true 时后台每 5 分钟重测一次（仅已连接时），
  /// 有明显更快的节点才自动切换。
  final bool autoSelectEnabled;

  /// 自动选择的作用范围（0.1.49）：订阅分组键（见
  /// [NodesNotifier.subscriptionGroupKey]）；null＝全部组。
  /// 组头“自动选择”点哪个组就记哪个组，顶部“自动选择”
  /// 记 null；后台重测只重测这个范围。手动点节点时清掉
  /// （跟 [autoSelectEnabled] 一起关）。只放内存里：自动选择
  /// 本身重启后就不保持（见 [autoSelectEnabled]），光存范围
  /// 没有意义。
  final String? autoSelectGroupKey;

  /// 正在自动选择（挑选中；测速进行中不算——那是 [testingSpeed]）。
  /// 组头“自动选择”按钮变“选择中…”靠它认。
  final bool autoSelecting;

  /// 订阅地址刚被远程配置换过时的提示（切片 7）：
  /// “订阅地址已变，已自动切换到新地址”，节点页顶部显示一次，
  /// 用户关掉后清空。成功换地址才有，平时为 null。
  final String? addressNotice;

  /// 多订阅：每条订阅的摘要（流量/到期/节点数/报错），管理页按这个
  /// 列表显示各订阅的情况；没有 userinfo 头的订阅对应项为 null，
  /// 界面显示“—”。[userinfo] 仍是主订阅那一份（我的页继续用）；
  /// 首页六卡改走 [homeTraffic]，跟随当前选中节点所属订阅。
  final List<SubscriptionSummary> subscriptionSummaries;

  /// 正在单个测速的节点（按内容 key 认行；null 表示没有在测的单节点）。
  /// 测速中芯片转圈用；一键测速进行中、或已有单节点在测时再点直接返回。
  final String? testingSingleNodeKey;

  /// 正在组测速的订阅组 key（弹窗 `_groupOf` 的 key 同源：订阅 id 或
  /// 订阅名；null 表示没有在测的组）。组头按钮变“测速中…”靠它认是
  /// 哪一组；一键/单节点/组测速三者互斥（见 [testGroupSpeeds]）。
  final String? testingGroupKey;

  /// 全量订阅刷新是否进行中（0.1.102）：启动刷新与手动刷新
  /// 共用，节点页底行据此显示“刷新中…”并防重复点。
  final bool refreshing;

  /// 中转节点（名字以 -中转 或 -B 结尾，见 subscription_parser.dart）。
  List<Node> get relayNodes =>
      nodes.where((n) => n.source == NodeSource.relay).toList();

  /// 直连节点。
  List<Node> get directNodes =>
      nodes.where((n) => n.source == NodeSource.direct).toList();

  /// 当前选中的节点对象；没选过或名字不在列表里时按默认规则取。
  Node? get selectedNode {
    if (nodes.isEmpty) return null;
    if (selectedNodeKey != null) {
      for (final node in nodes) {
        if ((node.dedupKey == selectedNodeKey ||
                node.originDedupKey == selectedNodeKey) &&
            (selectedSubscriptionId == null ||
                node.subscriptionId == selectedSubscriptionId)) {
          return node;
        }
      }
    }
    if (selectedNodeName != null) {
      final subId = selectedSubscriptionId?.trim();
      if (subId != null && subId.isNotEmpty) {
        for (final node in nodes) {
          if (node.name == selectedNodeName &&
              node.subscriptionId?.trim() == subId) {
            return node;
          }
        }
      }
      for (final node in nodes) {
        if (node.name == selectedNodeName) return node;
      }
    }
    final defaultName = SingboxConfigBuilder.defaultNodeName(nodes);
    if (defaultName == null) return null;
    for (final node in nodes) {
      if (node.name == defaultName) return node;
    }
    return null;
  }

  /// 节点是不是当前选中（0.1.101）：订阅 id＋名字判定，
  /// 同名节点分属不同订阅时不串。
  bool isSelectedNode(Node node) =>
      selectedNodeName == node.name &&
      (selectedSubscriptionId == null ||
          selectedSubscriptionId == node.subscriptionId);

  /// 首页六卡的流量口径（0.1.95）：跟随当前选中节点所属订阅，
  /// 不再只认主订阅——关掉主订阅、只用第三方订阅时，第三方
  /// 订阅的 userinfo（已用/总量/剩余/到期）照常显示。
  ///
  /// 判定顺序：
  /// - 有选中节点：按节点 [Node.subscriptionId] 在
  ///   [subscriptionSummaries] 里找所属订阅，显示那一条的
  ///   userinfo；该订阅没给 userinfo 头就为 null（界面显示
  ///   “—”），绝不拿主订阅的数字冒充当前订阅的；
  /// - 选中手动添加的单节点：没有订阅流量，userinfo 为 null，
  ///   [HomeTrafficInfo.isManual] 为 true，界面写明原因；
  /// - 没有选中节点（无节点/还没拉到）：有主订阅显示主订阅，
  ///   没有主订阅（或主订阅停用）显示第一条启用且有
  ///   userinfo 的订阅，再没有就第一条启用的；全停用为 null；
  /// - 摘要为空（旧状态/未绑定）：回落 [userinfo]（主订阅那
  ///   一份），与改口径前一致。
  HomeTrafficInfo get homeTraffic {
    final enabled = subscriptionSummaries.where((s) => s.enabled).toList();
    final multiple = enabled.length > 1;
    HomeTrafficInfo fromSummary(SubscriptionSummary summary) => HomeTrafficInfo(
      userinfo: summary.userinfo ?? (summary.isPrimary ? userinfo : null),
      subscriptionName: subscriptionDisplayName(
        summary.name,
        isPrimary: summary.isPrimary,
      ),
      isPrimary: summary.isPrimary,
      multipleEnabled: multiple,
    );
    final node = selectedNode;
    if (node != null) {
      final id = node.subscriptionId?.trim();
      if (id == SingleNodeStore.singleNodesId) {
        return HomeTrafficInfo(
          subscriptionName: subscriptionDisplayName(
            SingleNodeStore.singleNodesName,
            isPrimary: false,
          ),
          isManual: true,
          multipleEnabled: multiple,
        );
      }
      if (id != null && id.isNotEmpty) {
        for (final summary in subscriptionSummaries) {
          if (summary.id != id) continue;
          // 订阅已停用但节点还在（旧状态残留）：不显示它的
          // 旧流量数字，只标注订阅名。
          if (!summary.enabled) {
            return HomeTrafficInfo(
              subscriptionName: subscriptionDisplayName(
                summary.name,
                isPrimary: summary.isPrimary,
              ),
              isPrimary: summary.isPrimary,
              multipleEnabled: multiple,
            );
          }
          return fromSummary(summary);
        }
        // 摘要里没有这条（单节点之外的未知来源）：只认名字，
        // 主订阅 id 才回落主订阅 userinfo，其余不编数据。
        final isPrimary = id == SubscriptionEntry.primaryId;
        final name = node.subscriptionName?.trim();
        return HomeTrafficInfo(
          userinfo: isPrimary ? userinfo : null,
          subscriptionName: subscriptionDisplayName(
            (name != null && name.isNotEmpty) ? name : id,
            isPrimary: isPrimary,
          ),
          isPrimary: isPrimary,
          multipleEnabled: multiple,
        );
      }
      // 节点没打订阅来源：摘要为空时是旧口径（主订阅）；
      // 有摘要时按订阅名唯一匹配，匹配不到按无流量数据处理，
      // 不拿主订阅数字冒充。
      if (subscriptionSummaries.isEmpty) {
        return HomeTrafficInfo(userinfo: userinfo, isPrimary: true);
      }
      final name = node.subscriptionName?.trim();
      if (name != null && name.isNotEmpty) {
        final matches = enabled.where((s) => s.name == name).toList();
        if (matches.length == 1) return fromSummary(matches.single);
      }
      return HomeTrafficInfo(
        subscriptionName: (name != null && name.isNotEmpty)
            ? subscriptionDisplayName(name, isPrimary: false)
            : null,
        multipleEnabled: multiple,
      );
    }
    if (subscriptionSummaries.isEmpty) {
      return HomeTrafficInfo(userinfo: userinfo, isPrimary: true);
    }
    for (final summary in enabled) {
      if (summary.isPrimary) return fromSummary(summary);
    }
    for (final summary in enabled) {
      if (summary.userinfo != null) return fromSummary(summary);
    }
    if (enabled.isNotEmpty) return fromSummary(enabled.first);
    return const HomeTrafficInfo();
  }

  static const _unset = Object();

  NodesState copyWith({
    List<Node>? nodes,
    int? failedCount,
    SubscriptionUserinfo? userinfo,
    NodesStatus? status,
    String? errorMessage,
    DateTime? lastUpdated,
    SubscriptionFormat? format,
    Object? selectedNodeName = _unset,
    Object? selectedSubscriptionId = _unset,
    Object? selectedNodeKey = _unset,
    bool? testingSpeed,
    int? speedTestedCount,
    int? speedTestTotal,
    Object? speedTestError = _unset,
    Object? selectionReason = _unset,
    Object? speedTestAt = _unset,
    Object? speedTestKind = _unset,
    bool? speedTestDirectFallback,
    bool? autoSelectEnabled,
    Object? autoSelectGroupKey = _unset,
    bool? autoSelecting,
    Object? addressNotice = _unset,
    List<SubscriptionSummary>? subscriptionSummaries,
    Object? testingSingleNodeKey = _unset,
    Object? testingGroupKey = _unset,
    bool? refreshing,
  }) {
    return NodesState(
      nodes: nodes ?? this.nodes,
      failedCount: failedCount ?? this.failedCount,
      userinfo: userinfo ?? this.userinfo,
      status: status ?? this.status,
      // errorMessage 沿用旧模式：不传就清掉（调用方刷新/成功时清提示）。
      errorMessage: errorMessage,
      lastUpdated: lastUpdated ?? this.lastUpdated,
      format: format ?? this.format,
      selectedNodeName: selectedNodeName == _unset
          ? this.selectedNodeName
          : selectedNodeName as String?,
      selectedSubscriptionId: selectedSubscriptionId == _unset
          ? this.selectedSubscriptionId
          : selectedSubscriptionId as String?,
      selectedNodeKey: selectedNodeKey == _unset
          ? this.selectedNodeKey
          : selectedNodeKey as String?,
      testingSpeed: testingSpeed ?? this.testingSpeed,
      speedTestedCount: speedTestedCount ?? this.speedTestedCount,
      speedTestTotal: speedTestTotal ?? this.speedTestTotal,
      speedTestError: speedTestError == _unset
          ? this.speedTestError
          : speedTestError as String?,
      selectionReason: selectionReason == _unset
          ? this.selectionReason
          : selectionReason as String?,
      speedTestAt: speedTestAt == _unset
          ? this.speedTestAt
          : speedTestAt as DateTime?,
      speedTestKind: speedTestKind == _unset
          ? this.speedTestKind
          : speedTestKind as LatencyKind?,
      speedTestDirectFallback:
          speedTestDirectFallback ?? this.speedTestDirectFallback,
      autoSelectEnabled: autoSelectEnabled ?? this.autoSelectEnabled,
      autoSelectGroupKey: autoSelectGroupKey == _unset
          ? this.autoSelectGroupKey
          : autoSelectGroupKey as String?,
      autoSelecting: autoSelecting ?? this.autoSelecting,
      addressNotice: addressNotice == _unset
          ? this.addressNotice
          : addressNotice as String?,
      subscriptionSummaries:
          subscriptionSummaries ?? this.subscriptionSummaries,
      testingSingleNodeKey: testingSingleNodeKey == _unset
          ? this.testingSingleNodeKey
          : testingSingleNodeKey as String?,
      testingGroupKey: testingGroupKey == _unset
          ? this.testingGroupKey
          : testingGroupKey as String?,
      refreshing: refreshing ?? this.refreshing,
    );
  }
}

/// 首页六卡当前显示的流量口径（0.1.95，见 [NodesState.homeTraffic]）：
/// 当前选中节点所属订阅的 userinfo＋订阅名，界面据此标注口径，
/// 多订阅时用户看得出数字是哪条订阅的。
class HomeTrafficInfo {
  const HomeTrafficInfo({
    this.userinfo,
    this.subscriptionName,
    this.isPrimary = false,
    this.isManual = false,
    this.multipleEnabled = false,
  });

  /// 当前口径订阅的流量与到期；该订阅没给 userinfo 头（或手动
  /// 单节点、全停用）时为 null，界面对应格显示“—”。
  final SubscriptionUserinfo? userinfo;

  /// 当前口径订阅的显示名（系统默认名已走翻译）；旧口径/未绑定
  /// 时为 null，界面保持原来的“全部节点”说法。
  final String? subscriptionName;

  /// 当前口径是不是主订阅。
  final bool isPrimary;

  /// 当前选中是手动添加的单节点（没有订阅流量数据）。
  final bool isManual;

  /// 启用的订阅不止一条（口径标注要写订阅名，不能只写全部节点）。
  final bool multipleEnabled;

  /// 是否要在口径格/小字里写订阅名：第三方/手动节点永远写，
  /// 主订阅只在多订阅时写（单订阅保持原界面一字不动）。
  bool get labelWithName =>
      subscriptionName != null && (!isPrimary || multipleEnabled);

  // 值相等：首页用 select 监听本对象，节点延迟等无关变化
  // 不重建首页（0.1.95 前台峰值，见 home_page）。
  @override
  bool operator ==(Object other) =>
      other is HomeTrafficInfo &&
      other.userinfo?.upload == userinfo?.upload &&
      other.userinfo?.download == userinfo?.download &&
      other.userinfo?.total == userinfo?.total &&
      other.userinfo?.expire == userinfo?.expire &&
      (other.userinfo == null) == (userinfo == null) &&
      other.subscriptionName == subscriptionName &&
      other.isPrimary == isPrimary &&
      other.isManual == isManual &&
      other.multipleEnabled == multipleEnabled;

  @override
  int get hashCode => Object.hash(
    userinfo?.upload,
    userinfo?.download,
    userinfo?.total,
    userinfo?.expire,
    userinfo == null,
    subscriptionName,
    isPrimary,
    isManual,
    multipleEnabled,
  );
}

/// 一条订阅的拉取摘要（多订阅管理页按这个列表显示各订阅的
/// 流量/到期/节点数/报错；没有 userinfo 头时 [userinfo] 为 null）。
class SubscriptionSummary {
  const SubscriptionSummary({
    required this.id,
    required this.name,
    required this.isPrimary,
    required this.enabled,
    this.nodeCount = 0,
    this.userinfo,
    this.errorMessage,
    this.lastUpdated,
  });

  /// 订阅 id（主订阅是 `primary`，手动加的是 `custom_…`）。
  final String id;

  /// 显示名。
  final String name;

  /// 是否主订阅。
  final bool isPrimary;

  /// 是否启用。
  final bool enabled;

  /// 这次拉到的节点数（停用的、拉失败的都是 0）。
  final int nodeCount;

  /// 流量与到期（该订阅自己的 `subscription-userinfo` 头；
  /// 没有头时为 null，界面显示“—”）。
  final SubscriptionUserinfo? userinfo;

  /// 本次拉取失败的原因（给用户看的；成功时为 null）。
  final String? errorMessage;

  /// 该订阅上次成功拉取的时间。
  final DateTime? lastUpdated;
}

/// 一条订阅最近一次拉取的缓存结果（单条刷新时只换这一条，
/// 其余订阅用缓存重建合并列表，不用全量重拉）。
class _CachedSubscriptionResult {
  const _CachedSubscriptionResult({
    required this.nodes,
    required this.failedCount,
    required this.userinfo,
    required this.format,
    required this.errorMessage,
    required this.lastUpdated,
  });

  final List<Node> nodes;
  final int failedCount;
  final SubscriptionUserinfo? userinfo;
  final SubscriptionFormat? format;

  /// 拉取失败的原因（成功时为 null）。
  final String? errorMessage;

  /// 上次成功拉取的时间（从没成功过时为 null）。
  final DateTime? lastUpdated;

  bool get succeeded => errorMessage == null;
}

/// 节点列表的状态管理（切片 1：拉取＋解析＋列表；切片 4：测速与自动选择）。
class NodesNotifier extends Notifier<NodesState> {
  NodesNotifier({this.fetchGate = const Duration(seconds: 20)});

  /// 单条订阅拉取的总闸：拉取＋404 时的远程配置重试全程最长等这么久，
  /// 超时按“网络不通，稍后重试”记错，刷新一定能结束（0.1.30：
  /// 我的页“刷新中…”曾无限卡住——订阅 Dio 没设 connectTimeout，
  /// 建连被黑洞时 fetchNodes 永不返回）。
  /// 默认 60 秒；测试可注入短超时，不用真等 60 秒。
  final Duration fetchGate;

  /// 一轮测速的并发数（0.1.103：2 → 8 路 worker 池）。
  ///
  /// 0.1.2 定 2 路的前提是单地址 5 秒预算、无备用池，4 路冷拨号
  /// 互相抢带宽、一次丢包就越线；现在有备用池第二地址兜底，
  /// 批量不通判定也收紧到 5＋3 秒，2 路成了整批耗时的主瓶颈
  /// （含多个不通节点时按分钟计）。8 路的取舍：同时冷拨号 8 条，
  /// 本地 NAT／路由器与低配节点机压力上升，延迟值可能因本地
  /// 出口带宽竞争略偏高（204 小包、各节点独立出站，影响有限）；
  /// 节点上百时仍有界、不齐发，不打爆本地与节点侧。调度是
  /// worker 池（测完领下一个，见 [_runSpeedTestWorkers]），
  /// 不按批等待，快的测完不等慢的。
  static const int _speedTestConcurrency = 8;

  /// 直连兜底单节点 TCP 握手超时（0.1.103：10 → 5 秒，独立常量）。
  ///
  /// TCP 握手正常远小于 5 秒；5 秒还握不上按超时不可达标，
  /// 不让黑洞地址在直连批量里烧满 10 秒。只管直连兜底
  /// （[_testDirectOne]），代理拨测预算走备用池的 5 秒／3 秒。
  static const Duration _directProbeTimeout = Duration(seconds: 5);

  /// 批量测速备用池最多试几个地址（0.1.103）：主地址＋一个独立
  /// 服务商备用。单点测速不传上限、走完整池子；v6 探测同样走
  /// 完整池子（全 503 才判无 v6 的语义不变）。
  static const int _batchPoolMaxAttempts = 2;

  /// 后台 v6 出口探测的并发上限（0.1.103）：最多 2 路同时拨，
  /// 其余排队（见 [_scheduleV6Probe]）。探测不再与测速本身抢
  /// 带宽；代价是 v6 角标晚几秒落，不挡延迟结果与进度。
  static const int _v6ProbeConcurrency = 2;

  /// 订阅分组键（0.1.49）：订阅 id 优先（同名不同订阅不混组）；
  /// id 没有时用订阅名；两者都没有时归到同一组（''）。
  /// 与节点页 `_subscriptionGroupKey` 同源——自动选择按组时用它
  /// 从 state.nodes 里算出组内节点（组头只传 key，不传节点列表，
  /// 列表以 notifier 的最新状态为准）。
  static String subscriptionGroupKey(Node node) {
    final id = node.subscriptionId?.trim();
    if (id != null && id.isNotEmpty) return id;
    final name = node.subscriptionName?.trim();
    if (name != null && name.isNotEmpty) return name;
    return '';
  }

  /// 组标题（0.1.49，自动选择的原因文案用）：组内第一个非空订阅名，
  /// 没有时回落分组键本身；空键是“未分组”。与节点页
  /// `_subscriptionGroupTitle` 同口径（那边另有 _groupNames 缓存，
  /// 算出来一样）。
  static String subscriptionGroupTitle(List<Node> nodes, String groupKey) {
    if (groupKey == favoritesGroupKey) return tr('收藏');
    if (groupKey.isEmpty) return tr('未分组');
    for (final node in nodes) {
      if (subscriptionGroupKey(node) != groupKey) continue;
      final name = node.subscriptionName?.trim();
      if (name != null && name.isNotEmpty) {
        // 系统默认名走翻译（0.1.78，与节点页组头同口径）。
        return subscriptionDisplayName(
          name,
          isPrimary: groupKey == SubscriptionEntry.primaryId,
        );
      }
    }
    return groupKey;
  }

  /// 收藏组的保留分组键（0.1.93）：组头测速/自动选择与
  /// 后台重测范围共用；不会与订阅 id 撞（订阅 id 是
  /// `primary`/`custom_…`/`single_nodes`）。
  static const String favoritesGroupKey = '__favorites__';

  /// 自动选择/后台重测的作用范围节点：null＝全部，
  /// [favoritesGroupKey]＝只在收藏里，其余按订阅分组键。
  /// 原有全量与按组口径不变，收藏只是多一个范围。
  List<Node> _scopeNodes(String? groupKey) {
    if (groupKey == null) return state.nodes;
    if (groupKey == favoritesGroupKey) {
      return matchFavoriteNodes(ref.read(favoritesProvider), state.nodes);
    }
    return state.nodes
        .where((n) => subscriptionGroupKey(n) == groupKey)
        .toList();
  }

  /// 取消进行中的测速（一键/组/自动选择）：在途的单次拨测等它回来
  /// （不硬杀），worker 不再领新节点；已测出的结果保留，没测到的
  /// 仍是“未测速”。每轮测速开始时清掉；不在测速中时点它什么
  /// 都不做。
  bool _speedTestCancelRequested = false;

  /// 点“取消测速”：只置标志，worker 测完在途的那个就停
  /// （见 [_runSpeedTestWorkers] 的领活检查）。
  void cancelSpeedTest() {
    if (!state.testingSpeed) return;
    _speedTestCancelRequested = true;
  }

  /// 备用池里单个地址的超时（0.1.47）：3 秒。
  ///
  /// v4 测速与 v6 探测的池子共用。死地址不等它拖满——原来单地址是
  /// 10 秒，池子串起来最坏几十秒太慢。3 秒的理由：池子里的地址实测
  /// 都是 0.02–0.37 秒就回（美国01 上 curl），健康节点一次就通；
  /// 拨号失败（503）是立刻回的，不等超时；只有“地址挂起”才付满
  /// 3 秒，而五个/四个地址同时挂起的概率极低。节点本身慢（>3 秒）
  /// 时每个地址都会超时，池子走完是 9–15 秒才判失败——比原来
  /// 10 秒＋重试 10 秒＝20 秒还短。
  static const Duration _poolAttemptTimeout = Duration(seconds: 3);

  /// 池子第 1 次尝试的超时（0.1.52）：5 秒。
  ///
  /// 批量里每个节点的第一次拨号都是冷的（DNS＋握手现做），3 秒偏
  /// 紧——需要 3–5 秒的拨号直接超时成“超时不可达”，单点测试只测
  /// 一个、核心也暖了，所以容易通。第 1 次多给 2 秒，后面几次
  /// 保持 3 秒（见 [ClashApiClient.proxyDelayPool] 的 firstTimeout）。
  static const Duration _poolFirstAttemptTimeout = Duration(seconds: 5);

  /// 组扫测 history 的新鲜窗（0.1.53 方案 A）：核心 urltest 组每
  /// 5 分钟扫一轮，年龄 ≤5 分钟（一个组间隔）的成绩直接复用；
  /// 超过一个间隔就当过期、现拨补测，不拿旧数充新数。
  static const Duration _groupHistoryFreshWindow = Duration(minutes: 5);

  // 批量补拨预算（0.1.103）：删 0.1.53 的放宽预算（第 1 次 10 秒、
  // 后面 5 秒、试满 4 地址，不通单条最坏 25 秒）。放宽的前提是
  // “补拨节点少”，但 history 缺失／全过期／全部重测时补拨就是
  // 全量，前提不成立。批量与单点同预算（第 1 次 5 秒、后面 3 秒，
  // 见 [_poolFirstAttemptTimeout]／[_poolAttemptTimeout]），批量
  // 最多试 [_batchPoolMaxAttempts] 个地址，不通最坏 8 秒判定；
  // 需要更久冷拨号的慢节点单点测仍走完整池子。

  /// 后台重测的间隔（DEV-PLAN §4.3 1-6：每 5 分钟，仅已连接时）。
  static const Duration _retestInterval = Duration(minutes: 5);

  /// 后台重测时自动切换的门槛：新最快节点要比当前节点快 50ms 以上
  /// 才切，避免两个节点延迟来回抖就反复横跳。
  static const int _reselectMarginMs = 50;

  Timer? _retestTimer;

  @override
  NodesState build() {
    ref.onDispose(() {
      _retestTimer?.cancel();
      _retestTimer = null;
    });
    return const NodesState();
  }

  /// 懒启动后台重测定时器：只有用户真的用过测速/自动选择才启动，
  /// 不用的用户不为此多一个定时器；测试里用完要 dispose container。
  void _ensureRetestTimer() {
    _retestTimer ??= Timer.periodic(_retestInterval, (_) {
      unawaited(_onRetestTick());
    });
  }

  /// 后台重测的一次 tick：只在“开着自动选择＋已连接＋有节点＋
  /// 不在测速中”时才测；测完有明显更快的节点才自动切换。
  /// 作用范围跟自动选择当时选的组走（见 [retestOnce]）。
  Future<void> _onRetestTick() async {
    if (!state.autoSelectEnabled) return;
    if (state.nodes.isEmpty || state.testingSpeed) return;
    final core = ref.read(coreServiceProvider);
    if (core.status != CoreStatus.started) return;
    await retestOnce();
  }

  /// 后台重测的一次（定时器 tick 的本体；测试直接调它，不用等 5 分钟）。
  ///
  /// 只重测自动选择的作用范围（0.1.49）：组头“自动选择”点哪个组，
  /// 就只重测那个组、在组里挑；顶部“自动选择”才全量重测
  /// （[NodesState.autoSelectGroupKey] 为 null）。范围里没节点
  /// （组被删了、订阅停用了）时不测、不切。
  /// 有明显更快的节点（快 50ms 以上）才自动切换，抖动不折腾。
  @visibleForTesting
  Future<void> retestOnce() async {
    final scopeKey = state.autoSelectGroupKey;
    final scopeNodes = _scopeNodes(scopeKey);
    if (scopeNodes.isEmpty) return;
    final ok = scopeKey == null
        ? await testAllSpeeds()
        : await testGroupSpeeds(scopeKey, scopeNodes);
    if (!ok || !state.autoSelectEnabled) return;
    final candidates = scopeNodes.where((n) => n.latencyMs != null).toList();
    if (candidates.isEmpty) return;
    candidates.sort(_compareByLatency);
    final best = candidates.first;
    final current = state.selectedNode;
    if (current != null && current.name == best.name) return;
    if (current != null &&
        current.latencyMs != null &&
        !current.latencyFailed &&
        best.latencyMs! >= current.latencyMs! - _reselectMarginMs) {
      return; // 新最快没快够 50ms，不折腾。
    }
    final currentText = current == null
        ? tr('未选')
        : current.latencyFailed || current.latencyMs == null
        ? trf('{0}（测速失败）', [current.name])
        : '${current.name} ${current.latencyMs}ms';
    final scopeText = scopeKey == null
        ? ''
        : trf('（{0}组）', [subscriptionGroupTitle(state.nodes, scopeKey)]);
    await selectNode(
      best,
      reason: trf('后台重测{0}：{1} 更快（{2}ms，当前 {3}），已自动切换', [
        scopeText,
        best.name,
        best.latencyMs,
        currentText,
      ]),
      auto: true,
    );
  }

  /// 延迟从小到大；相同延迟时直连优先，再按列表顺序（结果可复现）。
  int _compareByLatency(Node a, Node b) {
    final byLatency = a.latencyMs!.compareTo(b.latencyMs!);
    if (byLatency != 0) return byLatency;
    if (a.source != b.source) {
      return a.source == NodeSource.direct ? -1 : 1;
    }
    return state.nodes.indexOf(a).compareTo(state.nodes.indexOf(b));
  }

  /// 各订阅最近一次拉取的缓存（单条刷新时只换这一条，
  /// 其余订阅用缓存重建合并列表）。
  final Map<String, _CachedSubscriptionResult> _cachedResults = {};

  /// 当前选中是不是用户选的/落盘恢复的（0.1.101）：增量重建
  /// 第一轮可能只有主订阅节点到齐，落盘的上次选中（导入订阅）
  /// 还不在列表里，此时回落的默认节点不能锁死——后续重建
  /// 节点到齐要再恢复上次选中。默认回落不置位，用户选/恢复
  /// 成功置位。
  bool _selectionLocked = false;

  /// 读全部订阅条目：主订阅（有绑定才有，在前）＋手动加的（在后）。
  Future<List<SubscriptionEntry>> _loadEntries() async {
    final service = ref.read(subscriptionServiceProvider);
    final store = ref.read(subscriptionStoreProvider);
    final primaryUrl = await service.readSubscriptionUrl();
    return store.listSubscriptions(primaryUrl: primaryUrl);
  }

  /// 拉全部已启用的订阅并合并（多订阅），再拼上手动加的单节点。
  ///
  /// 逐条独立刷新（0.1.31）：并行拉（`Future.wait`，各自 try/catch），
  /// 每条拉完立即重建一次状态、显示自己的节点，不等整批；慢的 /
  /// 失败的那条只影响自己，不能拖住整批。以前是整批拉完才重建一次，
  /// 一条挂满 60 秒总闸就拖住全部节点的显示（2026-12-01 用户实测：
  /// 第三方订阅 susb.cccloud.cf 慢，把主订阅与合并订阅的节点一起
  /// 拖住几十秒）。单条失败只记该条的错误、不影响其他条；有任一条
  /// 成功就显示合并后的节点，全部失败才报错误状态。没有订阅时保持
  /// initial 状态（界面显示绑定入口）。
  ///
  /// 主订阅 404（令牌查无此人）时不直接报“订阅已失效”：先拉远程配置
  ///（切片 7），配置里有新订阅地址就换地址重试一次（令牌不变，
  /// 只换地址）；新地址也拉不到才报原错。重试成功时节点页顶部
  /// 显示一句“订阅地址已变，已自动切换到新地址”。手动加的订阅
  /// 不参与远程配置更新、不参与 404 重试。
  /// 进行中的全量刷新（0.1.98）：启动刷新、自动更新、节点页
  /// 首次进入与手动刷新可能同时触发，合并成同一轮——重复
  /// 并发刷新会互相覆盖缓存与状态。完成后清空，后续刷新照常。
  Future<void>? _refreshInFlight;

  Future<void> refresh() {
    final inFlight = _refreshInFlight;
    if (inFlight != null) return inFlight;
    late final Future<void> run;
    run = () async {
      try {
        await _refreshOnce();
      } catch (_) {
        state = state.copyWith(
          status: state.nodes.isEmpty ? NodesStatus.error : state.status,
          errorMessage: tr('网络不通，稍后重试'),
        );
      } finally {
        if (identical(_refreshInFlight, run)) {
          _refreshInFlight = null;
        }
        if (state.refreshing) {
          state = state.copyWith(
            refreshing: false,
            errorMessage: state.errorMessage,
          );
        }
      }
    }();
    _refreshInFlight = run;
    return run;
  }

  Future<void> _refreshOnce() async {
    final loaded = await Future.wait([
      _loadEntries(),
      _loadTaggedSingleNodes(),
    ]);
    final entries = loaded[0] as List<SubscriptionEntry>;
    final singles = loaded[1] as List<Node>;
    if (!state.refreshing) {
      state = state.copyWith(
        refreshing: true,
        errorMessage: state.errorMessage,
      );
    }
    if (entries.isEmpty && singles.isEmpty) {
      _cachedResults.clear();
      state = state.copyWith(status: NodesStatus.initial);
      return;
    }
    // 启动秒开（0.1.96）：先显本地缓存订阅/节点，后台并行
    // 刷新更新；有缓存时不进 loading 空等网络。
    await _loadPersistedCache(entries);
    final hasCache = _cachedResults.values.any((c) => c.nodes.isNotEmpty);
    if (hasCache) {
      await _rebuildIncremental(entries, singles);
    } else {
      state = state.copyWith(status: NodesStatus.loading);
    }
    final enabled = entries.where((e) => e.enabled).toList();
    if (enabled.isEmpty) {
      // 没有启用的订阅（只有单节点、或订阅全停用）：上面那路
      // Future.wait([]) 直接返回、一次重建都不跑，状态会卡在
      // loading、单节点也出不来；这里补一次重建（0.1.31 回归）。
      await _rebuildIncremental(entries, singles);
      return;
    }
    await Future.wait(
      enabled.map((entry) async {
        await _fetchIntoCache(entry);
        await _rebuildIncremental(entries, singles);
      }),
    );
  }

  /// 逐条重建的串行链：多条订阅并行拉、每条拉完都立即重建一次状态，
  /// 但重建本身是异步的（要读本地 store），必须串行跑——并行重建会
  /// 互相覆盖，后完成的旧快照会盖掉已含新节点的状态（节点闪一下又
  /// 没了）。链上任何一步抛错也不断链（下一条还要重建）；重建失败
  /// 时状态保持上一次，下次重建再试。
  Future<void> _rebuildChain = Future.value();

  Future<void> _rebuildIncremental(
    List<SubscriptionEntry> entries,
    List<Node> singles,
  ) {
    final run = _rebuildChain.then((_) async {
      try {
        await _rebuildFromCache(entries, singles);
      } catch (_) {
        // 重建失败不炸掉刷新：状态保持上一次，下次重建再试。
      }
    });
    _rebuildChain = run;
    return run;
  }

  /// 只刷新一条订阅（管理页的单个刷新）：重拉这一条，
  /// 其余订阅用缓存重建合并列表，不全量重拉。
  /// 返回 true 表示这条拉成功了。
  Future<bool> refreshSubscription(String id) async {
    final entries = await _loadEntries();
    SubscriptionEntry? entry;
    for (final e in entries) {
      if (e.id == id) entry = e;
    }
    if (entry == null || !entry.enabled) return false;
    await _fetchIntoCache(entry);
    await _rebuildFromCache(entries, await _loadTaggedSingleNodes());
    return _cachedResults[id]?.succeeded ?? false;
  }

  /// 拉一条订阅进缓存（失败也记进缓存，不抛到调用方）。
  /// 拉到的节点打上订阅来源（[Node.subscriptionId]/[subscriptionName]）。
  ///
  /// 总闸：整条链（拉取＋404 时的远程配置重试）最长等 [fetchGate]，
  /// 超时按“网络不通，稍后重试”记错——刷新按钮的 finally 一定能跑到。
  Future<void> _fetchIntoCache(SubscriptionEntry entry) async {
    try {
      await _fetchIntoCacheInner(entry).timeout(fetchGate);
    } on TimeoutException {
      _recordFetchFailure(entry, tr('网络不通，稍后重试'));
    }
  }

  Future<void> _fetchIntoCacheInner(SubscriptionEntry entry) async {
    final service = ref.read(subscriptionServiceProvider);
    try {
      final result = await service.fetchNodes(subscriptionUrl: entry.url);
      _cachedResults[entry.id] = _CachedSubscriptionResult(
        nodes: _tagNodes(result.nodes, entry),
        failedCount: result.failedCount,
        userinfo: result.userinfo,
        format: result.format,
        errorMessage: null,
        lastUpdated: DateTime.now(),
      );
      unawaited(_persistCache());
    } on SubscriptionException catch (e) {
      if (entry.isPrimary && e.kind == SubscriptionErrorKind.invalid) {
        final retried = await _retryPrimaryWithRemoteConfig(entry.url);
        if (retried != null) {
          _cachedResults[entry.id] = retried;
          state = state.copyWith(addressNotice: tr('订阅地址已变，已自动切换到新地址'));
          return;
        }
      }
      _recordFetchFailure(entry, e.message);
    } catch (_) {
      // 兜底：任何未预料的异常都记成该条的错误，不让 Future 炸掉界面。
      _recordFetchFailure(entry, tr('网络不通，稍后重试'));
    }
  }

  /// 刷新失败保留缓存（0.1.96）：已有节点时只记错误，
  /// 节点/userinfo/更新时间保留，不清空列表。
  void _recordFetchFailure(SubscriptionEntry entry, String message) {
    final prev = _cachedResults[entry.id];
    _cachedResults[entry.id] = _CachedSubscriptionResult(
      nodes: prev?.nodes ?? const [],
      failedCount: prev?.failedCount ?? 0,
      userinfo: prev?.userinfo,
      format: prev?.format,
      errorMessage: message,
      lastUpdated: prev?.lastUpdated,
    );
  }

  static const String _cacheKey = 'subscription_nodes_cache_v1';

  Map<String, dynamic> _nodeToJson(Node n) => {
    'name': n.name,
    'protocol': n.protocol.name,
    'address': n.address,
    'port': n.port,
    'source': n.source.name,
    'uuidOrPassword': n.uuidOrPassword,
    'transport': n.transport,
    'tls': n.tls,
    'sni': n.sni,
    'wsPath': n.wsPath,
    'wsHost': n.wsHost,
    'method': n.method,
    'group': n.group,
    'isPlainText': n.isPlainText,
    'username': n.username,
    'realityPublicKey': n.realityPublicKey,
    'realityShortId': n.realityShortId,
    'fingerprint': n.fingerprint,
    'flow': n.flow,
    'alpn': n.alpn,
    'congestionControl': n.congestionControl,
    'hopPorts': n.hopPorts,
    'subscriptionId': n.subscriptionId,
    'subscriptionName': n.subscriptionName,
    'egressIpVersion': n.egressIpVersion?.name,
  };

  Node? _nodeFromJson(Map<String, dynamic> j) {
    try {
      return Node(
        name: j['name'] as String,
        protocol: NodeProtocol.values.byName(j['protocol'] as String),
        address: j['address'] as String,
        port: j['port'] as int,
        source: NodeSource.values.byName(j['source'] as String),
        uuidOrPassword: j['uuidOrPassword'] as String?,
        transport: j['transport'] as String? ?? 'tcp',
        tls: j['tls'] as bool? ?? false,
        sni: j['sni'] as String?,
        wsPath: j['wsPath'] as String?,
        wsHost: j['wsHost'] as String?,
        method: j['method'] as String?,
        group: j['group'] as String?,
        isPlainText: j['isPlainText'] as bool? ?? false,
        username: j['username'] as String?,
        realityPublicKey: j['realityPublicKey'] as String?,
        realityShortId: j['realityShortId'] as String?,
        fingerprint: j['fingerprint'] as String?,
        flow: j['flow'] as String?,
        alpn: j['alpn'] as String?,
        congestionControl: j['congestionControl'] as String?,
        hopPorts: j['hopPorts'] as String?,
        subscriptionId: j['subscriptionId'] as String?,
        subscriptionName: j['subscriptionName'] as String?,
        egressIpVersion: j['egressIpVersion'] == null
            ? null
            : EgressIpVersion.values.byName(j['egressIpVersion'] as String),
      );
    } catch (_) {
      return null;
    }
  }

  /// 成功拉取后落盘缓存，供下次启动秒显。
  Future<void> _persistCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final data = <String, dynamic>{};
      for (final e in _cachedResults.entries) {
        final c = e.value;
        if (!c.succeeded || c.nodes.isEmpty) continue;
        data[e.key] = {
          'nodes': c.nodes.map(_nodeToJson).toList(),
          'failedCount': c.failedCount,
          'format': c.format?.name,
          'lastUpdated': c.lastUpdated?.millisecondsSinceEpoch,
          'userinfo': c.userinfo == null
              ? null
              : {
                  'upload': c.userinfo!.upload,
                  'download': c.userinfo!.download,
                  'total': c.userinfo!.total,
                  'expire': c.userinfo!.expire,
                },
        };
      }
      await prefs.setString(_cacheKey, jsonEncode(data));
    } catch (_) {}
  }

  /// 启动读落盘缓存进内存（只认当前订阅条目）。
  Future<void> _loadPersistedCache(List<SubscriptionEntry> entries) async {
    if (_cachedResults.isNotEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cacheKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;
      for (final entry in entries) {
        final item = decoded[entry.id];
        if (item is! Map<String, dynamic>) continue;
        final nodes = <Node>[];
        for (final n in (item['nodes'] as List? ?? const [])) {
          if (n is Map<String, dynamic>) {
            final node = _nodeFromJson(n);
            if (node != null) nodes.add(node);
          }
        }
        if (nodes.isEmpty) continue;
        final ui = item['userinfo'] as Map<String, dynamic>?;
        _cachedResults[entry.id] = _CachedSubscriptionResult(
          nodes: nodes,
          failedCount: item['failedCount'] as int? ?? 0,
          userinfo: ui == null
              ? null
              : SubscriptionUserinfo(
                  upload: ui['upload'] as int?,
                  download: ui['download'] as int?,
                  total: ui['total'] as int?,
                  expire: ui['expire'] as int?,
                ),
          format: item['format'] == null
              ? null
              : SubscriptionFormat.values.byName(item['format'] as String),
          errorMessage: null,
          lastUpdated: item['lastUpdated'] == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(item['lastUpdated'] as int),
        );
      }
    } catch (_) {}
  }

  /// 给拉到的节点打上订阅来源（返回新列表，原节点对象不动）。
  List<Node> _tagNodes(List<Node> nodes, SubscriptionEntry entry) {
    return nodes
        .map(
          (n) => Node(
            name: n.name,
            protocol: n.protocol,
            address: n.address,
            port: n.port,
            source: n.source,
            uuidOrPassword: n.uuidOrPassword,
            transport: n.transport,
            tls: n.tls,
            sni: n.sni,
            wsPath: n.wsPath,
            wsHost: n.wsHost,
            method: n.method,
            group: n.group,
            isPlainText: n.isPlainText,
            username: n.username,
            realityPublicKey: n.realityPublicKey,
            realityShortId: n.realityShortId,
            fingerprint: n.fingerprint,
            flow: n.flow,
            alpn: n.alpn,
            congestionControl: n.congestionControl,
            // 跳跃段（0.1.61 Bug 2，0.1.42 旧账）：与 egressIpVersion
            // 同款逐字段复制，漏了这里订阅下发的 hop_ports 在刷新
            // 那一步就丢了、HY2 退回单端口 443。
            hopPorts: n.hopPorts,
            // 入站档位（0.1.60）：_tagNodes 是逐字段复制，漏了这里
            // 订阅下发的档位在刷新那一步就丢了、DNS 决策永远看不到
            // 它（0.1.42 的 hopPorts 就是这么漏掉的，见 060-changes.md
            // 的“顺带发现”——hopPorts 本版不动，只记一笔）。
            egressIpVersion: n.egressIpVersion,
            subscriptionId: entry.id,
            subscriptionName: entry.name,
          ),
        )
        .toList();
  }

  /// 用缓存重建合并后的状态。
  ///
  /// 合并：按订阅顺序拼接（主订阅在前，手动加的按列表顺序）；
  /// 去重按节点内容（[Node.dedupKey]），内容相同的只留第一条；
  /// 手动加的单节点拼在最后（内容与订阅节点相同时订阅优先）。
  /// [NodesState.userinfo] 仍是主订阅那一份（我的页继续用）；
  /// 各订阅的 userinfo 在 [subscriptionSummaries] 里，首页六卡
  /// 经 [NodesState.homeTraffic] 跟随当前节点所属订阅。
  /// 单节点不进 [subscriptionSummaries]（它不是订阅）。
  Future<void> _rebuildFromCache(
    List<SubscriptionEntry> entries,
    List<Node> singles,
  ) async {
    final merged = <Node>[];
    final seen = <String>{};
    var failedCount = 0;
    var anySuccess = false;
    String? firstError;
    SubscriptionFormat? format;
    SubscriptionUserinfo? primaryUserinfo;
    final summaries = <SubscriptionSummary>[];
    for (final entry in entries) {
      final cached = _cachedResults[entry.id];
      if (!entry.enabled || cached == null) {
        summaries.add(
          SubscriptionSummary(
            id: entry.id,
            name: entry.name,
            isPrimary: entry.isPrimary,
            enabled: entry.enabled,
          ),
        );
        continue;
      }
      failedCount += cached.failedCount;
      if (cached.succeeded || cached.nodes.isNotEmpty) {
        anySuccess = true;
        if (!cached.succeeded) firstError ??= cached.errorMessage;
        format ??= cached.format;
        if (entry.isPrimary) primaryUserinfo = cached.userinfo;
        for (final node in cached.nodes) {
          if (seen.add(node.dedupKey)) merged.add(node);
        }
      } else {
        firstError ??= cached.errorMessage;
      }
      summaries.add(
        SubscriptionSummary(
          id: entry.id,
          name: entry.name,
          isPrimary: entry.isPrimary,
          enabled: entry.enabled,
          nodeCount: cached.nodes.length,
          userinfo: cached.userinfo,
          errorMessage: cached.errorMessage,
          lastUpdated: cached.lastUpdated,
        ),
      );
    }
    // 手动加的单节点拼在最后（内容与订阅节点相同时订阅优先）。
    for (final node in singles) {
      if (seen.add(node.dedupKey)) merged.add(node);
    }
    // 本地改动（详情页编辑）盖在重新解析出的节点上：刷新重建
    // Node 对象也不会丢改动（见 node_override_store.dart）。
    // 盖完再算选中：改名后选中按新名字认。
    // 0.1.41，③：本机无 IPv6 时藏起 v6 节点——列表与配置生成
    // 一起排除（配置生成读的就是这里的 state.nodes，见
    // home_page._onToggle；订阅摘要里的节点数不动，只计订阅
    // 下发量）。检测结果进程内缓存一次。
    // 0.1.46，P1-3：改用 [deviceHasGlobalIPv6]——旧的
    // deviceHasIPv6 会把 ULA（fc00::/7）与 TUN 自身的
    // fdfe:dcba:9876::1 也算成“有 IPv6”，v6 节点在无公网 v6 的
    // 本机上照样列出来、测速全失败。
    final nodes = filterIPv6Nodes(
      await _applyOverrides(merged),
      await deviceHasGlobalIPv6(),
    );
    // 0.1.25：刷新重建的节点是新对象，以前延迟直接清零；现在把落盘的
    // 上次测速结果恢复回来（见 [_restoreSpeedResults]）。
    await _restoreSpeedResults(nodes);
    // 0.1.46，P1-4：同款恢复——刷新重建的节点是新对象，出口 v6
    // 探测结果也要从落盘带回来，不然徽标与 DNS 策略每刷新一次
    // 就丢一次、全部回 unknown（见 [_restoreIPv6Egress]）。
    await _restoreIPv6Egress(nodes);
    // 刷新后选中名字还在就保留，不在了回落默认规则；自动选择开关保持。
    // 0.1.38：内存里没有选中（重启后第一轮刷新）时读落盘的上次选中
    // 恢复——以前这里直接回落默认规则，重启永远回到第一个节点
    // （用户 2026-12-03 报）。自动选择开着时内存里已有选中的节点，
    // 优先认它，不拿落盘的手动选择去盖自动选择的结果。
    final prevSelected = state.selectedNodeName;
    final prevSubId = state.selectedSubscriptionId;
    final prevKey = state.selectedNodeKey;
    Node? prevNode;
    if (_selectionLocked) {
      for (final n in nodes) {
        if (prevKey != null &&
            (n.dedupKey == prevKey || n.originDedupKey == prevKey) &&
            (prevSubId == null || n.subscriptionId == prevSubId)) {
          prevNode = n;
          break;
        }
      }
      if (prevNode == null && prevSelected != null) {
        for (final n in nodes) {
          if (n.name == prevSelected &&
              (prevSubId == null || n.subscriptionId == prevSubId)) {
            prevNode = n;
            break;
          }
        }
      }
    }
    final stillThere = prevNode != null;
    final restored = stillThere ? null : await _restoreSelectedNode(nodes);
    if (restored != null && restored.$2) _selectionLocked = true;
    final selected =
        (stillThere ? prevNode.name : restored?.$1.name) ??
        SingboxConfigBuilder.defaultNodeName(nodes);
    final selectedNodeObj =
        prevNode ??
        restored?.$1 ??
        nodes.where((n) => n.name == selected).firstOrNull;
    final selectedSubId = selectedNodeObj?.subscriptionId;
    final selectedKey = selectedNodeObj?.dedupKey;
    if (anySuccess || singles.isNotEmpty) {
      state = NodesState(
        nodes: nodes,
        failedCount: failedCount,
        userinfo: primaryUserinfo,
        status: NodesStatus.loaded,
        lastUpdated: DateTime.now(),
        format: format,
        selectedNodeName: selected,
        selectedSubscriptionId: selectedSubId,
        selectedNodeKey: selectedKey,
        autoSelectEnabled: state.autoSelectEnabled,
        addressNotice: state.addressNotice,
        subscriptionSummaries: summaries,
        refreshing: state.refreshing,
      );
    } else if (entries.every((e) => !e.enabled)) {
      // 全都停用了：不是失败，显示空列表（管理页可再打开）。
      state = NodesState(
        nodes: const [],
        failedCount: 0,
        status: NodesStatus.loaded,
        lastUpdated: state.lastUpdated,
        selectedNodeName: null,
        selectedSubscriptionId: null,
        selectedNodeKey: null,
        autoSelectEnabled: state.autoSelectEnabled,
        addressNotice: state.addressNotice,
        subscriptionSummaries: summaries,
        refreshing: state.refreshing,
      );
    } else {
      state = state.copyWith(
        status: NodesStatus.error,
        errorMessage: firstError ?? tr('网络不通，稍后重试'),
        subscriptionSummaries: summaries,
      );
    }
  }

  /// 把落盘的上次测速结果恢复到刚重建的节点上（0.1.25）。
  ///
  /// 只填还没延迟的节点；当次会话里刚测失败的节点不恢复——失败是
  /// 新鲜状态，别拿旧值把它盖回去（刷新后失败标记仍在，见
  /// [Node.latencyFailed]）。恢复的是“上次测通”的值，超过
  /// [SpeedResultStore.staleAfter] 的照样恢复回来，只是在界面上
  /// 灰显（节点页按 [SpeedResultStore.isFresh] 判断）。
  Future<void> _restoreSpeedResults(List<Node> nodes) async {
    Map<String, SpeedResult> saved;
    try {
      saved = await ref.read(speedResultStoreProvider).loadAll();
    } catch (_) {
      return;
    }
    if (saved.isEmpty) return;
    final failedKeys = <String>{
      for (final n in state.nodes)
        if (n.latencyFailed) n.dedupKey,
    };
    for (final node in nodes) {
      if (node.latencyMs != null) continue;
      if (failedKeys.contains(node.dedupKey)) continue;
      final result =
          saved[SpeedResultStore.keyFor(
            subscriptionId: node.subscriptionId,
            dedupKey: node.dedupKey,
          )];
      if (result == null) continue;
      node.latencyMs = result.latencyMs;
      node.latencyAt = result.measuredAt;
    }
  }

  /// 刷新后把落盘的出口 v6 探测结果恢复到新 Node 对象上（0.1.46，
  /// P1-4）：与 [_restoreSpeedResults] 同款——刷新重建的节点是新
  /// 对象，内存里的探测状态会丢，不恢复徽标与 DNS 策略每刷新一次
  /// 就回 unknown。只恢复 24 小时内的结果（[NodeIPv6EgressStore
  /// .isFresh]）；过期的不恢复（仍是 unknown，下次测速再测）。
  Future<void> _restoreIPv6Egress(List<Node> nodes) async {
    Map<String, NodeIPv6EgressRecord> saved;
    try {
      saved = await ref.read(nodeIPv6EgressStoreProvider).readAll();
    } catch (_) {
      return;
    }
    if (saved.isEmpty) return;
    for (final node in nodes) {
      if (node.ipv6Egress != NodeIPv6Egress.unknown) continue;
      final record = saved[node.dedupKey];
      if (record == null) continue;
      if (!NodeIPv6EgressStore.isFresh(record, DateTime.now())) continue;
      node.ipv6Egress = record.status;
      node.ipv6EgressAt = record.probedAt;
    }
  }

  /// 当前生效的 DNS 策略（0.1.46，P1-4）：一批测速开始前算一次，整批
  /// 共用——不要每节点重算。
  ///
  /// 与 [CoreService.applyNodes] 生成配置时用的是同一套输入（设置
  /// 页出口优先＋内存里的探测状态＋当前选中），算出来就是线上
  /// 配置里的 strategy。批内不重算的原因：配置只在测速收尾重建，
  /// 批内核心跑的还是批开始那份配置；若每节点重算，批内刚把选中
  /// 节点标成 noIPv6，后面的节点会因“当前策略 ipv4_only”被跳过
  /// （实测：选中智利标 noIPv6 后，日本的探测就被跳掉了）。
  /// 批开始前算出来的值就是本批内核心实际跑的策略。
  ///
  /// 返回策略与来源（0.1.47）：来源决定“ipv4_only 时能不能靠
  /// 探测模式重建再测”——选中节点被标无 v6（forcedNoIPv6）时可
  /// 以，出口优先“关闭”（disabled）时不可以（见
  /// [_probeV6AllowedForBatch]）。
  ({String strategy, DnsStrategySource source}) _batchDnsDecision(
    List<Node> nodes,
  ) {
    final egress = {for (final n in nodes) n.dedupKey: n.ipv6Egress};
    return SingboxConfigBuilder.dnsStrategyForSelection(
      nodes,
      state.selectedNodeName,
      selectedSubscriptionId: state.selectedSubscriptionId,
      selectedNodeKey: state.selectedNodeKey,
      autoSelect: state.autoSelectEnabled,
      egressPreference: ref.read(settingsProvider).egressPreference,
      nodeIPv6Egress: egress,
    );
  }

  /// 探测模式重建失败时的整批失败原因（0.1.50；0.1.51 改成延迟
  /// 接口口径：就绪门等的是延迟接口真正能用，不只是 /version 通）。
  /// 重建后延迟接口在预算内没回来——不是节点的问题，不许按
  /// “核心没有响应”逐个标节点；整批只记这一句。
  static String get probeRebuildFailureReason => tr('核心重建后延迟接口无响应，请稍后重试');

  /// 测速批开始前算 v6 探测能不能跑（0.1.47，P0；0.1.50 返回
  /// record：重建失败要和“不允许探测”区分开——重建失败是整批
  /// 失败、须立刻恢复正常配置；不允许探测只是跳过 v6 探测）。
  ///
  /// - 批开始策略不是 `ipv4_only`：直接能跑。
  /// - 策略是 `ipv4_only` 且原因是选中节点被标无 v6（forcedNoIPv6）：
  ///   当前配置 AAAA 本来就是空答，探测会是假阴性——先请核心临时
  ///   重建成探测模式（选中节点当 unknown，见
  ///   [CoreService.rebuildConfigForProbe]），重建成才跑；重建
  ///   成功但接口在预算内没回来（apiNotBack）时返回 rebuildFailed，
  ///   调用方立刻恢复正常配置、整批按失败处理，不发 delay 调用。
  ///   重建失败（核心没起过/没 apply 过）就不跑，下次再测。批尾
  ///   [_restoreProbeConfig] 会把配置恢复回来。
  /// - 策略是 `ipv4_only` 且原因是入站档位 auto 未确认
  ///   （0.1.60，egressIpVersion）：同样要先重建成探测模式再测，
  ///   不然 auto 永远量不出有 v6、永远锁在 ipv4_only（探测地址全
  ///   是纯 v6 主机名，没有 AAAA 就没法量）。探测模式把选中节点当
  ///   有 v6（不是 unknown——auto＋unknown 的决策还是 ipv4_only，
  ///   见 [CoreService.rebuildConfigForProbe]）。
  /// - 策略是 `ipv4_only` 且原因是无档位＋没测过（0.1.61，fail-
  ///   closed，来源 followNode）：同样要先重建成探测模式再测，
  ///   不然直连节点永远量不出有 v6、永远锁在 ipv4_only（见
  ///   [CoreService.rebuildConfigForProbe] 的无档位分支）。
  /// - 策略是 `ipv4_only` 且原因是出口优先“关闭”（disabled）或
  ///   入站档位 v4（egressIpVersion）：不跑——用户显式关了 v6、
  ///   或管理员定了只用 IPv4，必须尊重。
  Future<({bool allowed, bool rebuildFailed})> _probeV6AllowedForBatch(
    List<Node> nodes,
  ) async {
    final decision = _batchDnsDecision(nodes);
    if (decision.strategy != 'ipv4_only') {
      return (allowed: true, rebuildFailed: false);
    }
    if (decision.source == DnsStrategySource.egressIpVersion) {
      // 档位定的 ipv4_only：只有 auto 未确认能靠探测模式翻身（v4
      // 档不要 v6，不探测）。选中节点不在列表里时按不允许处理。
      final selected = state.selectedNode;
      if (selected?.egressIpVersion != EgressIpVersion.auto) {
        return (allowed: false, rebuildFailed: false);
      }
    } else if (decision.source != DnsStrategySource.forcedNoIPv6 &&
        decision.source != DnsStrategySource.followNode) {
      // fail-closed（0.1.61）以外的原因都不跑：出口优先“关闭”
      // （disabled）是用户显式关 v6，必须尊重；其余来源到不了
      // ipv4_only。followNode＋ipv4_only 只可能是 fail-closed
      // （无档位＋没测过），放行去重建探测模式。
      return (allowed: false, rebuildFailed: false);
    }
    final core = ref.read(coreServiceProvider);
    return switch (await core.rebuildConfigForProbe(state.selectedNodeName)) {
      ProbeRebuildResult.ready => (allowed: true, rebuildFailed: false),
      ProbeRebuildResult.notNeeded => (allowed: false, rebuildFailed: false),
      ProbeRebuildResult.apiNotBack => (allowed: false, rebuildFailed: true),
    };
  }

  /// 出口 v6 探测（0.1.46，P1-4；0.1.47 改备用池、失败不再锁死）：
  /// 节点 v4 测通后，对同一出站再测一次 v6（备用池
  /// [ClashApiClient.ipv6SpeedTestUrls]，五个 v6 专属地址按顺序试，
  /// 第一个通了就停；0.1.46 的单地址 `ipv6.gstatic.com` 已死，
  /// 2026-12-06 实测 A/AAAA 均 0 条，探测对所有节点必失败——旧
  /// 地址的失败结论全部作废，见 [NodeIPv6EgressStore] 的 v2 键）。
  ///
  /// 结果写内存字段＋落盘（见 [NodeIPv6EgressStore]）：
  /// - 任一地址测到延迟 → [NodeIPv6Egress.hasIPv6]（立刻停）；
  /// - 全部地址都 503 拨号失败 → [NodeIPv6Egress.noIPv6]（五个是
  ///   不同服务商的独立地址，全挂才说明节点真的没 v6）；
  /// - 混着超时 / 404 / API 不可达（说不清）→ 不写（仍是 unknown，
  ///   下次再测；尤其超时：冷拨号一次丢包就越线，不能当成“没 v6”
  ///   写死）。
  ///
  /// 跳过的情况（都不写）：
  /// - 成功结论仍在 24 小时内（hasIPv6 不重复测；批量测速每轮不翻
  ///   倍）。失败结论（noIPv6）不锁 24 小时——每次测速都重测
  ///   （0.1.47），一次抖动或探测地址故障不再把节点锁死一天；
  /// - 本批开始时 DNS 策略已是 `ipv4_only` 且原因是出口优先
  ///   “关闭”或入站档位 v4：AAAA 空答，测了也是假阴性——换个选中
  ///   节点、或把开关拨回优先档，探测就恢复。策略是 `ipv4_only`
  ///   但原因是选中节点被标无 v6、或档位 auto 还没测过时，调用方
  ///   先临时重建成探测模式再测（见 [_probeV6AllowedForBatch]），
  ///   不跳过。
  ///   注意：这个判断由调用方在批开始前算一次、整批共用
  ///   [probeV6Allowed]，不在这里每节点重算——配置只在测速收尾重建，
  ///   批内核心跑的还是批开始那份配置；每节点重算会在批内刚把选中
  ///   节点标成 noIPv6 后跳掉后面的节点（见 [_batchDnsDecision]）。
  /// 这次 v6 探测是否直接跳过（不拨测）：门控不允许，或已有新鲜的
  /// 成功结论。跳过的探测不占并发槽（见 [_runV6Probe]），排队只
  /// 排真要拨的。
  bool _v6ProbeSkipped(Node node, {required bool probeV6Allowed}) {
    if (!probeV6Allowed) return true;
    // 0.1.47：只有“新鲜的成功结论”（hasIPv6 且 24 小时内）才跳过
    // 复测；新鲜的失败结论（noIPv6）每次测速都重测——0.1.46 的死
    // 探测地址会把全部 v6 节点误标成 noIPv6 并锁 24 小时（失败锁
    // 死），一次抖动或一次探测地址故障就翻不了身。unknown 本来就
    // 不新鲜（见 [NodeIPv6EgressStore.isFresh] 的口径）。
    if (node.ipv6Egress != NodeIPv6Egress.hasIPv6) return false;
    final cached = NodeIPv6EgressRecord(
      status: node.ipv6Egress,
      probedAt: node.ipv6EgressAt ?? DateTime.fromMillisecondsSinceEpoch(0),
    );
    return NodeIPv6EgressStore.isFresh(cached, DateTime.now());
  }

  Future<void> _probeIPv6Egress(
    Node node, {
    required String tag,
    required ClashApiClient api,
    required bool probeV6Allowed,
  }) async {
    if (_v6ProbeSkipped(node, probeV6Allowed: probeV6Allowed)) return;
    // 备用池拨测（0.1.47）：按顺序试 [ClashApiClient.ipv6SpeedTestUrls]，
    // 第一个测出延迟就判 hasIPv6、立刻停，不再试后面的；某个地址
    // 503/超时就试下一个。单个地址超时第 1 次 5 秒、后面 3 秒
    // （0.1.52：冷拨号多给 2 秒，见 [_poolFirstAttemptTimeout]）。
    final pool = await api.proxyDelayPool(
      tag,
      ClashApiClient.ipv6SpeedTestUrls,
      timeout: _poolAttemptTimeout,
      firstTimeout: _poolFirstAttemptTimeout,
    );
    final probe = pool.result;
    if (probe.ok) {
      node.ipv6Egress = NodeIPv6Egress.hasIPv6;
    } else if (pool.allFailed) {
      // 全部地址都 503（拨号失败）才判 noIPv6：五个是不同服务商、
      // 不同网络的独立地址，全挂才说明节点真的没 v6 出口——单个
      // 地址死过（ipv6.gstatic.com），不能凭它一个就判死刑。
      node.ipv6Egress = NodeIPv6Egress.noIPv6;
    } else {
      // 说不清（混着超时/接口不可达）：不写，仍是 unknown，下次
      // 再测。失败不缓存、不高频重试——下次测速才重测，不多花时间。
      return;
    }
    node.ipv6EgressAt = DateTime.now();
    await ref
        .read(nodeIPv6EgressStoreProvider)
        .writeResult(node.dedupKey, node.ipv6Egress);
  }

  /// 在跑的后台 v6 探测（0.1.52）：[_testOneNode] 把 v6 探测放到
  /// 后台后记在这里，不让未等待的 future 静默丢掉——批尾恢复／
  /// 释放会话前等它们跑完（见 [_waitForPendingV6Probes]）。
  final Set<Future<void>> _pendingV6Probes = <Future<void>>{};

  /// v6 探测信号量（0.1.103）：正在拨的路数＋排队等槽的等待者。
  /// 槽位转移时计数不变（释放直接把槽交给队首），所以在跑路数
  /// 恒 ≤ [_v6ProbeConcurrency]。
  int _v6ProbesRunning = 0;
  final List<Completer<void>> _v6ProbeWaiters = <Completer<void>>[];

  /// 领一个 v6 探测槽：有空位立刻领（检查＋计数同步完成，Dart
  /// 单线程下不会两个探测同时领到最后一个槽）；没空位排队等
  /// [_releaseV6ProbeSlot] 把槽转交过来。
  Future<void> _acquireV6ProbeSlot() async {
    if (_v6ProbesRunning < _v6ProbeConcurrency) {
      _v6ProbesRunning++;
      return;
    }
    final waiter = Completer<void>();
    _v6ProbeWaiters.add(waiter);
    await waiter.future;
    // 槽已由释放方转交，_v6ProbesRunning 不变。
  }

  /// 还一个 v6 探测槽：有人排队就直接转交队首（计数不变），
  /// 没人排队才减计数。
  void _releaseV6ProbeSlot() {
    if (_v6ProbeWaiters.isNotEmpty) {
      _v6ProbeWaiters.removeAt(0).complete();
    } else {
      _v6ProbesRunning--;
    }
  }

  /// v4 测通后把 v6 探测放到后台（0.1.52）：不占测速并发槽，
  /// [_testOneNode] 在 v4 结果推给界面后即返回；探测跑完把角标
  /// 写回 state。单点测试也一样（异步即可）。0.1.103 起探测本身
  /// 限 [_v6ProbeConcurrency] 路排队，不再几十个一起拨、与测速
  /// 抢带宽。
  void _scheduleV6Probe(
    Node node, {
    required String tag,
    required ClashApiClient api,
    required bool probeV6Allowed,
  }) {
    final future = _runV6Probe(
      node,
      tag: tag,
      api: api,
      probeV6Allowed: probeV6Allowed,
    );
    _pendingV6Probes.add(future);
    future.whenComplete(() => _pendingV6Probes.remove(future));
  }

  /// 后台 v6 探测的执行体：异常全部 catch＋记日志，不向上传播——
  /// 后台任务不许把 App 拖垮。跑完推一次 state，让角标显示出来
  /// （节点对象是共享引用，这里只换列表、复用同一批节点对象）。
  /// 真要拨的探测先领信号量槽（0.1.103，限 2 路排队）；跳过的
  /// （门控不允许／新鲜成功结论）不占槽、直接走完。
  Future<void> _runV6Probe(
    Node node, {
    required String tag,
    required ClashApiClient api,
    required bool probeV6Allowed,
  }) async {
    final needsSlot = !_v6ProbeSkipped(node, probeV6Allowed: probeV6Allowed);
    if (needsSlot) await _acquireV6ProbeSlot();
    try {
      await _probeIPv6Egress(
        node,
        tag: tag,
        api: api,
        probeV6Allowed: probeV6Allowed,
      );
      state = state.copyWith(nodes: List.of(state.nodes));
    } on Object catch (e) {
      debugPrint('[NodesNotifier] 后台 v6 探测失败：$e');
    } finally {
      if (needsSlot) _releaseV6ProbeSlot();
    }
  }

  /// 等全部后台 v6 探测跑完（0.1.52）：测速批尾 finally 里、释放
  /// 会话／恢复配置之前调。探测的拨测要趁探测模式配置还活着时做——
  /// 恢复重建会重启核心、掐断在途探测；Windows 测量核心在 release
  /// 时停掉，探测没跑完也会被掐断。等完再恢复，配置不会滞留探测
  /// 模式；探测本身有界（池子 5 个地址×超时），不会无限等。
  Future<void> _waitForPendingV6Probes() async {
    while (_pendingV6Probes.isNotEmpty) {
      await Future.wait(List.of(_pendingV6Probes));
    }
  }

  /// 测速后选中节点的出口 v6 探测状态变了就重建配置（0.1.46，P1-4）。
  ///
  /// 一键测速、组测速、单节点测速的收尾都调：状态没变时
  /// [CoreService.rebuildIfSelectedEgressChanged] 直接返回 false，
  /// 不重建（不闪断）。重建失败不影响测速结果（下次重建配置时再按
  /// 新状态写）；重建成功时 DNS 策略 / v6 拒绝规则跟着换。
  Future<void> _rebuildIfSelectedEgressChanged() async {
    final selected = state.selectedNode;
    if (selected == null) return;
    final core = ref.read(coreServiceProvider);
    await core.rebuildIfSelectedEgressChanged(
      selected.name,
      selected.ipv6Egress,
    );
  }

  /// 测速批收尾：把探测模式（如果建过）恢复成正常配置，并校验
  /// （0.1.50）。一键／组／单节点三条测速路都在 finally 里调——
  /// 批内抛异常也恢复。恢复就是按落盘状态重建一次（见
  /// [_rebuildIfSelectedEgressChanged] 的注释：探测模式重建记下
  /// 的“上次状态”是 unknown，与落盘的真实状态不一致，必然触发
  /// 重建）；没建过探测模式时它直接返回，不闪断。
  /// 恢复后校验 live 配置确实回到正常（见 [_probeConfigConsistent]）；
  /// 校验不过或恢复抛错时留一条可查的原因，不静默滞留探测模式。
  Future<void> _restoreProbeConfig() async {
    try {
      await _rebuildIfSelectedEgressChanged();
    } on Object catch (e) {
      _noteRestoreFailure(trf('测速后配置未能恢复成正常配置：{0}', [e]));
      return;
    }
    if (!await _probeConfigConsistent()) {
      _noteRestoreFailure(tr('测速后配置未能恢复成正常配置，请重新打开代理开关'));
    }
  }

  /// 校验 live 配置是不是正常配置（0.1.50）：上次 apply 记下的
  /// 选中节点出口 v6 状态，须与落盘里新鲜的结论一致。探测模式
  /// 重建时记下的是 unknown；恢复重建后应回到落盘值（noIPv6／
  /// hasIPv6／unknown 均可——只要与落盘一致）。没选中节点、或
  /// 选中节点与上次 apply 的不一致时认为一致（无从校验，也不存在
  /// 探测模式）。落盘读失败时按不一致算（宁可误报，不静默滞留）。
  Future<bool> _probeConfigConsistent() async {
    final core = ref.read(coreServiceProvider);
    final selectedName = core.lastSelectedNodeName;
    if (selectedName == null) return true;
    final selected = state.selectedNode;
    if (selected == null || selected.name != selectedName) return true;
    Map<String, NodeIPv6EgressRecord> stored;
    try {
      stored = await ref.read(nodeIPv6EgressStoreProvider).readAll();
    } on Object {
      return false;
    }
    final record = stored[selected.dedupKey];
    final expected =
        record != null && NodeIPv6EgressStore.isFresh(record, DateTime.now())
        ? record.status
        : NodeIPv6Egress.unknown;
    return core.lastSelectedNodeEgress == expected;
  }

  /// 批尾恢复失败时留一条可查的原因（0.1.50）：只在批本身没记
  /// 失败原因时写，不覆盖批的真正失败原因；同时打一行日志。
  void _noteRestoreFailure(String reason) {
    debugPrint('[NodesNotifier] $reason');
    if (state.speedTestError == null) {
      state = state.copyWith(speedTestError: reason);
    }
  }

  /// 把落盘的上次选中恢复到刚重建的节点上（0.1.38）。
  ///
  /// 匹配顺序（从严到宽）：同一去重键（内容键，与订阅无关——多订阅
  /// 合并去重后同一内容只留第一条，选中的那条被去重掉时凭内容还能
  /// 找回同一台；本地改动过的节点凭 [Node.originDedupKey] 也认）
  /// → 同一订阅＋同名（改地址/端口后去重键变了，名字多半还在）
  /// → 任意订阅＋同名（订阅删了重加后 id 变了，如手动加的订阅
  /// id 是时间戳）。都对不上返回 null，调用方回落默认规则。
  /// 读盘失败按没有记录算，不拖垮刷新。
  /// 返回（节点, 是否按落盘订阅精确匹配）：名字回落匹配到
  /// 别的订阅同名节点时不锁定，导入订阅晚到齐后还要纠正。
  Future<(Node, bool)?> _restoreSelectedNode(List<Node> nodes) async {
    SelectedNode? saved;
    try {
      saved = await ref.read(selectedNodeStoreProvider).load();
    } catch (_) {
      return null;
    }
    if (saved == null) return null;
    // 先认订阅＋去重键（0.1.101）：同内容节点在多订阅里
    // 只按去重键认会串到排在前面的主订阅，六卡随之串口径。
    for (final node in nodes) {
      if (node.subscriptionId == saved.subscriptionId &&
          (node.dedupKey == saved.dedupKey ||
              node.originDedupKey == saved.dedupKey)) {
        return (node, true);
      }
    }
    for (final node in nodes) {
      if (node.subscriptionId == saved.subscriptionId &&
          node.name == saved.name) {
        return (node, true);
      }
    }
    for (final node in nodes) {
      if (node.dedupKey == saved.dedupKey ||
          node.originDedupKey == saved.dedupKey) {
        return (node, saved.subscriptionId == null);
      }
    }
    for (final node in nodes) {
      if (node.name == saved.name) return (node, false);
    }
    return null;
  }

  /// 把一次选中落盘（选节点成功时调；失败不调，上次的好记录留着）。
  ///
  /// 落盘失败不影响选中本身（内存里的选中照常显示，下次选节点再写）。
  Future<void> _persistSelection(Node node) async {
    try {
      await ref
          .read(selectedNodeStoreProvider)
          .save(
            SelectedNode(
              subscriptionId: node.subscriptionId,
              dedupKey: node.dedupKey,
              name: node.name,
            ),
          );
    } catch (_) {
      // 落盘失败不影响选中本身（见上）。
    }
  }

  /// 主订阅 404 后的重试：拉远程配置，按“主订阅地址 → 备用地址”
  /// 的顺序试新地址（只换 base、令牌不变），第一个拉通的返回结果；
  /// 都没拉通返回 null，本地绑定换回旧地址，别留一个半截的新地址。
  /// 只针对主订阅，手动加的订阅不走这里。
  Future<_CachedSubscriptionResult?> _retryPrimaryWithRemoteConfig(
    String oldUrl,
  ) async {
    // 走 notifier 的 refresh：缓存与界面上的品牌/订阅地址一起换，
    // 不只换 service 里的缓存。
    final configResult = await ref
        .read(remoteConfigProvider.notifier)
        .refresh();
    final config = configResult.config;
    final oldBase = SubscriptionService.baseOf(oldUrl);
    final service = ref.read(subscriptionServiceProvider);
    final candidates = <String>[
      config.subscriptionUrl,
      ...config.subscriptionBackupUrls,
    ];
    for (final candidate in candidates) {
      final base = SubscriptionService.baseOf(candidate);
      if (base.isEmpty || base == oldBase) continue;
      await service.updateBaseUrl(base);
      try {
        final url = await service.readSubscriptionUrl();
        if (url == null) continue;
        final result = await service.fetchNodes(subscriptionUrl: url);
        // 换地址后主订阅的显示名不变（仍是“主订阅”或用户改过的名）。
        final entries = await _loadEntries();
        var entry = const SubscriptionEntry(
          id: SubscriptionEntry.primaryId,
          name: SubscriptionEntry.primaryDefaultName,
          url: '',
          enabled: true,
          isPrimary: true,
        );
        for (final e in entries) {
          if (e.isPrimary) entry = e;
        }
        return _CachedSubscriptionResult(
          nodes: _tagNodes(result.nodes, entry),
          failedCount: result.failedCount,
          userinfo: result.userinfo,
          format: result.format,
          errorMessage: null,
          lastUpdated: DateTime.now(),
        );
      } on SubscriptionException {
        continue;
      } catch (_) {
        continue;
      }
    }
    // 候选地址都没拉通：把本地绑定换回旧地址，别留一个半截的新地址。
    await service.updateBaseUrl(oldBase);
    return null;
  }

  /// 关掉节点页顶部的“订阅地址已变”提示。
  void dismissAddressNotice() {
    if (state.addressNotice != null) {
      state = state.copyWith(addressNotice: null);
    }
  }

  /// 手动加的单节点（粘贴/扫码一条链接）：不走订阅拉取，
  /// 直接读存储、打上“手动添加”来源（与 [_tagNodes] 同一套字段复制，
  /// 只换来源）；刷新时拼在订阅节点后面。
  /// 存储读失败时按空列表算：单节点是附加的，读不到它不能拖垮
  /// 整轮订阅刷新（订阅节点照常显示）。
  Future<List<Node>> _loadTaggedSingleNodes() async {
    List<Node> nodes;
    try {
      final store = ref.read(singleNodeStoreProvider);
      nodes = await store.listNodes();
    } catch (_) {
      return const [];
    }
    return nodes
        .map(
          (n) => Node(
            name: n.name,
            protocol: n.protocol,
            address: n.address,
            port: n.port,
            source: n.source,
            uuidOrPassword: n.uuidOrPassword,
            transport: n.transport,
            tls: n.tls,
            sni: n.sni,
            wsPath: n.wsPath,
            wsHost: n.wsHost,
            method: n.method,
            group: n.group,
            isPlainText: n.isPlainText,
            username: n.username,
            realityPublicKey: n.realityPublicKey,
            realityShortId: n.realityShortId,
            fingerprint: n.fingerprint,
            flow: n.flow,
            alpn: n.alpn,
            congestionControl: n.congestionControl,
            // 跳跃段（0.1.61 Bug 2）：与 _tagNodes 同款逐字段复制，
            // 漏了这里粘贴的单节点链接带的 hop_ports 在刷新那一步
            // 就丢了。
            hopPorts: n.hopPorts,
            // 入站档位（0.1.60）：与 [_tagNodes] 同款逐字段复制，
            // 漏了这里粘贴的单节点链接带的档位在刷新那一步就丢了。
            egressIpVersion: n.egressIpVersion,
            subscriptionId: SingleNodeStore.singleNodesId,
            subscriptionName: SingleNodeStore.singleNodesName,
          ),
        )
        .toList();
  }

  /// 加一个单节点（粘贴/扫码一条节点链接）：链接不对返回原因，
  /// 成功返回 null（加完立刻刷新，节点列表里马上能看到）。
  Future<String?> addSingleNode(String link) async {
    final store = ref.read(singleNodeStoreProvider);
    final result = await store.addSingleNode(link);
    if (result.error != null) return result.error;
    await refresh();
    return null;
  }

  /// 加一段订阅正文（扫码扫到的三种格式正文）：逐条加为单节点，
  /// 返回新加的节点数；解不出节点、或全已存在时返回原因。
  Future<({int addedCount, String? error})> addNodesFromContent(
    String body,
  ) async {
    final store = ref.read(singleNodeStoreProvider);
    final result = await store.addContent(body);
    if (result.error != null) {
      return (addedCount: 0, error: result.error);
    }
    await refresh();
    return (addedCount: result.addedCount, error: null);
  }

  /// 删一个单节点（多节点正文里的单个节点删不干净，返回 false）。
  /// 节点被本地改动过时按原始键删：改地址/端口后新 dedupKey 变了，
  /// 只有 [Node.originDedupKey] 还指着原文解析出的那条。
  Future<bool> removeSingleNode(Node node) async {
    final store = ref.read(singleNodeStoreProvider);
    final ok = await store.removeSingleNode(
      node.originDedupKey ?? node.dedupKey,
    );
    if (!ok) return false;
    await refresh();
    return true;
  }

  /// 把详情页的编辑落盘：先校验（不合法返回原因、不写盘），
  /// 再写覆盖、刷新列表。成功返回 null。
  /// [editedFields] 只含改过的几项也行：先用节点现有字段打底
  /// 再盖上改动，整套字段一起存。
  /// 覆盖键用原始键（[Node.originDedupKey]，没有就是当前 dedupKey），
  /// 不是改后的 dedupKey：改地址/端口后新键变了，刷新时凭原始键
  /// 才能找回这条覆盖。
  Future<String?> updateNodeOverride(
    Node node,
    Map<String, dynamic> editedFields,
  ) async {
    final merged = {...NodeOverrideStore.fieldsOf(node), ...editedFields};
    final error = NodeOverrideStore.validateFields(merged);
    if (error != null) return error;
    final store = ref.read(nodeOverrideStoreProvider);
    final originalKey = node.originDedupKey ?? node.dedupKey;
    final wasSelected = state.selectedNodeName == node.name;
    final newName = (merged['name'] as String?)?.trim() ?? node.name;
    try {
      await store.saveOverride(
        subscriptionId: node.subscriptionId,
        dedupKey: originalKey,
        fields: merged,
      );
    } catch (_) {
      return tr('保存失败，请重试');
    }
    await refresh();
    // 改名后选中跟着新名字走，不然刷新后选中回落到默认节点。
    // （核心配置里的默认选择仍是旧名对应的 tag，见回报里的边界。）
    if (wasSelected && newName != node.name) {
      state = state.copyWith(selectedNodeName: newName);
      // 0.1.38：落盘的选中也跟着新名字走，不然下次启动恢复时按旧名
      // 字对不上、回落默认节点。去重键没变（名字不进键）时恢复本来
      // 就能按去重键找回，这里补的是名字字段与改了地址/端口的情形。
      final renamed = state.selectedNode;
      if (renamed != null) await _persistSelection(renamed);
    }
    return null;
  }

  /// 恢复默认：删掉该节点的覆盖，再刷新——节点回到订阅/原文
  /// 解析出的样子（名字、地址、端口、协议全部还原）。
  Future<void> clearNodeOverride(Node node) async {
    final store = ref.read(nodeOverrideStoreProvider);
    try {
      await store.clearOverride(
        subscriptionId: node.subscriptionId,
        dedupKey: node.originDedupKey ?? node.dedupKey,
      );
    } catch (_) {
      // 删覆盖失败也刷新一次：列表按现有覆盖重算，不炸界面。
    }
    await refresh();
  }

  /// 把本地改动盖到刚拼装好的节点列表上（订阅节点＋单节点都走）。
  /// 覆盖读失败时按没有覆盖算：改动是附加的，读不到它不能拖垮
  /// 整轮订阅刷新（订阅节点照常显示）。
  Future<List<Node>> _applyOverrides(List<Node> nodes) async {
    Map<String, Map<String, dynamic>> all;
    try {
      all = await ref.read(nodeOverrideStoreProvider).readAll();
    } catch (_) {
      return nodes;
    }
    if (all.isEmpty) return nodes;
    return nodes.map((node) {
      final fields =
          all[NodeOverrideStore.overrideKey(
            subscriptionId: node.subscriptionId,
            dedupKey: node.dedupKey,
          )];
      if (fields == null) return node;
      return NodeOverrideStore.applyTo(node, fields);
    }).toList();
  }

  /// 粘贴一条完整订阅链接后绑定并刷新。链接不对时直接报原因，不刷新。
  Future<void> bindAndRefresh(String link) async {
    final service = ref.read(subscriptionServiceProvider);
    try {
      await service.saveSubscriptionLink(link);
    } on SubscriptionException catch (e) {
      state = state.copyWith(
        status: NodesStatus.error,
        errorMessage: e.message,
      );
      return;
    }
    await refresh();
  }

  /// 清除测速缓存（切片 6 设置页“清除缓存”）：全部节点的延迟与
  /// 失败标记清零，上次测速时间清掉；落盘的结果一起清掉（不然下次
  /// 刷新又会恢复回来）；节点列表本身不动。后台重测
  /// 开关保持（下次重测 tick 还会再测一轮）。
  void clearSpeedResults() {
    final nodes = state.nodes;
    for (final node in nodes) {
      node.latencyMs = null;
      node.latencyKind = LatencyKind.proxy;
      node.latencyFailed = false;
      node.latencyFailureReason = null;
      node.latencyAt = null;
      node.latencyFromGroupHistory = false;
    }
    unawaited(_clearPersistedSpeedResults());
    state = state.copyWith(
      nodes: List.of(nodes),
      speedTestedCount: 0,
      speedTestTotal: 0,
      speedTestError: null,
      speedTestAt: null,
      speedTestKind: null,
      speedTestDirectFallback: false,
    );
  }

  /// 落盘的测速结果清掉（失败也不影响界面上的清除结果）。
  Future<void> _clearPersistedSpeedResults() async {
    try {
      await ref.read(speedResultStoreProvider).clear();
    } catch (_) {
      // 清不掉也不影响界面上的清除结果。
    }
  }

  /// 清除主订阅绑定（0.1.82 与退出登录分离）：只清主订阅绑定，
  /// 手动导入的订阅与单节点不动，清除后立即重新加载显示——
  /// 以前这里直接重置整个状态，手动订阅界面上全消失（存储
  /// 没删，重新登录刷新才回来），看起来像全没了。
  /// 选中节点属于主订阅时清掉落盘选中（0.1.38：别让新账号
  /// 继承旧账号的选中），属于手动订阅/单节点的保留。
  Future<void> clear() async {
    final selected = state.selectedNode;
    final selectedWasPrimary =
        selected?.subscriptionId == SubscriptionEntry.primaryId;
    final service = ref.read(subscriptionServiceProvider);
    await service.clearBinding();
    _cachedResults.remove(SubscriptionEntry.primaryId);
    if (selectedWasPrimary) {
      try {
        await ref.read(selectedNodeStoreProvider).clear();
      } catch (_) {
        // 清不掉也不影响清除绑定本身；重建时选中不在列表里
        // 会回落默认规则，不指向不存在的节点。
      }
    }
    final entries = await _loadEntries();
    final singles = await _loadTaggedSingleNodes();
    if (entries.isEmpty && singles.isEmpty) {
      state = const NodesState();
      return;
    }
    // 还有手动订阅/单节点：重新加载显示（refresh 逐条独立
    // 拉取，选中还在列表里就保留，见 _rebuildFromCache）。
    await refresh();
  }

  /// 拿测速用的 Clash API（0.1.29：只走核心的真实端到端拨测）。
  ///
  /// 成功返回 (session, null)，调用方测完须调 session.release()；
  /// 拿不到返回 (null, 原因)：原因是“核心未启动”时调用方改走
  /// 直连拨测兜底（0.1.31，见 [testAllSpeeds]），其他原因把原因
  /// 写进横幅、把目标节点标失败，不回落直连探测。主开关状态原样
  /// 不动（见 [SpeedTestCore]）。
  Future<(SpeedTestApiSession?, String?)> _ensureSpeedTestApi() async {
    return ref.read(speedTestCoreProvider).ensureApi();
  }

  /// 一键测速：全部节点逐个测延迟，只走核心的真实端到端拨测
  /// （Clash API delay）。
  ///
  /// 开关关着时先为测速拉起核心（Windows 起测量核心，不动主开关；
  /// 移动端拉不起来时改走直连拨测兜底，只标“直连延迟”，见
  /// [_testDirectBatch]），核心在跑但探活失败时也按失败标原因，
  /// 不回落直连探测。测到的写进节点的 [Node.latencyMs]；测不到的标
  /// [Node.latencyFailed]、原因写 [Node.latencyFailureReason]
  /// （超时不可达 vs 其他连接失败），不丢节点。正在测速时再点直接
  /// 返回，不开第二轮。
  ///
  /// [forceRetest]（0.1.53“全部重测”）：true 时不读组扫测 history、
  /// 全部节点现拨（慢，但是最新）；默认 false 时新鲜的组扫测成绩
  /// 直接复用（见 [_testNodeBatch]）。
  Future<bool> testAllSpeeds({bool forceRetest = false}) async {
    if (state.nodes.isEmpty ||
        state.testingSpeed ||
        state.testingGroupKey != null) {
      return false;
    }
    // 新一轮开始：上一轮取消的标志清掉（取消只对正在跑的那轮有效）。
    _speedTestCancelRequested = false;
    // 0.1.50：先同步占住测速入口——ensureApi 要先活检（一次 HTTP
    // 往返），不等它回来就让出事件循环的话，第二路会趁虚而入
    // （两路同时测速；互斥原来靠 ensureApi 一轮微任务就回来，活检
    // 把它拉长了）。占住后各路的 guard 都认 testingSpeed；下面各
    // 出口都把 testingSpeed 复位，活检抛错时这里复位再重抛。
    state = state.copyWith(testingSpeed: true);
    final (SpeedTestApiSession?, String?) apiResult;
    try {
      apiResult = await _ensureSpeedTestApi();
    } on Object {
      state = state.copyWith(testingSpeed: false);
      rethrow;
    }
    final (session, failureReason) = apiResult;
    _ensureRetestTimer();
    final nodes = state.nodes;
    for (final node in nodes) {
      node.latencyMs = null;
      node.latencyKind = LatencyKind.proxy;
      node.latencyFailed = false;
      node.latencyFailureReason = null;
      node.latencyAt = null;
      node.latencyFromGroupHistory = false;
    }
    if (session == null) {
      // 核心带不起来：移动端开关关着（原因就是“核心未启动”）时
      // 改走直连拨测兜底（0.1.31），不按失败标原因；其他原因
      // （没配置、测量核心起不来）仍按失败标原因。
      if (failureReason == SpeedTestCoreReadiness.coreNotStartedReason) {
        state = state.copyWith(
          nodes: List.of(nodes),
          testingSpeed: true,
          speedTestedCount: 0,
          speedTestTotal: nodes.length,
          speedTestError: null,
        );
        await _testDirectBatch(nodes, nodes);
        state = state.copyWith(
          testingSpeed: false,
          speedTestAt: DateTime.now(),
          speedTestKind: LatencyKind.direct,
          // 0.1.53：这次是回落直连测的，横幅要写明原因（不是代理延迟）。
          speedTestDirectFallback: true,
        );
        return true;
      }
      for (final node in nodes) {
        node.latencyFailed = true;
        node.latencyFailureReason = failureReason;
      }
      state = state.copyWith(
        nodes: List.of(nodes),
        testingSpeed: false,
        speedTestedCount: nodes.length,
        speedTestTotal: nodes.length,
        speedTestError: failureReason,
        speedTestAt: DateTime.now(),
        speedTestDirectFallback: false,
      );
      return true;
    }
    state = state.copyWith(
      nodes: List.of(nodes),
      testingSpeed: true,
      speedTestedCount: 0,
      speedTestTotal: nodes.length,
      speedTestError: null,
    );
    try {
      await _testNodeBatch(
        nodes,
        nodes,
        api: session.client,
        forceRetest: forceRetest,
      );
    } finally {
      // 0.1.53：v4 结果齐了先清 testingSpeed——转圈（按钮文案与
      // 进度）不再等后台 v6 探测尾巴；角标随后落。释放与恢复仍等
      // 探测跑完（0.1.52 安全取舍不变，见 [_waitForPendingV6Probes]）。
      state = state.copyWith(
        testingSpeed: false,
        speedTestAt: DateTime.now(),
        speedTestKind: LatencyKind.proxy,
        speedTestDirectFallback: false,
      );
      // 0.1.52：先等后台 v6 探测跑完再释放会话、恢复配置——探测的
      // 拨测要趁探测模式配置还活着时做（见 [_waitForPendingV6Probes]）。
      await _waitForPendingV6Probes();
      await session.release();
      // 0.1.50：批尾恢复放 finally 里——批内抛异常也恢复探测模式
      // （0.1.46，P1-4：测速里探测出的出口 v6 状态变了就重建配置，
      // DNS 策略 / v6 拒绝规则跟着换；没变不重建）；恢复后校验，
      // 失败留一条可查的原因。
      await _restoreProbeConfig();
    }
    return true;
  }

  /// 只测一订阅组的节点（首页节点弹窗组头的“测速”入口）。
  ///
  /// 复用 [_testNodeBatch] 与一键测速同一套逻辑与超时：只清
  /// 这一组的延迟标记、只测这一组，不碰其他组、不重排列表。
  /// 进行中按一键测速的规则禁用其他测速入口（[testingSpeed] 为真，
  /// 组头按钮变“测速中…”靠 [testingGroupKey] 认是哪一组）。
  /// 一键测速进行中、已有单节点或别的组在测时直接返回 false；
  /// 后台重测定时器不由组测速启动（只跟一键测速）。
  /// 核心带不起来时这一组按失败标原因（移动端开关关着时改走
  /// 直连拨测兜底，见 [testAllSpeeds]）。
  /// [forceRetest]（0.1.53“全部重测”）：同 [testAllSpeeds]，组头
  /// 长按“测速”时传 true，只测这一组、全部现拨。
  Future<bool> testGroupSpeeds(
    String groupKey,
    List<Node> groupNodes, {
    bool forceRetest = false,
  }) async {
    if (state.nodes.isEmpty ||
        groupNodes.isEmpty ||
        state.testingSpeed ||
        state.testingSingleNodeKey != null ||
        state.testingGroupKey != null) {
      return false;
    }
    // 新一轮开始：上一轮取消的标志清掉（取消只对正在跑的那轮有效）。
    _speedTestCancelRequested = false;
    // 0.1.50：同 testAllSpeeds，同步占住（testingSpeed＋testingGroupKey）。
    state = state.copyWith(testingSpeed: true, testingGroupKey: groupKey);
    final (SpeedTestApiSession?, String?) apiResult;
    try {
      apiResult = await _ensureSpeedTestApi();
    } on Object {
      state = state.copyWith(testingSpeed: false, testingGroupKey: null);
      rethrow;
    }
    final (session, failureReason) = apiResult;
    final nodes = state.nodes;
    for (final node in groupNodes) {
      node.latencyMs = null;
      node.latencyKind = LatencyKind.proxy;
      node.latencyFailed = false;
      node.latencyFailureReason = null;
      node.latencyAt = null;
      node.latencyFromGroupHistory = false;
    }
    if (session == null) {
      if (failureReason == SpeedTestCoreReadiness.coreNotStartedReason) {
        state = state.copyWith(
          nodes: List.of(nodes),
          testingSpeed: true,
          testingGroupKey: groupKey,
          speedTestedCount: 0,
          speedTestTotal: groupNodes.length,
          speedTestError: null,
        );
        await _testDirectBatch(groupNodes, nodes);
        state = state.copyWith(
          testingSpeed: false,
          testingGroupKey: null,
          speedTestAt: DateTime.now(),
          speedTestKind: LatencyKind.direct,
          // 0.1.53：同 testAllSpeeds——这次是回落直连测的。
          speedTestDirectFallback: true,
        );
        return true;
      }
      for (final node in groupNodes) {
        node.latencyFailed = true;
        node.latencyFailureReason = failureReason;
      }
      state = state.copyWith(
        nodes: List.of(nodes),
        testingSpeed: false,
        testingGroupKey: null,
        speedTestedCount: groupNodes.length,
        speedTestTotal: groupNodes.length,
        speedTestError: failureReason,
        speedTestAt: DateTime.now(),
        speedTestDirectFallback: false,
      );
      return true;
    }
    state = state.copyWith(
      nodes: List.of(nodes),
      testingSpeed: true,
      testingGroupKey: groupKey,
      speedTestedCount: 0,
      speedTestTotal: groupNodes.length,
      speedTestError: null,
    );
    try {
      await _testNodeBatch(
        groupNodes,
        nodes,
        api: session.client,
        forceRetest: forceRetest,
      );
    } finally {
      // 0.1.53：同 testAllSpeeds——v4 结果齐了先清 testingSpeed 与
      // testingGroupKey（按钮文案不再等 v6 探测尾巴）；释放与恢复
      // 仍等探测跑完（0.1.52 安全取舍不变）。
      state = state.copyWith(
        testingSpeed: false,
        testingGroupKey: null,
        speedTestAt: DateTime.now(),
        speedTestKind: LatencyKind.proxy,
        speedTestDirectFallback: false,
      );
      // 0.1.52：同 testAllSpeeds——先等后台 v6 探测跑完再释放会话、
      // 恢复配置（见 [_waitForPendingV6Probes]）。
      await _waitForPendingV6Probes();
      await session.release();
      // 0.1.50：同 testAllSpeeds——批尾恢复放 finally 里。
      await _restoreProbeConfig();
    }
    return true;
  }

  /// worker 池调度（0.1.103）：[_speedTestConcurrency] 个 worker
  /// 共享一个下标，测完一个立刻领下一个，不按批 `Future.wait`
  /// （旧调度同批快的要等慢的，队头阻塞白丢吞吐）。结果由
  /// [testOne] 逐个回填 state。取消语义不变（0.1.49）：在途的
  /// 等它回来（不硬杀），worker 不再领新节点；已测结果保留。
  /// 领活的检查＋下标自增同步完成，Dart 单线程下不会两个
  /// worker 领到同一个节点。代理批量与直连批量共用。
  Future<void> _runSpeedTestWorkers(
    List<Node> targets,
    Future<void> Function(Node node) testOne,
  ) async {
    var next = 0;
    Future<void> worker() async {
      while (!_speedTestCancelRequested && next < targets.length) {
        final node = targets[next++];
        await testOne(node);
      }
    }

    final workerCount = targets.length < _speedTestConcurrency
        ? targets.length
        : _speedTestConcurrency;
    await Future.wait([for (var i = 0; i < workerCount; i++) worker()]);
  }

  /// 批量测一批节点（testAllSpeeds 与 testGroupSpeeds 共用）：
  /// 0.1.53 方案 A：先读一次 `GET /proxies` 拿组扫测的逐节点
  /// history，新鲜（≤5 分钟）的直接复用（延迟＋测量时间一起进
  /// state，不再拨测）；缺失或过期的节点才现拨补测（0.1.103：
  /// 与单点同预算、最多试 [_batchPoolMaxAttempts] 个地址，
  /// [_speedTestConcurrency] 路 worker 池）。调用方负责清延迟
  /// 标记与 testingSpeed / speedTestTotal 的首尾状态，以及
  /// 测速会话的释放。
  ///
  /// 顺序注意：history 读在门控之前——门控重建要重启核心，组扫测
  /// 的 history 存在核心内存里，重启就没了；先读再重建，读到的
  /// 成绩在新核心上照样有效（同一批节点、同一条路）。
  /// [forceRetest] 为 true 时不读 history、全部现拨（“全部重测”）。
  Future<void> _testNodeBatch(
    List<Node> targets,
    List<Node> allNodes, {
    required ClashApiClient api,
    bool forceRetest = false,
  }) async {
    // 0.1.53 方案 A：先读一次整表。读不到／解析失败回 null——当
    // “没有组扫测结果”处理，全部走补拨（即今天的行为，不更差），
    // 不炸、不写 speedTestError。
    Map<String, GroupHistoryEntry>? groupHistory;
    if (!forceRetest) {
      groupHistory = await api.getProxiesHistory();
      debugPrint(
        '[NodesNotifier] 组扫测 history：${groupHistory == null ? '读不到' : '${groupHistory.length} 条'}',
      );
    }
    // 0.1.46，P1-4：v6 探测的 ipv4_only 门控在批开始前算一次、整批
    // 共用（见 [_batchDnsDecision]）；批内不重算。0.1.47：策略是
    // ipv4_only 且原因是选中节点被标无 v6 时，先临时重建成探测模式
    // 再测（见 [_probeV6AllowedForBatch]），不然失败结论永远翻不了身。
    // 0.1.50：门控放拨测之前——重建要重启核心，先重建再拨；
    // 重建失败时整批不跑，一个 delay 调用都不发。
    final probe = await _probeV6AllowedForBatch(allNodes);
    if (probe.rebuildFailed) {
      // 0.1.50：探测模式重建后延迟接口没回来——整批不跑 delay 调用，
      // 不许再出现 12 个“核心没有响应”；原因只记这一句。恢复由
      // 调用方的 finally（[_restoreProbeConfig]）做。
      for (final node in targets) {
        node.latencyMs = null;
        node.latencyFailed = true;
        node.latencyFailureReason = probeRebuildFailureReason;
        node.latencyAt = DateTime.now();
        node.latencyFromGroupHistory = false;
      }
      state = state.copyWith(
        nodes: List.of(allNodes),
        speedTestError: probeRebuildFailureReason,
      );
      return;
    }
    final probeV6Allowed = probe.allowed;
    // 0.1.53 方案 A：分区——新鲜的复用、过期／缺失的补拨。
    // tag 按现有 [SingboxConfigBuilder.tagForNode] 口径对
    // （twin 入站的 (2) 后缀、-v6 后缀都在里面），不另发明映射。
    final now = DateTime.now();
    final stale = <Node>[];
    var reused = 0;
    for (final node in targets) {
      final tag = SingboxConfigBuilder.tagForNode(allNodes, node);
      if (tag == null) {
        // 配置里没有这个出站（未知协议、grpc 等）：没法复用也没法拨，
        // 走补拨路（_testOneNode 里标“暂不支持测速”）。
        node.latencyFromGroupHistory = false;
        stale.add(node);
        continue;
      }
      final entry = groupHistory?[tag];
      if (entry == null ||
          now.difference(entry.measuredAt) > _groupHistoryFreshWindow) {
        // 缺失或过期（超一个组间隔）：现拨补测。
        node.latencyFromGroupHistory = false;
        stale.add(node);
        continue;
      }
      // 到这里 entry 与 tag 都已提升为非空：新鲜，直接复用。
      // 复用：延迟＋测量时间一起进 state，不拨测、不落盘（组扫测
      // 的口径是 http，比现拨的 https 系统性低约一个 RTT，不当
      // 成现拨成绩落盘；界面按 latencyFromGroupHistory 写明）。
      node.latencyMs = entry.delayMs;
      node.latencyKind = LatencyKind.proxy;
      node.latencyFailed = false;
      node.latencyFailureReason = null;
      node.latencyAt = entry.measuredAt;
      node.latencyFromGroupHistory = true;
      reused++;
      // 测通的节点照常顺带探 v6（与现拨同款）：v6 探测只对测通了
      // 的节点跑，复用的节点一样算测通。
      _scheduleV6Probe(
        node,
        tag: tag,
        api: api,
        probeV6Allowed: probeV6Allowed,
      );
    }
    if (reused > 0) {
      state = state.copyWith(
        nodes: List.of(allNodes),
        speedTestedCount: reused,
      );
    }
    if (stale.isEmpty) return;
    // 0.1.103：删开批串行预热（旧版先对 selector `Proxy` 串行拨
    // 一次，当前节点不通时整批先干等最坏 10 秒、一个结果都不出）。
    // 8 路并行冷拨号本身就暖核心，当前节点与其它节点同池并发；
    // 冷链路丢包由备用池第二地址兜底。
    // 补拨：只有过期／缺失的节点才现拨，与单点同预算（第 1 次
    // 5 秒、后面 3 秒）、最多试 [_batchPoolMaxAttempts] 个地址，
    // 不通最坏 8 秒判定。进度从已复用的数接着数，逐个回填。
    var tested = reused;
    await _runSpeedTestWorkers(stale, (node) async {
      await _testOneNode(
        node,
        allNodes,
        api: api,
        probeV6Allowed: probeV6Allowed,
        maxPoolAttempts: _batchPoolMaxAttempts,
      );
      tested++;
      state = state.copyWith(
        nodes: List.of(allNodes),
        speedTestedCount: tested,
      );
    });
  }

  /// 只测一个节点（节点行延迟芯片点一下触发）。
  ///
  /// 复用 [_testOneNode] 与一键测速同一套逻辑与超时：只改这一行的
  /// 延迟/失败标记，不碰其他行、不重排列表；测速中只这一行的芯片
  /// 转圈。一键测速进行中、或已有单节点在测时直接返回 false
  ///（两轮测速不打架）；后台重测定时器不由单测启动。
  /// 核心带不起来时按失败标原因（移动端开关关着时改走
  /// 直连拨测兜底，见 [testAllSpeeds]）。
  Future<bool> testSingleSpeed(Node node) async {
    if (state.nodes.isEmpty ||
        state.testingSpeed ||
        state.testingGroupKey != null ||
        state.testingSingleNodeKey != null) {
      return false;
    }
    // 0.1.50：同 testAllSpeeds，同步占住（testingSingleNodeKey）——
    // ensureApi 活检拉长了拿 API 的时间，不占住第二路单测会趁虚而入。
    state = state.copyWith(testingSingleNodeKey: node.dedupKey);
    final (SpeedTestApiSession?, String?) apiResult;
    try {
      apiResult = await _ensureSpeedTestApi();
    } on Object {
      state = state.copyWith(testingSingleNodeKey: null);
      rethrow;
    }
    final (session, failureReason) = apiResult;
    final nodes = state.nodes;
    node.latencyMs = null;
    node.latencyKind = LatencyKind.proxy;
    node.latencyFailed = false;
    node.latencyFailureReason = null;
    node.latencyAt = null;
    node.latencyFromGroupHistory = false;
    if (session == null) {
      if (failureReason == SpeedTestCoreReadiness.coreNotStartedReason) {
        state = state.copyWith(
          nodes: List.of(nodes),
          testingSingleNodeKey: node.dedupKey,
          speedTestError: null,
        );
        await _testDirectOne(node);
        state = state.copyWith(
          nodes: List.of(nodes),
          testingSingleNodeKey: null,
          speedTestAt: DateTime.now(),
          speedTestKind: LatencyKind.direct,
          // 0.1.53：这次是回落直连测的（同批量）。
          speedTestDirectFallback: true,
        );
        return true;
      }
      node.latencyFailed = true;
      node.latencyFailureReason = failureReason;
      state = state.copyWith(
        nodes: List.of(nodes),
        testingSingleNodeKey: null,
        speedTestError: failureReason,
        speedTestAt: DateTime.now(),
        speedTestDirectFallback: false,
      );
      return true;
    }
    state = state.copyWith(
      nodes: List.of(nodes),
      testingSingleNodeKey: node.dedupKey,
      speedTestError: null,
    );
    try {
      // 0.1.46，P1-4：单节点也按批开始前的策略算一次门控（与批量同口径）。
      // 0.1.47：ipv4_only 且原因是选中节点被标无 v6 时，先临时重建
      // 成探测模式再测（见 [_probeV6AllowedForBatch]）。
      final probe = await _probeV6AllowedForBatch(nodes);
      if (probe.rebuildFailed) {
        // 0.1.50：重建后延迟接口没回来——不发 delay 调用，只记原因。
        node.latencyMs = null;
        node.latencyFailed = true;
        node.latencyFailureReason = probeRebuildFailureReason;
        node.latencyAt = DateTime.now();
        state = state.copyWith(
          nodes: List.of(nodes),
          speedTestError: probeRebuildFailureReason,
        );
      } else {
        await _testOneNode(
          node,
          nodes,
          api: session.client,
          probeV6Allowed: probe.allowed,
        );
      }
    } finally {
      // 0.1.53：同批量——v4 结果齐了先清 testingSingleNodeKey（芯片
      // 转圈不再等 v6 探测尾巴）；释放与恢复仍等探测跑完（0.1.52
      // 安全取舍不变）。
      state = state.copyWith(
        nodes: List.of(nodes),
        testingSingleNodeKey: null,
        speedTestAt: DateTime.now(),
        speedTestKind: LatencyKind.proxy,
        speedTestDirectFallback: false,
      );
      // 0.1.52：同批量——先等后台 v6 探测跑完再释放会话、恢复配置
      // （见 [_waitForPendingV6Probes]）。
      await _waitForPendingV6Probes();
      await session.release();
      // 0.1.50：同批量——批尾恢复放 finally 里（见 testAllSpeeds）。
      await _restoreProbeConfig();
    }
    return true;
  }

  /// 直连拨测一批节点（开关关着时移动端测速的兜底，0.1.31）：
  /// 与 [_testNodeBatch] 同样的 worker 池并发
  /// （[_speedTestConcurrency] 路，0.1.103）、同样的进度逐个
  /// 回填与取消语义；不同的是每节点只做一次 TCP 握手（不重试
  /// ——握手要么通要么不通），结果标 [LatencyKind.direct]、
  /// 不落盘（直连数不能当代理延迟用）。
  Future<void> _testDirectBatch(List<Node> targets, List<Node> allNodes) async {
    var tested = 0;
    await _runSpeedTestWorkers(targets, (node) async {
      await _testDirectOne(node);
      tested++;
      state = state.copyWith(
        nodes: List.of(allNodes),
        speedTestedCount: tested,
      );
    });
  }

  /// 直连测一个节点：TCP 握手到节点地址:端口，量往返。
  ///
  /// 测到写 [Node.latencyMs]＋口径 direct；探不通标失败，原因
  /// 按探不通分（超时不可达 vs 连接失败）。不落盘（见上）。
  /// 超时独立 5 秒（[_directProbeTimeout]，0.1.103 由 10 秒收紧）。
  Future<void> _testDirectOne(Node node) async {
    final probe = ref.read(directLatencyProbeProvider);
    final stopwatch = Stopwatch()..start();
    final ms = await probe.probe(node, timeout: _directProbeTimeout);
    stopwatch.stop();
    if (ms == null) {
      node.latencyFailed = true;
      node.latencyFailureReason = stopwatch.elapsed >= _directProbeTimeout
          ? tr('超时不可达')
          : tr('连接失败');
      return;
    }
    node.latencyMs = ms;
    node.latencyKind = LatencyKind.direct;
    node.latencyAt = DateTime.now();
    // 直连数也不是组扫测复用的（0.1.53）：复位标记。
    node.latencyFromGroupHistory = false;
  }

  /// 测一个节点的延迟，测到的写进 [Node.latencyMs]，测不到的标
  /// [Node.latencyFailed]、原因写 [Node.latencyFailureReason]。
  ///
  /// 只走 Clash API delay 接口（0.1.29：不再走直连探测）；
  /// 配置里根本没有这个出站（未知协议、缺 UUID、grpc 等）时
  /// 不调接口，直接标失败。失败原因按 Clash API 的回码分
  /// （404 没有这个出站、408/504 超时、503 拨号失败、连不上是
  /// 核心没有响应），不要只标失败不写原因。
  Future<void> _testOneNode(
    Node node,
    List<Node> nodes, {
    required ClashApiClient api,
    required bool probeV6Allowed,
    // 0.1.103：批量传 [_batchPoolMaxAttempts]（最多试 2 个地址）；
    // 单点测速不传、走完整 4 地址池。预算批量与单点同为
    // 5 秒／3 秒（见 [_poolFirstAttemptTimeout]）。
    int? maxPoolAttempts,
  }) async {
    final tag = SingboxConfigBuilder.tagForNode(nodes, node);
    if (tag == null) {
      node.latencyFailed = true;
      node.latencyFailureReason = tr('暂不支持测速');
      return;
    }
    // 计时（2026-11-26 0.1.2 根因 A）：REALITY 节点 1 秒内就
    // 503，说明握手根本没建起来（核心版本问题），不是节点慢。
    final stopwatch = Stopwatch()..start();
    // v4 测速走备用池（0.1.47）：按顺序试 [ClashApiClient
    // .speedTestUrls]，第一个测出延迟就返回，不再试后面的；第 1 次
    // 尝试超时 5 秒、后面 3 秒（0.1.52：冷拨号多给 2 秒，见
    // [_poolFirstAttemptTimeout]）。批量最多试
    // [_batchPoolMaxAttempts] 个地址（0.1.103，不通最坏 8 秒
    // 判定），单点走完整池子。
    // 池子本身就是重试——0.1.2 那次“超时重试一次”不用再单拎出来：
    // 第一个地址超时（冷拨号丢包）就试下一个地址，同样是全新拨号，
    // 第二次往往能通；快速 503（拨号失败）也不用等，池子直接试下
    // 一个地址。全部失败时返回最后一次的结果，失败原因照旧按回码分。
    final pool = await api.proxyDelayPool(
      tag,
      ClashApiClient.speedTestUrls,
      timeout: _poolAttemptTimeout,
      firstTimeout: _poolFirstAttemptTimeout,
      maxAttempts: maxPoolAttempts,
    );
    final result = pool.result;
    stopwatch.stop();
    if (result.delay == null) {
      node.latencyFailed = true;
      node.latencyFailureReason = switch (result.failure) {
        ProxyDelayFailure.notFound => tr('节点不在运行配置里'),
        ProxyDelayFailure.timeout => tr('超时不可达'),
        ProxyDelayFailure.apiUnreachable => tr('核心没有响应'),
        // 0.1.51：Dart 侧等响应超时（接口接了请求但没回音）与
        // 其他往返异常，各给一句自己的原因，不再全吞成“核心没有响应”——
        // 诊断里一眼分得清是接口死了、接口没回音、还是接口回了怪东西。
        ProxyDelayFailure.apiTimeout => tr('核心响应超时'),
        ProxyDelayFailure.apiError => tr('核心接口异常'),
        // REALITY 节点 1 秒内就 503：握手瞬间被拒，极可能是
        // sing-box 1.14.4 的 REALITY ClientHello 缺
        // X25519MLKEM768 份额（sing-box#4520），不是节点慢。
        ProxyDelayFailure.failed
            when node.realityPublicKey != null &&
                stopwatch.elapsed < Duration(seconds: 1) =>
          tr('REALITY 握手失败（核心版本问题，可能）'),
        _ => tr('连接失败'),
      };
    } else {
      node.latencyMs = result.delay;
      node.latencyAt = DateTime.now();
      // 现拨测出的数不是组扫测复用的（0.1.53）：复位标记，界面
      // 不再按“x 分钟前”写它。
      node.latencyFromGroupHistory = false;
      await _persistSpeedResult(node);
      // v4 结果先推给界面（0.1.47，不挡显示）：v6 探测在后台跑，
      // 批内 `_testOneNode` 没返回前界面看不到新延迟——先推一次
      // state，v4 延迟立刻显示，探测跑完再推一次（批尾的
      // copyWith 照常）。节点切换也不挡：探测是异步的，不占 UI 线程。
      state = state.copyWith(nodes: List.of(nodes));
      // v4 测通后再测一次 v6 出口（0.1.46，P1-4）：只测通了的节点，
      // 失败的节点不测（v4 都不通，v6 结果没意义）；探测本身不影响
      // 延迟结果（失败/跳过时不写，仍是 unknown）。
      // 0.1.52：探测放后台，不占测速并发槽——没 v6 的节点以前要烧满
      // 4–5 个地址×3 秒才放行，整批被拖慢；现在 `_testOneNode`
      // 在 v4 结果推给界面后即返回，探测跑完再把角标写回 state
      // （见 [_scheduleV6Probe]；批尾 finally 等它跑完才恢复配置）。
      _scheduleV6Probe(
        node,
        tag: tag,
        api: api,
        probeV6Allowed: probeV6Allowed,
      );
    }
  }

  /// 测通了就把结果落盘（0.1.25）。
  ///
  /// 只写成功：失败不写，上次的好结果留着（下次刷新/重启还能恢复）。
  /// 串行写：[_testNodeBatch] 多路并发，读-改-写要排队，不然多路
  /// 同时读到同一份旧 map、后写的会把先写的盖掉。落盘失败不影响
  /// 测速本身（内存里的结果照常显示，下次测速再写）。
  Future<void> _persistQueue = Future.value();

  Future<void> _persistSpeedResult(Node node) {
    final ms = node.latencyMs;
    final at = node.latencyAt;
    if (ms == null || at == null) return Future.value();
    final key = SpeedResultStore.keyFor(
      subscriptionId: node.subscriptionId,
      dedupKey: node.dedupKey,
    );
    final result = SpeedResult(latencyMs: ms, measuredAt: at);
    final run = _persistQueue.then((_) async {
      try {
        await ref.read(speedResultStoreProvider).save(key, result);
      } catch (_) {
        // 落盘失败不影响测速本身（见上）。
      }
    });
    _persistQueue = run;
    return run;
  }

  /// 自动选择：延迟最低的可用节点。
  ///
  /// [groupKey] 为 null 时是顶部“自动选择”（全局挑最快）；
  /// 传组 key 时是组头“自动选择”（0.1.49）：只测那个组、
  /// 只在那个组里挑。组内节点用 [subscriptionGroupKey] 从
  /// state.nodes 里算（组头只传 key，不传列表）。
  /// 还没测过时先测一轮再选；已有结果直接选，省时间。
  /// 0.1.25：持久化后重启/刷新会带回上次的结果；过期的不算“已测过”，
  /// 否则自动选择会拿几个小时前的延迟直接选人、不重测——过期
  /// 的结果也不进候选（宁可重测，不要拿旧数选错节点）。
  /// 全部测速失败时不选，原因写进 [NodesState.selectionReason]。
  /// 选上后打开自动选择开关（后台每 5 分钟重测，仅已连接时），
  /// 作用范围记进 [NodesState.autoSelectGroupKey]（后台重测
  /// 只重测这个范围）；手动点节点时范围清掉。
  /// 直连测速时配置里没有出站的节点（如 grpc）也能测到延迟，但它
  /// 选不了：候选只取“测到了＋配置里有出站”的节点。
  /// 测速中途被取消时不选，原因写“已取消自动选择”。
  Future<bool> autoSelect({String? groupKey}) async {
    if (state.nodes.isEmpty) return false;
    if (state.testingSpeed ||
        state.testingSingleNodeKey != null ||
        state.testingGroupKey != null) {
      return false;
    }
    state = state.copyWith(autoSelecting: true);
    try {
      return await _autoSelectInner(groupKey: groupKey);
    } finally {
      state = state.copyWith(autoSelecting: false);
    }
  }

  Future<bool> _autoSelectInner({String? groupKey}) async {
    final scopeNodes = _scopeNodes(groupKey);
    if (scopeNodes.isEmpty) return false;
    final hasFresh = scopeNodes.any(
      (n) => n.latencyMs != null && SpeedResultStore.isFresh(n.latencyAt),
    );
    if (!hasFresh) {
      final ok = groupKey == null
          ? await testAllSpeeds()
          : await testGroupSpeeds(groupKey, scopeNodes);
      if (!ok) return false;
      // 测速中途被取消：不拿半截结果硬挑，直接停。
      if (_speedTestCancelRequested) {
        state = state.copyWith(selectionReason: tr('已取消自动选择'));
        return false;
      }
    }
    final candidates = scopeNodes
        .where(
          (n) => n.latencyMs != null && SpeedResultStore.isFresh(n.latencyAt),
        )
        .where((n) => SingboxConfigBuilder.tagForNode(state.nodes, n) != null)
        .toList();
    if (candidates.isEmpty) {
      state = state.copyWith(
        selectionReason: groupKey == null
            ? tr('全部节点测速失败，无法自动选择')
            : tr('该组节点测速失败，无法自动选择'),
      );
      return false;
    }
    candidates.sort(_compareByLatency);
    final best = candidates.first;
    final failed = scopeNodes.where((n) => n.latencyFailed).length;
    // 全部时文案与原来一字不差；按组时写清是哪个组。
    final scopeText = groupKey == null
        ? ''
        : trf('在 {0} 组', [subscriptionGroupTitle(state.nodes, groupKey)]);
    // 口径按选上的节点走：直连测出来的就写直连延迟（0.1.31），
    // 别把直连数说成代理延迟。
    final reason = trf('已选 {0}：延迟最低 {1}ms（{2}，{3}共测 {4} 个，{5} 个失败）', [
      best.name,
      best.latencyMs,
      best.latencyKind.label,
      scopeText,
      scopeNodes.length,
      failed,
    ]);
    final ok = await selectNode(best, reason: reason, auto: true);
    if (ok) state = state.copyWith(autoSelectGroupKey: groupKey);
    return ok;
  }

  /// 手动点一个节点选中它（[auto] 为 true 时是自动选择触发的，
  /// 打开后台重测开关；手动点时关掉后台重测）。
  ///
  /// 核心在跑时先调 Clash API 切 selector，核心没响应就不切，
  /// 不把界面上的“使用中”和实际跑的节点搞成两张皮；
  /// 切成功后把默认选择写进磁盘配置（只改 `default` 字段，
  /// 不重载），下次启动还用它；核心没启动时只落盘。
  /// 已经是当前节点时直接返回 true，不重复切。
  ///
  /// 切换认的是节点在 selector 里占的那一位 tag（见
  /// [SingboxConfigBuilder.selectorTagForNode]）；0.1.45 起每条
  /// 入站各占自己的一位，选哪个入站就切到哪个，不再有组 tag。
  /// PUT 成功后读回 `now` 确认：读不到不推翻 PUT 的结果，只在读回
  /// 的名字明确不是要切的节点时才报失败。
  ///
  /// DNS 跟随（0.1.45）：v4 入站与 v6 入站的解析策略不同
  /// （见 [SingboxConfigBuilder.dnsStrategyForSelection]），切
  /// 节点前后策略变了时要重建配置（`serviceReload`，闪断 1-2 秒，
  /// 与 TUN/模式切换同一行为），只切 selector 换不了写死在配置
  /// 里的 strategy；策略没变时仍只改磁盘 `default`、不重载。
  /// 自动选择（[auto] 为 true）时策略同样跟选中的节点走，后台
  /// 重测改选跨族（v4↔v6）时也会触发重建（follow-up：不然自动
  /// 选中无 v6 的节点时 v6 流量进隧道会重演 0.1.43 全断）。
  Future<bool> selectNode(
    Node node, {
    String? reason,
    bool auto = false,
  }) async {
    final nodes = state.nodes;
    // 不设“已是当前节点就直接返回”的短路：点一个节点 = 核心切过去 + 落盘，
    // 每次都走完这一遍，界面上的“使用中”和核心实际跑的节点永远是一张皮。
    // PUT 是幂等的本地调用，重复点一次的代价可以忽略；短路反而会在
    // 配置重载后留下“记的是它、跑的不是它”的不同步。
    final tag = SingboxConfigBuilder.selectorTagForNode(nodes, node);
    if (tag == null) {
      state = state.copyWith(selectionReason: tr('该节点暂不支持，无法选择'));
      return false;
    }
    // 切之前的策略：按旧选中名算（自动选择时同样跟旧选中节点的族
    // 走；旧选中为空时按出口优先开关）。新旧策略按节点族算出来，
    // 跨族才触发重建，同族不重建。
    // 0.1.46，P2-5 / P1-4：策略要带上出口优先开关与探测结果——
    // 选中已知无 v6 的节点时策略是 ipv4_only（与旧策略不同就重建，
    // 把 v6 拒绝规则写进去）；探测表从内存字段拼（与配置生成时读
    // 的落盘表同一份来源，刷新时已恢复，见 [_restoreIPv6Egress]）。
    final egressPreference = ref.read(settingsProvider).egressPreference;
    final nodeIPv6Egress = {for (final n in nodes) n.dedupKey: n.ipv6Egress};
    final oldStrategy = SingboxConfigBuilder.dnsStrategyForSelection(
      nodes,
      state.selectedNodeName,
      selectedSubscriptionId: state.selectedSubscriptionId,
      selectedNodeKey: state.selectedNodeKey,
      autoSelect: state.autoSelectEnabled,
      egressPreference: egressPreference,
      nodeIPv6Egress: nodeIPv6Egress,
    );
    final newStrategy = SingboxConfigBuilder.dnsStrategyForSelection(
      nodes,
      node.name,
      selectedSubscriptionId: node.subscriptionId,
      selectedNodeKey: node.dedupKey,
      autoSelect: auto,
      egressPreference: egressPreference,
      nodeIPv6Egress: nodeIPv6Egress,
    );
    final core = ref.read(coreServiceProvider);
    if (core.status == CoreStatus.started) {
      final api = ref.read(clashApiClientProvider);
      final switched = await api.selectProxyDetailed('Proxy', tag);
      if (!switched.ok) {
        state = state.copyWith(
          selectionReason: switch (switched.failure) {
            ProxySelectFailure.notInGroup => tr('切换失败，节点不在运行配置里'),
            ProxySelectFailure.apiUnreachable => tr('切换失败，核心没有响应'),
            _ => tr('切换失败，核心拒绝了切换'),
          },
        );
        return false;
      }
      final now = await api.selectedProxy('Proxy');
      if (now != null && now != tag) {
        state = state.copyWith(selectionReason: tr('切换失败，核心未确认切换'));
        return false;
      }
    }
    // 磁盘配置里的 selector `default` 也跟着改（只改这一字段、不重载）：
    // 核心若从已写盘的配置直接拉起，用的是这份默认。重启后界面选中
    // 的恢复不靠它，靠下面落盘的选中记录（见 _persistSelection）——
    // 重启时配置是重新生成的，生成器拿内存里的 selectedNodeName，
    // 光改磁盘配置重启后还是会被盖回第一个节点。
    await core.updateSelectorDefault(tag);
    core.noteRuntimeSelection(
      name: node.name,
      subscriptionId: node.subscriptionId,
      nodeKey: node.dedupKey,
      tag: tag,
    );
    state = state.copyWith(
      selectedNodeName: node.name,
      selectedSubscriptionId: node.subscriptionId,
      selectedNodeKey: node.dedupKey,
      autoSelectEnabled: auto,
      // 作用范围（0.1.49）：自动选择（auto:true）时保持原范围
      // （autoSelect 选上后自己再写新范围；后台重测改选时不动范围），
      // 手动点节点（auto:false）时跟开关一起清掉。
      autoSelectGroupKey: auto ? state.autoSelectGroupKey : null,
      selectionReason: reason ?? trf('已选择 {0}', [node.name]),
    );
    _selectionLocked = true;
    // 0.1.38：这次选中落盘，下次启动/刷新时恢复——只写磁盘配置的
    // selector `default` 不够，重启后配置重生成时会把它盖回第一个
    // 节点（见 SelectedNodeStore）。自动选择选中的也存，不然重启后
    // 恢复的会是更早的手动选择，等于在自动模式下硬塞回手动节点。
    await _persistSelection(node);
    // DNS 跟随（0.1.45）：策略变了（v4↔v6）就重建配置换 strategy。
    // 重建失败不推翻这次切换——节点本身已切过去且落盘了。失败提示
    // 只在调用方没给 reason 时才写（手动点节点默认 reason 就是
    // '已选择 X'）；自动选择传进来的 reason 是测速结论（延迟、共测
    // 几个、失败几个），不能被这句盖掉——DNS 仍按旧策略跑（不影响
    // 连通，只影响落地族），下次重建配置时再按新选择写 strategy。
    if (oldStrategy != newStrategy) {
      final rebuilt = await core.rebuildWithSelection(
        node.name,
        selectedSubscriptionId: node.subscriptionId,
        selectedNodeKey: node.dedupKey,
        autoSelect: auto,
      );
      if (!rebuilt && reason == null) {
        state = state.copyWith(
          selectionReason: trf('已选择 {0}（解析策略未切换，重启后生效）', [node.name]),
        );
      }
    }
    return true;
  }
}

/// 节点列表（全项目共用这一个 provider，界面、测速、核心配置生成都读它）。
final nodesProvider = NotifierProvider<NodesNotifier, NodesState>(
  NodesNotifier.new,
);
