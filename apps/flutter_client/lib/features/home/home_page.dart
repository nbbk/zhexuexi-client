import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app_motion.dart';
import '../../core/app_visibility.dart';
import '../../widgets/app_icon.dart';
import '../../core/app_tokens.dart';

import '../../core/clash_api_client.dart';
import '../../core/app_theme.dart';
import '../../core/core_provider.dart';
import '../../core/node_model.dart';
import '../../core/routing_mode.dart';
import '../../core/singbox_core.dart';
import '../../core/singbox_config.dart';
import '../../core/userinfo.dart';
import '../../services/android_widget_service.dart';
import '../../services/announcement_service.dart';
import '../../services/config_rebuild.dart';
import '../../services/desktop_core_guard.dart';
import '../../services/custom_rules_notifier.dart';
import '../../services/egress_check.dart';
import '../../services/favorite_store.dart';
import '../../services/lan_address.dart';
import '../../services/lan_proxy_notifier.dart';
import '../../services/nodes_notifier.dart';
import '../../services/subscription_store.dart';
import '../../services/speed_result_store.dart';
import '../../services/remote_config_notifier.dart';
import '../../services/routing_mode_notifier.dart';
import '../../services/settings_notifier.dart';
import '../../services/macos_system_proxy.dart';
import '../../services/windows_system_proxy.dart';
import '../../services/single_node_store.dart';
import '../../features/announcements/announcement_list_page.dart';
import '../../widgets/announcement_marquee.dart';
import '../../widgets/egress_detail_dialog.dart';
import '../../widgets/glass_card.dart';
import '../../widgets/liquid_glass.dart';
import '../../widgets/power_button.dart';
import '../../l10n/l10n.dart';

/// 首页：一个大开关 + 当前节点 + 实时速率 + 流量三格 + 模式切换 + 公告栏。
///
/// 切片 3：开关接真实核心（[CoreService]），速率读 Clash API `/traffic`，
/// 流量三格读订阅 `subscription-userinfo` 头，模式三档
/// 切换立即生效（失败回滚旧模式）。
/// 流量口径写在界面上：限流按全部节点流量算（切片 10 改口径，旧“仅中转”已取消）。
class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key, required this.onGoToMe, required this.appName});

  /// bundled 配置提示被用户关掉的持久化标志（SharedPreferences 键）。
  ///
  /// 只记这一条横幅：关过就不再出现，即使远程配置源仍是 bundled；
  /// offline（cached）与强制更新那两条是状态提示，不走这个键、不能关。
  static const bundledConfigHintDismissedKey = 'dismissed_bundled_config_hint';

  /// 跳到“我的”页（绑定订阅）的回调。
  final VoidCallback onGoToMe;

  /// 品牌名（窄屏 SliverAppBar 的标题；宽屏时顶栏由 AppShell 提供）。
  final String appName;

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage>
    with WidgetsBindingObserver {
  /// 首页卡片固定高度（第 9 项）：卡片不再随内容长短伸缩。
  ///
  /// 状态卡 72 = 两行 ListTile 的标准高度（标题＋副标题各一行）；
  /// 最矮的那张（offline 单行标题 56）往上取整到 72，正常文案
  /// 两行都放得下；标题/副标题超长时内部省略，不把卡片撑高。
  static const double _homeCardHeight = 72;

  /// 流量格固定高度 102 = 内边距 spacingMd 16×2 + 数值两行
  /// （titleMedium 行高 24）×2 + 间隔 4 + 标签（bodySmall 行高 18）；
  /// 按最满的那格（实时速率“↑ x / ↓ y”两行）取，单行数值的格
  /// 内容垂直居中，不留高低差。
  static const double _statCellHeight = 102;

  late CoreStatus _status;
  TrafficSample? _sample;
  bool _busy = false;
  bool _widgetToggleHandling = false;
  StreamSubscription<CoreStatus>? _statusSub;
  StreamSubscription<TrafficSample>? _trafficSub;

  /// 启动探活位（2026-11-26 二轮修复，方案 A）：核心在跑但出站
  /// 拨测失败时为 true，首页保持“运行中”，另起一行写失败原因＋
  /// “重新拨测”按钮；不翻 CoreStatus.error（翻了会闩锁首页的
  /// 速率与计时，还让节点页误判成“开关关着”）。
  bool _probeFailed = false;
  String? _probeError;

  /// 正在换端口重试时的提示（0.1.42，②）：核心在跑、拨测还没定论，
  /// 副标题显示这行而不是“已连接时长”，让用户知道正在重试。
  String? _probeHopStatus;
  StreamSubscription<ProbeState>? _probeSub;

  /// 正在手动重新拨测（按钮防重复点）。
  bool _probing = false;

  /// 出口自检状态（0.1.46，P2-5；0.1.48 起放共享 provider
  /// [egressCheckProvider]，首页卡片与节点弹窗都读它，不再放
  /// 首页 State 里）。

  /// 本轮连接开始的时间（“已连接 HH:MM:SS”用；断开后清掉）。
  DateTime? _connectedSince;

  /// 已连接时每秒刷一次时长（只在运行中跑，断开就停）。
  Timer? _durationTimer;

  /// bundled 配置提示是否已关掉。
  ///
  /// 默认先按已关掉，避免已关过的用户冷启动时横幅闪现一下；
  /// 异步读回真实值后按实际刷新（没关过的随后出现）。
  bool _bundledHintDismissed = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadBundledHintDismissed();
    final core = ref.read(coreServiceProvider);
    _status = core.status;
    _probeFailed = core.probeFailed;
    _probeError = core.lastProbeError;
    _probeHopStatus = core.probeState.hopStatus;
    _probeSub = core.probeStream.listen((probe) {
      if (!mounted) return;
      setState(() {
        _probeFailed = probe.failed;
        _probeError = probe.error;
        _probeHopStatus = probe.hopStatus;
      });
    });
    _statusSub = core.statusStream.listen((status) {
      if (!mounted) return;
      setState(() => _status = status);
      _syncTraffic();
      _syncDurationTimer(status);
      // 异步失败（服务在 :remote 进程里起不来）不同步抛错，只走这条
      // 状态流：转成失败态时把原因弹出来，不然用户只看到干巴巴的
      // “连接失败”，不知道为什么（2026-11-26 真机就是这么丢的）。
      if (status == CoreStatus.error) {
        final reason = core.lastError;
        if (reason != null && reason.isNotEmpty) {
          _showSnack(trf('连接失败：{0}', [_readableError(reason)]));
        }
      }
    });
    _syncTraffic();
    // 安卓桌面小组件需要打开 app 才能开关时（未授权/无节点/TUN 关/
    // 强制更新），原生侧回调到这里，走与大开关完全相同的逻辑。
    if (Platform.isAndroid) {
      final widgetService = ref.read(androidWidgetServiceProvider);
      widgetService.setToggleCallback(_handleWidgetToggleRequest);
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (await widgetService.consumePendingToggle()) {
          _handleWidgetToggleRequest();
        }
      });
    }
  }

  void _handleWidgetToggleRequest() {
    if (_widgetToggleHandling) return;
    _widgetToggleHandling = true;
    unawaited(() async {
      try {
        // 冷启动时节点可能还在加载：等它落定再开关，避免误报没节点。
        for (var i = 0; i < 50 && mounted; i++) {
          final nodes = ref.read(nodesProvider);
          final switching =
              _status == CoreStatus.starting || _status == CoreStatus.stopping;
          if (nodes.status != NodesStatus.loading && !switching) break;
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
        if (mounted) await _onToggle();
      } finally {
        _widgetToggleHandling = false;
      }
    }());
  }

  /// 恢复可见（0.1.99）：最小化/挂后台期间速率样本只存不刷，
  /// 一回来立即重建显示最新样本与连接时长，不等下一秒、
  /// 不冻旧值。失焦（inactive）本就照常刷新，见
  /// [lifecycleAllowsRealtime]。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (mounted && lifecycleAllowsRealtime(state) && _tabVisible) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (Platform.isAndroid) {
      ref.read(androidWidgetServiceProvider).setToggleCallback(null);
    }
    _statusSub?.cancel();
    _probeSub?.cancel();
    _trafficSub?.cancel();
    _durationTimer?.cancel();
    super.dispose();
  }

  /// 手动重新拨测（探活失败提示下的按钮）：只调核心的探活，不动
  /// 大开关（大开关仍是停核心）。跑完后探活流会推新结果，失败
  /// 提示自动刷新或消失；这里不另弹 SnackBar。
  Future<void> _retryProbe() async {
    if (_probing || _status != CoreStatus.started) return;
    setState(() => _probing = true);
    try {
      await ref.read(coreServiceProvider).retryProbe();
    } finally {
      if (mounted) setState(() => _probing = false);
    }
  }

  /// 出口自检（0.1.46，P2-5；0.1.47 改走核心）：同时查 v4 与 v6 的
  /// 出口 IP。
  ///
  /// 核心在跑时请求走本地 mixed 入站（已选出站），查到的是当前节点
  /// 的出口 IP；核心没跑时才直连，查到的是本机直连网络的出口——
  /// 结果按这个口径标（见 [EgressCheckResult.viaTunnel]）。0.1.46
  /// 的注释“核心不用在跑”是错的：直发量的是 App 自身流量，安卓上
  /// 它不走隧道（防环路），自检量的是手机卡直连网络。检测中按钮防
  /// 重复点；两路各 5 秒超时，失败的那族显示“无”，不拖另一路。
  Future<void> _onEgressCheck() async {
    final lan = ref.read(lanProxyProvider);
    final nodesState = ref.read(nodesProvider);
    final currentNode = nodesState.selectedNode;
    // 0.1.51：自检前把选择器对齐到界面选中节点（见
    // [EgressCheckNotifier.check]）：选择器当前值可能与界面选中
    // 脱节，自检走 mixed 入站跟的是选择器当前值，脱节时量的是别的
    // 节点的出口。自动选择开着时同样适用——后台重测改选是调
    // selectNode 更新选中，选中本身就是自动选中的那个。
    final selectedTag = currentNode == null
        ? null
        : SingboxConfigBuilder.selectorTagForNode(
            nodesState.nodes,
            currentNode,
          );
    await ref
        .read(egressCheckProvider.notifier)
        .check(
          coreRunning: _status == CoreStatus.started,
          nodeKey: currentNode?.dedupKey,
          mixedPort: lan.port,
          proxyCredentials: lan.authCredentials,
          selectedNodeTag: selectedTag,
          alignSelector: (tag) =>
              ref.read(clashApiClientProvider).selectProxy('Proxy', tag),
        );
  }

  /// “当前出口”卡片的副标题（0.1.46，P2-5）：没检测过时写入口
  /// 说明；检测中写“检测中…”；有结果时两族各写 IP 或“无”，再加
  /// 经隧道/直连的口径——不标口径，“查到 v6”会被误读成“节点有 v6”。
  /// 结果只在“测出它时选中的节点＝当前选中节点”时有效
  /// （见 [egressResultValid]）：切节点后旧结果不复用，显示入口
  /// 说明而不是上一个节点的 IP。
  String _egressSubtitle(EgressCheckState egress, String? nodeKey) {
    if (egress.checking) return tr('检测中…');
    final result = egressResultValid(egress, nodeKey) ? egress.result : null;
    if (result == null) return tr('点“检测”查当前两族出口');
    final via = result.viaTunnel ? tr('经隧道') : tr('直连');
    return trf('IPv4 {0} · IPv6 {1}（{2}）', [
      result.ipv4 ?? tr('无'),
      result.ipv6 ?? tr('无'),
      via,
    ]);
  }

  /// 点“当前出口”卡片弹详情弹窗（0.1.48）：顶上是当前节点全名
  /// （允许换行）＋口径，下面 v4/v6 各一行带复制按钮。
  Future<void> _showEgressDetail() async {
    await showAppDialog<void>(
      context: context,
      builder: (context) => const EgressDetailDialog(),
    );
  }

  /// 首页当前是不是选中 tab（0.1.95 内存/性能）：AppShell 给
  /// 非选中 tab 包了 TickerMode(enabled: false)，这里借它判断
  /// 可见性——不在选中 tab 时时长/流量只更新数据、不重建整页
  /// （整页重建每秒造一批 widget/paragraph 垃圾，堆高水位
  /// 降不回去）；切回首页时 TickerMode 变化会触发一次重建，
  /// 显示的仍是最新值。单独泵 HomePage 的测试没有 TickerMode
  /// 祖先，[TickerMode.valuesOf] 默认 enabled，行为不变。
  bool get _tabVisible => mounted && TickerMode.valuesOf(context).enabled;

  /// 连接时长计时：运行中开始每秒刷一次，离开运行中就停并清掉起点。
  void _syncDurationTimer(CoreStatus status) {
    if (status == CoreStatus.started) {
      _connectedSince ??= DateTime.now();
      _durationTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
        // 0.1.94 性能：窗口真不可见（最小化/挂后台）时不刷
        // 整页；0.1.99：失焦但可见（inactive）照常刷，
        // 不然切走窗口时长就冻住。恢复可见由
        // didChangeAppLifecycleState 立即刷新。
        // 0.1.95：不在选中 tab 时同样不刷（见 [_tabVisible]）。
        if (mounted &&
            _status == CoreStatus.started &&
            _tabVisible &&
            lifecycleAllowsRealtime(WidgetsBinding.instance.lifecycleState)) {
          setState(() {});
        }
      });
    } else {
      _durationTimer?.cancel();
      _durationTimer = null;
      if (status != CoreStatus.starting) _connectedSince = null;
    }
  }

  /// 核心已启动时订阅 Clash API 实时流量，否则取消订阅、速率回“—”。
  /// 核心停止后 127.0.0.1:9090 连不上，流以错误结束，同样回“—”。
  void _syncTraffic() {
    if (_status == CoreStatus.started && _trafficSub == null) {
      final client = ref.read(clashApiClientProvider);
      _trafficSub = client.trafficStream().listen(
        (sample) {
          // 0.1.94 性能：真不可见时只存样本不重建整页玻璃。
          // 0.1.99：失焦但可见（inactive）照常重建，实时
          // 速率切走窗口也变动；最小化/挂后台只存样本，
          // 恢复可见立即显示最新值。
          // 0.1.95：不在选中 tab 时同样只存样本（见 [_tabVisible]）。
          if (!mounted) return;
          if (_tabVisible &&
              lifecycleAllowsRealtime(WidgetsBinding.instance.lifecycleState)) {
            setState(() => _sample = sample);
          } else {
            _sample = sample;
          }
        },
        onError: (_) {
          if (mounted) setState(() => _sample = null);
        },
        onDone: () {
          if (mounted) setState(() => _sample = null);
        },
      );
    } else if (_status != CoreStatus.started && _trafficSub != null) {
      _trafficSub?.cancel();
      _trafficSub = null;
      if (mounted) setState(() => _sample = null);
    }
  }

  /// 大开关：已启动时停核心；未启动时先按当前模式生成配置（校验失败
  /// 保留旧配置、不启动），再启动核心。没有节点时不启动，提示先绑定订阅。
  /// 强制更新时（切片 7）不启动，只弹升级说明。
  Future<void> _onToggle() async {
    if (_busy ||
        _status == CoreStatus.starting ||
        _status == CoreStatus.stopping) {
      return;
    }
    if (ref.read(remoteConfigProvider).forceUpdateRequired) {
      await _showForceUpdateDialog();
      return;
    }
    final core = ref.read(coreServiceProvider);
    if (_status == CoreStatus.started) {
      setState(() => _busy = true);
      try {
        await core.stop();
      } catch (e) {
        _showSnack(trf('断开失败：{0}', [e]));
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      return;
    }
    final nodesState = ref.read(nodesProvider);
    if (nodesState.nodes.isEmpty) {
      _showSnack(tr('请先绑定订阅，再开启代理'));
      widget.onGoToMe();
      return;
    }
    // TUN 强制只剩安卓（0.1.88）：安卓 VPN 必须 TUN，关着自动
    // 打开并提示（没有 TUN 入站流量进不去核心，假运行问题 6）；
    // Windows TUN 改可选、系统代理可独立接管，不再强制；
    // macOS TUN 独立偏好默认关。桌面双关时核心照跑但
    // 不接管流量，先说清再启动，状态文案也持续提示。
    if (forceTunOnStart(
      isAndroid: Platform.isAndroid,
      tun: ref.read(settingsProvider).tun,
    )) {
      await ref.read(settingsProvider.notifier).setTun(true);
      _showSnack(tr('已自动开启 TUN，否则无法代理'));
    }
    if (noTrafficTakeover(
      isDesktop: Platform.isWindows || Platform.isMacOS,
      tun: effectiveTunEnabled(
        isMacOS: Platform.isMacOS,
        settings: ref.read(settingsProvider),
      ),
      systemProxy: ref.read(settingsProvider).systemProxy,
    )) {
      _showSnack(tr('TUN 与系统代理都关着，核心运行也不会接管流量'));
    }
    // 桌面端口冲突自动换端口（0.1.89）：mixed 端口被占
    // 时换空闲端口并提示，配置/系统代理/环境变量同源
    // 跟着新端口走（见 desktop_core_guard.dart）。
    setState(() => _busy = true);
    final portNotice = await ensureMixedPortFree(ref);
    if (portNotice != null && mounted) _showSnack(portNotice);
    // 启动前把系统代理偏好与 mixed 端口同步进插件（Windows
    // 单点，见 windows_system_proxy.dart）。
    syncWindowsSystemProxyPreference(ref);
    syncMacosSystemProxyPreference(ref);
    try {
      final mode = ref.read(routingModeProvider).mode;
      final result = await core.applyNodes(
        nodesState.nodes,
        mode: mode,
        // 带着当前选中的节点生成配置：节点页选过的节点，启动后还用它，
        // 不然每次启动都回到默认规则（第一个直连节点）。
        selectedNodeName: nodesState.selectedNodeName,
        selectedSubscriptionId: nodesState.selectedSubscriptionId,
        selectedNodeKey: nodesState.selectedNodeKey,
        // 自动选择状态照常带上（0.1.45 follow-up：策略跟选中节点走，
        // autoSelect 只保留透传）。
        autoSelect: nodesState.autoSelectEnabled,
        // 出口优先同样带上（0.1.46，P2-5）：不带就回落默认
        // `IPv4 优先`，等于悄悄改了用户的开关。
        egressPreference: ref.read(settingsProvider).egressPreference,
        // 自定义规则与 TUN 开关跟着一起进配置（切片 6）：启动不能把
        // 设置页配好的规则与 TUN 丢掉。
        customRules: ref.read(customRulesProvider.notifier).activeRules,
        tunEnabled: effectiveTunEnabled(
          isMacOS: Platform.isMacOS,
          settings: ref.read(settingsProvider),
        ),
        // 局域网代理同样要带上（不带就回落默认值，等于悄悄关了它）。
        lanProxy: ref.read(lanProxyProvider).enabled,
        lanProxyPort: ref.read(lanProxyProvider).port,
        lanProxyUsername: ref.read(lanProxyProvider).authCredentials?.username,
        lanProxyPassword: ref.read(lanProxyProvider).authCredentials?.password,
      );
      if (!result.ok) {
        // 校验失败要报出真实原因（2026-11-26：TUN 的 stack 字段被
        // schema 拒时这里只剩固定文案，用户完全不知道为什么）：
        // 取第一条错误（通常就是根因那句），太长时截断，SnackBar
        // 里放不下全文；空错误列表时回落固定文案。
        final reason = result.errors.isNotEmpty ? result.errors.first : '';
        _showSnack(
          reason.isEmpty
              ? tr('配置生成失败，已保持上次连接')
              : trf('配置生成失败：{0}，已保持上次连接', [_shortReason(reason)]),
        );
        return;
      }
      if (result.skipped.isNotEmpty) {
        _showSnack(trf('{0} 个节点暂不支持，已跳过', [result.skipped.length]));
      }
      await core.start();
    } on StateError catch (e) {
      _showSnack(trf('启动失败：{0}', [e.message]));
    } catch (e) {
      _showSnack(trf('启动失败：{0}', [e]));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 模式切换：失败时 [RoutingModeNotifier.setMode] 已回滚旧模式，
  /// 这里只提示一句，不再动状态；提示里带 setMode 写进
  /// errorMessage 的真实原因（2026-11-26：以前只弹固定句）。
  Future<void> _onModeChanged(Set<String> selected) async {
    if (selected.isEmpty) return;
    final next = RoutingMode.fromStorage(selected.first);
    final ok = await ref.read(routingModeProvider.notifier).setMode(next);
    if (!ok && mounted) {
      final reason = ref.read(routingModeProvider).errorMessage;
      _showSnack(reason ?? tr('切换失败，已保持原模式'));
    }
  }

  /// 首页局域网代理格子的值：关着显示“关闭”，开着显示监听地址
  /// （手机 IP:端口，IP 拿不到时只显示“已开启”）。
  String _lanProxyCellValue() {
    final lan = ref.watch(lanProxyProvider);
    if (lan.switching) return tr('切换中…');
    // 状态义的「关闭」英文是 Off，与弹窗按钮 Close 不同义，单独给。
    if (!lan.enabled) {
      return appLocale == AppLocale.en ? 'Off' : tr('关闭');
    }
    final ip = ref.watch(lanIpProvider).valueOrNull;
    if (ip == null) return tr('已开启');
    return '$ip:${lan.port}';
  }

  /// 首页局域网代理格子：点一下切换开关（与设置页的开关完全一致，
  /// 不用二次确认，和模式切换三档一样）；失败回滚并提示。
  /// 没节点时只记偏好（下次生成配置时生效），提示一句。
  Future<void> _onLanProxyCellTap() async {
    final lan = ref.read(lanProxyProvider);
    if (lan.switching) return;
    final prev = lan.enabled;
    final next = !prev;
    await ref.read(lanProxyProvider.notifier).setEnabled(next);
    final ok = await rebuildConfigWithCurrentSettings(ref);
    if (!mounted) return;
    if (!ok) {
      await ref.read(lanProxyProvider.notifier).setEnabled(prev);
      _showSnack(tr('局域网代理切换失败，已保持原设置'));
      return;
    }
    if (ref.read(nodesProvider).nodes.isEmpty) {
      _showSnack(next ? tr('局域网代理已开启，下次启动核心时生效') : tr('局域网代理已关闭，下次启动核心时生效'));
    }
  }

  /// 校验原因截断：schema 报错带完整路径很长，SnackBar 里只留前
  /// 120 字，根因（字段名/路径）都在前头，截不掉。
  static String _shortReason(String reason) {
    const maxLength = 120;
    if (reason.length <= maxLength) return reason;
    return '${reason.substring(0, maxLength)}…';
  }

  /// 强制更新说明（切片 7）：配置要求强制更新，且当前版本低于最低版本。
  /// 只用于旧版解析不了新订阅格式这种真断裂场景，不拿来当日常推送。
  /// 下载地址（切片 8）：远程配置的 `download_url`，有就显示成可复制
  /// 的文本（不引 url_launcher，不在本机假装能打开浏览器）；
  /// 配置里没给时不写地址，只说明原因。
  Future<void> _showForceUpdateDialog() async {
    final config = ref.read(remoteConfigProvider).config;
    final downloadUrl = config.downloadUrl;
    if (!mounted) return;
    await showAppDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Text(tr('需要升级客户端')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(config.forceUpdateMessage ?? tr('当前版本无法解析新订阅格式，请升级到最新版。')),
            if (downloadUrl.isNotEmpty) ...[
              SizedBox(height: AppTokens.spacingSm),
              Text(tr('下载地址（长按复制）：')),
              SizedBox(height: 4),
              SelectableText(downloadUrl),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tr('知道了')),
          ),
        ],
      ),
    );
  }

  /// 读回 bundled 配置提示的关闭标志：没存过按没关过处理。
  Future<void> _loadBundledHintDismissed() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(
        () => _bundledHintDismissed =
            prefs.getBool(HomePage.bundledConfigHintDismissedKey) ?? false,
      );
    } catch (_) {
      // 读不到就按没关过处理，横幅正常出现，不静默吞掉提示。
      if (mounted) setState(() => _bundledHintDismissed = false);
    }
  }

  /// 关掉 bundled 配置提示：先立即从界面上消失（条件渲染整条移除，
  /// 不留空位），再把标志持久化，下次打开 App 不再出现。
  /// 只关这一条：offline 与强制更新提示不受影响。
  Future<void> _dismissBundledConfigHint() async {
    if (mounted) setState(() => _bundledHintDismissed = true);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(HomePage.bundledConfigHintDismissedKey, true);
  }

  /// 配置中心重试（离线提示条上的“重试”）：拉一次远程配置，
  /// 拉到了提示条自动消失，拉不到还留着。
  Future<void> _retryConfig() async {
    await ref.read(remoteConfigProvider.notifier).refresh();
  }

  /// 当前节点卡片可点（问题 5）：弹节点列表弹窗，点一行切过去。
  /// 没节点时不弹，只提示去绑定订阅。
  Future<void> _showNodePicker() async {
    if (ref.read(nodesProvider).nodes.isEmpty) {
      _showSnack(tr('请先绑定订阅，再选择节点'));
      widget.onGoToMe();
      return;
    }
    await showAppDialog<void>(
      context: context,
      builder: (context) => const _NodePickerDialog(),
    );
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// 当前节点：节点页选中的节点（[NodesState.selectedNode]），没选过
  /// 时按默认规则（第一个直连节点，没有时第一个）；测速在切片 4，
  /// 测过的节点在这里显示延迟。
  String _currentNodeSubtitle({
    required bool hasNode,
    required int? latencyMs,
    required bool latencyFailed,
  }) {
    if (!hasNode) return tr('绑定订阅后自动选择最快的节点');
    if (latencyMs != null) {
      return trf('延迟 {0}ms', [latencyMs]);
    }
    if (latencyFailed) return tr('测速失败');
    return tr('未测速');
  }

  /// 大开关状态文案（用户 2026-11-25 定稿，优雅简短、不要说明书口吻）：
  /// 未连接「静候连接 / 轻触开启」，已连接「运行中 / 已连接 HH:MM:SS」
  ///（只写已连接时长，不加操作说明）；连接中/断开中/失败同调子短句。
  ///
  /// 2026-11-26 二轮修复（方案 A）：已连接但探活失败时主标题仍是
  /// 「运行中」（核心在跑），副标题改成拨测失败的原因＋“代理可能不通”；
  /// 红字失败区只在真 error（核心停了/崩了）时显示，不在这里复用。
  (String, String) _statusTexts() {
    if (_status == CoreStatus.started && _probeFailed) {
      final reason = _probeError ?? tr('出站拨测失败');
      return (tr('运行中'), trf('出站拨测失败：{0}（代理可能不通）', [reason]));
    }
    // 换端口重试中（0.1.42，②）：主标题仍是「运行中」，副标题显示
    // 正在尝试的端口与次数；重建会闪断 1-2 秒，不吱声用户会以为断网了。
    if (_status == CoreStatus.started &&
        !_probeFailed &&
        _probeHopStatus != null) {
      return (tr('运行中'), _probeHopStatus!);
    }
    // Windows 双关（0.1.88）：核心在跑但不接管流量，副标题
    // 说清，不让「运行中」冒充已代理。
    if (_status == CoreStatus.started &&
        noTrafficTakeover(
          isDesktop: Platform.isWindows || Platform.isMacOS,
          tun: effectiveTunEnabled(
            isMacOS: Platform.isMacOS,
            settings: ref.read(settingsProvider),
          ),
          systemProxy: ref.read(settingsProvider).systemProxy,
        )) {
      return (tr('运行中'), tr('未接管流量：TUN 与系统代理都关着'));
    }
    return switch (_status) {
      CoreStatus.stopped => (tr('静候连接'), tr('轻触开启')),
      CoreStatus.starting => (tr('正在连接…'), tr('稍等片刻')),
      CoreStatus.started => (tr('运行中'), _connectedDurationText()),
      CoreStatus.stopping => (tr('正在断开…'), tr('稍等片刻')),
      CoreStatus.error => (tr('连接失败'), tr('轻触重试')),
    };
  }

  /// 失败原因的人话版：旧版原生告警没带 message 时 Dart 侧只能拼出
  /// "PlatformException(Stopped, null, null, null)"，直接显示等于没说；
  /// 新版原生告警已带人话原因（见 BoxService.stopAndAlert），原样显示。
  String _readableError(String error) {
    if (error.startsWith('PlatformException(Stopped, null')) {
      return tr('服务启动失败（没有返回原因），请重试或重新拉取订阅');
    }
    return error;
  }

  /// 已连接时长：`已连接 HH:MM:SS`。
  String _connectedDurationText() {
    final since = _connectedSince;
    if (since == null) return tr('已连接');
    final d = DateTime.now().difference(since);
    final h = d.inHours.toString().padLeft(2, '0');
    final m = (d.inMinutes % 60).toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return trf('已连接 {0}:{1}:{2}', [h, m, s]);
  }

  /// 已用 / 总量格、剩余格、到期格的文案见 `userinfo.dart` 的同名
  /// 公共函数（首页与我的页共用同一套口径，不各写一份）。
  String _usedTotalText(SubscriptionUserinfo? info) => usedTotalText(info);

  String _remainingText(SubscriptionUserinfo? info) => remainingText(info);

  String _expireText(SubscriptionUserinfo? info) => expireText(info);

  /// 流量口径格的值（0.1.95）：跟随当前节点所属订阅时，
  /// 第三方/手动节点/多订阅下的主订阅都写订阅名，用户
  /// 一眼看出已用/剩余/到期是哪条订阅的；单条主订阅
  /// （含未绑定/旧口径）保持原来的“全部节点”一字不动。
  String _caliberCellValue(HomeTrafficInfo traffic) =>
      traffic.labelWithName ? traffic.subscriptionName! : tr('全部节点');

  /// 六卡下方口径小字（0.1.95）：与口径格同口径——标注
  /// 订阅名时写清“该订阅全部节点”；当前订阅没给流量
  /// 数据时写明是哪条订阅没给、格子显示“—”的原因；
  /// 手动单节点写明没有流量数据。单条主订阅保持原文案。
  String _caliberNoteText(HomeTrafficInfo traffic) {
    final info = traffic.userinfo;
    if (traffic.isManual) {
      return tr('手动添加的节点没有流量数据；切到订阅节点后显示该订阅流量');
    }
    if (traffic.labelWithName) {
      final name = traffic.subscriptionName!;
      return info == null
          ? trf('当前订阅「{0}」未提供流量数据，刷新订阅后显示；流量按该订阅全部节点算', [name])
          : trf('流量口径：{0}（该订阅全部节点，以该订阅用量为准）', [name]);
    }
    return info == null
        ? tr('未拉到流量数据，刷新订阅后显示；流量按全部节点算')
        : tr('流量口径：全部节点（限流按全部节点流量算，以面板用量为准）');
  }

  /// 限流状态行文案（0.1.95）：口径跟随当前订阅后，第三方
  /// 订阅超量不能再写“面板可能已停用”（不是自家面板），
  /// 改中性说法；主订阅保持原文案（与我的页同口径）。
  String? _trafficLimitNoteText(HomeTrafficInfo traffic) {
    final text = trafficLimitText(traffic.userinfo);
    if (text == null || traffic.isPrimary) return text;
    if (trafficLimitStatus(traffic.userinfo) == TrafficLimitStatus.exceeded) {
      return tr('已超量：该订阅可能已停用，节点连不上时请联系管理员');
    }
    return text;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 0.1.95 前台峰值：只 select 首页真正显示的字段——原来
    // watch 整个 nodesProvider，节点页测速时每个延迟更新都
    // 把（哪怕不在前台的）首页整页重建一遍。选中节点只取
    // 名字/延迟/失败/key，六卡取 homeTraffic（值相等，
    // 见 HomeTrafficInfo.==）。
    final nodesView = ref.watch(
      nodesProvider.select((s) {
        final node = s.selectedNode;
        return (
          nodeName: node?.name,
          latencyMs: node?.latencyMs,
          latencyFailed: node?.latencyFailed ?? false,
          nodeKey: node?.dedupKey,
          traffic: s.homeTraffic,
        );
      }),
    );
    // TUN/系统代理开关变化要刷新双关状态文案（0.1.88）；
    // 只 select 这三个开关，其余设置变化不重建首页。
    ref.watch(
      settingsProvider.select(
        (s) => (tun: s.tun, macosTun: s.macosTun, systemProxy: s.systemProxy),
      ),
    );
    final modeState = ref.watch(routingModeProvider);
    final remoteState = ref.watch(remoteConfigProvider);
    final announcements = ref.watch(announcementsProvider);
    final announcementList = announcements.valueOrNull;
    // 六卡口径（0.1.95）：跟随当前选中节点所属订阅，不再
    // 只认主订阅；关主订阅用第三方时显示第三方的
    // 已用/总量/剩余/到期，口径格与小字标注订阅名。
    final traffic = nodesView.traffic;
    final info = traffic.userinfo;
    final currentNodeName = nodesView.nodeName;
    final egress = ref.watch(egressCheckProvider);
    final switching =
        _status == CoreStatus.starting ||
        _status == CoreStatus.stopping ||
        _busy;
    final rateText = _status == CoreStatus.started && _sample != null
        ? '↑ ${formatSpeed(_sample!.up)}\n↓ ${formatSpeed(_sample!.down)}'
        : '—';

    // 0.1.27：背景收到导航壳（AppShell）统一画一次，这里不再自己包
    // GlassBackground——四个 tab 共用一层背景，不可能再不一致。
    // 0.1.63：顶栏是 pinned 玻璃 SliverAppBar（窄屏时页面自己画，
    // 宽屏时顶栏由 AppShell 的标准 AppBar 提供），内容在视口里从栏下
    // 滑过、被模糊；初始布局与 0.1.61 一致（首卡在栏下 16）。
    // 0.1.62 的 extendBodyBehindAppBar＋顶部/底部内边距已撤
    // （探针证实它把 AppBar 高 double-count，首卡顶被顶到 152）。
    final narrow = liquidGlassPageOwnsAppBar(context);
    return CustomScrollView(
      slivers: [
        if (narrow) LiquidGlassSliverAppBar(title: Text(widget.appName)),
        SliverPadding(
          padding: EdgeInsets.all(AppTokens.spacingMd),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              // 远程配置状态条（切片 7）：拉不到配置时给一句提示，不静默；
              // 强制更新时拦住大开关（点开关弹升级说明）。
              // 强制更新提示（0.1.59）：标题与副标题完整显示、不省略——
              // 与下面 bundled 提示同款做法（问题 9）：不设 maxLines、
              // 不设省略号，允许换行，卡片高度由内容定（不固定 72）。
              if (remoteState.forceUpdateRequired)
                GlassCard(
                  margin: EdgeInsets.only(bottom: AppTokens.spacingXs),
                  child: ListTile(
                    leading: AppIcon(icon: AppIcons.download),
                    title: Text(tr('当前版本过低，请升级后使用')),
                    subtitle: Text(
                      trf('最低可用版本 {0}', [remoteState.config.minAppVersion]),
                    ),
                    trailing: TextButton(
                      onPressed: _showForceUpdateDialog,
                      child: Text(tr('查看详情')),
                    ),
                  ),
                ),
              // 离线提示（0.1.59）：标题完整显示、不省略，卡片高度由内容定
              // （同款做法，见 bundled 提示）；只在真正拉取失败后才出现——
              // 拉取进行中（checking）不显示，启动那一下不再闪一条。
              // 拉失败后 checking 复位、offline 仍 true，提示条照常出现；
              // 拉成功变 fresh，offline 变 false，提示条消失。
              if (remoteState.offline && !remoteState.checking)
                GlassCard(
                  margin: EdgeInsets.only(bottom: AppTokens.spacingXs),
                  child: ListTile(
                    leading: AppIcon(icon: AppIcons.cloudOff),
                    title: Text(tr('配置中心暂时连不上，正在用上次的配置')),
                    trailing: TextButton(
                      onPressed: _retryConfig,
                      child: Text(tr('重试')),
                    ),
                  ),
                ),
              // bundled 配置提示：只在仍用包内默认配置、且用户没关过时出现；
              // 点右上角 × 就整条消失并记下来，下次打开不再出现（重试保留）。
              // offline（cached）与强制更新那两条不在这里，不可关闭。
              //
              // 标题与副标题完整显示（问题 9）：实测 390 宽下标题只剩 148px、
              // intrinsic 198px，单行＋省略号会被截成“首次启动需要联网…”；
              // 这里不设 maxLines、不设省略号，允许换行，卡片高度由内容定
              //（不固定 72，见 GlassCard.height 不传即自适应）。
              if (remoteState.source == RemoteConfigSource.bundled &&
                  !_bundledHintDismissed)
                GlassCard(
                  margin: EdgeInsets.only(bottom: AppTokens.spacingXs),
                  child: ListTile(
                    leading: AppIcon(icon: AppIcons.cloudOff),
                    title: Text(tr('首次启动需要联网拉取配置')),
                    subtitle: Text(tr('拉不到配置也能先手动粘贴订阅使用')),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton(
                          onPressed: _retryConfig,
                          child: Text(tr('重试')),
                        ),
                        IconButton(
                          icon: AppIcon(icon: AppIcons.x, size: AppIconSize.sm),
                          tooltip: tr('关闭提示'),
                          onPressed: _dismissBundledConfigHint,
                        ),
                      ],
                    ),
                  ),
                ),
              // 公告栏（0.1.2）：有公告才显示，没有就隐藏、不留占位、
              // 布局收起；失败有缓存显示缓存，加载中/失败无缓存时不显示。
              // 有公告时跑马灯只滚标题行（displayLine），全文在列表页看；
              // 整卡可点，进公告列表页。
              if (announcementList != null && announcementList.isNotEmpty)
                GlassCard(
                  height: _homeCardHeight,
                  margin: EdgeInsets.only(bottom: AppTokens.spacingXs),
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(
                        AppTokens.radiusLarge,
                      ),
                      onTap: () => Navigator.push(
                        context,
                        appPageRoute(context, (_) => AnnouncementListPage()),
                      ),
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: AppTokens.spacingMd,
                        ),
                        child: Row(
                          children: [
                            AppIcon(icon: AppIcons.megaphone),
                            SizedBox(width: AppTokens.spacingSm),
                            Expanded(
                              child: AnnouncementMarquee(
                                lines: announcementList
                                    .map((a) => a.displayLine)
                                    .toList(),
                              ),
                            ),
                            AppIcon(icon: AppIcons.chevronRight),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              SizedBox(height: AppTokens.spacingMd + AppTokens.spacingXs),
              // 大开关：深蓝渐变＋呼吸动效（开）/灰色静态（关），
              // 中心图标是真实 Logo 图（0.1.30 起，不再用手绘近似版）。
              Center(
                child: BreathingPowerButton(
                  // 宽窗口下按宽度 1/3 会涨到 400+（0.1.18 真机：巨型灰圈），
                  // 钳到上限（见 [AppTokens.powerButtonMaxSize]）。
                  size: math.min(
                    MediaQuery.of(context).size.width / 3,
                    AppTokens.powerButtonMaxSize,
                  ),
                  isOn: _status == CoreStatus.started,
                  enabled: !switching,
                  onPressed: _onToggle,
                ),
              ),
              SizedBox(height: AppTokens.spacingXs),
              Center(
                child: Text(
                  _statusTexts().$1,
                  style: theme.textTheme.titleMedium,
                ),
              ),
              SizedBox(height: 2),
              Center(
                child: Text(
                  _statusTexts().$2,
                  style: theme.textTheme.bodySmall,
                  textAlign: TextAlign.center,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              // 探活失败时（核心在跑、出站不通）的“重新拨测”入口
              //（2026-11-26 二轮修复）：只重跑一次拨测，不停核心、
              // 不重建配置；跑完探活流推新结果，上面那行失败提示自动
              // 刷新或消失。大开关仍是停核心，不兼做重测。
              if (_status == CoreStatus.started && _probeFailed)
                TextButton(
                  onPressed: _probing ? null : _retryProbe,
                  child: Text(_probing ? tr('拨测中…') : tr('重新拨测')),
                ),
              // 失败原因常驻显示（2026-11-26）：只在失败态显示 CoreService
              // 记下的最后一次错误原因；只读，不改状态机。
              if (_status == CoreStatus.error) ...[
                SizedBox(height: 4),
                Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: AppTokens.spacingMd,
                  ),
                  child: Text(
                    _readableError(
                      ref.read(coreServiceProvider).lastError ?? tr('连接失败，请重试'),
                    ),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                    textAlign: TextAlign.center,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
              SizedBox(height: AppTokens.spacingMd + AppTokens.spacingXs),
              // 当前节点：点一下弹节点列表弹窗选节点（问题 5）。
              // ListTile 的 onTap 要有 Material 祖先才能画按压墨水，
              // GlassCard 的底色 DecoratedBox 会盖住它（会抛断言）；
              // 照节点行的做法包一层透明 Material＋InkWell（见 _NodeRow）。
              GlassCard(
                height: _homeCardHeight,
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(AppTokens.radiusLarge),
                    onTap: _showNodePicker,
                    child: ListTile(
                      leading: AppIcon(icon: AppIcons.globe),
                      title: Text(
                        currentNodeName == null
                            ? tr('当前节点：未选择')
                            : trf('当前节点：{0}', [currentNodeName]),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        _currentNodeSubtitle(
                          hasNode: currentNodeName != null,
                          latencyMs: nodesView.latencyMs,
                          latencyFailed: nodesView.latencyFailed,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: currentNodeName == null
                          ? TextButton(
                              onPressed: widget.onGoToMe,
                              child: Text(tr('去订阅')),
                            )
                          : AppIcon(icon: AppIcons.chevronRight),
                    ),
                  ),
                ),
              ),
              SizedBox(height: AppTokens.spacingMd),
              // 当前出口（0.1.46，P2-5；0.1.47 改走核心）：同时查 v4 与 v6
              // 的出口 IP，分别显示两族出口或“无”。核心在跑时经本地 mixed
              // 入站查当前节点的出口，核心没跑时直连查本机出口，副标题里
              // 标口径（经隧道/直连）。
              // 0.1.48：卡片显示不动（单行省略照旧），点卡片其他区域弹
              // 详情弹窗（当前节点全名＋v4/v6 各一行带复制）；点“检测”
              // 只跑检测、不弹弹窗（内层按钮手势优先，见节点页延迟芯片）。
              GlassCard(
                height: _homeCardHeight,
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(AppTokens.radiusLarge),
                    onTap: _showEgressDetail,
                    child: ListTile(
                      leading: AppIcon(icon: AppIcons.globe),
                      title: Text(tr('当前出口')),
                      subtitle: Text(
                        _egressSubtitle(egress, nodesView.nodeKey),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: TextButton(
                        onPressed: egress.checking ? null : _onEgressCheck,
                        child: Text(egress.checking ? tr('检测中…') : tr('检测')),
                      ),
                    ),
                  ),
                ),
              ),
              SizedBox(height: AppTokens.spacingMd),
              // 实时速率 + 流量三格（当前节点所属订阅的
              // userinfo 头，0.1.95 起跟随当前订阅）。
              // 格子之间留 8px 缝隙（问题 8），不改卡片高度与内容。
              Row(
                children: [
                  Expanded(
                    child: _StatCell(label: tr('实时速率'), value: rateText),
                  ),
                  SizedBox(width: AppTokens.spacingXs),
                  Expanded(
                    child: _StatCell(
                      label: tr('已用 / 总量'),
                      value: _usedTotalText(info),
                    ),
                  ),
                  SizedBox(width: AppTokens.spacingXs),
                  Expanded(
                    child: _StatCell(
                      label: tr('剩余流量'),
                      value: _remainingText(info),
                    ),
                  ),
                ],
              ),
              SizedBox(height: AppTokens.spacingXs),
              Row(
                children: [
                  Expanded(
                    child: _StatCell(
                      label: tr('到期日'),
                      value: _expireText(info),
                    ),
                  ),
                  SizedBox(width: AppTokens.spacingXs),
                  Expanded(
                    child: _StatCell(
                      label: tr('流量口径'),
                      value: _caliberCellValue(traffic),
                    ),
                  ),
                  SizedBox(width: AppTokens.spacingXs),
                  Expanded(
                    child: _StatCell(
                      label: tr('局域网代理'),
                      value: _lanProxyCellValue(),
                      onTap: _onLanProxyCellTap,
                    ),
                  ),
                ],
              ),
              SizedBox(height: 4),
              Text(
                _caliberNoteText(traffic),
                style: theme.textTheme.bodySmall,
                textAlign: TextAlign.center,
              ),
              // 限流状态行（切片 8）：只在接近限额 / 已超量时出现，
              // 按当前口径订阅的 userinfo 判断（0.1.95）。
              if (_trafficLimitNoteText(traffic) != null) ...[
                SizedBox(height: 4),
                Text(
                  _trafficLimitNoteText(traffic)!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color:
                        trafficLimitStatus(info) == TrafficLimitStatus.exceeded
                        ? theme.colorScheme.error
                        : theme.colorScheme.onSurface,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
              SizedBox(height: AppTokens.spacingMd),
              // 模式切换（三档，切换后重载配置，失败回滚旧模式）。
              // 0.1.62：液态玻璃分段控件（白片 thumb .55s 主弹簧滑动），
              // 选中文字用主题深蓝（白片上可读）；行为与旧 SegmentedButton
              // 一致（_onModeChanged 仍收 Set<String>，这里包一层）。
              // 0.1.64：总高回 0.1.61 的 48（SegmentedButton 最小高 40＋
              // 触摸目标补 8；LiquidGlassSegmented 内层高 40，总高
              // 40＋内边距 6＋边框 2＝48）。
              LiquidGlassSegmented<String>(
                segments: [
                  (value: 'rule', label: tr('规则模式')),
                  (value: 'global', label: tr('全局模式')),
                  (value: 'direct', label: tr('直连模式')),
                ],
                selected: modeState.mode.storageValue,
                onChanged: modeState.switching
                    ? null
                    : (value) => _onModeChanged({value}),
              ),
            ]),
          ),
        ),
      ],
    );
  }
}

/// 节点选择弹窗（问题 5）：按订阅分组列出 [nodesProvider] 的节点
///（名称＋延迟），当前选中的一行标出来（选中底色＋对勾）；点某一行
/// 就调 [NodesNotifier.selectNode] 切过去，成功关弹窗，失败把原因
/// 留在弹窗里（不静默）。
///
/// 分组（2026-11-26）：不同订阅的节点不混在一起，每个订阅一组，
/// 组头是订阅名，组内节点保持 [nodesProvider] 原有顺序、不重排；
/// 选中只变选中态，不挪位置。分组默认全部折叠，点组头展开/收起，
/// 折叠状态只记在弹窗 State 里，不持久化。
///
/// 测速：弹窗里有“测速全部”（[NodesNotifier.testAllSpeeds]）与
/// “测速当前节点”（[NodesNotifier.testSingleSpeed]，只测当前选中
/// 节点）；每行点延迟处只测这一行（复用节点页 `_LatencyChip` 的
/// 做法），测速中该行转圈、其他行不动。测完弹窗里的延迟就地更新。
class _NodePickerDialog extends ConsumerStatefulWidget {
  const _NodePickerDialog();

  @override
  ConsumerState<_NodePickerDialog> createState() => _NodePickerDialogState();
}

/// 一组节点：组 key（折叠状态用）＋组头标题＋组内节点（原顺序）。
typedef _NodeGroup = ({String key, String title, List<Node> nodes});

class _NodePickerDialogState extends ConsumerState<_NodePickerDialog> {
  /// 弹窗内显示的错误（切节点失败的原因 / 测速失败的原因），不关弹窗。
  String? _error;

  /// 正在测当前选中节点（按钮禁用、防重复点）。
  bool _testing = false;

  /// 正在测全部节点（按钮禁用、防重复点）。
  bool _testingAll = false;

  /// 已展开的分组 key；默认空＝全部折叠，只记在弹窗 State 里。
  final Set<String> _expandedGroups = {NodesNotifier.favoritesGroupKey};

  /// 按订阅分组：组内保持 [nodes] 原有顺序，不重排；组按首次出现
  /// 的顺序排。
  List<_NodeGroup> _groupNodes(List<Node> nodes) {
    final groups = <_NodeGroup>[];
    final byKey = <String, _NodeGroup>{};
    for (final node in nodes) {
      final (key: key, title: title) = _groupOf(node);
      var group = byKey[key];
      if (group == null) {
        group = (key: key, title: title, nodes: <Node>[]);
        byKey[key] = group;
        groups.add(group);
      }
      group.nodes.add(node);
    }
    return groups;
  }

  /// 分组标题取值：单节点那组固定叫“手动添加”（[SingleNodeStore]
  /// 的显示名，见 single_node_store.dart）；其余订阅有订阅名用
  /// 订阅名，没名字用订阅 id，两者都没有叫“未命名订阅”。
  ({String key, String title}) _groupOf(Node node) {
    final id = node.subscriptionId;
    if (id == SingleNodeStore.singleNodesId) {
      return (
        key: id!,
        title: subscriptionDisplayName(
          SingleNodeStore.singleNodesName,
          isPrimary: false,
        ),
      );
    }
    final name = node.subscriptionName?.trim();
    if (name != null && name.isNotEmpty) {
      // 系统默认名走翻译（0.1.78），用户改过的名字原样。
      return (
        key: id ?? name,
        title: subscriptionDisplayName(
          name,
          isPrimary: id == SubscriptionEntry.primaryId,
        ),
      );
    }
    if (id != null && id.isNotEmpty) {
      return (key: id, title: id);
    }
    return (key: '', title: tr('未命名订阅'));
  }

  /// 点一行：调 selectNode 切过去；成功关弹窗，失败把原因留在弹窗里。
  Future<void> _select(Node node) async {
    final ok = await ref.read(nodesProvider.notifier).selectNode(node);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _error = ref.read(nodesProvider).selectionReason ?? tr('切换失败，请重试');
    });
  }

  /// 测当前选中节点的连通性（testSingleSpeed 只测这一个，不测全部）；
  /// 测完 nodesProvider 里的延迟已更新，弹窗跟着刷新。
  Future<void> _testSelected() async {
    if (_testing) return;
    final selected = ref.read(nodesProvider).selectedNode;
    if (selected == null) return;
    setState(() {
      _testing = true;
      _error = null;
    });
    final ok = await ref.read(nodesProvider.notifier).testSingleSpeed(selected);
    if (!mounted) return;
    setState(() {
      _testing = false;
      if (!ok) {
        _error = ref.read(nodesProvider).speedTestError ?? tr('正在测速，请稍后再试');
      }
    });
  }

  /// 测全部节点（testAllSpeeds 测全部，不只测当前选中节点）；
  /// 测速中按钮禁用、防重复点；失败原因留在弹窗里。
  /// 单节点测速失败不走这里（只标该节点），只有整轮没跑起来
  /// 才留错。
  Future<void> _testAll() async {
    if (_testingAll || ref.read(nodesProvider).testingSpeed) return;
    setState(() {
      _testingAll = true;
      _error = null;
    });
    final ok = await ref.read(nodesProvider.notifier).testAllSpeeds();
    if (!mounted) return;
    setState(() {
      _testingAll = false;
      if (!ok) {
        _error = ref.read(nodesProvider).speedTestError ?? tr('测速失败，请稍后再试');
      }
    });
  }

  /// 只测一订阅组（组头“测速”入口）：只测该组内的节点，其他组不动；
  /// 测速中该组头按钮变“测速中…”，其他测速入口按一键测速的规则禁用。
  /// 失败原因留在弹窗里（整轮没跑起来才留错，单节点失败只标该行）。
  Future<void> _testGroup(_NodeGroup group) async {
    final state = ref.read(nodesProvider);
    if (state.testingSpeed || state.testingSingleNodeKey != null) return;
    final ok = await ref
        .read(nodesProvider.notifier)
        .testGroupSpeeds(group.key, group.nodes);
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _error = ref.read(nodesProvider).speedTestError ?? tr('正在测速，请稍后再试');
      });
    }
  }

  /// 只测一行（点行内延迟处触发，复用节点页 `_LatencyChip` 的
  /// 做法）：只改这一行的延迟/失败标记，不碰其他行、不重排；
  /// 一键测速进行中、或已有单节点在测时直接返回（不另起一轮）。
  /// 单节点测速失败只标该行（红点＋原因），不写进弹窗错误行。
  Future<void> _testSingle(Node node) async {
    final state = ref.read(nodesProvider);
    if (state.testingSpeed || state.testingSingleNodeKey != null) return;
    final ok = await ref.read(nodesProvider.notifier).testSingleSpeed(node);
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _error = ref.read(nodesProvider).speedTestError ?? tr('正在测速，请稍后再试');
      });
    }
  }

  /// 弹窗里的延迟文案：与节点页延迟芯片同一口径——测到的数字本身绿色，
  /// 失败只显示红色圆点＋原因（不写“测速失败”四个字当标题），没测过灰字。
  /// 绿色走 [AppTokens.latencyOkColor]（两处共用一对，别各写各的）。
  /// 0.1.25：超过 30 分钟的结果灰字显示（与节点页一致）。
  Widget _latencyLabel(Node node, bool testingThis) {
    final theme = Theme.of(context);
    // 测速中该行转圈（复用节点页 _LatencyChip 的做法），其他行不动。
    if (testingThis) {
      return const SizedBox(
        width: 14,
        height: 14,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    }
    if (node.latencyMs != null) {
      final stale = !SpeedResultStore.isFresh(node.latencyAt);
      final okColor = AppTokens.latencyOkColor(theme.brightness);
      return Text(
        '${node.latencyMs}ms',
        style: TextStyle(
          color: stale ? appThemeTokensOf(context).secondaryText : okColor,
        ),
      );
    }
    if (node.latencyFailed) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: theme.colorScheme.error,
            ),
          ),
          SizedBox(width: 6),
          Flexible(
            child: Text(
              node.latencyFailureReason ?? tr('测速失败'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        ],
      );
    }
    return Text(tr('未测速'));
  }

  @override
  Widget build(BuildContext context) {
    final nodesState = ref.watch(nodesProvider);
    final nodes = nodesState.nodes;
    final selectedName = nodesState.selectedNodeName;
    final testingKey = nodesState.testingSingleNodeKey;
    final testingAll = _testingAll || nodesState.testingSpeed;
    final testingGroupKey = nodesState.testingGroupKey;
    final theme = Theme.of(context);
    // 收藏组置顶（0.1.93）：与节点页同口径，默认展开；
    // 原订阅分组顺序/折叠不变，收藏节点原组保留带星标。
    final favoriteRecords = ref.watch(favoritesProvider);
    final favoriteNodes = matchFavoriteNodes(favoriteRecords, nodes);
    final groups = [
      if (favoriteNodes.isNotEmpty)
        (
          key: NodesNotifier.favoritesGroupKey,
          title: tr('收藏'),
          nodes: favoriteNodes,
        ),
      ..._groupNodes(nodes),
    ];
    return AlertDialog(
      title: Text(tr('选择节点')),
      actionsPadding: EdgeInsets.fromLTRB(8, 0, 8, 8),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_error != null)
              Padding(
                padding: EdgeInsets.only(bottom: AppTokens.spacingXs),
                child: Text(
                  _error!,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final group in groups) ...[
                    _GroupHeader(
                      title: group.title,
                      count: group.nodes.length,
                      expanded: _expandedGroups.contains(group.key),
                      testingGroup: testingGroupKey == group.key,
                      testingAny:
                          testingAll || _testing || testingGroupKey != null,
                      onTap: () {
                        setState(() {
                          if (_expandedGroups.contains(group.key)) {
                            _expandedGroups.remove(group.key);
                          } else {
                            _expandedGroups.add(group.key);
                          }
                        });
                      },
                      onTestGroup: () => _testGroup(group),
                      onCancelTest: () =>
                          ref.read(nodesProvider.notifier).cancelSpeedTest(),
                    ),
                    if (_expandedGroups.contains(group.key))
                      for (final node in group.nodes)
                        _NodeRow(
                          node: node,
                          isFavorite: isFavoriteNode(favoriteRecords, node),
                          isSelected: node.name == selectedName,
                          testingThis: testingKey == node.dedupKey,
                          testingAny: testingAll,
                          latencyLabel: _latencyLabel(
                            node,
                            testingKey == node.dedupKey,
                          ),
                          onSelect: () => _select(node),
                          onTestSingle: () => _testSingle(node),
                        ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
      // 三个按钮必须排成一行（0.1.14）：默认 actions 是 OverflowBar，
      // 三个 TextButton 默认最小宽 64＋内边距 16，在手机宽度下放不下
      // 会折成竖排。做法：只传一个 Row 作 actions 孩子（OverflowBar
      // 不对单个孩子换行）＋按钮收紧（shrinkWrap 去最小宽、横向内边距
      // 8）＋中间文案缩短为“测当前节点”；启用/禁用规则与文案含义不变。
      actions: [
        Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(
              onPressed: testingAll
                  ? () => ref.read(nodesProvider.notifier).cancelSpeedTest()
                  : _testAll,
              style: _dialogActionStyle,
              child: Text(testingAll ? tr('取消测速') : tr('测速全部')),
            ),
            TextButton(
              onPressed:
                  _testing || testingAll || nodesState.selectedNode == null
                  ? null
                  : _testSelected,
              style: _dialogActionStyle,
              child: Text(_testing ? tr('测速中…') : tr('测当前节点')),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              style: _dialogActionStyle,
              child: Text(tr('取消')),
            ),
          ],
        ),
      ],
    );
  }
}

/// 节点弹窗底部三个按钮的收紧样式（0.1.14）：去最小宽、横向内边距 8，
/// 三个排一行才放得下。
final _dialogActionStyle = TextButton.styleFrom(
  padding: const EdgeInsets.symmetric(horizontal: 8),
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
);

/// 订阅分组的组头：点一下展开/收起该组（箭头跟着转）。
/// 标题只写订阅名，节点数另起一格，避免标题带数字后
/// `find.text(订阅名)` 认不出来。右侧有个“测速”小按钮：
/// 只测该组内的节点（0.1.14），测速中变“取消”（0.1.49：点一下
/// 停掉本轮测速）、其他测速入口禁用时它也禁用；点它不触发展开/收起
/// （按钮自己吃掉点击）。
class _GroupHeader extends StatelessWidget {
  const _GroupHeader({
    required this.title,
    required this.count,
    required this.expanded,
    required this.onTap,
    required this.testingGroup,
    required this.testingAny,
    required this.onTestGroup,
    required this.onCancelTest,
  });

  final String title;
  final int count;
  final bool expanded;
  final VoidCallback onTap;

  /// 正在测这一组（按钮变“取消”）。
  final bool testingGroup;

  /// 任何一轮测速进行中（按钮禁用）。
  final bool testingAny;

  /// 点“测速”只测这一组。
  final VoidCallback onTestGroup;

  /// 正在测这一组时点“取消”：停掉本轮测速。
  final VoidCallback onCancelTest;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.symmetric(
          vertical: AppTokens.spacingXs,
          horizontal: AppTokens.spacingXs,
        ),
        child: Row(
          children: [
            AnimatedRotation(
              turns: expanded ? 0.25 : 0,
              duration: Duration(milliseconds: 150),
              child: AppIcon(
                icon: AppIcons.chevronRight,
                size: AppIconSize.sm,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            SizedBox(width: AppTokens.spacingXs),
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall,
              ),
            ),
            Text(
              trf('{0} 个节点', [count]),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            TextButton(
              onPressed: testingGroup
                  ? onCancelTest
                  : testingAny
                  ? null
                  : onTestGroup,
              style: TextButton.styleFrom(
                padding: EdgeInsets.symmetric(horizontal: 8),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(testingGroup ? tr('取消') : tr('测速')),
            ),
          ],
        ),
      ),
    );
  }
}

/// 弹窗里的一行节点：名称＋延迟，选中行用选中底色＋对勾。
///
/// 点行本身是选节点（[_NodePickerDialogState._select]）；点行内
/// 延迟处是只测这一行（内层 InkWell，复用节点页 `_LatencyChip`
/// 的做法：手势仲裁内层优先，点延迟不选中）。测速中该行转圈。
class _NodeRow extends StatelessWidget {
  const _NodeRow({
    required this.node,
    this.isFavorite = false,
    required this.isSelected,
    required this.testingThis,
    required this.testingAny,
    required this.latencyLabel,
    required this.onSelect,
    required this.onTestSingle,
  });

  final Node node;
  final bool isFavorite;
  final bool isSelected;
  final bool testingThis;
  final bool testingAny;
  final Widget latencyLabel;
  final VoidCallback onSelect;
  final VoidCallback onTestSingle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final canTestSingle = !testingThis && !testingAny;
    return ListTile(
      selected: isSelected,
      selectedTileColor: theme.colorScheme.primary.withValues(alpha: 0.08),
      title: Row(
        children: [
          if (isFavorite) ...[
            AppIcon(
              icon: AppIcons.star,
              size: AppIconSize.sm,
              color: const Color(0xFFE8B93C),
            ),
            SizedBox(width: 4),
          ],
          Expanded(
            child: Text(
              node.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      subtitle: Tooltip(
        message: testingThis ? tr('正在测速…') : tr('点一下只测这一个节点'),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppTokens.radiusSmall),
          onTap: canTestSingle ? onTestSingle : null,
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 4),
            child: latencyLabel,
          ),
        ),
      ),
      trailing: isSelected
          ? AppIcon(
              icon: AppIcons.circleCheck,
              size: AppIconSize.sm,
              color: theme.colorScheme.primary,
            )
          : null,
      onTap: onSelect,
    );
  }
}

class _StatCell extends StatelessWidget {
  const _StatCell({required this.label, required this.value, this.onTap});

  final String label;
  final String value;

  /// 点一下切换（只有局域网代理格子传这个；其余格子是纯展示）。
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    // 0.1.65：框里排布钉死（用户真机反馈：六个框看着随内容胀缩）。
    // 外框尺寸本来就是死的（高 102、三等分宽），动的是框里的内容：
    // 数值 1 行／2 行换行推着小字上下错位、实时速率字宽每秒变。
    // 修法是把框里分成两个固定槽位——数值区固定 48 高（最多 2 行，
    // 文本顶对齐，超了省略）、小字区固定 16 高钉在底部，中间 4px 缝：
    // 48＋4＋16＝68，正好是卡高 102 减去上下边框各 1、再减上下内边距
    // 16×2（0.1.65 初版写成 48＋4＋18＝70，漏算了 2px 边框，Column
    // 底溢出 2px，测试当场红——边框也是尺寸，别再漏）。
    // 小字不用 Center 包（Center 会按行高再居中，顶偏移跟着字号变）：
    // 文本直接顶对齐放进 16 高槽，顶距卡顶恒为 1（边框）＋16（内边距）
    // ＋48＋4＝69。
    // 数值仍是最多 2 行（实时速率上下行、已用／总量、到期日三格天生
    // 两行，改单行会丢下载速率与剩余天数，见 031-invest/065-changes.md）；
    // 槽位不动，小字永远在同一高度，两排上下对齐。
    final content = Padding(
      padding: const EdgeInsets.symmetric(
        vertical: AppTokens.spacingMd,
        horizontal: 4,
      ),
      child: Column(
        children: [
          SizedBox(
            height: 48,
            child: Text(
              value,
              style: Theme.of(context).textTheme.titleMedium,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(height: 4),
          SizedBox(
            height: 16,
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodySmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
    // 点按墨水要包在 GlassCard 里面：GlassCard 的底色 DecoratedBox
    // 会盖住外面的 InkWell（见当前节点行的注释）。
    // 0.1.95 前台峰值：六卡走平面玻璃面（同款半透明面/边框/
    // 高光/阴影，不挂 BackdropFilter）。卡下只有平滑渐变，
    // 观感接近；原来六卡＋当前节点/出口卡＋分段＋顶/底栏
    // 共十余层背景模糊，速率/时长每秒刷新与页面切换时
    // 逐层重采样。当前节点/出口卡与悬浮 chrome 仍是真玻璃。
    return GlassCard(
      flat: true,
      height: _HomePageState._statCellHeight,
      child: onTap == null
          ? content
          : Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(AppTokens.radiusLarge),
                onTap: onTap,
                child: content,
              ),
            ),
    );
  }
}
