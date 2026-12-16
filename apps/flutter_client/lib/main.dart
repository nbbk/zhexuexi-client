import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mmkv/mmkv.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'core/app_motion.dart';
import 'core/app_theme.dart';
import 'core/core_provider.dart';
import 'features/update/app_update_dialog.dart';
import 'core/singbox_core.dart';
import 'services/android_widget_service.dart';import 'services/app_update/app_update_provider.dart';
import 'services/app_update/app_updater.dart';
import 'services/app_update/semver.dart';
import 'services/heartbeat_service.dart';
import 'services/config_rebuild.dart';
import 'services/custom_rules_notifier.dart';
import 'services/lan_proxy_notifier.dart';
import 'services/nodes_notifier.dart';
import 'services/routing_mode_notifier.dart';
import 'services/remote_config_notifier.dart';
import 'services/settings_notifier.dart';
import 'services/subscription_auto_refresh.dart';
import 'services/theme_notifier.dart';
import 'services/windows_single_instance.dart';
import 'services/windows_system_proxy.dart';
import 'services/windows_tray_controller.dart';
import 'widgets/app_shell.dart';
import 'widgets/dismiss_keyboard.dart';
import 'widgets/refractive_glass.dart';
import 'l10n/l10n.dart';

/// 哲学系客户端入口（阶段 0：只搭架子 + 最小验证，未接真实面板/节点）。
///
/// 四个 tab：首页（大开关）/ 节点 / 我的 / 设置。
/// 品牌变量来自远程配置（remoteConfigProvider）：启动时先读本地缓存
/// 的最后一份好配置，拉不到用包内 brand.json，再拉不到用代码默认值；
/// 后台拉到新版就换上，界面跟着变，不用重装。
///
/// MMKV 必须在这里先初始化（小米真机教训，2026-11-25）：
/// flutter_sing_box 的 ProfileStorage 经 MmkvStorage 构造 MMKV 实例，
/// 未初始化时 Dart 侧抛 StateError（“forget initialize MMKV first?”）。
/// 注意：这里的初始化只覆盖 Dart 侧——它经 FFI 调 mmkvInitialize_v2，
/// 不置 Java 包装类的静态 rootDir；原生侧（SettingsManager /
/// ProfileManager 走 com.tencent.mmkv.MMKV）必须另在
/// PluginManager.init() 里调 MMKV.initialize(context, 与 Dart
/// 同一根目录）——Java 默认根目录与 Dart 的不一样
/// （`filesDir/mmkv` 对 `filesDir/app_flutter/mmkv`），
/// 不显式传同一目录原生侧会读到空库。2026-11-26 真机就是栽在这里：
/// Java 侧从未初始化，点开关时 SettingsManager 类初始化失败被毒化，
/// 之后每次访问只剩 NoClassDefFoundError。
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Windows 单实例（0.1.29）：第二份进程在初始化核心/窗口之前就退出，
  // 并唤醒已有实例的窗口（显示＋聚焦）；锁随进程退出自动释放，
  // 更新流程的 exit(0) 与托盘“完全退出”都不受影响。
  // 守卫失败不阻断启动：最坏是多开，不丢启动（见
  // services/windows_single_instance.dart）。
  if (Platform.isWindows) {
    try {
      final first =
          await WindowsSingleInstanceGuard.instance.ensureFirstInstance();
      if (!first) exit(0);
    } catch (_) {
      // 单实例接不上时继续启动。
    }
  }
  // macOS：MMKV 根目录放应用支持目录（与核心存储同处），不落
  // ~/Documents（免 TCC 文稿弹窗与 iCloud 同步）；旧目录迁移见
  // ProfileStorage.getStorageDirectory。其它平台默认不变。
  if (Platform.isMacOS) {
    final support = await getApplicationSupportDirectory();
    await MMKV.initialize(rootDir: p.join(support.path, 'mmkv'));
  } else {
    await MMKV.initialize();
  }
  // 液态玻璃折射 shader 预载（0.1.65）：首帧前载好，玻璃直接画折射，
  // 不先闪一下 blur 再切；载不上（缺 shader 资产／编译失败）不阻断
  // 启动，玻璃退回 blur（RefractiveGlass 内部兜底）。
  try {
    await RefractiveGlass.precache();
  } catch (_) {
    // 预载失败不阻断启动。
  }
  // Windows 托盘（0.1.27）：只在 Windows 上接；点 × 藏托盘不断代理，
  // 托盘菜单“完全退出”才真退进程；其它平台不调用插件。
  // 须在 runApp 之前接好，不然用户一开窗点 × 就直接退了。
  // 托盘接不上不阻断启动：init 内部托盘就绪后才开拦截关闭，万一
  // 哪步失败，× 仍按旧行为直接退出。
  if (Platform.isWindows || Platform.isMacOS) {
    try {
      await DesktopTrayController.instance.init();
    } catch (_) {
      // 托盘/状态栏不可用时不阻断启动；没有托盘就回到旧行为
      //（点 × 直接退出）。
    }
  }
  runApp(const ProviderScope(child: ZhexuexiApp()));
}

class ZhexuexiApp extends ConsumerStatefulWidget {
  const ZhexuexiApp({super.key});

  @override
  ConsumerState<ZhexuexiApp> createState() => _ZhexuexiAppState();
}

class _ZhexuexiAppState extends ConsumerState<ZhexuexiApp> {
  StreamSubscription<CoreStatus>? _widgetStatusSub;
  StreamSubscription<CoreStatus>? _heartbeatStatusSub;
  StreamSubscription<CoreStatus>? _trayStatusSub;
  bool _coreReadyForWidget = false;

  /// 启动安静查已为哪个版本弹过新版提示（同一版本只弹一次，
  /// 避免状态重建时重复弹）。
  String? _updatePromptedVersion;

  @override
  void initState() {
    super.initState();
    // 登录会话保活上报（0.1.81）：核心状态流驱动，运行中周期
    // 上报、停下即停；服务内部静默处理一切失败，不影响界面
    // 与代理本身（见 services/heartbeat_service.dart）。
    _heartbeatStatusSub = ref
        .read(coreServiceProvider)
        .statusStream
        .listen(
          (status) => ref
              .read(heartbeatServiceProvider)
              .setProxyRunning(status == CoreStatus.started),
        );
    // 安卓桌面小组件状态同步（0.1.75）：核心状态流一变就刷新小组件；
    // 节点/设置/远程配置变化在 build 的 ref.listen 里同步元数据。
    if (Platform.isAndroid) {
      _widgetStatusSub = ref
          .read(coreServiceProvider)
          .statusStream
          .listen((_) => _syncAndroidWidget(includeStatus: true));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // 冷启动先只同步节点名/可直启标志，不拿 Dart 默认 stopped
        // 覆盖原生侧已知的运行状态；核心 init 完成后再同步状态。
        _syncAndroidWidget(includeStatus: false);
      });
    }
    // 托盘“完全退出”前先停核心（0.1.31）：停代理＋杀残留测速核心，
    // 不留孤儿占 2080（0.1.30 真机教训）；点 × 藏托盘不走这里，
    // 代理保持运行。
    if (Platform.isWindows || Platform.isMacOS) {
      final tray = DesktopTrayController.instance;
      tray.onBeforeQuit =
          () => ref.read(coreServiceProvider).shutdownForExit();
      tray.onSelectMode = (mode) async {
        final ok = await ref.read(routingModeProvider.notifier).setMode(mode);
        if (!ok) await tray.showWindow();
        _syncTrayState();
      };
      tray.onToggleProxy = _toggleProxyFromTray;
      // Windows 托盘「系统代理」（0.1.88）：切换偏好，核心在跑
      // 立即应用/恢复注册表，没跑只记偏好下次启动生效；失败
      // 显示窗口看提示入口（设置页开关已回滚，不假勾）。
      // macOS 不走此回调，仍是大开关启停。
      tray.onToggleSystemProxy = () async {
        if (!Platform.isWindows) return;
        final next = !ref.read(settingsProvider).systemProxy;
        final ok = await setWindowsSystemProxy(ref, next);
        if (!ok) await tray.showWindow();
        _syncTrayState();
      };
      tray.onToggleTun = () async {
        if (!Platform.isWindows) return;
        final prev = ref.read(settingsProvider).tun;
        await ref.read(settingsProvider.notifier).setTun(!prev);
        final ok = await rebuildConfigWithCurrentSettings(ref);
        if (!ok) {
          await ref.read(settingsProvider.notifier).setTun(prev);
          await tray.showWindow();
        }
        _syncTrayState();
      };
      tray.onCopyEnv = () async {
        await Clipboard.setData(
          ClipboardData(
            text: proxyEnvText(
              port: ref.read(lanProxyProvider).port,
              isWindows: Platform.isWindows,
            ),
          ),
        );
      };
      tray.onOpenDir = () async {
        final dir = await getApplicationSupportDirectory();
        await Process.run(Platform.isMacOS ? 'open' : 'explorer', [dir.path]);
      };
      _trayStatusSub = ref
          .read(coreServiceProvider)
          .statusStream
          .listen((_) => _syncTrayState());
      // 0.1.88：回调接好后再 init 一次（幂等）——main 里 runApp
      // 前的 init 若失败可在此重试；随后 _syncTrayState 重建
      // 菜单，保证菜单点击监听是在引擎运行后注册的新绑定。
      unawaited(
        DesktopTrayController.instance.init().catchError((_) {}),
      );
      _syncTrayState();
    }
    // macOS 退出收尾（0.1.77；0.1.87 起关窗挂后台、状态栏/Dock 退出）：
    // 退之前停核心＋恢复系统代理，不留孤儿进程占端口、更不留
    // 指向死端口的系统代理。Windows 走托盘“完全退出”那条，不动。
    if (Platform.isMacOS) {
      AppLifecycleListener(
        onExitRequested: () async {
          try {
            await ref
                .read(coreServiceProvider)
                .shutdownForExit()
                .timeout(const Duration(seconds: 12));
          } catch (_) {
            // 收尾失败不拦退出；系统代理遗留靠下次启动自愈。
          }
          return AppExitResponse.exit;
        },
      );
    }
    // 远程配置（切片 7）：先读缓存立刻生效，后台再拉新版；
    // 失败不阻断界面，首页按来源给一句提示。
    unawaited(ref.read(remoteConfigProvider.notifier).init());
    // 应用内更新：启动后安静查一次（GitHub → 自托管）；无网络、
    // 已是最新、全部通道失败时都不弹任何东西，只有查到新版才
    // 经 build 里的监听弹一次提示。
    // 必须等首帧后再查：checkManual 会立刻置状态为 checking，
    // 在 initState 里同步调会打断首帧挂载（`!_dirty` 断言）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ref.read(appUpdateProvider.notifier).checkQuiet());
    });
    // 上次 Windows 自更新失败时（0.1.31）：重开后把失败原因弹出来
    //（脚本写的 update-<版本>.failed 标记），别让用户在
    // “更新并重启→还是旧版”的循环里猜；标记的版本已追上时静默清掉。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_showLastUpdateFailure());
    });
    // Windows 自更新残留清理（0.1.39）：启动时清掉 Documents\updates
    // 里上次更新留下的 updater-*.ps1 与 staging-*（0.1.38 真机：
    // 更新成功的脚本自己删不掉——执行中的脚本文件被锁着，finally
    // 白跑了；0.1.36/37 的脚本也堆在那里）。best-effort，不阻断启动。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ref.read(appUpdaterProvider).cleanStaleUpdateFiles());
    });
    // 核心初始化（订阅插件状态流、把磁盘上最后一份配置读回内存）：
    // 切片 3 首页大开关靠它推状态；失败不阻断界面，大开关点开时
    // 会再报具体原因。
    unawaited(_initCore());
    // 订阅自动更新（切片 5）：每天一次、仅 Wi-Fi；条件不满足时
    // 什么都不做，不阻断界面。
    unawaited(maybeAutoRefreshSubscription(ref));
  }

  /// Windows 系统代理真实状态缓存（托盘勾选）：先用上次回读
  /// 值同步菜单，再异步回读注册表刷新，避免菜单闪烁假勾。
  bool _lastSystemProxyApplied = false;

  /// 托盘状态同步序号：异步回读回来时只认最新一轮，防旧回读
  /// 覆盖新状态（连点开关/核心启停竞态）。
  int _traySyncSeq = 0;

  /// 托盘/状态栏菜单状态同步（0.1.87，0.1.88 Windows 系统
  /// 代理勾选改回读注册表真实状态）：模式、代理运行、TUN
  /// 与客户端内操作同源，菜单打勾反映真实状态。macOS 系统
  /// 代理勾选仍与大开关同源（传 null 回落 proxyRunning）。
  void _syncTrayState() {
    if (!Platform.isWindows && !Platform.isMacOS) return;
    final seq = ++_traySyncSeq;
    void push() {
      DesktopTrayController.instance.updateState(
        TrayMenuState(
          mode: ref.read(routingModeProvider).mode,
          proxyRunning:
              ref.read(coreServiceProvider).status == CoreStatus.started,
          systemProxyApplied:
              Platform.isWindows ? _lastSystemProxyApplied : null,
          tunEnabled: ref.read(settingsProvider).tun,
          busy: ref.read(routingModeProvider).switching,
        ),
      );
    }

    push();
    if (Platform.isWindows) {
      unawaited(
        windowsSystemProxyApplied(ref).then((applied) {
          if (seq != _traySyncSeq || !mounted) return;
          if (applied == _lastSystemProxyApplied) return;
          _lastSystemProxyApplied = applied;
          push();
        }),
      );
    }
  }

  /// 托盘「系统代理」开关（0.1.87）：与首页大开关同一逻辑——
  /// 在跑就停，没跑按当前模式生成配置再启动；失败显示窗口让
  /// 用户在界面里看原因，不静默。
  Future<void> _toggleProxyFromTray() async {
    final core = ref.read(coreServiceProvider);
    try {
      if (core.status == CoreStatus.started) {
        await core.stop();
        return;
      }
      final nodesState = ref.read(nodesProvider);
      if (nodesState.nodes.isEmpty ||
          ref.read(remoteConfigProvider).forceUpdateRequired) {
        await DesktopTrayController.instance.showWindow();
        return;
      }
      // TUN 强制只剩安卓（VPN 必须 TUN）；Windows TUN 改可选
      // （0.1.88，系统代理可独立接管），托盘本就不在安卓出现，
      // 这里按同一口径判定不另写一份。启动前把系统代理偏好与
      // mixed 端口同步进插件，started 时据此写注册表。
      if (forceTunOnStart(
        isAndroid: Platform.isAndroid,
        tun: ref.read(settingsProvider).tun,
      )) {
        await ref.read(settingsProvider.notifier).setTun(true);
      }
      syncWindowsSystemProxyPreference(ref);
      final lan = ref.read(lanProxyProvider);
      final creds = lan.authCredentials;
      final result = await core.applyNodes(
        nodesState.nodes,
        mode: ref.read(routingModeProvider).mode,
        selectedNodeName: nodesState.selectedNodeName,
        autoSelect: nodesState.autoSelectEnabled,
        egressPreference: ref.read(settingsProvider).egressPreference,
        customRules: ref.read(customRulesProvider.notifier).activeRules,
        tunEnabled: ref.read(settingsProvider).tun,
        lanProxy: lan.enabled,
        lanProxyPort: lan.port,
        lanProxyUsername: creds?.username,
        lanProxyPassword: creds?.password,
      );
      if (!result.ok) {
        await DesktopTrayController.instance.showWindow();
        return;
      }
      await core.start();
    } catch (_) {
      await DesktopTrayController.instance.showWindow();
    } finally {
      _syncTrayState();
    }
  }

  Future<void> _initCore() async {
    try {
      await ref.read(coreServiceProvider).init();
    } catch (_) {
      // 初始化失败不抛到界面上：start() 时按“没有可用配置”再报错。
    }
    _coreReadyForWidget = true;
    _syncAndroidWidget(includeStatus: true);
    // 冷启动时核心可能已在跑（小组件直启等）：状态流未必再推，
    // 按当前状态同步一次保活上报周期。
    ref
        .read(heartbeatServiceProvider)
        .setProxyRunning(
          ref.read(coreServiceProvider).status == CoreStatus.started,
        );
  }

  void _syncAndroidWidget({required bool includeStatus}) {
    if (!Platform.isAndroid) return;
    final nodes = ref.read(nodesProvider);
    final settings = ref.read(settingsProvider);
    final remote = ref.read(remoteConfigProvider);
    unawaited(
      ref
          .read(androidWidgetServiceProvider)
          .update(
            deriveAndroidWidgetState(
              status: ref.read(coreServiceProvider).status,
              selectedNodeName: nodes.selectedNode?.name,
              hasNodes: nodes.nodes.isNotEmpty,
              tunEnabled: settings.tun,
              forceUpdateRequired: remote.forceUpdateRequired,
            ),
            includeStatus: includeStatus,
          ),
    );
  }

  @override
  void dispose() {
    _widgetStatusSub?.cancel();
    _heartbeatStatusSub?.cancel();
    _trayStatusSub?.cancel();
    super.dispose();
  }

  /// 上次 Windows 自更新失败时把原因弹出来（0.1.31）。
  ///
  /// 标记是 updater 脚本失败时写的 `update-<版本>.failed`；没有标记、
  /// 读不到、本机版本已追上标记的版本（后来又更新成功了）时都不弹，
  /// 只是静默清掉。弹过一次就清掉标记，不重复弹。
  /// 弹窗里写明：已下载的安装包还在，设置页 → 检查应用更新 →
  /// 点“更新并重启”可再试一次；完整日志在标记里带的路径。
  Future<void> _showLastUpdateFailure() async {
    if (!Platform.isWindows) return;
    final updater = ref.read(appUpdaterProvider);
    final failure = await updater.readUpdateFailure();
    if (failure == null || !mounted) return;
    final current = await updater.currentVersion();
    if (compareSemver(current, failure.version) >= 0) {
      await updater.clearUpdateFailure(failure);
      return;
    }
    if (!mounted) return;
    await showAppDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(trf('上次更新到 v{0} 失败了', [failure.version])),
        content: Text(
          trf('{0}\n\n已下载的安装包还在，设置页 → 检查应用更新 → 点“更新并重启”可再试一次。\n完整日志：{1}', [failure.message, failure.logPath]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tr('知道了')),
          ),
        ],
      ),
    );
    await updater.clearUpdateFailure(failure);
  }

  @override
  Widget build(BuildContext context) {
    // 新版提示监听（ref.listen 只能在 build 里用）：状态变成
    // available 时弹一次更新弹窗，同一版本只弹一次。
    // 手动查出来的新版（设置页点的“检查应用更新”）由设置页自己弹，
    // 这里跳过，不然同一版本会连弹两个弹窗。
    ref.listen<AppUpdateState>(appUpdateProvider, (_, next) {
      final latest = next.latest;
      if (next.status != AppUpdateStatus.available || latest == null) return;
      if (next.fromManualCheck) return;
      if (_updatePromptedVersion == latest.version) return;
      _updatePromptedVersion = latest.version;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        final updater = ref.read(appUpdaterProvider);
        final pendingApk = ref.read(appUpdateProvider.notifier).pendingApk;
        DownloadedApk? alreadyDownloaded;
        if (next.pendingReady && pendingApk != null) {
          // 待安装提醒：一天只提醒一次；当天已提醒过就不弹，
          // 用户想装时去设置页点“已下载，点击安装”。
          if (await updater.wasRemindedToday(latest.version)) return;
          await updater.markRemindedToday(latest.version);
          alreadyDownloaded = pendingApk;
        }
        if (!mounted) return;
        // 用 State 的 context（this.context）：build 参数的 context
        // 不认 State 的 mounted 检查，跨异步间隙用它会被 lint 拦。
        unawaited(
          showAppUpdateDialog(
            context: this.context,
            updater: updater,
            info: latest,
            alreadyDownloaded: alreadyDownloaded,
          ),
        );
      });
    });
    if (Platform.isAndroid) {
      ref.listen(nodesProvider, (_, _) {
        _syncAndroidWidget(includeStatus: _coreReadyForWidget);
      });
      ref.listen(settingsProvider, (_, _) {
        _syncAndroidWidget(includeStatus: _coreReadyForWidget);
      });
      ref.listen(remoteConfigProvider, (_, _) {
        _syncAndroidWidget(includeStatus: _coreReadyForWidget);
      });
    }
    if (Platform.isWindows || Platform.isMacOS) {
      ref.listen(routingModeProvider, (_, _) => _syncTrayState());
      ref.listen(settingsProvider, (_, _) => _syncTrayState());
    }
    if (Platform.isWindows) {
      // 系统代理偏好/mixed 端口变化即同步进插件存储（0.1.88
      // 单点，见 windows_system_proxy.dart）：设置异步读回、
      // 改端口都覆盖，核心下次 started 时按最新值写注册表。
      ref.listen(settingsProvider, (_, _) {
        syncWindowsSystemProxyPreference(ref);
      });
      ref.listen(lanProxyProvider, (_, _) {
        syncWindowsSystemProxyPreference(ref);
      });
    }
    final brand = ref.watch(remoteConfigProvider).config.brand;
    // 外观主题（暗色十套＋亮色十套，默认墨蓝）：设置页切换，
    // 持久化在本地偏好里；主题定义见 AppThemes，页面只读 token。
    final themeId = ref.watch(appThemeProvider);
    final themeDef = AppThemes.byId(themeId);
    final darkTheme = themeDef.brightness == Brightness.dark;
    // 界面语言（0.1.76）：语言变化时以 locale 为 key 整树重建，
    // 全部 tr() 文案立即换语言，不重启。
    return ValueListenableBuilder<AppLocale>(
      valueListenable: appLocaleListenable,
      builder: (context, locale, _) => MaterialApp(
        key: ValueKey(locale),
        title: brand.appName,
      theme: themeDef.themeData,
      // 0.1.69 第 3(a) 项：点输入框以外的区域收起焦点／键盘（全端）；
      // builder 包在 Navigator 外层，页面与弹窗都覆盖。
      // 状态栏/导航栏图标亮暗随主题亮度走（0.1.73 亮色主题）：
      // 暗色主题浅图标、亮色主题深图标，栏底透明露出主题渐变。
      builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: darkTheme
              ? Brightness.light
              : Brightness.dark,
          statusBarBrightness: darkTheme ? Brightness.dark : Brightness.light,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarIconBrightness: darkTheme
              ? Brightness.light
              : Brightness.dark,
        ),
        child: DismissKeyboard(child: child ?? const SizedBox.shrink()),
      ),
        home: AppShell(appName: brand.appName),
      ),
    );
  }
}
