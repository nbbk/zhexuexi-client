import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_motion.dart';
import '../../widgets/app_icon.dart';
import '../../core/app_tokens.dart';

import '../../core/userinfo.dart';
import '../../features/announcements/announcement_list_page.dart';
import '../../services/announcement_service.dart';
import '../../services/auth_notifier.dart';
import '../../services/content_intake.dart';
import '../../services/subscriptions_notifier.dart';
import '../../services/nodes_notifier.dart';
import '../../services/subscription_auto_refresh.dart';
import '../../widgets/glass_card.dart';
import '../../widgets/liquid_glass.dart';
import '../auth/login_page.dart';
import '../../l10n/l10n.dart';

/// “我的”页（切片 5）：账号区 + 订阅卡片 + 订阅更新 + 公告列表 +
/// 换绑 / 退出登录。
///
/// 数据全部复用 [nodesProvider]（切片 1 的订阅拉取、切片 3 的
/// userinfo 口径）：不重复拉订阅、不另算口径。
/// - 账号区：已绑定显示订阅地址的 host，到期日与剩余流量大字；
/// - 订阅更新：上次更新时间 + 手动刷新按钮；失败时原因常驻显示，
///   不静默失败；每天自动更新一次（仅 Wi-Fi），见
///   [SubscriptionAutoRefresh]；
/// - 公告：[announcementsProvider] 的多条公告（远程配置 / 面板
///   public-info / 面板公告接口 / login_notice），有公告才显示，
///   没有就隐藏（0.1.2）；
/// - 换绑：粘贴新链接重新绑定；
/// - 账号登录（切片 9，DEV-PLAN §10.2）：未登录时账号区有“账号登录”入口，
///   点进登录页；已登录时账号区显示账号名；退出登录只在已登录时
///   显示、只清会话订阅不断线；清除主订阅绑定是独立入口
///   （0.1.82 分离），只清主订阅、手动导入的不受影响。
class MePage extends ConsumerStatefulWidget {
  const MePage({super.key, required this.appName});

  /// 品牌名（窄屏 SliverAppBar 的标题；宽屏时顶栏由 AppShell 提供）。
  final String appName;

  @override
  ConsumerState<MePage> createState() => _MePageState();
}

class _MePageState extends ConsumerState<MePage> {
  String? _subscriptionHost;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadSubscriptionHost());
    // 账号登录态恢复（切片 9）：令牌与账号名都在才算登录态，
    // 读不到就当免登录，不阻断界面。
    unawaited(ref.read(authProvider.notifier).restore());
    // 每天自动更新一次（仅 Wi-Fi）：条件不满足时什么都不做。
    unawaited(maybeAutoRefreshSubscription(ref));
  }

  Future<void> _loadSubscriptionHost() async {
    final url = await ref
        .read(subscriptionServiceProvider)
        .readSubscriptionUrl();
    final host = url == null ? null : Uri.tryParse(url)?.host;
    if (mounted && host != null && host.isNotEmpty) {
      setState(() => _subscriptionHost = host);
    }
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// 手动刷新：复用 [NodesNotifier.refresh]；成功记一次时间
  /// （24 小时内自动更新不再拉）；失败原因在更新卡片里常驻显示。
  Future<void> _onRefresh() async {
    if (_refreshing) return;
    // 0.1.98：不再按 status==initial 预拦——启动加载还没跑完时
    // 状态停在 initial，已绑定的用户点刷新会被误报“请先绑定
    // 订阅”（绑定在存储里、只是还没加载进内存）。先触发/合并
    // 加载，加载完仍是 initial（确实没绑定没单节点）才提示。
    setState(() => _refreshing = true);
    try {
      await ref.read(nodesProvider.notifier).refresh();
      final state = ref.read(nodesProvider);
      if (state.status == NodesStatus.initial) {
        _showSnack(tr('请先绑定订阅'));
        return;
      }
      if (state.status == NodesStatus.loaded) {
        await ref.read(subscriptionAutoRefreshProvider).markRefreshed();
        _showSnack(tr('订阅已更新'));
      }
      // 手动刷新订阅时公告也重拉一次（共用 provider）。
      ref.invalidate(announcementsProvider);
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  /// 绑定 / 换绑订阅：粘贴完整链接，错了在弹窗里直接显示原因，
  /// 不关弹窗让用户改；成功才关。
  Future<void> _showBindDialog({required bool isRebind}) async {
    final controller = TextEditingController();
    String? error;
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(isRebind ? tr('换绑订阅') : tr('绑定订阅')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: controller,
                decoration: InputDecoration(
                  hintText: tr('粘贴完整订阅链接'),
                  labelText: tr('订阅链接'),
                ),
              ),
              if (error != null) ...[
                SizedBox(height: AppTokens.spacingXs),
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('取消')),
            ),
            FilledButton(
              onPressed: () async {
                final link = normalizeSubscriptionUrlInput(controller.text);
                if (link.isEmpty) {
                  setDialogState(() => error = tr('先粘贴订阅链接'));
                  return;
                }
                // 第三方订阅链接（非自家 sub_ 令牌）不进主订阅绑定，
                // 直接按手动订阅添加，不让用户卡在令牌格式报错上
                //（0.1.83：macOS 真机粘贴机场链接被 sub_ 口径拦下）。
                if (classifyContent(link) ==
                    ScannedContentKind.subscriptionUrl) {
                  final result = await ref
                      .read(subscriptionsProvider.notifier)
                      .add(link);
                  if (result.error != null) {
                    setDialogState(() => error = result.error);
                    return;
                  }
                  if (context.mounted) Navigator.pop(context, true);
                  return;
                }
                await ref.read(nodesProvider.notifier).bindAndRefresh(link);
                final state = ref.read(nodesProvider);
                if (state.status == NodesStatus.error) {
                  setDialogState(
                    () => error = state.errorMessage ?? tr('绑定失败'),
                  );
                  return;
                }
                if (context.mounted) Navigator.pop(context, true);
              },
              child: Text(tr('绑定')),
            ),
          ],
        ),
      ),
    );
    if (ok == true && mounted) {
      await ref.read(subscriptionAutoRefreshProvider).markRefreshed();
      await _loadSubscriptionHost();
      _showSnack(tr('订阅已绑定'));
    }
  }

  /// 退出登录（DEV-PLAN §10.2）：只在已登录时有这个入口，
  /// 只清会话令牌，订阅与节点不受影响。未登录时不显示——
  /// 没登录就没有退出这回事（0.1.82：以前未登录再点一次会
  /// 连环触发清除绑定，手动导入的订阅界面上全消失）。
  Future<void> _onLogout() async {
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('退出登录')),
        content: Text(tr('退出后只清除本地登录会话，订阅与节点不受影响，确定要退出吗？')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('退出')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(authProvider.notifier).logout();
    if (mounted) _showSnack(tr('已退出登录，订阅不受影响'));
  }

  /// 清除主订阅绑定（0.1.82 与退出登录分离的独立入口）：
  /// 只清主订阅绑定，手动导入的订阅不受影响；清除后手动
  /// 订阅立即重新加载显示，不出现全消失的假象。
  Future<void> _onClearPrimaryBinding() async {
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('清除主订阅绑定')),
        content: Text(tr('只清除主订阅绑定，手动导入的订阅不受影响，确定要清除吗？')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('清除')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(nodesProvider.notifier).clear();
    if (mounted) {
      setState(() => _subscriptionHost = null);
      _showSnack(tr('主订阅绑定已清除，手动导入的订阅不受影响'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final nodesState = ref.watch(nodesProvider);
    final info = nodesState.userinfo;
    final bound = nodesState.status != NodesStatus.initial;
    final loading = nodesState.status == NodesStatus.loading;
    final auth = ref.watch(authProvider);
    final username = auth.username;
    // 有没有主订阅绑定：摘要里有主订阅，或绑定地址的 host 已读到
    // （摘要还没刷出来时靠 host）。清除绑定入口只在有主绑定时显示。
    final hasPrimaryBinding =
        _subscriptionHost != null ||
        nodesState.subscriptionSummaries.any((s) => s.isPrimary);
    final planName = auth.planName;
    final announcementList = ref.watch(announcementsProvider).valueOrNull;

    // 0.1.27：背景收到导航壳（AppShell）统一画一次，这里不再自己包
    // GlassBackground——四个 tab 共用一层背景，不可能再不一致。
    // 0.1.63：顶栏是 pinned 玻璃 SliverAppBar（窄屏时页面自己画，
    // 宽屏时顶栏由 AppShell 的标准 AppBar 提供），内容在视口里从栏下
    // 滑过、被模糊；初始布局与 0.1.61 一致（首卡在栏下 16）。
    // 0.1.62 的 extendBodyBehindAppBar＋顶部/底部内边距已撤。
    final narrow = liquidGlassPageOwnsAppBar(context);
    return CustomScrollView(
      slivers: [
        if (narrow) LiquidGlassSliverAppBar(title: Text(widget.appName)),
        SliverPadding(
          padding: EdgeInsets.all(AppTokens.spacingMd),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              // 账号区：已登录显示账号名；未登录显示绑定状态。
              GlassCard(
                child: ListTile(
                  leading: CircleAvatar(child: AppIcon(icon: AppIcons.user)),
                  title: Text(
                    username != null
                        ? trf('已登录：{0}', [username])
                        : (bound ? tr('已绑定订阅') : tr('未登录（免登录模式）')),
                  ),
                  subtitle: Text(
                    username != null
                        ? tr('账号登录')
                        : (bound
                              ? (_subscriptionHost ?? tr('绑定订阅即可使用，无需注册账号'))
                              : tr('绑定订阅即可使用，无需注册账号')),
                  ),
                ),
              ),
              // 账号登录入口（切片 9）：只在未登录时显示。
              if (username == null) ...[
                SizedBox(height: AppTokens.spacingMd),
                GlassCard(
                  child: ListTile(
                    leading: AppIcon(icon: AppIcons.logIn),
                    title: Text(tr('账号登录')),
                    subtitle: Text(tr('用面板账号登录，换设备不用重新导链接')),
                    onTap: () => Navigator.push(
                      context,
                      appPageRoute(context, (_) => LoginPage()),
                    ),
                  ),
                ),
              ],
              SizedBox(height: AppTokens.spacingMd),
              // 订阅卡片：剩余流量大字 + 已用/总量 + 到期日（userinfo 口径）。
              GlassCard(
                child: Padding(
                  padding: EdgeInsets.all(AppTokens.spacingMd),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('我的订阅'),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      SizedBox(height: AppTokens.spacingSm),
                      if (!bound) ...[
                        Text(tr('未绑定订阅')),
                        SizedBox(height: AppTokens.spacingSm),
                        ElevatedButton(
                          onPressed: () => _showBindDialog(isRebind: false),
                          child: Text(tr('绑定订阅')),
                        ),
                      ] else ...[
                        Text(
                          remainingText(info),
                          style: Theme.of(context).textTheme.headlineMedium,
                        ),
                        SizedBox(height: 4),
                        Text(tr('剩余流量')),
                        SizedBox(height: AppTokens.spacingSm),
                        Text(trf('已用 / 总量：{0}', [usedTotalText(info)])),
                        SizedBox(height: 4),
                        Text(trf('到期日：{0}', [expireText(info)])),
                        // 套餐档位名（0.1.12）：登录回包 plan_name / plan.name；
                        // 未登录或没有档位时这一行不显示，不留占位。
                        if (planName != null && planName.isNotEmpty) ...[
                          SizedBox(height: 4),
                          Text(trf('套餐：{0}', [planName])),
                        ],
                        SizedBox(height: 4),
                        // 限流展示（切片 8）：进度条 + 状态文案，只按 userinfo 头
                        // 里已有的数算；不限量或没拉到用量时不显示这一段。
                        if (info != null && info.usedRatio != null) ...[
                          SizedBox(height: AppTokens.spacingXs),
                          LinearProgressIndicator(value: info.usedRatio),
                          if (trafficLimitText(info) != null) ...[
                            SizedBox(height: AppTokens.spacingXs),
                            Text(
                              trafficLimitText(info)!,
                              style: TextStyle(
                                color:
                                    trafficLimitStatus(info) ==
                                        TrafficLimitStatus.exceeded
                                    ? Theme.of(context).colorScheme.error
                                    : Theme.of(context).colorScheme.onSurface,
                              ),
                            ),
                          ],
                        ],
                        SizedBox(height: 4),
                        Text(
                          tr('限流按全部节点流量算'),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              SizedBox(height: AppTokens.spacingMd),
              // 订阅更新：上次更新时间 + 手动刷新；失败原因常驻显示。
              GlassCard(
                child: Padding(
                  padding: EdgeInsets.all(AppTokens.spacingMd),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('订阅更新'),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      SizedBox(height: AppTokens.spacingXs),
                      Text(
                        trf('上次更新：{0}', [
                          nodesState.lastUpdated == null
                              ? tr('尚未更新')
                              : formatDateTime(nodesState.lastUpdated!),
                        ]),
                      ),
                      SizedBox(height: 4),
                      Text(tr('每天自动更新一次（仅 Wi-Fi）')),
                      if (nodesState.status == NodesStatus.error &&
                          nodesState.errorMessage != null) ...[
                        SizedBox(height: AppTokens.spacingXs),
                        Text(
                          trf('更新失败：{0}', [nodesState.errorMessage]),
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ],
                      SizedBox(height: AppTokens.spacingSm),
                      Row(
                        children: [
                          ElevatedButton(
                            onPressed: (_refreshing || loading)
                                ? null
                                : _onRefresh,
                            child: Text(_refreshing ? tr('刷新中…') : tr('刷新订阅')),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              SizedBox(height: AppTokens.spacingMd),
              // 公告（0.1.2）：有公告才渲染，副标题“共 N 条，点击查看”，
              // chevron 变活、点进列表页；空/加载中整个 Card＋其后
              // SizedBox 都不渲染。
              if (announcementList != null && announcementList.isNotEmpty) ...[
                GlassCard(
                  child: ListTile(
                    leading: AppIcon(icon: AppIcons.megaphone),
                    title: Text(tr('公告')),
                    subtitle: Text(
                      trf('共 {0} 条，点击查看', [announcementList.length]),
                    ),
                    trailing: AppIcon(icon: AppIcons.chevronRight),
                    onTap: () => Navigator.push(
                      context,
                      appPageRoute(context, (_) => AnnouncementListPage()),
                    ),
                  ),
                ),
                SizedBox(height: AppTokens.spacingMd),
              ],
              GlassCard(
                child: ListTile(
                  leading: AppIcon(icon: AppIcons.swap),
                  title: Text(tr('换绑订阅')),
                  subtitle: Text(tr('更换订阅链接或账号')),
                  onTap: () => _showBindDialog(isRebind: true),
                ),
              ),
              // 退出登录（0.1.82）：只在已登录时显示，只清会话。
              if (username != null) ...[
                SizedBox(height: AppTokens.spacingMd),
                GlassCard(
                  child: ListTile(
                    leading: AppIcon(icon: AppIcons.logOut),
                    title: Text(tr('退出登录')),
                    subtitle: Text(tr('只清除本地登录会话，订阅与节点不受影响')),
                    onTap: _onLogout,
                  ),
                ),
              ],
              // 清除主订阅绑定（0.1.82 独立入口）：只在有主订阅绑定时
              // 显示；手动导入的订阅不受影响。
              if (hasPrimaryBinding) ...[
                SizedBox(height: AppTokens.spacingMd),
                GlassCard(
                  child: ListTile(
                    leading: AppIcon(icon: AppIcons.trash),
                    title: Text(tr('清除主订阅绑定')),
                    subtitle: Text(tr('手动导入的订阅不受影响')),
                    onTap: _onClearPrimaryBinding,
                  ),
                ),
              ],
            ]),
          ),
        ),
      ],
    );
  }
}
