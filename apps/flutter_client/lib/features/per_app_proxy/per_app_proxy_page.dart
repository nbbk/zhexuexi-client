import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_tokens.dart';
import '../../core/core_provider.dart';
import '../../core/singbox_core.dart';
import '../../services/installed_apps_service.dart';
import '../../services/per_app_proxy_notifier.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/liquid_glass.dart';
import '../../l10n/l10n.dart';

/// 分应用代理选择页（Android 专属，0.1.41：白名单/黑名单两种模式）。
///
/// - 白名单：开 = 仅选中应用走代理，其余直连；
/// - 黑名单：开 = 选中应用不走代理，其余走代理；
/// - 关 = 全部应用走代理。
/// 两份列表各存各的 key，切模式不丢另一份（见
/// [PerAppProxyNotifier.setMode]）。选择立即持久化（MMKV，与原生
/// TUN 读的是同一份），但 TUN 是建起来时才读这份配置，所以改完若
/// 核心在跑，须重启核心才生效：页面底部有“重启核心”操作，不静默
/// 不生效；核心没跑时下次启动生效。
class PerAppProxyPage extends ConsumerStatefulWidget {
  const PerAppProxyPage({super.key});

  @override
  ConsumerState<PerAppProxyPage> createState() => _PerAppProxyPageState();
}

class _PerAppProxyPageState extends ConsumerState<PerAppProxyPage> {
  late final Future<List<InstalledApp>> _appsFuture;
  String _query = '';
  bool _dirty = false;
  bool _restarting = false;
  // 栏底（分段/说明/开关/搜索）的自然高度，运行时测量
  //（黑名单为空的提示行有时出现有时不出现，高度可变，写不死）。
  final _headerKey = GlobalKey();
  double _headerHeight = 220.0;

  @override
  void initState() {
    super.initState();
    _appsFuture = ref.read(installedAppsServiceProvider).loadApps();
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  void _markDirty() {
    if (!_dirty) setState(() => _dirty = true);
  }

  /// 开关：开时必须已选至少一个应用，否则只提示、不开。
  void _onEnabledChanged(bool value) {
    if (value) {
      final ok = ref.read(perAppProxyProvider.notifier).setEnabled(true);
      if (!ok) {
        _showSnack(tr('先选至少一个应用，再开启分应用代理'));
        return;
      }
    } else {
      ref.read(perAppProxyProvider.notifier).setEnabled(false);
    }
    _markDirty();
  }

  /// 切模式：读回目标模式那份列表；开着时立即落盘新模式。
  void _onModeChanged(int mode) {
    ref.read(perAppProxyProvider.notifier).setMode(mode);
    _markDirty();
  }

  /// 重启核心让改动生效（停再起；配置已在盘上，start 不会报没配置）。
  Future<void> _restartCore() async {
    setState(() => _restarting = true);
    final core = ref.read(coreServiceProvider);
    try {
      await core.stop();
      await core.start();
      if (!mounted) return;
      setState(() {
        _dirty = false;
        _restarting = false;
      });
      _showSnack(tr('核心已重启，分应用代理已生效'));
    } catch (e) {
      if (!mounted) return;
      setState(() => _restarting = false);
      _showSnack(trf('重启核心失败：{0}', [e]));
    }
  }

  List<InstalledApp> _filtered(List<InstalledApp> apps) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return apps;
    return apps
        .where(
          (app) =>
              app.label.toLowerCase().contains(q) ||
              app.packageName.toLowerCase().contains(q),
        )
        .toList();
  }

  /// 下一帧量栏底的自然高度，变了才 setState（栏底高度跟着走）。
  /// 栏底里是 OverflowBox（高度不收紧），量到的是自然高度；
  /// 高度只在黑名单提示行出现/消失时变，平时不触发重建。
  void _scheduleHeaderMeasure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final height = _headerKey.currentContext?.size?.height;
      if (height == null || (height - _headerHeight).abs() < 0.5) return;
      setState(() => _headerHeight = height);
    });
  }

  @override
  Widget build(BuildContext context) {
    final proxy = ref.watch(perAppProxyProvider);
    final coreRunning =
        ref.read(coreServiceProvider).status == CoreStatus.started;
    // 0.1.63：CustomScrollView＋pinned 玻璃 SliverAppBar（分段/说明/开关/
    // 搜索在栏底，随栏一起 pinned、固定在上；应用列表是 sliver，从栏下
    // 滚过、被栏底玻璃糊掉——就是折射效果；0.1.62 的
    // extendBodyBehindAppBar＋顶部内边距已撤）。栏底高度运行时量
    //（黑名单提示行有时出现有时不出现，见 [_scheduleHeaderMeasure]）。
    // dirty 保存条固定在底下。静止时布局与 0.1.61 一致。
    _scheduleHeaderMeasure();
    return Scaffold(
      body: Column(
        children: [
          Expanded(
            child: CustomScrollView(
              slivers: [
                LiquidGlassSliverAppBar(
                  title: Text(tr('分应用代理')),
                  bottom: PreferredSize(
                    preferredSize: Size.fromHeight(_headerHeight),
                    child: SizedBox(
                      height: _headerHeight,
                      child: OverflowBox(
                        maxHeight: double.infinity,
                        alignment: Alignment.topCenter,
                        child: SizedBox(
                          key: _headerKey,
                          child: Column(
                            children: [
                              Padding(
                                padding: EdgeInsets.fromLTRB(
                                  AppTokens.spacingMd,
                                  AppTokens.spacingMd,
                                  AppTokens.spacingMd,
                                  0,
                                ),
                                // 0.1.62：液态玻璃分段控件（白片 thumb .55s 主弹簧滑动）；
                                // 行为与旧 SegmentedButton 一致。
                                // 0.1.64：总高回 0.1.61 的 48（内层高 40；
                                // 栏底高度运行时量）。
                                child: LiquidGlassSegmented<int>(
                                  segments: [
                                    (value: 1, label: tr('白名单')),
                                    (value: 2, label: tr('黑名单')),
                                  ],
                                  selected: proxy.mode,
                                  onChanged: _onModeChanged,
                                ),
                              ),
                              Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: AppTokens.spacingMd,
                                  vertical: AppTokens.spacingSm,
                                ),
                                child: Text(
                                  proxy.mode == 2
                                      ? tr('黑名单：选中应用不走代理，其余应用走代理')
                                      : tr('白名单：仅选中应用走代理，其他应用直连'),
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ),
                              SwitchListTile(
                                title: Text(
                                  proxy.mode == 2
                                      ? tr('选中应用不走代理')
                                      : tr('仅选中应用走代理'),
                                ),
                                subtitle: Text(
                                  proxy.mode == 2
                                      ? tr('开启后选中的应用直连，其他应用走代理；关闭则全部走代理')
                                      : tr('开启后只有选中的应用走代理，其他应用直连；关闭则全部走代理'),
                                ),
                                value: proxy.enabled,
                                onChanged: _onEnabledChanged,
                              ),
                              if (proxy.enabled &&
                                  proxy.mode == 2 &&
                                  proxy.selected.isEmpty)
                                Padding(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: AppTokens.spacingMd,
                                  ),
                                  child: Text(
                                    tr('黑名单为空时全部应用走代理，相当于没开：先选至少一个应用'),
                                    style: TextStyle(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .error,
                                    ),
                                  ),
                                ),
                              Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: AppTokens.spacingMd,
                                ),
                                child: TextField(
                                  decoration: InputDecoration(
                                    prefixIcon: AppIcon(icon: AppIcons.search),
                                    hintText: tr('搜索应用名或包名'),
                                    border: OutlineInputBorder(),
                                  ),
                                  onChanged: (value) =>
                                      setState(() => _query = value),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: SizedBox(height: AppTokens.spacingSm),
                ),
                FutureBuilder<List<InstalledApp>>(
                  future: _appsFuture,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return SliverFillRemaining(
                        child: Center(child: CircularProgressIndicator()),
                      );
                    }
                    if (snapshot.hasError) {
                      return SliverFillRemaining(
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(tr('应用列表加载失败')),
                              SizedBox(height: AppTokens.spacingSm),
                              FilledButton(
                                onPressed: () => setState(() {
                                  _appsFuture = ref
                                      .read(installedAppsServiceProvider)
                                      .loadApps(refresh: true);
                                }),
                                child: Text(tr('重试')),
                              ),
                            ],
                          ),
                        ),
                      );
                    }
                    final apps = _filtered(snapshot.data ?? const []);
                    if (apps.isEmpty) {
                      return SliverFillRemaining(
                        child: Center(child: Text(tr('没有找到匹配的应用'))),
                      );
                    }
                    return SliverList.builder(
                      itemCount: apps.length,
                      itemBuilder: (context, index) {
                        final app = apps[index];
                        final checked = proxy.selected.contains(
                          app.packageName,
                        );
                        return CheckboxListTile(
                          value: checked,
                          onChanged: (_) {
                            ref
                                .read(perAppProxyProvider.notifier)
                                .togglePackage(app.packageName);
                            _markDirty();
                          },
                          secondary: _appIcon(app),
                          title: Text(app.label),
                          subtitle: Text(app.packageName),
                        );
                      },
                    );
                  },
                ),
              ],
            ),
          ),
          if (_dirty)
            Container(
              width: double.infinity,
              padding: EdgeInsets.symmetric(
                horizontal: AppTokens.spacingMd,
                vertical: AppTokens.spacingSm,
              ),
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      coreRunning ? tr('改动在重启核心后生效') : tr('下次启动核心时生效'),
                    ),
                  ),
                  if (coreRunning)
                    FilledButton(
                      onPressed: _restarting ? null : _restartCore,
                      child: _restarting
                          ? SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(tr('立即重启')),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// 应用图标（有图标字节就显示，没有用名称首字母兜底）。
  Widget _appIcon(InstalledApp app) {
    if (app.iconBytes != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        // 0.1.95 内存：显示 40 逻辑像素，限宽 80 解码
        // （DPR 2 够清晰；原生字节本身 96×96，解码后
        // 每张约 25KiB，列表滚过几百个应用也不堆内存，
        // 图片缓存上限见 main.dart 的 imageCacheMaximumSize）。
        child: Image.memory(
          app.iconBytes!,
          width: 40,
          height: 40,
          cacheWidth: 80,
        ),
      );
    }
    return CircleAvatar(
      child: Text(app.label.isEmpty ? '?' : app.label.characters.first),
    );
  }
}
