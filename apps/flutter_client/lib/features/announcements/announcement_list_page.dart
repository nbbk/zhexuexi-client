import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_tokens.dart';
import '../../core/userinfo.dart';
import '../../services/announcement_service.dart';
import '../../widgets/glass_card.dart';
import '../../widgets/liquid_glass.dart';
import '../../l10n/l10n.dart';

/// 公告列表页（2026-11-26 0.1.2 第 3 条）：首页跑马灯 / “我的”页
/// 公告卡点进来，不做单条详情页（全文直接在列表里看）。
///
/// - 置顶在前、其余 `created_at` 倒序；
/// - 每行标题＋正文全文＋时间＋置顶角标；
/// - 空态“暂无公告”只在页内出现（首页与“我的”页没有公告时整卡隐藏）；
/// - 下拉刷新。
///
/// 0.1.63：顶栏是 pinned 玻璃 SliverAppBar（内容在视口里从栏下滑过、
/// 被模糊；初始布局与 0.1.61 一致，首卡在栏下 16）；加载/失败态也
/// 带 SliverAppBar（栏常驻，与 0.1.61 一致）。
/// 0.1.62 的 extendBodyBehindAppBar＋顶部内边距已撤。
class AnnouncementListPage extends ConsumerWidget {
  const AnnouncementListPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final announcements = ref.watch(announcementsProvider);
    return Scaffold(
      body: GlassBackground(
        child: announcements.when(
          data: (list) {
            final sorted = Announcement.sortForDisplay(list);
            if (sorted.isEmpty) {
              return RefreshIndicator(
                onRefresh: () => ref.refresh(announcementsProvider.future),
                child: CustomScrollView(
                  slivers: [
                    LiquidGlassSliverAppBar(title: Text(tr('公告'))),
                    SliverPadding(
                      padding: EdgeInsets.all(AppTokens.spacingMd),
                      sliver: SliverList(
                        delegate: SliverChildListDelegate([
                          SizedBox(height: 120),
                          Center(child: Text(tr('暂无公告'))),
                        ]),
                      ),
                    ),
                  ],
                ),
              );
            }
            return RefreshIndicator(
              onRefresh: () => ref.refresh(announcementsProvider.future),
              child: CustomScrollView(
                slivers: [
                  LiquidGlassSliverAppBar(title: Text(tr('公告'))),
                  SliverPadding(
                    padding: EdgeInsets.all(AppTokens.spacingMd),
                    sliver: SliverList.separated(
                      itemCount: sorted.length,
                      separatorBuilder: (_, _) =>
                          SizedBox(height: AppTokens.spacingSm),
                      itemBuilder: (context, index) {
                        final a = sorted[index];
                        return GlassCard(
                          flat: true,
                          child: Padding(
                            padding: EdgeInsets.all(
                              AppTokens.spacingMd,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        a.title.isEmpty
                                            ? a.displayLine
                                            : a.title,
                                        style: Theme.of(
                                          context,
                                        ).textTheme.titleMedium,
                                      ),
                                    ),
                                    if (a.pinned)
                                      Container(
                                        padding: EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          borderRadius: BorderRadius.circular(
                                            AppTokens.radiusSmall,
                                          ),
                                          border: Border.all(
                                            color: Theme.of(
                                              context,
                                            ).colorScheme.primary,
                                          ),
                                        ),
                                        child: Text(tr('置顶')),
                                      ),
                                  ],
                                ),
                                SizedBox(height: AppTokens.spacingXs),
                                Text(a.body),
                                if (a.createdAt != null) ...[
                                  SizedBox(height: AppTokens.spacingXs),
                                  Text(
                                    formatDateTime(a.createdAt!),
                                    style: Theme.of(
                                      context,
                                    ).textTheme.bodySmall,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
          loading: () => CustomScrollView(
            slivers: [
              LiquidGlassSliverAppBar(title: Text(tr('公告'))),
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: CircularProgressIndicator()),
              ),
            ],
          ),
          error: (error, _) => CustomScrollView(
            slivers: [
              LiquidGlassSliverAppBar(title: Text(tr('公告'))),
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(tr('公告拉取失败')),
                      SizedBox(height: AppTokens.spacingSm),
                      FilledButton(
                        onPressed: () =>
                            ref.invalidate(announcementsProvider),
                        child: Text(tr('重试')),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
