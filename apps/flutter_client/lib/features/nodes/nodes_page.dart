import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../widgets/app_icon.dart';

import '../../core/app_motion.dart';
import '../../core/app_theme.dart';
import '../../core/app_tokens.dart';
import '../../core/ipv6_support.dart';
import '../../core/node_model.dart';
import '../../services/content_intake.dart';
import '../../services/favorite_store.dart';
import '../../services/node_link_builder.dart';
import '../../services/nodes_notifier.dart';
import '../../services/single_node_store.dart';
import '../../services/subscription_store.dart';
import '../../services/speed_result_store.dart';
import '../../widgets/glass_card.dart';
import '../../widgets/liquid_glass.dart';
import '../../widgets/node_info_dialog.dart';
import 'node_detail_page.dart';
import 'scan_page.dart';
import 'subscriptions_page.dart';
import '../../l10n/l10n.dart';
import '../../core/platform_support.dart';

/// 节点页：搜索框 + 分组 + 一键测速 / 自动选择 + 节点列表。
///
/// 切片 1：真实节点列表（订阅拉取＋三种格式解析）。
/// 搜索框与两个按钮常驻；下方按状态显示：未绑定→粘贴订阅链接入口，
/// 加载中→转圈，失败→原因＋重试，成功→按订阅分组的节点行
/// （每个订阅一组，不同订阅的节点不再混在一起；组头显示订阅名）。
/// 切片 4：一键测速与自动选择已接线（0.1.29：只走核心的真实端到端
/// 拨测（Clash API delay），开关关着时先为测速拉起核心、不动主开关，
/// 核心实在带不起来时按失败标原因，不再走直连探测，见
/// [NodesNotifier.testAllSpeeds]）；测速失败的节点标灰、不自动选；
/// 点一行选中该节点（只变选中态，位置保持不动、不重排）。
///
/// 分组折叠（2026-11-26）：每组默认折叠，点组头展开/收起；
/// 折叠状态只记在页面 State 里（[_expandedGroups]），不持久化。
///
/// 组头测速（0.1.15，照抄首页节点弹窗组头的做法）：每组组头右侧
/// 有个小的“测速”按钮，只测该组内的节点（[NodesNotifier.testGroupSpeeds]，
/// 复用一键测速的同一套逻辑），其他组不动；测速中该组按钮变“测速中…”、
/// 其他测速入口禁用时它也禁用；点它不触发展开/收起。
/// 组头的测速态由组头自己 select（见 [_GroupHeader]），不经过整页重建。
///
/// 组头更新（0.1.23，照抄组头测速的模式）：每组组头右侧“测速”按钮
/// 的左边有个“更新”按钮（只订阅组有，手动单节点组与未分组组没有），
/// 只重拉该组对应的那一条订阅（[NodesNotifier.refreshSubscription]，
/// 其余用缓存重建）；更新中该组按钮变“更新中…”、该组测速按钮禁用，
/// 测速中时更新按钮也禁用；点它不触发展开/收起；成功后节点列表
/// 自动更新、底部“上次更新”跟着变，失败弹 SnackBar。
///
/// 性能（UI 优化）：页面只监听结构性数据（状态、节点集合、选中、
/// 失败数、测速进度、提示文案），单个节点的延迟变化不触发整页重建——
/// 延迟由行自己 select（见 [_NodeRow]），只重建该行。
/// 列表是 CustomScrollView + SliverFixedExtentList（行高固定 64，
/// cacheExtent 250，见 [AppTokens.listCacheExtent]），只建
/// 可视区＋缓存区的行（94 个节点也只建约 20 行），行按内容
/// key 复用。入场逐项淡入只做前 12 行（0.1.95）：原来延时
/// 是序号×80ms 不封顶，第 30 行要等 2.4 秒、第 93 行 7.4 秒
/// 才显形，滚动时满屏空白行慢慢冒出来，看着像在加载列表。
class NodesPage extends ConsumerStatefulWidget {
  const NodesPage({super.key, required this.appName});

  /// 品牌名（窄屏嵌套 Scaffold 的 AppBar 标题；宽屏时顶栏由 AppShell 提供）。
  final String appName;

  @override
  ConsumerState<NodesPage> createState() => _NodesPageState();
}

class _NodesPageState extends ConsumerState<NodesPage> {
  final _searchController = TextEditingController();
  final _linkController = TextEditingController();
  final _linkFocusNode = FocusNode();
  // 失败态的粘贴框不用 _linkController：两个态各用各的框，
  // 未绑定态输了一半的链接不会带到失败态（反过来也一样）。
  final _errorLinkController = TextEditingController();
  final _errorLinkFocusNode = FocusNode();
  String _query = '';

  // 搜索折叠（0.1.69）：搜索框默认不显示，点右上角搜索图标才出现；
  // 收起时清空搜索条件、恢复完整列表。
  bool _searchExpanded = false;
  final _searchFocusNode = FocusNode();

  // 测试信息段显示时机（0.1.70）：平时不显示、不占高度；测速进行中
  // 显示，测完再留 6 秒给用户看结果，然后顺滑收起。6 秒内又开始
  // 新的测试就取消隐藏计时、保持显示。进页面时若正在测速，直接显示。
  bool _speedHintVisible = false;
  Timer? _speedHintHideTimer;
  static const _speedHintLinger = Duration(seconds: 6);

  static bool _isSpeedBusy(NodesState state) =>
      state.testingSpeed ||
      state.autoSelecting ||
      state.testingSingleNodeKey != null ||
      state.testingGroupKey != null;

  void _onSpeedBusyChanged(bool busy) {
    if (busy) {
      _speedHintHideTimer?.cancel();
      _speedHintHideTimer = null;
      _setSpeedHintVisible(true);
    } else if (_speedHintVisible) {
      _speedHintHideTimer?.cancel();
      _speedHintHideTimer = Timer(_speedHintLinger, () {
        _speedHintHideTimer = null;
        if (mounted) _setSpeedHintVisible(false);
      });
    }
  }

  void _setSpeedHintVisible(bool visible) {
    if (_speedHintVisible == visible) return;
    if (WidgetsBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _speedHintVisible != visible) {
          setState(() => _speedHintVisible = visible);
        }
      });
    } else if (mounted) {
      setState(() => _speedHintVisible = visible);
    }
  }

  /// 已展开的订阅分组（分组键见 [_subscriptionGroupKey]）：
  /// 默认全部折叠（集合初始为空），点组头才展开；只记在页面
  /// State 里，不持久化——新出现的分组默认也是折叠的。
  final Set<String> _expandedGroups = {NodesNotifier.favoritesGroupKey};

  @override
  void initState() {
    super.initState();
    // 进页面时若正在测速，测试信息段直接显示（0.1.70）。
    _speedHintVisible = _isSpeedBusy(ref.read(nodesProvider));
    // 首次进入自动拉一次（已绑定才拉；未绑定显示粘贴入口）。
    Future.microtask(() => ref.read(nodesProvider.notifier).refresh());
  }

  @override
  void dispose() {
    _speedHintHideTimer?.cancel();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _linkController.dispose();
    _linkFocusNode.dispose();
    _errorLinkController.dispose();
    _errorLinkFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 结构性监听（见文件头注释）：节点集合变化时才重建整页；
    // 延迟/失败/选中等易变数据由行自己 select，不经过这里。
    final structure = ref.watch(
      nodesProvider.select(
        (s) => (
          status: s.status,
          // 节点集合签名（key＋名字＋明文＋来源）：集合变化才重建，
          // 延迟变化不改变签名。
          keys: s.nodes
              .map(
                (n) =>
                    '${n.dedupKey}|${n.name}|${n.isPlainText}|${n.subscriptionName}',
              )
              .join('\n'),
          // 选中态由行自己 select（见 [_NodeRow]），不经过这里：
          // 选中只变该行的边框/背景，整页不重建、列表不重排。
          failed: s.failedCount,
          testing: s.testingSpeed,
          tested: s.speedTestedCount,
          total: s.speedTestTotal,
          notice: s.addressNotice,
          speedError: s.speedTestError,
          reason: s.selectionReason,
          error: s.errorMessage,
          updated: s.lastUpdated,
          testedAt: s.speedTestAt,
          speedKind: s.speedTestKind,
          directFallback: s.speedTestDirectFallback,
        ),
      ),
    );
    // 测试信息段的显示/隐藏跟着测速忙碌态走（0.1.70，见
    // [_onSpeedBusyChanged]）：开始测出现、测完 6 秒后收起、
    // 6 秒内重测保持显示。只监听忙碌布尔，不触发整页重建逻辑。
    ref.listen(
      nodesProvider.select(_isSpeedBusy),
      (previous, next) => _onSpeedBusyChanged(next),
    );
    // 收藏记录（0.1.93）：收藏/取消时收藏组与星标跟着变，
    // 整页重建一次（低频操作，不影响延迟行级更新）。
    ref.watch(favoritesProvider);
    // 节点列表在结构变化时才读（ref.read）：延迟变化不经过这里。
    final nodes = ref.read(nodesProvider).nodes;
    final hasNodes = nodes.isNotEmpty;
    // 横幅与角标的配色只读主题 token，不写死 Material 原色。
    final tokens = appThemeTokensOf(context);
    final colorScheme = Theme.of(context).colorScheme;
    // 0.1.27：背景收到导航壳（AppShell）统一画一次，这里不再自己包
    // GlassBackground——四个 tab 共用一层背景，不可能再不一致。
    // 0.1.63：恢复 0.1.61 的 Column 结构（搜索框＋按钮行固定在上、
    // 列表滚动、底行固定在下）；窄屏时顶栏用嵌套 Scaffold 的标准
    // 玻璃 AppBar（不 extendBody），宽屏时顶栏由 AppShell 提供。
    // 0.1.62 的 extendBodyBehindAppBar＋顶部内边距已撤。
    // 注意：本页不用 SliverAppBar——固定搜索框＋按钮行＋底行三处
    // 固定元素不适合单滚动视图，硬改会动布局；列表在栏下滚动，
    // 不做栏下折射（首页/我的/设置与推入页有折射）。
    final narrow = liquidGlassPageOwnsAppBar(context);
    // 搜索框（宽窄两路共用；窄屏展开时进 pinned 栏底，见下）。
    final searchField = Padding(
      padding: EdgeInsets.all(AppTokens.spacingMd),
      child: TextField(
        controller: _searchController,
        focusNode: _searchFocusNode,
        decoration: InputDecoration(
          prefixIcon: AppIcon(icon: AppIcons.search),
          hintText: tr('搜索节点'),
          border: OutlineInputBorder(),
        ),
        onChanged: (value) => setState(() => _query = value.trim()),
      ),
    );
    // 顶部一行（0.1.70）：一键测速／自动选择改小，放在搜索图标
    // 左边同一行（窄屏进 SliverAppBar actions、宽屏是内容首行），
    // 原来按钮行占的高度还给节点列表。按钮功能一字不动。
    final compactButtonStyle = OutlinedButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      minimumSize: const Size(0, 34),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
      textStyle: const TextStyle(fontSize: 13),
    );
    final topButtons = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        OutlinedButton.icon(
          style: compactButtonStyle,
          // 一键测速：开关开着走核心的真实端到端拨测（代理延迟）；
          // 开关关着时 Windows 起测量核心、移动端走直连拨测
          // （直连延迟，仅供参考），不动主开关；测速中禁用防重复点。
          // 测速中时这按钮变“取消 x/y”（0.1.49，0.1.78 缩短）：点一下停掉本轮
          // （在途的单次拨测等它回来，不硬杀），已测出的结果保留，
          // 没测到的还是“未测速”；进度还显示在按钮文案里。
          // 长按是“全部重测”（0.1.53）：不读组扫测 history，现拨
          // 全部节点——慢，但是最新；点一下仍是复用组扫测的快路。
          onLongPress: !hasNodes || structure.testing
              ? null
              : () async {
                  final ok = await ref
                      .read(nodesProvider.notifier)
                      .testAllSpeeds(forceRetest: true);
                  if (!ok && mounted) {
                    final error = ref.read(nodesProvider).speedTestError;
                    if (error != null) _showSnack(error);
                  }
                },
          onPressed: !hasNodes
              ? null
              : structure.testing
              ? () {
                  ref.read(nodesProvider.notifier).cancelSpeedTest();
                  _showSnack(tr('已取消测速（在途的测完即停）'));
                }
              : () async {
                  final ok = await ref
                      .read(nodesProvider.notifier)
                      .testAllSpeeds();
                  if (!ok && mounted) {
                    final error = ref.read(nodesProvider).speedTestError;
                    if (error != null) _showSnack(error);
                  }
                },
          icon: AppIcon(icon: AppIcons.gauge, size: AppIconSize.xs),
          label: Text(
            structure.testing
                ? trf('取消 {0}/{1}', [structure.tested, structure.total])
                : tr('一键测速'),
            maxLines: 1,
            softWrap: false,
          ),
        ),
        SizedBox(width: 6),
        OutlinedButton.icon(
          style: compactButtonStyle,
          // 自动选择：延迟最低的可用节点；没测过先测一轮再选。
          // 0.1.49 曾改名“全部自动选择”写清全局范围，0.1.78
          // 用户拍板缩回“自动选择”（英文按钮太宽挤掉顶栏标题）；
          // 顶部这个全局挑最快，只在某一组里挑用组头的“自动选择”。
          onPressed: !hasNodes || structure.testing
              ? null
              : () async {
                  final ok = await ref
                      .read(nodesProvider.notifier)
                      .autoSelect();
                  if (mounted) _afterAutoSelect(ok);
                },
          icon: AppIcon(icon: AppIcons.sparkles, size: AppIconSize.xs),
          label: Text(tr('自动选择'), maxLines: 1, softWrap: false),
        ),
      ],
    );
    // 搜索图标（展开时变叉）：窄屏进 SliverAppBar actions（按钮左边），
    // 宽屏与按钮同一行排在右上角。点一下展开输入框并获得焦点，
    // 再点收起并清空搜索条件、恢复完整列表。
    final searchIconButton = IconButton(
      icon: AppIcon(icon: _searchExpanded ? AppIcons.x : AppIcons.search),
      tooltip: _searchExpanded ? tr('关闭搜索') : tr('搜索节点'),
      onPressed: _toggleSearch,
    );
    final topRow = Padding(
      padding: const EdgeInsets.only(right: AppTokens.spacingXs),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [topButtons, const SizedBox(width: 2), searchIconButton],
      ),
    );
    // 提示横幅（宽屏时固定在列表上方；窄屏时是滚动 sliver，
    // 随内容滚走——它们是条件横幅、高度可变，进不了固定高的栏底；
    // 静止时位置与宽屏一致）。
    final hintWidgets = <Widget>[
      // 测速口径提示：两种口径（0.1.31：开关开着走核心的真实端到端
      // 拨测＝代理延迟，开关关着时移动端走直连拨测＝直连延迟）；
      // 没测过时讲清这一点，测完后写明上次几点测的、是什么口径，
      // 失败的各是什么原因。
      // 测试信息段（0.1.70）：平时不显示、不占高度，节点列表顶到头；
      // 测速时顺滑展开（高度＋透明度一起动，不硬跳），测完留 6 秒
      // 再顺滑收起。内容仍是原来的口径/上次测速文案，一字不动。
      if (hasNodes)
        TweenAnimationBuilder<double>(
          tween: Tween<double>(end: _speedHintVisible ? 1 : 0),
          duration: Duration(milliseconds: 300),
          curve: Curves.easeInOut,
          builder: (context, t, child) => ClipRect(
            child: Align(
              alignment: Alignment.topCenter,
              heightFactor: t,
              child: Opacity(opacity: t, child: child),
            ),
          ),
          child: ExcludeSemantics(
            excluding: !_speedHintVisible,
            child: IgnorePointer(
              ignoring: !_speedHintVisible,
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  AppTokens.spacingMd,
                  AppTokens.spacingXs,
                  AppTokens.spacingMd,
                  0,
                ),
                child: Text(
                  _speedHint(
                    nodes,
                    structure.testedAt,
                    structure.speedKind,
                    directFallback: structure.directFallback,
                  ),
                  style: TextStyle(
                    fontSize: 12,
                    color: appThemeTokensOf(context).secondaryText,
                  ),
                ),
              ),
            ),
          ),
        ),
      // 订阅地址刚被远程配置换过（切片 7）：顶部显示一句，点叉关掉。
      if (structure.notice != null)
        Container(
          width: double.infinity,
          margin: EdgeInsets.fromLTRB(
            AppTokens.spacingMd,
            AppTokens.spacingXs,
            AppTokens.spacingMd,
            0,
          ),
          padding: EdgeInsets.symmetric(
            horizontal: AppTokens.spacingSm,
            vertical: AppTokens.spacingXs,
          ),
          decoration: BoxDecoration(
            // 提示横幅：香槟金浅底＋金色细线边框，文字走 onSurface。
            color: tokens.gold.withValues(alpha: 0.10),
            border: Border.all(color: tokens.gold.withValues(alpha: 0.45)),
            borderRadius: BorderRadius.circular(AppTokens.radiusSmall),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  structure.notice!,
                  style: TextStyle(color: colorScheme.onSurface),
                ),
              ),
              IconButton(
                icon: AppIcon(icon: AppIcons.x),
                tooltip: tr('关闭提示'),
                onPressed: () =>
                    ref.read(nodesProvider.notifier).dismissAddressNotice(),
              ),
            ],
          ),
        ),
      // 测速失败的原因与自动选择的解释常驻显示，
      // 不只闪一下 SnackBar：用户回来看得到“为什么”。
      if (structure.speedError != null)
        Container(
          width: double.infinity,
          margin: EdgeInsets.fromLTRB(
            AppTokens.spacingMd,
            AppTokens.spacingXs,
            AppTokens.spacingMd,
            0,
          ),
          padding: EdgeInsets.symmetric(
            horizontal: AppTokens.spacingSm,
            vertical: AppTokens.spacingXs,
          ),
          decoration: BoxDecoration(
            // 报错横幅：错误色浅底＋错误色细线边框，文字走错误色
            //（与首页/我的页/登录页的 colorScheme.error 同一口径）。
            color: colorScheme.error.withValues(alpha: 0.08),
            border: Border.all(
              color: colorScheme.error.withValues(alpha: 0.35),
            ),
            borderRadius: BorderRadius.circular(AppTokens.radiusSmall),
          ),
          child: Text(
            structure.speedError!,
            style: TextStyle(color: colorScheme.error),
          ),
        ),
      if (structure.reason != null)
        Padding(
          padding: EdgeInsets.fromLTRB(
            AppTokens.spacingMd,
            AppTokens.spacingXs,
            AppTokens.spacingMd,
            0,
          ),
          child: Text(
            structure.reason!,
            style: TextStyle(
              fontSize: 12,
              color: appThemeTokensOf(context).secondaryText,
            ),
          ),
        ),
    ];
    final content = Column(
      children: [
        // 0.1.70：顶部一行是小按钮＋搜索图标（右上角）；搜索展开时
        // 输入框出现在这一行下方，按钮与叉图标仍在同一行。
        topRow,
        if (_searchExpanded) searchField,
        ...hintWidgets,
        const SizedBox(height: AppTokens.spacingXs),
        Expanded(
          child: _buildBody(
            structure.status,
            structure.error,
            nodes,
            structure.failed,
            structure.updated,
            structure.keys,
          ),
        ),
      ],
    );
    if (!narrow) return content;
    // 窄屏：CustomScrollView + pinned 玻璃 SliverAppBar（搜索框＋按钮行
    // 在栏底，随栏一起 pinned、固定在上）；提示横幅与列表是 sliver，
    // 从栏下滚过、被栏底玻璃糊掉（就是折射效果；0.1.63 探针证实
    // SliverAppBar flexibleSpace 的玻璃在内容滚过时确实糊，
    // 前提是玻璃面有非零尺寸——见 LiquidGlass.bar 的 child 缺省）。
    // 底行（共 N 个节点＋刷新／添加／管理）只在 loaded 态固定在底下。
    // 0.1.61 对照：静止时搜索框顶 y＝栏底＋16、组头顶 y＝栏底＋16，
    // 与原来 Column 版一致（见 nodes_page_test 布局测试）。
    final loaded = structure.status == NodesStatus.loaded;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Column(
        children: [
          Expanded(
            child: CustomScrollView(
              // 结构签名作 key：节点集合变化时列表整体重建
              //（与原来内层 CustomScrollView 同款做法）。
              key: ValueKey(structure.keys),
              scrollCacheExtent: const ScrollCacheExtent.pixels(
                AppTokens.listCacheExtent,
              ),
              slivers: [
                LiquidGlassSliverAppBar(
                  title: Text(widget.appName, maxLines: 1, softWrap: false),
                  actions: [
                    // 0.1.70：一键测速／自动选择改小，与搜索图标
                    // 同一行（按钮在图标左边）；原来按钮行占的栏底
                    // 高度还给节点列表。0.1.78：按钮区限宽＋等比
                    // 缩放，给标题留保底宽度——英文按钮宽、测速中
                    // 文案变长时标题不许被挤没（用户真机报）。
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: math.max(
                          0,
                          MediaQuery.sizeOf(context).width - 148,
                        ),
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: topButtons,
                      ),
                    ),
                    const SizedBox(width: 2),
                    searchIconButton,
                  ],
                  // 栏底只剩展开时的搜索框（88）；收起时无栏底，
                  // 列表直接顶到工具栏下。
                  bottom: _searchExpanded
                      ? PreferredSize(
                          preferredSize: const Size.fromHeight(
                            _nodesSearchBottomHeight,
                          ),
                          child: searchField,
                        )
                      : null,
                ),
                for (final hint in hintWidgets) SliverToBoxAdapter(child: hint),
                const SliverToBoxAdapter(
                  child: SizedBox(height: AppTokens.spacingXs),
                ),
                ..._buildBodySlivers(
                  structure.status,
                  structure.error,
                  nodes,
                  structure.failed,
                ),
              ],
            ),
          ),
          if (loaded) _buildBottomRow(nodes, structure.updated),
        ],
      ),
    );
  }

  /// 搜索展开／收起（0.1.69）：默认收起、页面整洁；点右上角搜索图标
  /// 展开，输入框出现并获得焦点，输入即过滤（与原来同一套 _query）；
  /// 再点图标收起时清空搜索条件（控制器＋_query）、失焦，恢复完整列表。
  void _toggleSearch() {
    if (_searchExpanded) {
      _searchController.clear();
      _searchFocusNode.unfocus();
      setState(() {
        _searchExpanded = false;
        _query = '';
      });
    } else {
      setState(() => _searchExpanded = true);
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _searchFocusNode.requestFocus(),
      );
    }
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// 只在该组里自动选择（组头“自动选择”入口，0.1.49）：只测该组、
  /// 只在该组里挑延迟最低的；测速中该组头按钮变“选择中…”、
  /// 其他测速入口禁用。失败/取消的原因用 SnackBar 提示
  /// （见 [_afterAutoSelect]）。
  Future<void> _autoSelectGroup(String groupKey) async {
    final state = ref.read(nodesProvider);
    if (state.testingSpeed || state.testingSingleNodeKey != null) return;
    final ok = await ref
        .read(nodesProvider.notifier)
        .autoSelect(groupKey: groupKey);
    if (!mounted) return;
    _afterAutoSelect(ok);
  }

  /// 自动选择之后（顶部与组头“自动选择”共用）：
  /// 选上了就显示原因，没选上（失败/取消）也把原因或错误弹出来。
  void _afterAutoSelect(bool ok) {
    final state = ref.read(nodesProvider);
    final reason = state.selectionReason;
    if (reason != null) _showSnack(reason);
    if (!ok) {
      final error = state.speedTestError;
      if (error != null) _showSnack(error);
    }
  }

  /// 只测一订阅组（组头“测速”入口，见 [_GroupHeader]）：只测该组
  /// 内的节点，其他组不动；测速中该组头按钮变“测速中…”、其他测速
  /// 入口按一键测速的规则禁用（照抄首页节点弹窗 `_testGroup` 的做法）。
  /// 失败原因用 SnackBar 提示（整轮没跑起来才提示，单节点失败只标该行）。
  Future<void> _testGroup(String groupKey, List<Node> groupNodes) async {
    final state = ref.read(nodesProvider);
    if (state.testingSpeed || state.testingSingleNodeKey != null) return;
    final ok = await ref
        .read(nodesProvider.notifier)
        .testGroupSpeeds(groupKey, groupNodes);
    if (!ok && mounted) {
      final error = ref.read(nodesProvider).speedTestError;
      if (error != null) _showSnack(error);
    }
  }

  /// 组头“测速”长按＝只重测这一组（0.1.53“全部重测”的组内版）：
  /// 现拨这一组的全部节点，不读组扫测 history；点一下仍是复用
  /// 组扫测的快路。入口文案在节点页横幅的 modes 里写明。
  Future<void> _retestGroup(String groupKey, List<Node> groupNodes) async {
    final state = ref.read(nodesProvider);
    if (state.testingSpeed || state.testingSingleNodeKey != null) return;
    final ok = await ref
        .read(nodesProvider.notifier)
        .testGroupSpeeds(groupKey, groupNodes, forceRetest: true);
    if (!ok && mounted) {
      final error = ref.read(nodesProvider).speedTestError;
      if (error != null) _showSnack(error);
    }
  }

  /// 正在更新的订阅组（分组键，见 [_subscriptionGroupKey]）：
  /// 只记在页面 State 里，更新完就清掉。
  final Set<String> _refreshingGroups = {};

  /// 底行全量刷新是否由本页触发（0.1.102）：与
  /// [NodesState.refreshing] 一起驱动按钮文案/禁用，点下立刻有反馈。
  bool _refreshingAll = false;

  Future<void> _refreshAll() async {
    if (_refreshingAll) return;
    setState(() => _refreshingAll = true);
    try {
      await ref.read(nodesProvider.notifier).refresh();
      if (!mounted) return;
      final state = ref.read(nodesProvider);
      final hasError =
          state.errorMessage != null ||
          state.subscriptionSummaries.any(
            (summary) => summary.enabled && summary.errorMessage != null,
          );
      _showSnack(hasError ? tr('刷新失败，原因见列表') : tr('刷新完成'));
    } catch (_) {
      if (mounted) _showSnack(tr('刷新失败，原因见列表'));
    } finally {
      if (mounted) setState(() => _refreshingAll = false);
    }
  }

  /// 只刷一订阅组（组头“更新”入口，见 [_GroupHeader]）：只重拉该组
  /// 对应的那一条订阅（[NodesNotifier.refreshSubscription]，其余用缓存
  /// 重建），成功后节点列表自动更新、底部“上次更新”跟着变；
  /// 失败弹 SnackBar（复用订阅管理页单个刷新的提示写法）。
  Future<void> _refreshGroup(String groupKey, String title) async {
    if (_refreshingGroups.contains(groupKey)) return;
    setState(() => _refreshingGroups.add(groupKey));
    final ok = await ref
        .read(nodesProvider.notifier)
        .refreshSubscription(groupKey);
    if (!mounted) return;
    setState(() => _refreshingGroups.remove(groupKey));
    if (!ok) _showSnack(trf('「{0}」刷新失败，原因见列表', [title]));
  }

  /// 测速口径提示文案（0.1.31）：两种口径——开关开着（或 Windows
  /// 测量核心）走核心的真实端到端拨测（代理延迟）；开关关着时
  /// 移动端走直连拨测（直连延迟，仅供参考）。
  /// 没测过时讲清这一点；测过后写明上次几点测的、是什么口径，
  /// 失败的按原因分开数。直连那句要讲清“开开关后再测为代理延迟”，
  /// 别让用户把直连数当成代理延迟用。
  /// 0.1.53：复用的组扫测结果写明几个、最老多久前测的（口径是
  /// http，比现拨低约一个往返）；回落直连测的写明“核心未启动，
  /// 本次为直连测量”。
  String _speedHint(
    List<Node> nodes,
    DateTime? testedAt,
    LatencyKind? speedKind, {
    required bool directFallback,
  }) {
    // ignore: lines_longer_than_80_chars
    final modes = tr('测速走核心的真实端到端拨测（代理延迟）；开关关着时 Windows 起测量核心、移动端走直连拨测（直连延迟，仅供参考），拨不通的节点显示失败。长按“一键测速”可全部重测（现拨全部节点，不读组扫测结果）。',
    );
    if (testedAt == null) return modes;
    final kind = speedKind ?? LatencyKind.proxy;
    var text = kind == LatencyKind.direct
        ? directFallback
              ? trf('上次测速 {0} · 直连延迟（核心未启动，本次为直连测量，仅供参考；开开关、等核心启动后再测为代理延迟）。', [
                  _formatTime(testedAt),
                ])
              : trf('上次测速 {0} · 直连延迟（开关未开时直连 TCP 握手量的，仅供参考；开开关后再测为代理延迟）。', [
                  _formatTime(testedAt),
                ])
        : trf('上次测速 {0} · 代理延迟（走核心的真实端到端拨测）。', [_formatTime(testedAt)]);
    // 0.1.53：复用的组扫测结果要写明——几个是组扫测的、最老是
    // 多久前测的（口径 http，比现拨的 https 低约一个往返）。
    final reused = nodes
        .where((n) => n.latencyFromGroupHistory && n.latencyMs != null)
        .toList();
    if (reused.isNotEmpty) {
      DateTime? oldest;
      for (final node in reused) {
        final at = node.latencyAt;
        if (at != null && (oldest == null || at.isBefore(oldest))) {
          oldest = at;
        }
      }
      text += trf('其中 {0} 个为核心后台组扫测结果（最老 {1}测的，口径是 http，比现拨低约一个往返）。', [
        reused.length,
        _staleAgoText(oldest),
      ]);
    }
    final failed = nodes.where((n) => n.latencyFailed).toList();
    if (failed.isNotEmpty) {
      final byReason = <String, int>{};
      for (final node in failed) {
        final reason = node.latencyFailureReason ?? tr('测速失败');
        byReason[reason] = (byReason[reason] ?? 0) + 1;
      }
      final parts = byReason.entries
          .map((e) => trf('{0} 个{1}', [e.value, e.key]))
          .join('、');
      text += trf('失败 {0} 个（{1}）。', [failed.length, parts]);
    }
    return text;
  }

  /// 粘贴框提交：订阅链接、单条节点链接、订阅正文都走 [handleContent]
  /// 分流——主订阅链接进主订阅绑定，其它订阅链接往多订阅列表里
  /// 加一个（不顶掉旧的），节点链接加为单节点。
  /// 默认读未绑定态的框；失败态传它自己的框。
  Future<void> _submitPastedLink([TextEditingController? controller]) async {
    final field = controller ?? _linkController;
    final link = field.text.trim();
    if (link.isEmpty) {
      _showSnack(tr('先粘贴订阅链接或节点链接'));
      return;
    }
    final result = await handleContent(ref, link);
    if (!mounted) return;
    if (result.error != null) {
      _showSnack(result.error!);
    } else {
      field.clear();
      _showSnack(result.message ?? tr('已添加'));
    }
  }

  /// “粘贴”按钮：读剪贴板填进 [controller]（去首尾空白），填上就
  /// 给输入框焦点，方便接着改；剪贴板是空的就提示一句，不动输入框。
  /// 长按菜单本身没被遮挡（框上没有 IgnorePointer 之类），这个按钮
  /// 是给长按菜单不好点、或用户不知道能长按时准备的明路。
  Future<void> _pasteInto(
    TextEditingController controller,
    FocusNode focusNode,
  ) async {
    final pasted = await pasteClipboardInto(controller);
    if (!mounted) return;
    if (pasted) {
      focusNode.requestFocus();
    } else {
      _showSnack(tr('剪贴板是空的，先复制链接再粘贴'));
    }
  }

  /// 打开扫码页：扫到的内容走 [handleContent] 分流（单节点/订阅/正文），
  /// 合法就直接加上，不合法就提示。
  Future<void> _openScan() async {
    final scanned = await Navigator.push<String>(
      context,
      appPageRoute(context, (_) => const ScanPage()),
    );
    if (scanned == null || scanned.trim().isEmpty || !mounted) return;
    final result = await handleContent(ref, scanned);
    if (!mounted) return;
    _showSnack(result.error ?? result.message ?? tr('已添加'));
  }

  /// 添加单个节点：粘贴一条节点链接，或点扫码扫节点/订阅二维码。
  /// 粘贴/扫码的内容都走 [handleContent] 分流，不用用户自己分清。
  Future<void> _showAddNodeDialog() async {
    final controller = TextEditingController();
    String? error;
    await showAppDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          Future<void> submit(String raw) async {
            if (raw.trim().isEmpty) return;
            final result = await handleContent(ref, raw);
            if (!dialogContext.mounted) return;
            if (result.error != null) {
              setDialogState(() => error = result.error);
              return;
            }
            Navigator.pop(dialogContext);
            if (mounted) _showSnack(result.message ?? tr('已添加'));
          }

          return AlertDialog(
            title: Text(tr('添加节点')),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextField(
                        controller: controller,
                        decoration: InputDecoration(
                          hintText: tr('粘贴一条节点链接，如 vless://…'),
                          border: OutlineInputBorder(),
                        ),
                        keyboardType: TextInputType.url,
                        textInputAction: TextInputAction.done,
                        onSubmitted: submit,
                        maxLines: 3,
                        minLines: 1,
                        autofocus: true,
                      ),
                    ),
                    SizedBox(width: AppTokens.spacingSm),
                    OutlinedButton(
                      onPressed: () async {
                        final pasted = await pasteClipboardInto(controller);
                        if (!pasted) {
                          setDialogState(() => error = tr('剪贴板是空的，先复制链接再粘贴'));
                        }
                      },
                      child: Text(tr('粘贴')),
                    ),
                  ],
                ),
                if (error != null) ...[
                  SizedBox(height: AppTokens.spacingXs),
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
            actions: [
              if (scanSupported)
                TextButton.icon(
                  onPressed: () async {
                    Navigator.pop(dialogContext);
                    await _openScan();
                  },
                  icon: AppIcon(icon: AppIcons.scan, size: AppIconSize.sm),
                  label: Text(tr('扫码')),
                ),
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(tr('取消')),
              ),
              FilledButton(
                onPressed: () => submit(controller.text),
                child: Text(tr('添加')),
              ),
            ],
          );
        },
      ),
    );
    controller.dispose();
  }

  void _openSubscriptions() {
    Navigator.push(
      context,
      appPageRoute(context, (_) => const SubscriptionsPage()),
    );
  }

  Widget _buildBody(
    NodesStatus status,
    String? errorMessage,
    List<Node> nodes,
    int failedCount,
    DateTime? lastUpdated,
    String structureKeys,
  ) {
    return switch (status) {
      NodesStatus.initial => _buildBindForm(),
      NodesStatus.loading => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: AppTokens.spacingSm),
            Text(tr('正在拉取订阅…')),
          ],
        ),
      ),
      NodesStatus.error => _buildError(errorMessage, nodes.isEmpty),
      NodesStatus.loaded => _buildList(
        nodes,
        failedCount,
        lastUpdated,
        structureKeys,
      ),
    };
  }

  /// 窄屏 pinned 栏底（搜索框＋按钮行）的固定高度（dp）：
  /// 搜索 Padding(16)＋TextField(56)＋16＋按钮行(48)＝136。
  /// 实测值（白天主题、文字缩放 1.0；见 nodes_page_test 布局测试，
  /// 栏底实测高度与本常量不一致时测试即红）。
  /// 搜索展开时栏底高度（0.1.70）：只剩搜索框 88（16＋56＋16）；
  /// 一键测速／自动选择已改小进工具栏同一行，收起时无栏底。
  static const double _nodesSearchBottomHeight = 88.0;

  /// 窄屏的 body sliver（与 [_buildBody] 同状态、sliver 版）：
  /// 未绑定／失败态的内容包进 SliverToBoxAdapter（外层 CustomScrollView
  /// 本来就能滚）；加载态用 SliverFillRemaining 居中；loaded 态
  /// 直接出分组 sliver（解析失败横幅在最前）。
  /// 底行不在这里——它只在 loaded 态固定在 CustomScrollView 下面
  ///（见 build 的 narrow 分支，[_buildBottomRow]）。
  List<Widget> _buildBodySlivers(
    NodesStatus status,
    String? errorMessage,
    List<Node> nodes,
    int failedCount,
  ) {
    final filtered = _filter(nodes);
    return switch (status) {
      NodesStatus.initial => [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.all(AppTokens.spacingMd),
            child: Column(children: _bindFormChildren()),
          ),
        ),
      ],
      NodesStatus.loading => [
        SliverFillRemaining(
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(),
                SizedBox(height: AppTokens.spacingSm),
                Text(tr('正在拉取订阅…')),
              ],
            ),
          ),
        ),
      ],
      NodesStatus.error => [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.all(AppTokens.spacingMd),
            child: Column(
              children: _errorChildren(errorMessage, nodes.isEmpty),
            ),
          ),
        ),
      ],
      NodesStatus.loaded => [
        if (failedCount > 0)
          SliverToBoxAdapter(child: _buildFailedBanner(failedCount)),
        if (filtered.isEmpty)
          SliverFillRemaining(child: Center(child: Text(tr('没有符合条件的节点'))))
        else
          ..._buildSubscriptionSlivers(filtered),
      ],
    };
  }

  /// 解析失败提示条（宽窄两路共用）。
  Widget _buildFailedBanner(int failedCount) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(
        horizontal: AppTokens.spacingMd,
        vertical: AppTokens.spacingXs,
      ),
      // 解析失败提示条：错误色浅底，文字走错误色。
      color: colorScheme.error.withValues(alpha: 0.08),
      child: Text(
        trf('解析失败 {0} 个节点（已跳过，其余节点正常）', [failedCount]),
        style: TextStyle(color: colorScheme.error),
      ),
    );
  }

  /// 底行：共 N 个节点＋刷新／添加节点／管理订阅（宽窄两路共用；
  /// 窄屏时固定在 CustomScrollView 下面，只在 loaded 态出现）。
  Widget _buildBottomRow(List<Node> nodes, DateTime? lastUpdated) {
    // 0.1.78：英文按钮文案缩短（Add/Manage），摘要一行省略号
    // 保护——英文按钮太宽时摘要曾被挤成一词一行撑高整行
    // （用户真机报）；保持一行，不改两行（用户拍板）。
    final compactStyle = TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      minimumSize: const Size(0, 36),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: AppTokens.spacingMd,
        vertical: AppTokens.spacingXs,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              trf('共 {0} 个节点{1}', [
                nodes.length,
                lastUpdated != null
                    ? trf(' · 上次更新 {0}', [_formatTime(lastUpdated)])
                    : '',
              ]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: appThemeTokensOf(context).secondaryText,
              ),
            ),
          ),
          Builder(
            builder: (context) {
              final refreshing =
                  _refreshingAll ||
                  ref.watch(nodesProvider.select((s) => s.refreshing));
              return TextButton(
                style: compactStyle,
                onPressed: refreshing ? null : _refreshAll,
                child: Text(
                  refreshing ? tr('刷新中…') : tr('刷新'),
                  maxLines: 1,
                  softWrap: false,
                ),
              );
            },
          ),
          TextButton(
            style: compactStyle,
            onPressed: _showAddNodeDialog,
            child: Text(
              appLocale == AppLocale.en ? 'Add' : tr('添加节点'),
              maxLines: 1,
              softWrap: false,
            ),
          ),
          TextButton(
            style: compactStyle,
            onPressed: _openSubscriptions,
            child: Text(
              appLocale == AppLocale.en ? 'Manage' : tr('管理订阅'),
              maxLines: 1,
              softWrap: false,
            ),
          ),
        ],
      ),
    );
  }

  /// 未绑定：粘贴订阅链接或单条节点链接的入口（主订阅链接进主订阅
  /// 绑定，其它订阅链接往多订阅列表里加，节点链接加为单节点，
  /// 见 [_submitPastedLink]）。
  /// 链接只拆成地址与令牌分开存，令牌进系统密钥库。
  Widget _buildBindForm() {
    return ListView(
      padding: const EdgeInsets.all(AppTokens.spacingMd),
      children: _bindFormChildren(),
    );
  }

  /// 未绑定表单的内容（宽窄两路共用；窄屏时进 SliverToBoxAdapter）。
  List<Widget> _bindFormChildren() {
    return [
      Text(
        tr('绑定订阅后这里会列出节点'),
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 16),
      ),
      SizedBox(height: AppTokens.spacingMd),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: TextField(
              controller: _linkController,
              focusNode: _linkFocusNode,
              decoration: InputDecoration(
                hintText: tr('粘贴订阅链接或单条节点链接'),
                border: OutlineInputBorder(),
              ),
              // 链接是 URL：键盘给 URL 布局；点“粘贴”按钮直接读剪贴板
              // 填入（去首尾空白），不用只靠长按菜单。
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submitPastedLink(),
              maxLines: 3,
              minLines: 1,
            ),
          ),
          SizedBox(width: AppTokens.spacingSm),
          OutlinedButton(
            onPressed: () => _pasteInto(_linkController, _linkFocusNode),
            child: Text(tr('粘贴')),
          ),
        ],
      ),
      SizedBox(height: AppTokens.spacingSm),
      FilledButton(onPressed: _submitPastedLink, child: Text(tr('添加'))),
      SizedBox(height: AppTokens.spacingXs),
      if (scanSupported) ...[
        OutlinedButton.icon(
          onPressed: _openScan,
          icon: AppIcon(icon: AppIcons.scan),
          label: Text(tr('扫码添加')),
        ),
        SizedBox(height: AppTokens.spacingXs),
      ],
      OutlinedButton.icon(
        onPressed: _openSubscriptions,
        icon: AppIcon(icon: AppIcons.layers),
        label: Text(tr('管理订阅')),
      ),
      SizedBox(height: AppTokens.spacingXs),
      Text(
        tr('链接只存本机，令牌进系统密钥库，不会明文保存。'),
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 12,
          color: appThemeTokensOf(context).secondaryText,
        ),
      ),
    ];
  }

  Widget _buildError(String? errorMessage, bool noNodes) {
    return ListView(
      padding: const EdgeInsets.all(AppTokens.spacingMd),
      children: _errorChildren(errorMessage, noNodes),
    );
  }

  /// 失败态的内容（宽窄两路共用；窄屏时进 SliverToBoxAdapter）。
  List<Widget> _errorChildren(String? errorMessage, bool noNodes) {
    return [
      Text(
        errorMessage ?? tr('拉取失败'),
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 16),
      ),
      SizedBox(height: AppTokens.spacingMd),
      FilledButton(
        onPressed: _refreshingAll ? null : _refreshAll,
        child: Text(_refreshingAll ? tr('刷新中…') : tr('重新拉取')),
      ),
      SizedBox(height: AppTokens.spacingXs),
      OutlinedButton.icon(
        onPressed: _openSubscriptions,
        icon: AppIcon(icon: AppIcons.layers),
        label: Text(tr('管理订阅')),
      ),
      // 绑定失败也可能落到这里：留粘贴入口，不用回退到别的页。
      if (noNodes) ...[
        SizedBox(height: AppTokens.spacingMd + AppTokens.spacingXs),
        Text(tr('或重新粘贴订阅链接：'), textAlign: TextAlign.center),
        SizedBox(height: AppTokens.spacingXs),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                controller: _errorLinkController,
                focusNode: _errorLinkFocusNode,
                decoration: InputDecoration(
                  hintText: tr('粘贴订阅链接或单条节点链接'),
                  border: OutlineInputBorder(),
                ),
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submitPastedLink(_errorLinkController),
                maxLines: 3,
                minLines: 1,
              ),
            ),
            SizedBox(width: AppTokens.spacingSm),
            OutlinedButton(
              onPressed: () =>
                  _pasteInto(_errorLinkController, _errorLinkFocusNode),
              child: Text(tr('粘贴')),
            ),
          ],
        ),
        SizedBox(height: AppTokens.spacingSm),
        FilledButton(
          onPressed: () => _submitPastedLink(_errorLinkController),
          child: Text(tr('添加')),
        ),
      ],
    ];
  }

  Widget _buildList(
    List<Node> nodes,
    int failedCount,
    DateTime? lastUpdated,
    String structureKeys,
  ) {
    final filtered = _filter(nodes);
    return Column(
      children: [
        if (failedCount > 0) _buildFailedBanner(failedCount),
        Expanded(
          child: filtered.isEmpty
              ? Center(child: Text(tr('没有符合条件的节点')))
              : CustomScrollView(
                  // 列表缓存区 250px（0.1.95 收紧，见 AppTokens
                  // .listCacheExtent）；结构签名作 key，
                  // 节点集合变化时列表整体重建。
                  key: ValueKey(structureKeys),
                  scrollCacheExtent: ScrollCacheExtent.pixels(
                    AppTokens.listCacheExtent,
                  ),
                  slivers: _buildSubscriptionSlivers(filtered),
                ),
        ),
        _buildBottomRow(nodes, lastUpdated),
      ],
    );
  }

  /// 按订阅分组的 sliver：每个订阅一组，组内节点保持原顺序
  /// （不重排——选中节点也不置顶，只变选中态）。
  /// 组头一直可见，点组头展开/收起；默认全部折叠（见 [_expandedGroups]）。
  /// 折叠时整组节点 sliver 不渲染。
  /// 组头右侧有个“测速”小按钮（见 [_GroupHeader]）：只测该组。
  /// 分组顺序按订阅在列表里首次出现的顺序；直连/中转（A/B 后缀）
  /// 不再单独成组，只是节点名的后缀区分。
  List<Widget> _buildSubscriptionSlivers(List<Node> nodes) {
    final groups = <String, List<Node>>{};
    final order = <String>[];
    for (final node in nodes) {
      final key = _subscriptionGroupKey(node);
      if (!groups.containsKey(key)) {
        groups[key] = [];
        order.add(key);
      }
      groups[key]!.add(node);
      // 记下该订阅的显示名（订阅名优先，见 [_subscriptionGroupTitle]）：
      // 同一订阅的节点订阅名一致，取第一个非空的即可。
      final name = node.subscriptionName?.trim();
      if (name != null && name.isNotEmpty) {
        _groupNames[key] = name;
      } else {
        _groupNames.putIfAbsent(key, () => null);
      }
    }
    // 收藏组置顶（0.1.93）：在当前（搜索过滤后）列表里按
    // 收藏记录匹配，顺序按收藏先后；没有收藏命中就不显示
    // 收藏组。原订阅分组顺序与折叠口径一字不动，收藏节点
    // 在原组保留原位带星标。
    final favorites = matchFavoriteNodes(ref.read(favoritesProvider), nodes);
    return [
      if (favorites.isNotEmpty)
        ..._buildGroupSlivers(
          NodesNotifier.favoritesGroupKey,
          favorites,
          titleOverride: tr('收藏'),
        ),
      for (final key in order) ..._buildGroupSlivers(key, groups[key]!),
    ];
  }

  /// 分组键：与 [NodesNotifier.subscriptionGroupKey] 同一个定义
  /// （订阅 id 优先，同名不同订阅不混组；id 没有时用订阅名；
  /// 两者都没有时归到同一组），只在这里转调一次，免得两处各写
  /// 一份、以后改了一处漏一处。
  String _subscriptionGroupKey(Node node) =>
      NodesNotifier.subscriptionGroupKey(node);

  /// 组头标题：订阅名优先，没有订阅名时回落订阅 id；
  /// 单节点那组自带订阅名“手动添加”（单节点存储里写死的显示名），
  /// 所以直接显示“手动添加”；两者都没有时显示“未分组”。
  ///
  /// 注意：分组键是订阅 id（见 [_subscriptionGroupKey]），标题是
  /// 订阅名——同名不同订阅分属两组，组头标题会相同，这是按订阅
  /// 分组的正常结果（id 不同、名字可以相同）。
  String _subscriptionGroupTitle(String groupKey) {
    if (groupKey.isEmpty) return tr('未分组');
    // 标题要取订阅名而不是 id：先从组内节点里找订阅名，
    // 找不到（只有 id）时回落 id 本身。
    final name = _groupNames[groupKey];
    if (name != null && name.isNotEmpty) {
      // 系统默认名走翻译（0.1.78）：主订阅默认名英文显示
      // Main subscription、手动添加组 Added manually；
      // 用户改过的名字原样显示。
      return subscriptionDisplayName(
        name,
        isPrimary: groupKey == SubscriptionEntry.primaryId,
      );
    }
    return groupKey;
  }

  /// 分组键→订阅名（[_buildSubscriptionSlivers] 分组时顺手记下，
  /// 供 [_subscriptionGroupTitle] 取标题用）。
  final Map<String, String?> _groupNames = {};

  List<Widget> _buildGroupSlivers(
    String groupKey,
    List<Node> nodes, {
    String? titleOverride,
  }) {
    if (nodes.isEmpty) return [];
    final title = titleOverride ?? _subscriptionGroupTitle(groupKey);
    // 展开态按分组键记（不是按标题：同名不同订阅的键不同，
    // 各自独立折叠/展开）。
    final expanded = _expandedGroups.contains(groupKey);
    // 只有订阅组才有“更新”按钮（见 [_GroupHeader]）：手动单节点组
    // （订阅 id 是 `single_nodes`）和未分组组没有可刷新的订阅。
    final firstSubId = nodes.first.subscriptionId?.trim();
    final refreshable =
        groupKey != NodesNotifier.favoritesGroupKey &&
        firstSubId != null &&
        firstSubId.isNotEmpty &&
        firstSubId != SingleNodeStore.singleNodesId;
    return [
      SliverToBoxAdapter(
        child: _GroupHeader(
          groupKey: groupKey,
          title: title,
          count: nodes.length,
          expanded: expanded,
          onTap: () => setState(() {
            if (expanded) {
              _expandedGroups.remove(groupKey);
            } else {
              _expandedGroups.add(groupKey);
            }
          }),
          onTestGroup: () => _testGroup(groupKey, nodes),
          onRetestGroup: () => _retestGroup(groupKey, nodes),
          onAutoSelectGroup: () => _autoSelectGroup(groupKey),
          refreshable: refreshable,
          refreshing: _refreshingGroups.contains(groupKey),
          onRefreshGroup: () => _refreshGroup(groupKey, title),
        ),
      ),
      if (expanded)
        SliverFixedExtentList(
          // 行高固定 64（见 AppTokens.nodeRowHeight），滚动按行复用。
          itemExtent: AppTokens.nodeRowHeight,
          delegate: SliverChildBuilderDelegate((context, index) {
            final node = nodes[index];
            return _StaggeredFadeInRow(
              key: ValueKey(node.dedupKey),
              // 首次入场逐项间隔 80ms，只做前 12 行（约一屏）；
              // 12 行之后延时为零、直接显示（0.1.95：原来序号
              // ×80ms 不封顶，深处行滚动到时还要等几秒才显形，
              // 就是“点开全部有加载过程”的主因）。行按 key
              // 复用，刷新时没变过的行不重播。
              delay: index < 12 ? AppMotion.stagger * index : Duration.zero,
              // 减弱动态时不做入场动画、也不建延迟定时器
              //（initState 里读不到 MediaQuery，定时器由父级开关）。
              animate: !AppMotion.animationsDisabled(context),
              child: _NodeRow(node: node),
            );
          }, childCount: nodes.length),
        ),
    ];
  }

  List<Node> _filter(List<Node> nodes) {
    if (_query.isEmpty) return nodes;
    final q = _query.toLowerCase();
    return nodes.where((n) => n.name.toLowerCase().contains(q)).toList();
  }

  String _formatTime(DateTime time) {
    final h = time.hour.toString().padLeft(2, '0');
    final m = time.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }
}

/// 订阅分组的组头：点一下展开/收起该组（箭头跟着转）。
/// 标题是订阅名＋节点数（`$title（$count）`，与原来内联组头同一文案）。
/// 右侧有个“测速”小按钮：只测该组内的节点（0.1.15，照抄首页节点
/// 弹窗组头的做法）；测速中变“测速中…”、其他测速入口禁用时它也
/// 禁用；点它不触发展开/收起（按钮自己吃掉点击）。
/// “测速”右边还有个“自动选择”小按钮（0.1.49）：只测该组、
/// 只在该组里挑延迟最低的；进行中变“选择中…”、其他测速入口
/// 禁用时它也禁用；点它同样不触发展开/收起。
/// “测速”左边还有个“更新”小按钮（0.1.23，只订阅组有）：只重拉该组
/// 对应的那一条订阅；更新中变“更新中…”、该组测速按钮禁用，测速中时
/// 更新按钮也禁用；点它同样不触发展开/收起。
/// 测速态自己 select（只读 testingGroupKey／testingSpeed／
/// testingSingleNodeKey／autoSelecting 四个字段）：一键测速与组测速
/// 进行中时 testingSpeed 为真，组头按钮禁用；正在测这一组时
/// testingGroupKey 是本组 key，按钮变“测速中…”；正在这组里自动
/// 选择时 autoSelecting 为真，自动选择按钮变“选择中…”；
/// 不经过整页重建（见文件头注释）。
/// 更新态不经过 provider：正在更新的组记在页面 State 里（见
/// [_NodesPageState._refreshingGroups]），经构造参数传进来。
class _GroupHeader extends ConsumerWidget {
  const _GroupHeader({
    required this.groupKey,
    required this.title,
    required this.count,
    required this.expanded,
    required this.onTap,
    required this.onTestGroup,
    required this.onRetestGroup,
    required this.onAutoSelectGroup,
    required this.refreshable,
    required this.refreshing,
    required this.onRefreshGroup,
  });

  final String groupKey;
  final String title;
  final int count;
  final bool expanded;
  final VoidCallback onTap;

  /// 点“测速”只测这一组。
  final VoidCallback onTestGroup;

  /// 长按“测速”只重测这一组（0.1.53）：现拨该组全部节点，不读
  /// 组扫测 history。
  final VoidCallback onRetestGroup;

  /// 点“自动选择”只在这一组里挑最快的。
  final VoidCallback onAutoSelectGroup;

  /// 该组有没有可刷新的订阅（订阅组才有；手动单节点组与未分组组没有）。
  final bool refreshable;

  /// 正在刷新这一组（按钮变“更新中…”、该组测速按钮禁用）。
  final bool refreshing;

  /// 点“更新”只刷这一组对应的订阅。
  final VoidCallback onRefreshGroup;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final testing = ref.watch(
      nodesProvider.select(
        (s) => (
          groupKey: s.testingGroupKey,
          speed: s.testingSpeed,
          singleKey: s.testingSingleNodeKey,
          autoSelecting: s.autoSelecting,
        ),
      ),
    );
    // 正在测这一组（按钮变“测速中…”）。
    final testingGroup = testing.groupKey == groupKey;
    // 正在这组里自动选择（自动选择按钮变“选择中…”）。
    final autoSelectingGroup = testingGroup && testing.autoSelecting;
    // 任何一轮测速进行中（按钮禁用）。
    final testingAny =
        testing.speed || testing.singleKey != null || testing.groupKey != null;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppTokens.spacingMd,
          AppTokens.spacingSm,
          AppTokens.spacingMd,
          4,
        ),
        child: Row(
          children: [
            // 折叠时箭头朝右，展开时朝下（chevronRight 转 90°）。
            Transform.rotate(
              angle: expanded ? math.pi / 2 : 0,
              child: AppIcon(icon: AppIcons.chevronRight, size: AppIconSize.sm),
            ),
            SizedBox(width: 4),
            Expanded(
              child: Text(
                '$title（$count）',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            // 0.1.78：英文组头按钮宽，限宽等比缩放，标题不被挤没、
            // 整行不溢出（与顶栏同一口径）。
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.sizeOf(context).width * 0.66,
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (refreshable)
                      TextButton(
                        onPressed: (refreshing || testingAny)
                            ? null
                            : onRefreshGroup,
                        style: TextButton.styleFrom(
                          padding: EdgeInsets.symmetric(horizontal: 8),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AppIcon(
                              icon: AppIcons.refresh,
                              size: AppIconSize.sm,
                            ),
                            SizedBox(width: 4),
                            Text(refreshing ? tr('更新中…') : tr('更新')),
                          ],
                        ),
                      ),
                    TextButton(
                      onPressed: (testingAny || refreshing)
                          ? null
                          : onTestGroup,
                      onLongPress: (testingAny || refreshing)
                          ? null
                          : onRetestGroup,
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.symmetric(horizontal: 8),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text(testingGroup ? tr('测速中…') : tr('测速')),
                    ),
                    TextButton(
                      onPressed: (testingAny || refreshing)
                          ? null
                          : onAutoSelectGroup,
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.symmetric(horizontal: 8),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text(autoSelectingGroup ? tr('选择中…') : tr('自动选择')),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 点协议圆圈弹节点详情弹窗（0.1.48）：只看被点节点的详情
/// （全名＋地址/端口/出口 IP），不选中、不切节点、不碰 selector。
Future<void> _showNodeInfo(BuildContext context, Node node) {
  return showAppDialog<void>(
    context: context,
    builder: (context) => NodeInfoDialog(node: node),
  );
}

/// 节点行：毛玻璃卡片＋协议简称圆圈＋名称＋延迟＋铅笔详情按钮。
///
/// 圆圈里是协议简称（最多 3 个字符，见 [NodeProtocolLabel.shortLabel]，
/// 放得进 44px 圆圈、不折行、不溢出）；协议全名只在详情页里显示。
/// 国旗显示已去掉（用户 2026-11-25 定：不做国旗显示）。
/// 节点来源（是哪个订阅来的）不在行里显示，只在订阅列表与详情页保留。
/// 卡片上不显示地址与端口（行太挤、地址行会被裁掉一半）：
/// 地址、端口、协议等都在详情页里看、改。
///
/// 选中态不只靠文字变色：边框高亮＋背景加深，不再写“使用中”角标，
/// 切换时 [AnimatedContainer] 250ms 平滑过渡；点一行有 InkWell
/// 按压反馈（splash）。
/// 圆圈往左靠、名称留足空间：卡片横向内边距 8、圆圈与名称间距 8，
/// 名称单行硬截断（maxLines: 1＋clip，截断到哪就是哪，不加省略号
/// ——省略号本身也占空间；完整名字在长按菜单的标题栏里看）。
///
/// 长按（安卓）／右键（Windows）出菜单（0.1.61）：编辑／测速／
/// 删除／复制链接。长按与右键只唤起菜单、绝不选中节点——只有单击
/// 才是选择（见 [_showNodeMenu] 的注释与 nodes_page_test 的锁死
/// 用例：长按过程中不触发选择，松开后只出菜单、选中态不变）。
/// 行尾原来那个铅笔图标已去掉（0.1.61），省出来的空间给名字；
/// 编辑走菜单里的“编辑”，进的还是详情页。
///
/// 易变数据（延迟/失败/选中/单测状态）用 select 读：只重建这一行，
/// 不重建整表。行高固定 64（SliverFixedExtentList 的 itemExtent）：
/// 卡片上下边距 4＋内边距 6＋协议圆圈 44＝64。
class _NodeRow extends ConsumerWidget {
  const _NodeRow({required this.node});

  /// 展示用快照（名字/地址/协议/来源）；延迟等易变数据不从它读，
  /// 用下面的 select 读最新值。
  final Node node;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final live = ref.watch(
      nodesProvider.select((s) {
        // 同 dedupKey 的节点可能有多个（名字不同、其余全同，如测试桩）：
        // 同 key 里优先取同名的那条，取不到再取第一条。
        final sameKey = s.nodes.where((n) => n.dedupKey == node.dedupKey);
        final current =
            sameKey.where((n) => n.name == node.name).firstOrNull ??
            sameKey.firstOrNull;
        if (current == null) return null;
        return (
          latencyMs: current.latencyMs,
          latencyKind: current.latencyKind,
          failed: current.latencyFailed,
          failureReason: current.latencyFailureReason,
          latencyAt: current.latencyAt,
          latencyFromGroupHistory: current.latencyFromGroupHistory,
          selected: s.isSelectedNode(current),
          testingThis: s.testingSingleNodeKey == current.dedupKey,
          testingAll: s.testingSpeed,
        );
      }),
    );
    final latencyMs = live?.latencyMs ?? node.latencyMs;
    final latencyKind = live?.latencyKind ?? node.latencyKind;
    final failed = live?.failed ?? node.latencyFailed;
    final failureReason = live?.failureReason ?? node.latencyFailureReason;
    final latencyAt = live?.latencyAt ?? node.latencyAt;
    final latencyFromGroupHistory =
        live?.latencyFromGroupHistory ?? node.latencyFromGroupHistory;
    // 0.1.25：过期（超过 30 分钟）的结果灰显。
    final stale = latencyMs != null && !SpeedResultStore.isFresh(latencyAt);
    final isSelected = live?.selected ?? false;
    final testingThis = live?.testingThis ?? false;
    final testingAll = live?.testingAll ?? false;
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    // 0.1.95 前台峰值：节点行走平面玻璃面（同款半透明面/边框/
    // 高光/阴影，不挂 BackdropFilter）。行下只有平滑渐变，
    // 模糊后还是渐变、观感接近；原来可视区＋缓存区约 20 行
    // 每行一次背景拷贝＋blur＋饱和，滚动/展开时逐帧重采样，
    // Intel 核显上 CPU/GPU 瞬时拉满。顶栏/底栏/弹窗等悬浮
    // chrome 仍是真玻璃。
    return GlassCard(
      flat: true,
      margin: const EdgeInsets.symmetric(
        horizontal: AppTokens.spacingMd,
        vertical: 4,
      ),
      child: Material(
        color: Colors.transparent,
        child: GestureDetector(
          // 长按（安卓）／右键（Windows）只唤起菜单（0.1.61）：
          // onLongPressStart/onSecondaryTapDown 只在按住不放／右键
          // 按下那一刻触发，不经过下面 InkWell 的 onTap——长按过程
          // 中不选中节点，松开后只出菜单、选中态保持不变；只有单击
          // 才是选择节点（nodes_page_test 有锁死用例）。
          // 位置取按下的点，菜单就开在手指／鼠标边上。
          onLongPressStart: (details) =>
              _showNodeMenu(context, ref, node, details.globalPosition),
          onSecondaryTapDown: (details) =>
              _showNodeMenu(context, ref, node, details.globalPosition),
          child: InkWell(
            borderRadius: BorderRadius.circular(AppTokens.radiusLarge),
            // 点一行选中该节点；测速失败的节点也能手动点（用户自己负责），
            // 只是自动选择永远不会选它。
            onTap: () async {
              final ok = await ref
                  .read(nodesProvider.notifier)
                  .selectNode(node);
              if (!ok && context.mounted) {
                final reason = ref.read(nodesProvider).selectionReason;
                if (reason != null) {
                  ScaffoldMessenger.of(context)
                      .showSnackBar(SnackBar(content: Text(reason)));
                }
              }
            },
            child: AnimatedContainer(
              duration: AppMotion.state,
              // 卡片横向内边距 8（圆圈往左靠，给名称留足空间）。
              padding: EdgeInsets.symmetric(
                horizontal: AppTokens.spacingXs,
                vertical: 6,
              ),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppTokens.radiusLarge),
                border: Border.all(
                  color: isSelected ? primary : Colors.transparent,
                  width: 1.5,
                ),
                color: isSelected
                    ? primary.withValues(alpha: 0.08)
                    : Colors.transparent,
              ),
              child: Row(
                children: [
                  // 协议简称圆圈（0.1.48）：点圆圈弹节点详情弹窗（全名＋
                  // 地址/端口/出口 IP，各带复制）；点行其他位置照常选
                  // 节点。内层 InkWell 手势优先于行的 InkWell（与延迟
                  // 芯片、铅笔按钮同款做法），点圆圈不选中。
                  Tooltip(
                    message: tr('查看节点详情'),
                    child: InkWell(
                      customBorder: CircleBorder(),
                      onTap: () => _showNodeInfo(context, node),
                      child: Container(
                        width: 44,
                        height: 44,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: theme.colorScheme.outline.withValues(
                              alpha: 0.5,
                            ),
                          ),
                        ),
                        child: Text(
                          node.protocol.shortLabel,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: appThemeTokensOf(context).secondaryText,
                          ),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(width: AppTokens.spacingXs),
                  Expanded(
                    // 名称单行硬截断（0.1.61 纠正：截断到哪就是哪，不加
                    // 省略号——省略号本身也占空间；不折行、不挤占行高，
                    // 行高固定 64，折行会被裁）。完整名字在长按菜单的
                    // 标题栏里看全。
                    child: Text(
                      node.name,
                      maxLines: 1,
                      overflow: TextOverflow.clip,
                      style: TextStyle(
                        color: failed
                            ? appThemeTokensOf(context).secondaryText
                            : null,
                      ),
                    ),
                  ),
                  // 收藏星标（0.1.93）：只作标记不可点（收藏/取消
                  // 走长按/右键菜单，不挤行宽、不误触选中）。
                  if (ref.watch(
                    favoritesProvider.select(
                      (records) => isFavoriteNode(records, node),
                    ),
                  )) ...[
                    AppIcon(
                      icon: AppIcons.star,
                      size: AppIconSize.sm,
                      color: const Color(0xFFE8B93C),
                    ),
                    SizedBox(width: 4),
                  ],
                  // IPv6 角标（0.1.41，③）：v6 节点（字面量地址或名字带
                  // `-v6-`）在名字后挂一个小标记，v4 节点没有。
                  if (isIPv6Node(node))
                    Container(
                      padding: EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: theme.colorScheme.outline.withValues(
                            alpha: 0.5,
                          ),
                        ),
                      ),
                      child: Text(
                        'IPv6',
                        style: TextStyle(
                          fontSize: 11,
                          color: appThemeTokensOf(context).secondaryText,
                        ),
                      ),
                    ),
                  // 0.1.69：出口 v6 徽标（“出口✓/✗”）已从行里去掉，
                  // 腾出的宽度给节点名；出口信息点左边的协议圆圈
                  // 看详情（NodeInfoDialog 里有“IPv6 出口”与出口 IP）。
                  SizedBox(width: AppTokens.spacingXs),
                  // 延迟芯片可点：点一下只测这一个节点（测速中转圈）。
                  // 行本身的 InkWell 是选中节点；芯片是内层 InkWell，
                  // 点芯片只测速、不选中（手势仲裁内层优先）。
                  _LatencyChip(
                    node: node,
                    latencyMs: latencyMs,
                    latencyKind: latencyKind,
                    failed: failed,
                    failureReason: failureReason,
                    testingThis: testingThis,
                    testingAll: testingAll,
                    stale: stale,
                    latencyAt: latencyAt,
                    latencyFromGroupHistory: latencyFromGroupHistory,
                  ),
                  // 0.1.61：行尾铅笔已去掉，编辑走长按／右键菜单里的
                  // “编辑”（进的还是详情页，见 [_showNodeMenu]）。
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 节点行长按／右键菜单（0.1.61）：标题栏是完整节点名（列表里一行
/// 硬截断看不全的，在这里看全；名字很长时换行显示，不省略），
/// 下面四项：编辑／测速／删除／复制链接。
/// 0.1.62：改走液态玻璃菜单（[showLiquidGlassMenu]，顶层 Overlay＋
/// 实面 blur 48，位置取按下的点）；`showMenu` 的菜单面是实色
/// Material，做不了背景模糊。菜单项与回调原样不变。
///
/// 只唤起菜单、不选中节点：调用方是行外层 GestureDetector 的
/// onLongPressStart/onSecondaryTapDown——按住不放／右键按下那一刻
/// 就触发，不经过行的 InkWell onTap，所以长按过程中不会选中、
/// 松开后只出菜单、选中态保持不变；只有单击才是选择节点。
Future<void> _showNodeMenu(
  BuildContext context,
  WidgetRef ref,
  Node node,
  Offset position,
) async {
  final favorited = isFavoriteNode(ref.read(favoritesProvider), node);
  final result = await showLiquidGlassMenu<String>(
    context: context,
    position: position,
    entries: [
      // 标题栏：完整节点名，不可点，名字很长时换行显示、不省略。
      (title: node.name, isDivider: false, value: null, label: null, key: null),
      (title: null, isDivider: true, value: null, label: null, key: null),
      (
        title: null,
        isDivider: false,
        value: 'edit',
        label: tr('编辑'),
        key: ValueKey('node-menu-edit'),
      ),
      (
        title: null,
        isDivider: false,
        value: 'favorite',
        label: favorited ? tr('取消收藏') : tr('收藏'),
        key: ValueKey('node-menu-favorite'),
      ),
      (
        title: null,
        isDivider: false,
        value: 'speed',
        label: tr('测速'),
        key: ValueKey('node-menu-speed'),
      ),
      (
        title: null,
        isDivider: false,
        value: 'delete',
        label: tr('删除'),
        key: ValueKey('node-menu-delete'),
      ),
      (
        title: null,
        isDivider: false,
        value: 'copy',
        label: tr('复制链接'),
        key: ValueKey('node-menu-copy'),
      ),
    ],
  );
  if (result == null || !context.mounted) return;
  switch (result) {
    case 'edit':
      // 进详情页（原来铅笔点的就是这页）：地址、端口、协议等
      // 都能看、能改（小火箭同款）。
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => NodeDetailPage(node: node)),
      );
    case 'favorite':
      await ref.read(favoritesProvider.notifier).toggle(node);
    case 'speed':
      await ref.read(nodesProvider.notifier).testSingleSpeed(node);
    case 'delete':
      await _deleteNode(context, ref, node);
    case 'copy':
      await _copyNodeLink(context, node);
  }
}

/// 菜单“删除”：只有手动加的单节点能删（订阅里的节点是订阅的原文，
/// 本地删了下次刷新又回来——没有“隐藏节点”的机制，本版不做假删除，
/// 点了就明说）；单节点删之前二次确认（破坏性动作的老规矩）。
Future<void> _deleteNode(BuildContext context, WidgetRef ref, Node node) async {
  if (node.subscriptionId != SingleNodeStore.singleNodesId) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(tr('订阅里的节点不能单独删除，删订阅请去订阅页操作'))));
    return;
  }
  final ok = await showAppDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(tr('删除这个节点？')),
      content: Text(trf('删除后「{0}」不再显示。', [node.name])),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(tr('取消')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(tr('删除')),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  final removed = await ref.read(nodesProvider.notifier).removeSingleNode(node);
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(removed ? trf('已删除「{0}」', [node.name]) : tr('删除失败')),
    ),
  );
}

/// 菜单“复制链接”：按模型字段现拼一条分享链接（见
/// [buildNodeLink]）；拼不出来的协议（unknown、SS 缺 method、
/// SOCKS5 缺用户名、没凭证）明说不支持，不静默失败。
Future<void> _copyNodeLink(BuildContext context, Node node) async {
  final link = buildNodeLink(node);
  if (link == null) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(tr('这个节点不支持复制链接'))));
    return;
  }
  await Clipboard.setData(ClipboardData(text: link));
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(tr('已复制'))));
}

/// 过期延迟的 tooltip 文案（0.1.25）：“X分钟前 / X小时前 / X天前”。
/// 时间为 null（理论上到不了这里，防御一下）时只写“之前”。
String _staleAgoText(DateTime? at) {
  if (at == null) return tr('之前');
  final minutes = DateTime.now().difference(at).inMinutes;
  if (minutes < 1) return tr('刚才');
  if (minutes < 60) return trf('{0}分钟前', [minutes]);
  final hours = minutes ~/ 60;
  if (hours < 24) return trf('{0}小时前', [hours]);
  return trf('{0}天前', [hours ~/ 24]);
}

/// 延迟芯片（可点）：点一下只测这一个节点。
///
/// - 测速中：芯片转圈（只这一行转，其他行不动）；
/// - 测完：延迟数字本身用绿色（问题 4：通了就是绿字毫秒数）；
/// - 过期（0.1.25）：超过 30 分钟的结果灰字显示（不是绿色），
///   长按看是多久前测的；
/// - 失败：只显示一个红色圆点，不再写“测速失败”四个字；
/// - 没测过：灰字“未测速”；
/// - 长按看 tooltip：测到的写明是代理延迟（走核心的真实端到端拨测），
///   失败的写明原因（超时不可达 vs 其他连接失败）；复用组扫测的
///   （0.1.53）写明是几分钟前的组扫测结果（口径 http）；
/// - 开关关着点了一样能测（0.1.29：先为测速拉起核心、不动主开关）。
/// 只更新这一行的延迟，不重排列表。按压有 InkWell 反馈。
/// 易变数据由 [_NodeRow] 传进来，不自己读整页状态。
class _LatencyChip extends ConsumerWidget {
  const _LatencyChip({
    required this.node,
    required this.latencyMs,
    required this.latencyKind,
    required this.failed,
    required this.failureReason,
    required this.testingThis,
    required this.testingAll,
    required this.stale,
    this.latencyAt,
    this.latencyFromGroupHistory = false,
  });

  final Node node;
  final int? latencyMs;

  /// 这次延迟的口径（代理延迟 / 直连延迟）：tooltip 按它写，
  /// 别把直连数说成代理延迟。
  final LatencyKind latencyKind;
  final bool failed;

  /// 失败原因（“超时不可达”“连接失败”等，见 [Node.latencyFailureReason]）；
  /// 未失败时为 null。
  final String? failureReason;
  final bool testingThis;
  final bool testingAll;

  /// 是否过期（超过 30 分钟）：过期只灰显，不当新鲜延迟用。
  final bool stale;

  /// 上次测到的时间（tooltip 写“多久前测的”用）。
  final DateTime? latencyAt;

  /// 这次延迟是不是复用核心 urltest 组扫测的结果（0.1.53）：
  /// tooltip 按它写明测量时间与 http 口径。
  final bool latencyFromGroupHistory;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 延迟数字本身的绿色（问题 4）：主题 token 里没有成功/绿色，
    // 走 AppTokens.latencyOkColor（首页节点弹窗共用同一对，别各写各的）。
    // 过期（0.1.25）的不用绿色，用次要文字的灰色。
    final latencyOkColor = AppTokens.latencyOkColor(
      Theme.of(context).brightness,
    );
    final content = testingThis
        ? SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : latencyMs != null
        ? Text(
            '${latencyMs}ms',
            style: TextStyle(
              fontSize: 12,
              color: stale
                  ? appThemeTokensOf(context).secondaryText
                  : latencyOkColor,
            ),
          )
        : failed
        // 测速失败只显示一个红色圆点，不再写“测速失败”四个字；
        // 失败原因仍在 tooltip 与长按说明里（见下面的 tooltip）。
        ? Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Theme.of(context).colorScheme.error,
            ),
          )
        : Text(
            tr('未测速'),
            style: TextStyle(
              fontSize: 12,
              color: appThemeTokensOf(context).secondaryText,
            ),
          );
    final tooltip = testingThis
        ? tr('正在测速…')
        : latencyMs != null
        ? stale
              ? trf('{0}测的延迟（已过期），点一下重测', [_staleAgoText(latencyAt)])
              : latencyFromGroupHistory
              // ignore: lines_longer_than_80_chars
              ? trf('组扫测结果：核心后台每 5 分钟测一次，{0}测的（口径是 http，比现拨低约一个往返）；点一下只测这一个节点',
                  [_staleAgoText(latencyAt)],
                )
              : latencyKind == LatencyKind.direct
              ? tr('直连延迟：开关未开时直连 TCP 握手量的，仅供参考；开开关后再测为代理延迟')
              : tr('代理延迟：走核心的真实端到端拨测')
        : failed
        ? failureReason != null
              ? trf('测速失败：{0}，点一下重测', [failureReason])
              : tr('测速失败，点一下重测')
        : tr('点一下只测这一个节点');
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppTokens.radiusSmall),
        onTap: (testingThis || testingAll)
            ? null
            : () async {
                final ok = await ref
                    .read(nodesProvider.notifier)
                    .testSingleSpeed(node);
                if (!ok && context.mounted) {
                  final error = ref.read(nodesProvider).speedTestError;
                  if (error != null) {
                    ScaffoldMessenger.of(context)
                        .showSnackBar(SnackBar(content: Text(error)));
                  }
                }
              },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: content,
        ),
      ),
    );
  }
}

/// 首次入场逐项淡入上滑（250ms/项，间隔 80ms，只前 12 行，
/// 见调用处）：行按内容 key 复用，没变过的行不重播，刷新时
/// 不整列表闪一下；新行出现时播一次。延时为零的行（12 行
/// 之后）与减弱动态时不包动画组件、直接显示，少两个隐式
/// 动画控制器/行。
class _StaggeredFadeInRow extends StatefulWidget {
  const _StaggeredFadeInRow({
    super.key,
    required this.child,
    required this.delay,
    this.animate = true,
  });

  final Widget child;

  /// 本行比上一行晚多久出现（组内序号 × 80ms）。
  final Duration delay;

  /// 是否做入场动画：减弱动态时为 false，行直接显示、
  /// 也不建延迟定时器（initState 里读不到 MediaQuery）。
  final bool animate;

  @override
  State<_StaggeredFadeInRow> createState() => _StaggeredFadeInRowState();
}

class _StaggeredFadeInRowState extends State<_StaggeredFadeInRow> {
  bool _visible = false;

  /// 入场动画已播完（0.1.95 前台峰值）：播完就撤掉
  /// AnimatedOpacity/AnimatedSlide 直接显示行本身——
  /// opacity<1 的层每帧都要离屏合成，动画结束还挂着
  /// 等于滚动时每行多一层；撤掉后行是普通平面面。
  bool _settled = false;

  @override
  void initState() {
    super.initState();
    if (!widget.animate || widget.delay == Duration.zero) {
      _visible = true;
    } else {
      Future.delayed(widget.delay, () {
        if (mounted) setState(() => _visible = true);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.animate ||
        widget.delay == Duration.zero ||
        _settled ||
        AppMotion.animationsDisabled(context)) {
      return widget.child;
    }
    return AnimatedOpacity(
      opacity: _visible ? 1 : 0,
      duration: AppMotion.list,
      curve: Curves.easeOut,
      onEnd: () {
        if (mounted && _visible && !_settled) {
          setState(() => _settled = true);
        }
      },
      child: AnimatedSlide(
        offset: _visible ? Offset.zero : const Offset(0, 0.12),
        duration: AppMotion.list,
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}
