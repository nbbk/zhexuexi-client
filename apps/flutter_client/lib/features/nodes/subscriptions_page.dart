import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_motion.dart';
import '../../widgets/app_icon.dart';
import '../../core/app_tokens.dart';

import '../../core/app_theme.dart';
import '../../core/userinfo.dart';
import '../../services/content_intake.dart';
import '../../services/nodes_notifier.dart';
import '../../services/subscription_store.dart';
import '../../services/subscriptions_notifier.dart';
import '../../widgets/glass_card.dart';
import '../../widgets/liquid_glass.dart';
import 'scan_page.dart';
import '../../l10n/l10n.dart';
import '../../core/platform_support.dart';

/// 订阅管理页：订阅列表（名字、地址 host、启用开关、节点数、
/// 流量/到期摘要、上次刷新/报错）＋添加＋启用/停用
/// ＋刷新（单个刷新与全部刷新）＋操作菜单。
///
/// 每条订阅两个按钮（0.1.23）：独立的“刷新”按钮＋“编辑”按钮；
/// 点“编辑”弹出菜单：手动加的订阅是编辑订阅（链接＋名字）／
/// 复制链接／删除订阅，主订阅是改名／复制链接。
/// 入口在节点页（粘贴入口附近的“管理订阅”按钮）。主订阅在列表里
/// 只支持改名/启用/刷新/复制链接，不给删除按钮（解绑走现有的
/// “退出登录/换绑”清除绑定流程，不在这里另起一套，避免跟远程配置
/// 打架），也不给改链接入口（链接由登录绑定管理，下次登录会重写）。
/// 界面沿用客户端原定的简洁列表风格＋共用毛玻璃卡片与品牌色，
/// 不照抄别的客户端的卡片样式；图标统一用 Material Icons 的
/// outlined 细线型（与客户端现有图标同一套），大小与线条一致。
/// 页面进出走淡入滑动转场（250ms）；列表增删走 AnimatedList
///（250ms），刷新不整列表闪一下。
class SubscriptionsPage extends ConsumerStatefulWidget {
  const SubscriptionsPage({super.key});

  @override
  ConsumerState<SubscriptionsPage> createState() => _SubscriptionsPageState();
}

class _SubscriptionsPageState extends ConsumerState<SubscriptionsPage> {
  final _addController = TextEditingController();
  final _addFocusNode = FocusNode();
  final _listKey = GlobalKey<SliverAnimatedListState>();
  // 添加卡的自然高度（运行时测量，见 [_scheduleAddCardMeasure]）：
  // 多行输入框 1–3 行＋报错文案，高度可变，写不死。
  final _addCardKey = GlobalKey();
  double _addCardHeight = 180.0;
  String? _addError;
  final _refreshingIds = <String>{};

  /// 本地列表副本（SliverAnimatedList 的增删动画靠它与 provider 列表做 diff）。
  List<SubscriptionEntry> _entries = const [];

  @override
  void initState() {
    super.initState();
    Future.microtask(() => ref.read(subscriptionsProvider.notifier).load());
  }

  @override
  void dispose() {
    _addController.dispose();
    _addFocusNode.dispose();
    super.dispose();
  }

  /// provider 列表变了：与本地副本 diff，增删走 SliverAnimatedList 动画，
  /// 改名/启用只更新本地副本（不走增删动画、不闪）。
  void _syncList(
    List<SubscriptionEntry> oldList,
    List<SubscriptionEntry> newList,
  ) {
    final listState = _listKey.currentState;
    if (listState == null) {
      // SliverAnimatedList 还没建出来（首次加载）：直接同步，不做动画。
      setState(() => _entries = List.of(newList));
      return;
    }
    // 先删（从后往前，索引不乱），退出动画 250ms。
    for (var i = oldList.length - 1; i >= 0; i--) {
      if (!newList.any((e) => e.id == oldList[i].id)) {
        final removed = oldList[i];
        final summary = _summaryFor(removed.id);
        _entries.removeAt(i);
        listState.removeItem(
          i,
          (context, animation) =>
              _buildAnimatedItem(removed, summary, animation),
        );
      }
    }
    // 再加（按新顺序插），进入动画 250ms。
    for (var i = 0; i < newList.length; i++) {
      if (!_entries.any((e) => e.id == newList[i].id)) {
        _entries.insert(i, newList[i]);
        listState.insertItem(i);
      }
    }
    // 同 id 的改名/启用变化：更新本地副本。
    var changed = false;
    for (var i = 0; i < _entries.length; i++) {
      for (final updated in newList) {
        if (updated.id == _entries[i].id &&
            (updated.name != _entries[i].name ||
                updated.enabled != _entries[i].enabled ||
                updated.url != _entries[i].url)) {
          _entries[i] = updated;
          changed = true;
        }
      }
    }
    if (changed) setState(() {});
  }

  SubscriptionSummary? _summaryFor(String id) {
    final summaries = ref.read(nodesProvider).subscriptionSummaries;
    for (final s in summaries) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// 下一帧量添加卡的自然高度，变了才 setState（栏底高度跟着走）。
  /// 卡在栏底里是 OverflowBox（高度不收紧），量到的是自然高度；
  /// 高度只在输入换行/报错出现消失时变，平时不触发重建。
  void _scheduleAddCardMeasure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final height = _addCardKey.currentContext?.size?.height;
      if (height == null || (height - _addCardHeight).abs() < 0.5) return;
      setState(() => _addCardHeight = height);
    });
  }

  @override
  Widget build(BuildContext context) {
    // 监听列表变化做 SliverAnimatedList diff（回调在 build 外触发）。
    ref.listen<List<SubscriptionEntry>>(subscriptionsProvider, (prev, next) {
      _syncList(prev ?? const [], next);
    });
    final nodesState = ref.watch(nodesProvider);
    final summaries = {
      for (final s in nodesState.subscriptionSummaries) s.id: s,
    };
    // 0.1.63：CustomScrollView＋pinned 玻璃 SliverAppBar（添加卡在栏底，
    // 随栏一起 pinned、固定在上；列表是 sliver，从栏下滚过、被栏底玻璃
    // 糊掉——就是折射效果；0.1.62 的 extendBodyBehindAppBar＋顶部内边距
    // 已撤）。添加卡高度可变（多行输入框＋报错文案），栏底高度运行时量
    //（见 [_scheduleAddCardMeasure]），不写死。底部说明固定在底下。
    // 静止时布局与 0.1.61 一致（卡顶在栏下 16、列表从卡下 8 开始）。
    _scheduleAddCardMeasure();
    return Scaffold(
      body: GlassBackground(
        child: Column(
          children: [
            Expanded(
              child: CustomScrollView(
                slivers: [
                  LiquidGlassSliverAppBar(
                    title: Text(tr('管理订阅')),
                    actions: [
                      IconButton(
                        icon: AppIcon(icon: AppIcons.refresh),
                        tooltip: tr('全部刷新'),
                        onPressed: () async {
                          await ref
                              .read(subscriptionsProvider.notifier)
                              .refreshAll();
                          if (mounted) _showSnack(tr('已刷新全部订阅'));
                        },
                      ),
                    ],
                    bottom: PreferredSize(
                      preferredSize: Size.fromHeight(_addCardHeight),
                      child: SizedBox(
                        height: _addCardHeight,
                        child: OverflowBox(
                          maxHeight: double.infinity,
                          alignment: Alignment.topCenter,
                          child: SizedBox(
                            key: _addCardKey,
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(
                                AppTokens.spacingMd,
                                AppTokens.spacingMd,
                                AppTokens.spacingMd,
                                0,
                              ),
                              child: _buildAddCard(),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: SizedBox(height: AppTokens.spacingXs),
                  ),
                  if (_entries.isEmpty)
                    SliverFillRemaining(
                      child: Center(
                        child: Text(
                          scanSupported
                              ? tr('还没有订阅，在上面粘贴订阅链接或扫码添加，\n或在节点页绑定主订阅。')
                              : tr('还没有订阅，在上面粘贴订阅链接添加，\n或在节点页绑定主订阅。'),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: appThemeTokensOf(context).secondaryText,
                          ),
                        ),
                      ),
                    )
                  else
                    SliverAnimatedList(
                      key: _listKey,
                      initialItemCount: _entries.length,
                      itemBuilder: (context, index, animation) {
                        final entry = _entries[index];
                        return _buildAnimatedItem(
                          entry,
                          summaries[entry.id],
                          animation,
                        );
                      },
                    ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                AppTokens.spacingMd,
                AppTokens.spacingXs,
                AppTokens.spacingMd,
                AppTokens.spacingMd,
              ),
              child: Text(
                tr('订阅链接只存本机，令牌进系统密钥库，不会明文保存。'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  color: appThemeTokensOf(context).secondaryText,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// “添加订阅”按钮与输入框回车共用：去首尾空白后走订阅添加，
  /// 失败原因显示在粘贴框下面（走映射后的原因，见 subscription_service）。
  /// 添加成功但自动重建失败时也算添加成功（输入框照常清空），只把
  /// 提示换成重建失败、拨一次开关再试（0.1.57）。
  Future<void> _submitAdd() async {
    final link = normalizeSubscriptionUrlInput(_addController.text);
    if (link.isEmpty) {
      setState(() => _addError = tr('先粘贴订阅链接'));
      return;
    }
    final result = await ref.read(subscriptionsProvider.notifier).add(link);
    if (!mounted) return;
    if (result.error != null) {
      setState(() => _addError = result.error);
    } else {
      setState(() => _addError = null);
      _addController.clear();
      _showSnack(
        result.rebuildFailed ? tr('已添加订阅，但重建配置失败，拨一次开关再试') : tr('已添加订阅'),
      );
    }
  }

  /// “粘贴”按钮：读剪贴板填进输入框（去首尾空白），填上就给输入框
  /// 焦点，方便接着改；剪贴板是空的就把原因显示在框下面。
  Future<void> _pasteAdd() async {
    final pasted = await pasteClipboardInto(_addController);
    if (!mounted) return;
    if (pasted) {
      _addFocusNode.requestFocus();
    } else {
      setState(() => _addError = tr('剪贴板是空的，先复制订阅链接再粘贴'));
    }
  }

  /// AnimatedList 的一项：淡入＋高度展开（250ms）。
  Widget _buildAnimatedItem(
    SubscriptionEntry entry,
    SubscriptionSummary? summary,
    Animation<double> animation,
  ) {
    return SizeTransition(
      sizeFactor: animation,
      child: FadeTransition(
        opacity: animation,
        child: _buildEntryCard(entry, summary),
      ),
    );
  }

  Widget _buildAddCard() {
    return GlassCard(
      flat: true,
      padding: EdgeInsets.all(AppTokens.spacingSm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: _addController,
                  focusNode: _addFocusNode,
                  decoration: InputDecoration(
                    hintText: tr('粘贴完整订阅链接（如机场订阅）'),
                    border: OutlineInputBorder(),
                  ),
                  // 链接是 URL：键盘给 URL 布局；点“粘贴”按钮直接读剪贴板
                  // 填入（去首尾空白），不用只靠长按菜单。
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _submitAdd(),
                  maxLines: 3,
                  minLines: 1,
                ),
              ),
              SizedBox(width: AppTokens.spacingSm),
              OutlinedButton(onPressed: _pasteAdd, child: Text(tr('粘贴'))),
            ],
          ),
          if (_addError != null) ...[
            SizedBox(height: AppTokens.spacingXs),
            // 报错文字走统一错误色（与首页/我的页/登录页同一口径）；
            // 项目里没有单独的错误色 token，不在这里写死红色。
            Text(
              _addError!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          SizedBox(height: AppTokens.spacingSm),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _submitAdd,
                  icon: AppIcon(icon: AppIcons.plus, size: AppIconSize.sm),
                  label: Text(tr('添加订阅')),
                ),
              ),
              if (scanSupported) ...[
                SizedBox(width: AppTokens.spacingSm),
                // 扫码添加（第 6 项）：扫订阅链接或节点链接的二维码，
                // 内容分流见 [handleContent]，扫到节点链接走单节点流程。
                // Windows/Linux 插件无实现，入口隐藏（0.1.83）。
                OutlinedButton.icon(
                  onPressed: _scanAndAdd,
                  icon: AppIcon(icon: AppIcons.scan, size: AppIconSize.sm),
                  label: Text(tr('扫码')),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  /// 扫码添加：扫到的内容走 [handleContent] 分流，合法就直接加上，
  /// 不合法就把原因显示在粘贴框下面。
  Future<void> _scanAndAdd() async {
    final scanned = await Navigator.push<String>(
      context,
      appPageRoute(context, (_) => const ScanPage()),
    );
    if (scanned == null || scanned.trim().isEmpty || !mounted) return;
    final result = await handleContent(ref, scanned);
    if (!mounted) return;
    if (result.error != null) {
      setState(() => _addError = result.error);
    } else {
      setState(() => _addError = null);
      _showSnack(result.message ?? tr('已添加'));
    }
  }

  Widget _buildEntryCard(
    SubscriptionEntry entry,
    SubscriptionSummary? summary,
  ) {
    final refreshing = _refreshingIds.contains(entry.id);
    return GlassCard(
      flat: true,
      margin: EdgeInsets.only(bottom: AppTokens.spacingXs),
      padding: EdgeInsets.all(AppTokens.spacingSm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  entry.displayName,
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
              if (entry.isPrimary)
                Container(
                  padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: appThemeTokensOf(context).gold
                        .withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(AppTokens.radiusSmall),
                  ),
                  child: Text(
                    tr('主订阅'),
                    style: TextStyle(
                      fontSize: 12,
                      // 夜晚主色在深色底上只有 1.45:1 看不清，夜晚改走
                      // 点缀色（各皮肤夜晚都在 7.5:1 以上）；白天主色
                      // 在浅金底上可读，保持原样。
                      color: Theme.of(context).brightness == Brightness.dark
                          ? appThemeTokensOf(context).gold
                          : appThemeTokensOf(context).deepBlue,
                    ),
                  ),
                ),
              SizedBox(width: 4),
              Switch(
                value: entry.enabled,
                onChanged: (value) => _onToggle(entry, value),
              ),
            ],
          ),
          Text(
            entry.host,
            style: TextStyle(
              fontSize: 12,
              color: appThemeTokensOf(context).secondaryText,
            ),
          ),
          SizedBox(height: 4),
          Text(_summaryLine(entry, summary)),
          if (summary?.errorMessage != null) ...[
            SizedBox(height: 4),
            Text(
              summary!.errorMessage!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          if (summary?.lastUpdated != null)
            Text(
              trf('上次更新 {0}', [formatDateTime(summary!.lastUpdated!)]),
              style: TextStyle(
                fontSize: 12,
                color: appThemeTokensOf(context).secondaryText,
              ),
            ),
          Row(
            children: [
              TextButton.icon(
                onPressed: refreshing ? null : () => _onRefreshOne(entry),
                icon: refreshing
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : AppIcon(icon: AppIcons.refresh, size: AppIconSize.sm),
                label: Text(tr('刷新')),
              ),
              _buildEditMenuButton(entry),
            ],
          ),
        ],
      ),
    );
  }

  /// 摘要行：节点数 · 已用/总量 · 到期；没拉到 userinfo 头时对应项是“—”。
  String _summaryLine(SubscriptionEntry entry, SubscriptionSummary? summary) {
    if (!entry.enabled) return tr('已停用');
    if (summary == null) return tr('还没拉过');
    final info = summary.userinfo;
    return trf('{0} 个节点 · {1} · {2}', [
      summary.nodeCount,
      usedTotalText(info),
      expireText(info),
    ]);
  }

  Future<void> _onToggle(SubscriptionEntry entry, bool value) async {
    if (!value) {
      final ok = await showAppDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tr('停用这个订阅？')),
          content: Text(
            trf('停用后暂时不拉取「{0}」，它的节点会从列表里消失，随时可以再打开。', [entry.displayName]),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('取消')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr('停用')),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    await ref.read(subscriptionsProvider.notifier).setEnabled(entry.id, value);
  }

  Future<void> _onRefreshOne(SubscriptionEntry entry) async {
    setState(() => _refreshingIds.add(entry.id));
    final ok = await ref
        .read(subscriptionsProvider.notifier)
        .refreshOne(entry.id);
    if (!mounted) return;
    setState(() => _refreshingIds.remove(entry.id));
    if (!ok) _showSnack(trf('「{0}」刷新失败，原因见列表', [entry.displayName]));
  }

  /// 每条订阅的操作菜单（0.1.23）：原来一排的改名／删除收进“编辑”
  /// 菜单，刷新保留独立按钮（不动）。
  /// 手动加的：编辑订阅（链接＋名字）／复制链接／删除订阅；
  /// 主订阅：改名／复制链接（链接由登录绑定管理，不给改；不给删除，
  /// 解绑走退出登录／换绑）。
  /// 0.1.62：改走液态玻璃菜单（[showLiquidGlassMenu]，顶层 Overlay＋
  /// 实面 blur 48，位置取按下的点）；`PopupMenuButton` 的菜单面是
  /// 实色 Material，做不了背景模糊。菜单项与回调原样不变。
  Widget _buildEditMenuButton(SubscriptionEntry entry) {
    final primary = Theme.of(context).colorScheme.primary;
    Offset? tapPosition;
    return GestureDetector(
      onTapDown: (details) => tapPosition = details.globalPosition,
      onTap: () async {
        final value = await showLiquidGlassMenu<String>(
          context: context,
          position: tapPosition ?? Offset.zero,
          entries: [
            if (entry.isPrimary)
              (
                title: null,
                isDivider: false,
                value: 'rename',
                label: tr('改名'),
                key: null,
              )
            else
              (
                title: null,
                isDivider: false,
                value: 'edit',
                label: tr('编辑订阅'),
                key: null,
              ),
            (
              title: null,
              isDivider: false,
              value: 'copy',
              label: tr('复制链接'),
              key: null,
            ),
            if (!entry.isPrimary)
              (
                title: null,
                isDivider: false,
                value: 'delete',
                label: tr('删除订阅'),
                key: null,
              ),
          ],
        );
        if (value != null) _onMenuSelected(entry, value);
      },
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(
              icon: AppIcons.pencil,
              size: AppIconSize.sm,
              color: primary,
            ),
            SizedBox(width: 4),
            Text(tr('编辑'), style: TextStyle(color: primary)),
          ],
        ),
      ),
    );
  }

  Future<void> _onMenuSelected(SubscriptionEntry entry, String value) async {
    switch (value) {
      case 'edit':
        await _onEdit(entry);
      case 'rename':
        await _onRename(entry);
      case 'copy':
        await _onCopyLink(entry);
      case 'delete':
        await _onDelete(entry);
    }
  }

  /// 复制这条订阅的链接到剪贴板（只读操作，主订阅也给）。
  Future<void> _onCopyLink(SubscriptionEntry entry) async {
    await Clipboard.setData(ClipboardData(text: entry.url));
    if (!mounted) return;
    _showSnack(tr('已复制'));
  }

  /// 编辑一条手动加的订阅（链接＋名字，菜单“编辑订阅”入口）：
  /// 两个字段都能改；链接必填、沿用加订阅时的同一套校验（格式、
  /// 与别的订阅重复时提示），名字沿用改名的规则（去首尾空白、
  /// 不能为空）；校验不过留在弹窗里提示、不保存。
  /// 保存后自动重拉一次该订阅（节点列表跟着更新）；重拉失败弹提示
  /// 说明原因，但新链接保留（不静默回滚，可再进编辑改）。
  Future<void> _onEdit(SubscriptionEntry entry) async {
    final otherUrls = _entries
        .where((e) => e.id != entry.id)
        .map((e) => e.url)
        .toList();
    final result = await showAppDialog<({String url, String name})>(
      context: context,
      builder: (dialogContext) =>
          _EditSubscriptionDialog(entry: entry, otherUrls: otherUrls),
    );
    if (result == null) return;
    if (result.url == entry.url && result.name == entry.name) return;
    final saveError = await ref
        .read(subscriptionsProvider.notifier)
        .edit(entry.id, result.url, result.name);
    if (!mounted) return;
    if (saveError != null) {
      _showSnack(saveError);
      return;
    }
    final ok = await ref
        .read(subscriptionsProvider.notifier)
        .refreshOne(entry.id);
    if (!mounted) return;
    if (!ok) _showSnack(trf('「{0}」刷新失败，原因见列表', [result.name]));
  }

  Future<void> _onRename(SubscriptionEntry entry) async {
    final controller = TextEditingController(text: entry.name);
    final name = await showAppDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('改名')),
        content: TextField(
          controller: controller,
          decoration: InputDecoration(
            hintText: tr('订阅名字'),
            border: OutlineInputBorder(),
          ),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: Text(tr('保存')),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty || name == entry.name) return;
    await ref.read(subscriptionsProvider.notifier).rename(entry.id, name);
  }

  Future<void> _onDelete(SubscriptionEntry entry) async {
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('删除这个订阅？')),
        content: Text(trf('删除后「{0}」的节点不再显示，订阅链接也会一起删掉。', [entry.displayName])),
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
    if (ok != true) return;
    await ref.read(subscriptionsProvider.notifier).remove(entry.id);
  }
}

/// 编辑订阅弹窗（链接＋名字，菜单“编辑订阅”入口）。
///
/// 输入框的控制器归弹窗自己的 State 管、弹窗 dispose 时才 dispose：
/// 控制器不能建在外面（`_onEdit` 里建、弹窗一关就 dispose 会炸——
/// showAppDialog 的退出动画期间弹窗还在树上，页面一重建就会摸到
/// 已 dispose 的控制器）。
class _EditSubscriptionDialog extends StatefulWidget {
  const _EditSubscriptionDialog({required this.entry, required this.otherUrls});

  final SubscriptionEntry entry;
  final List<String> otherUrls;

  /// 编辑弹窗的校验（与加订阅同一套口径）：链接必填、格式合法、
  /// 不与别的订阅重复；名字不能为空。合法返回 null。
  static String? validate(String url, String name, List<String> otherUrls) {
    if (url.isEmpty) return tr('订阅链接不能为空');
    final urlError = SubscriptionStore.validateCustomUrl(url);
    if (urlError != null) return urlError;
    if (otherUrls.contains(url)) return tr('这个订阅已经加过了');
    if (name.isEmpty) return tr('订阅名字不能为空');
    return null;
  }

  @override
  State<_EditSubscriptionDialog> createState() =>
      _EditSubscriptionDialogState();
}

class _EditSubscriptionDialogState extends State<_EditSubscriptionDialog> {
  late final TextEditingController _linkController;
  late final TextEditingController _nameController;
  String? _error;

  @override
  void initState() {
    super.initState();
    _linkController = TextEditingController(text: widget.entry.url);
    _nameController = TextEditingController(text: widget.entry.name);
  }

  @override
  void dispose() {
    _linkController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // scrollable: true（0.1.69，3(b)）：链接框最多 3 行＋名字框，内容偏高；
    // 上层再弹出重命名弹窗、键盘一开，可用高度被压得很矮，内容放不下时
    // 改走滚动，不报 RenderFlex 溢出（黄黑条）。
    return AlertDialog(
      scrollable: true,
      title: Text(tr('编辑订阅')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _linkController,
            decoration: InputDecoration(
              hintText: tr('订阅链接'),
              border: OutlineInputBorder(),
              suffixIcon: IconButton(
                tooltip: tr('复制链接'),
                onPressed: () async {
                  final text = _linkController.text.trim();
                  if (text.isEmpty) return;
                  await Clipboard.setData(ClipboardData(text: text));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context)
                        .showSnackBar(SnackBar(content: Text(tr('已复制'))));
                  }
                },
                icon: AppIcon(icon: AppIcons.copy, size: AppIconSize.sm),
              ),
            ),
            keyboardType: TextInputType.url,
            maxLines: 3,
            minLines: 1,
          ),
          SizedBox(height: AppTokens.spacingSm),
          TextField(
            controller: _nameController,
            decoration: InputDecoration(
              hintText: tr('订阅名字'),
              border: OutlineInputBorder(),
            ),
          ),
          if (_error != null) ...[
            SizedBox(height: AppTokens.spacingXs),
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('取消')),
        ),
        FilledButton(
          onPressed: () {
            final url = _linkController.text.trim();
            final name = _nameController.text.trim();
            final validation = _EditSubscriptionDialog.validate(
              url,
              name,
              widget.otherUrls,
            );
            if (validation != null) {
              setState(() => _error = validation);
              return;
            }
            Navigator.pop(context, (url: url, name: name));
          },
          child: Text(tr('保存')),
        ),
      ],
    );
  }
}
