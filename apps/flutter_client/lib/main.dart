import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mmkv/mmkv.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/app_motion.dart';
import 'core/app_theme.dart';
import 'core/clash_api_client.dart' show TrafficSample;
import 'core/core_provider.dart';
import 'features/update/app_update_dialog.dart';
import 'core/node_model.dart';
import 'core/singbox_config.dart';
import 'core/singbox_core.dart';
import 'services/android_widget_service.dart';
import 'services/app_update/app_update_provider.dart';
import 'services/app_update/app_updater.dart';
import 'services/app_update/semver.dart';
import 'services/heartbeat_service.dart';
import 'services/config_rebuild.dart';
import 'services/favorite_store.dart';
import 'services/desktop_core_guard.dart';
import 'services/custom_rules_notifier.dart';
import 'services/lan_proxy_notifier.dart';
import 'services/macos_dock_policy.dart';
import 'services/macos_system_proxy.dart';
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
import 'l10n/l10n.dart';

/// 图片缓存上限（0.1.95 内存）：字节数与条数双限。
/// 界面里真正常驻的图只有大开关四层 Logo（各 512 解码、
/// 合计约 4MiB）＋导航栏 Logo（128 解码）＋分应用代理图标
/// （80 解码、每张约 25KiB）；16MiB / 100 条足够，
/// 超出按 LRU 淘汰、需要时重新解码（已限宽，开销小）。
/// 默认值是 100MiB / 1000 条，桌面挂后台时白占内存。
const int imageCacheMaximumSizeBytes = 8 << 20;
const int imageCacheMaximumSize = 50;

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
Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  // 0.1.94 性能/内存：图片缓存上限收紧（默认 100MB）；
  // 0.1.95 再收到 16MB＋100 条（口径见上面两个常量）。
  PaintingBinding.instance.imageCache
    ..maximumSizeBytes = imageCacheMaximumSizeBytes
    ..maximumSize = imageCacheMaximumSize;
  // Windows 单实例（0.1.29）：第二份进程在初始化核心/窗口之前就退出，
  // 并唤醒已有实例的窗口（显示＋聚焦）；锁随进程退出自动释放，
  // 更新流程的 exit(0) 与托盘“完全退出”都不受影响。
  // 守卫失败不阻断启动：最坏是多开，不丢启动（见
  // services/windows_single_instance.dart）。
  if (Platform.isWindows) {
    // 重启客户端拉起的新进程等旧进程退出释放单实例锁。
    if (args.contains('--restarted')) {
      await Future<void>.delayed(const Duration(seconds: 2));
    }
    try {
      final first = await WindowsSingleInstanceGuard.instance
          .ensureFirstInstance();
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
    // 0.1.94：三端撤折射 shader，不再预载。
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
  MacosNetworkGuard? _macosGuard;

  /// 桌面核心看门狗（0.1.89）：意外退出自动重启、手动停
  /// 不重启，判定见 desktop_core_guard.dart。
  final CoreWatchdog _watchdog = CoreWatchdog();
  CoreStatus _prevCoreStatus = CoreStatus.stopped;
  Timer? _watchdogTimer;

  /// 状态栏网速订阅（macOS 0.1.89，设置开＋核心在跑才订）。
  StreamSubscription<TrafficSample>? _speedTitleSub;
  DateTime? _lastSpeedTitleAt;

  /// 全局提示通道：看门狗重启/换端口这类后台事件也要让
  /// 用户看见，不只记日志。
  final GlobalKey<ScaffoldMessengerState> _messengerKey =
      GlobalKey<ScaffoldMessengerState>();

  void _showNotice(String message) {
    _messengerKey.currentState?.showSnackBar(SnackBar(content: Text(message)));
  }

  bool _coreReadyForWidget = false;

  /// 托盘/状态栏系统代理与 TUN 切换的串行队列（0.1.92）：
  /// 连续点击排队执行，目标在执行时按新鲜真实状态算，不丢
  /// 点击、不并发竞态；两项共用同一队列防交叉（系统代理
  /// 停核心与 TUN 重建配置不能同时跑）。
  Future<void> _trayToggleQueue = Future<void>.value();

  Future<void> _enqueueTrayToggle(Future<void> Function() action) {
    final run = _trayToggleQueue.then((_) => action());
    // 单次失败不毒化队列，后续点击照常执行。
    _trayToggleQueue = run.catchError((_) {});
    return run;
  }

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
      tray.onBeforeQuit = () => ref.read(coreServiceProvider).shutdownForExit();
      tray.onSelectMode = (mode) async {
        final ok = await ref.read(routingModeProvider.notifier).setMode(mode);
        if (!ok) await tray.showWindow();
        _syncTrayState();
      };
      tray.onToggleProxy = _toggleProxyFromTray;
      // 托盘诊断日志（0.1.91）：菜单点击记进核心日志
      // 缓冲，日志页可见，便于真机排查点击是否分发。
      tray.onDiagnosticLog = ref.read(coreServiceProvider).appendDiagnosticLog;
      // 托盘/状态栏「系统代理」（Windows 0.1.88、macOS
      // 0.1.89 同口径；0.1.91 联动核心；0.1.92 对称主开关
      // 语义）：目标按点击时真实状态翻转（traySystemProxyTarget，
      // 新鲜回读 applied），不按偏好翻转——偏好默认开、核心
      // 关闭是常态，按偏好翻第一次点击只关偏好无可见效果，
      // 点两次才开。目标开：记偏好开，核心在跑立即应用、没跑
      // 联动启动（首页大开关跟随）。目标关：核心在跑停核心
      // （插件恢复系统代理、TUN 随核心停，首页开关跟随关，
      // 偏好保持不变下次开启仍应用）；核心没跑但 applied
      // 残留开则清残留并置偏好关。失败显示窗口（不假勾）。
      // 连续点击走串行队列，目标执行时现算。Mac 状态栏同一
      // 回调自动覆盖。
      tray.onToggleSystemProxy = () => _enqueueTrayToggle(() async {
        final core = ref.read(coreServiceProvider);
        final statusBefore = core.status;
        final wasRunning = statusBefore == CoreStatus.started;
        final preference = ref.read(settingsProvider).systemProxy;
        bool? applied;
        try {
          applied = await (Platform.isWindows
              ? windowsSystemProxyApplied(ref)
              : macosSystemProxyApplied(ref));
        } catch (_) {
          applied = null;
        }
        final next = traySystemProxyTarget(
          coreRunning: wasRunning,
          preference: preference,
          applied: applied,
        );
        var success = false;
        if (next) {
          final ok = Platform.isWindows
              ? await setWindowsSystemProxy(ref, true)
              : await setMacosSystemProxy(ref, true);
          success = ok;
          if (ok && core.status != CoreStatus.started) {
            await _toggleProxyFromTray();
            success = core.status == CoreStatus.started;
          }
        } else if (wasRunning) {
          await core.stop();
          success = core.status != CoreStatus.started;
        } else {
          success = Platform.isWindows
              ? await clearWindowsSystemProxyResidual(ref)
              : await clearMacosSystemProxyResidual(ref);
        }
        core.appendDiagnosticLog(
          trf('托盘系统代理切换: 点击前 核心={0} 偏好={1} 已应用={2} 目标={3} 执行后核心={4} 结果={5}', [
            statusBefore.name,
            preference ? tr('开') : tr('关'),
            applied == null ? tr('未知') : (applied ? tr('开') : tr('关')),
            next ? tr('开') : tr('关'),
            core.status.name,
            success ? tr('成功') : tr('失败'),
          ]),
        );
        if (!success) await tray.showWindow();
        _syncTrayState();
      });
      // 「TUN 模式」勾选（Windows 0.1.87、macOS 0.1.89；
      // 0.1.92 对称联动）：勾选与目标同为偏好本一致；目标开
      // 且核心没跑 → 记偏好、重建后联动启动核心；目标关核心
      // 在跑 → 重建去 TUN、核心保持运行（系统代理仍可接管）。
      // 失败回滚。与系统代理共用串行队列。
      tray.onToggleTun = () => _enqueueTrayToggle(() async {
        final core = ref.read(coreServiceProvider);
        final statusBefore = core.status;
        final settings = ref.read(settingsProvider.notifier);
        final prev = Platform.isMacOS
            ? ref.read(settingsProvider).macosTun
            : ref.read(settingsProvider).tun;
        final next = !prev;
        if (Platform.isMacOS) {
          await settings.setMacosTun(next);
        } else {
          await settings.setTun(next);
        }
        var ok = await rebuildConfigWithCurrentSettings(ref);
        if (!ok) {
          if (Platform.isMacOS) {
            await settings.setMacosTun(prev);
          } else {
            await settings.setTun(prev);
          }
          await tray.showWindow();
        } else if (next && core.status != CoreStatus.started) {
          await _toggleProxyFromTray();
          ok = core.status == CoreStatus.started;
          if (!ok) await tray.showWindow();
        }
        core.appendDiagnosticLog(
          trf('托盘 TUN 切换: 点击前 核心={0} 偏好={1} 目标={2} 执行后核心={3} 结果={4}', [
            statusBefore.name,
            prev ? tr('开') : tr('关'),
            next ? tr('开') : tr('关'),
            core.status.name,
            ok ? tr('成功') : tr('失败'),
          ]),
        );
        _syncTrayState();
      });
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
      // 节点子菜单（0.1.89）：选中走与节点页同一
      // selectNode（核心在跑切 selector、落盘、DNS 策略
      // 跟随都在里面），测速走同一 testAllSpeeds；结果经
      // nodesProvider 监听同步回菜单打勾/延迟，双向一致。
      tray.onSelectNode = (index, name) async {
        final nodes = ref.read(nodesProvider).nodes;
        Node? target;
        if (index >= 0 && index < nodes.length && nodes[index].name == name) {
          target = nodes[index];
        } else {
          target = nodes.where((n) => n.name == name).firstOrNull;
        }
        if (target == null) {
          await tray.showWindow();
          return;
        }
        final ok = await ref.read(nodesProvider.notifier).selectNode(target);
        if (!ok) await tray.showWindow();
        _syncTrayState();
      };
      tray.onTestSpeed = () async {
        await ref.read(nodesProvider.notifier).testAllSpeeds();
        _syncTrayState();
      };
      // 重启核心（0.1.89）：手动重启抑制看门狗，停后按
      // 当前配置再起，系统代理/TUN 随 started 重新应用
      // （与批次 A 口径一致）。
      tray.onRestartCore = () async {
        final core = ref.read(coreServiceProvider);
        if (core.status != CoreStatus.started) return;
        _watchdog.suppress = true;
        _watchdogTimer?.cancel();
        try {
          syncWindowsSystemProxyPreference(ref);
          syncMacosSystemProxyPreference(ref);
          await core.restart();
        } catch (_) {
          await tray.showWindow();
        } finally {
          _watchdog.suppress = false;
          _watchdog.reset();
          _syncTrayState();
        }
      };
      // 重启客户端（0.1.96）：记下代理运行状态，停核心
      // 恢复系统代理/DNS 后拉起新进程再退出；新进程启动
      // 后按标记恢复代理运行（见 _initCore）。
      tray.onRestartClient = () async {
        final core = ref.read(coreServiceProvider);
        final wasRunning = core.status == CoreStatus.started;
        _watchdog.suppress = true;
        _watchdogTimer?.cancel();
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setBool('restart_restore_proxy', wasRunning);
          await prefs.setInt(
            'restart_restore_at',
            DateTime.now().millisecondsSinceEpoch,
          );
          await core.shutdownForExit();
          final exe = Platform.resolvedExecutable;
          if (Platform.isMacOS && exe.contains('.app/Contents/MacOS/')) {
            final bundle = exe.substring(0, exe.indexOf('.app/') + 4);
            await Process.start('/usr/bin/open', [
              '-n',
              bundle,
              '--args',
              '--restarted',
            ], mode: ProcessStartMode.detached);
          } else {
            await Process.start(exe, [
              '--restarted',
            ], mode: ProcessStartMode.detached);
          }
          await tray.quitForRestart();
        } catch (_) {
          _watchdog.suppress = false;
          await tray.showWindow();
        }
      };
      tray.onCloseConnections = () async {
        await ref.read(clashApiClientProvider).closeAllConnections();
      };
      // 关窗隐藏 Dock（macOS 0.1.89）：设置开着时藏窗切
      // accessory、开窗恢复 regular。
      tray.onAfterHide = () {
        // 0.1.94 性能：关窗挂后台清图片缓存，内存回落；
        // 恢复窗口时 Logo 等图重新解码（已限宽，开销小）。
        PaintingBinding.instance.imageCache.clear();
        if (Platform.isMacOS && ref.read(settingsProvider).hideDockWhenHidden) {
          unawaited(setMacosDockHidden(true));
        }
      };
      tray.onBeforeShow = () {
        if (Platform.isMacOS) unawaited(setMacosDockHidden(false));
      };
      _trayStatusSub = ref.read(coreServiceProvider).statusStream.listen((
        status,
      ) {
        _onCoreStatusForWatchdog(status);
        _syncTrayState();
        _syncSpeedTitle();
      });
      // 0.1.88：回调接好后再 init 一次（幂等）——main 里 runApp
      // 前的 init 若失败可在此重试；随后 _syncTrayState 重建
      // 菜单，保证菜单点击监听是在引擎运行后注册的新绑定。
      unawaited(DesktopTrayController.instance.init().catchError((_) {}));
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
                .timeout(const Duration(seconds: 30));
          } catch (_) {
            // 收尾失败不拦退出；系统代理遗留靠下次启动自愈。
          }
          return AppExitResponse.exit;
        },
      );
    }
    // macOS 网络切换/睡眠唤醒守卫（0.1.89）：connectivity
    // 变化＋resumed＋60 秒周期校验，核心在跑时回读重写
    // 系统代理、校验 TUN/DNS（见 macos_system_proxy.dart
    // 的选型记录）。
    if (Platform.isMacOS) {
      _macosGuard = createMacosNetworkGuard()..start();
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
    // 启动即加载订阅（0.1.98）：先显落盘缓存的节点与订阅信息、
    // 后台并行刷新更新，不等用户进节点页。0.1.95 tab 懒构建后
    // 节点页不在启动时构建，它 initState 里的 refresh 不再触发，
    // 启动只剩下面的 24 小时自动更新——打开客户端首页六卡与
    // 节点列表一片空白，点一下节点页才显示（三端同症）。
    // 与自动更新/节点页首次进入并发时由 notifier 合并成一轮。
    unawaited(ref.read(nodesProvider.notifier).refresh());
    // 订阅自动更新（切片 5）：每天一次、仅 Wi-Fi；条件不满足时
    // 什么都不做，不阻断界面。
    unawaited(maybeAutoRefreshSubscription(ref));
    unawaited(_restoreProxyAfterRestart());
  }

  /// Windows 系统代理真实状态缓存（托盘勾选）：先用上次回读
  /// 值同步菜单，再异步回读注册表刷新，避免菜单闪烁假勾。
  bool _lastSystemProxyApplied = false;

  /// 托盘状态同步序号：异步回读回来时只认最新一轮，防旧回读
  /// 覆盖新状态（连点开关/核心启停竞态）。
  int _traySyncSeq = 0;

  /// 托盘/状态栏菜单状态同步（0.1.87，系统代理勾选回读
  /// 真实状态：Windows 0.1.88 注册表、macOS 0.1.89
  /// networksetup）：模式、代理运行、TUN 与客户端内操作
  /// 同源，菜单打勾反映真实状态。
  /// 看门狗接线（桌面 0.1.89）：started→error 意外退出
  /// 按退避自动重启（上限 3 次），重启前查端口冲突换
  /// 端口、同步系统代理偏好，started 后插件按偏好恢复
  /// 系统代理/TUN（批次 A 口径）；次数用完提示用户手动
  /// 处理。手动停/手动重启不触发（判定在 CoreWatchdog）。
  void _onCoreStatusForWatchdog(CoreStatus status) {
    final prev = _prevCoreStatus;
    _prevCoreStatus = status;
    if (!Platform.isWindows && !Platform.isMacOS) return;
    final decision = _watchdog.onStatus(prev, status, DateTime.now());
    switch (decision.action) {
      case WatchdogAction.none:
        return;
      case WatchdogAction.giveUp:
        _showNotice(tr('核心多次意外退出，已停止自动重启，请手动开启或查看日志'));
        return;
      case WatchdogAction.restart:
        _showNotice(
          trf('核心意外退出，{0} 秒后自动重启（第 {1} 次）', [
            decision.delay.inSeconds,
            _watchdog.attempts,
          ]),
        );
        _watchdogTimer?.cancel();
        final generation = ref.read(coreServiceProvider).operationGeneration;
        _watchdogTimer = Timer(decision.delay, () async {
          if (!mounted) return;
          final core = ref.read(coreServiceProvider);
          if (core.status == CoreStatus.started ||
              core.status == CoreStatus.starting) {
            return;
          }
          try {
            final notice = await ensureMixedPortFree(ref);
            if (notice != null) _showNotice(notice);
            syncWindowsSystemProxyPreference(ref);
            syncMacosSystemProxyPreference(ref);
            await core.start(isRetry: true, expectedGeneration: generation);
          } catch (_) {
            // 重启失败状态流会再报 error，看门狗按次数继续
            // 判定或用完提示，不在这里连环重试。
          }
        });
    }
  }

  /// 状态栏网速（macOS 0.1.89）：设置开＋核心在跑才订阅
  /// /traffic，标题 2 秒节流更新不耗电；关设置/停核心
  /// 立即清标题退订。
  void _syncSpeedTitle() {
    if (!Platform.isMacOS) return;
    final enabled =
        ref.read(settingsProvider).statusBarSpeed &&
        ref.read(coreServiceProvider).status == CoreStatus.started;
    if (!enabled) {
      unawaited(_speedTitleSub?.cancel());
      _speedTitleSub = null;
      DesktopTrayController.instance.setSpeedTitle('');
      return;
    }
    if (_speedTitleSub != null) return;
    _speedTitleSub = ref
        .read(clashApiClientProvider)
        .trafficStream()
        .listen(
          (sample) {
            final now = DateTime.now();
            if (_lastSpeedTitleAt != null &&
                now.difference(_lastSpeedTitleAt!) <
                    const Duration(seconds: 2)) {
              return;
            }
            _lastSpeedTitleAt = now;
            DesktopTrayController.instance.setSpeedTitle(
              traySpeedTitle(up: sample.up, down: sample.down),
            );
          },
          onError: (_) {},
          onDone: () => _speedTitleSub = null,
        );
  }

  void _syncTrayState() {
    if (!Platform.isWindows && !Platform.isMacOS) return;
    final seq = ++_traySyncSeq;
    void push() {
      DesktopTrayController.instance.updateState(
        TrayMenuState(
          mode: ref.read(routingModeProvider).mode,
          proxyRunning:
              ref.read(coreServiceProvider).status == CoreStatus.started,
          systemProxyApplied: _lastSystemProxyApplied,
          tunEnabled: effectiveTunEnabled(
            isMacOS: Platform.isMacOS,
            settings: ref.read(settingsProvider),
          ),
          busy: ref.read(routingModeProvider).switching,
          nodes: _trayNodeItems(),
          favoriteNodes: _trayFavoriteItems(),
          testingSpeed: ref.read(nodesProvider).testingSpeed,
        ),
      );
    }

    push();
    if (Platform.isWindows || Platform.isMacOS) {
      // 0.1.90：核心启停后系统代理是异步落地的（插件在
      // started/stopped 事件后 unawaited 写/恢复注册表与
      // networksetup），立即回读必然读到旧值、且之后没有
      // 新的同步触发，托盘勾选就停在旧状态（首页点开关
      // 托盘不跟随的根因）。回读与期望（核心在跑＋偏好开）
      // 不一致时短间隔重试到一致或超时，每次都刷新菜单。
      unawaited(() async {
        for (var attempt = 0; attempt < 12; attempt++) {
          final applied = await (Platform.isWindows
              ? windowsSystemProxyApplied(ref)
              : macosSystemProxyApplied(ref));
          if (seq != _traySyncSeq || !mounted) return;
          if (applied != _lastSystemProxyApplied) {
            _lastSystemProxyApplied = applied;
            push();
          }
          final expected =
              ref.read(coreServiceProvider).status == CoreStatus.started &&
              ref.read(settingsProvider).systemProxy;
          if (applied == expected) return;
          await Future<void>.delayed(const Duration(milliseconds: 300));
          if (seq != _traySyncSeq || !mounted) return;
        }
      }());
    }
  }

  /// 托盘「系统代理」开关（0.1.87）：与首页大开关同一逻辑——
  /// 在跑就停，没跑按当前模式生成配置再启动；失败显示窗口让
  /// 用户在界面里看原因，不静默。
  /// 节点子菜单项（0.1.89）：只进配置生成支持的节点
  /// （selectorTagForNode 非空，xhttp 等不支持的不进，
  /// 与节点页跳过口径一致），选中以 selectedNode 为准
  /// （没选过时默认节点打勾，与节点页「使用中」一致）。
  List<TrayNodeItem> _trayNodeItems() {
    final state = ref.read(nodesProvider);
    final selected = state.selectedNode;
    return [
      for (var i = 0; i < state.nodes.length; i++)
        if (SingboxConfigBuilder.selectorTagForNode(
              state.nodes,
              state.nodes[i],
            ) !=
            null)
          TrayNodeItem(
            index: i,
            name: state.nodes[i].name,
            protocolLabel: state.nodes[i].protocol.label,
            checked: identical(state.nodes[i], selected),
            latencyMs: state.nodes[i].latencyMs,
            latencyFailed: state.nodes[i].latencyFailed,
          ),
    ];
  }

  /// 托盘「收藏」子菜单项（0.1.93）：按收藏先后，口径与
  /// 节点菜单一致（不支持节点不进、选中打勾、延迟显示）；
  /// index 是原列表下标，点击走同一选择链。空收藏返回空
  /// 列表，菜单里不显示「收藏」子菜单。
  List<TrayNodeItem> _trayFavoriteItems() {
    final state = ref.read(nodesProvider);
    final selected = state.selectedNode;
    final favorites = matchFavoriteNodes(
      ref.read(favoritesProvider),
      state.nodes,
    );
    return [
      for (final node in favorites)
        if (SingboxConfigBuilder.selectorTagForNode(state.nodes, node) != null)
          TrayNodeItem(
            index: state.nodes.indexOf(node),
            name: node.name,
            protocolLabel: node.protocol.label,
            checked: identical(node, selected),
            latencyMs: node.latencyMs,
            latencyFailed: node.latencyFailed,
          ),
    ];
  }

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
      final portNotice = await ensureMixedPortFree(ref);
      if (portNotice != null) _showNotice(portNotice);
      syncWindowsSystemProxyPreference(ref);
      syncMacosSystemProxyPreference(ref);
      final lan = ref.read(lanProxyProvider);
      final creds = lan.authCredentials;
      final result = await core.applyNodes(
        nodesState.nodes,
        mode: ref.read(routingModeProvider).mode,
        selectedNodeName: nodesState.selectedNodeName,
        selectedSubscriptionId: nodesState.selectedSubscriptionId,
        selectedNodeKey: nodesState.selectedNodeKey,
        autoSelect: nodesState.autoSelectEnabled,
        egressPreference: ref.read(settingsProvider).egressPreference,
        customRules: ref.read(customRulesProvider.notifier).activeRules,
        tunEnabled: effectiveTunEnabled(
          isMacOS: Platform.isMacOS,
          settings: ref.read(settingsProvider),
        ),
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

  /// 重启客户端后恢复代理（0.1.96）：标记新鲜且重启前
  /// 在跑时，等节点/设置加载后按托盘同口径启动一次。
  Future<void> _restoreProxyAfterRestart() async {
    if (!Platform.isWindows && !Platform.isMacOS) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final restore = prefs.getBool('restart_restore_proxy') ?? false;
      final at = prefs.getInt('restart_restore_at') ?? 0;
      await prefs.remove('restart_restore_proxy');
      await prefs.remove('restart_restore_at');
      if (!restore) return;
      if (DateTime.now().millisecondsSinceEpoch - at > 120000) return;
      await Future<void>.delayed(const Duration(seconds: 2));
      if (!mounted) return;
      await ref.read(nodesProvider.notifier).refresh();
      if (!mounted) return;
      if (ref.read(coreServiceProvider).status != CoreStatus.started) {
        await _toggleProxyFromTray();
      }
    } catch (_) {}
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
    _watchdogTimer?.cancel();
    unawaited(_speedTitleSub?.cancel());
    _macosGuard?.dispose();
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
    if (!Platform.isWindows && !Platform.isMacOS) return;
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
          trf('{0}\n\n已下载的安装包还在，设置页 → 检查应用更新 → 点“更新并重启”可再试一次。\n完整日志：{1}', [
            failure.message,
            failure.logPath,
          ]),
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
      ref.listen(settingsProvider, (_, _) {
        _syncTrayState();
        _syncSpeedTitle();
      });
      // 节点/选中/延迟变化同步回托盘节点子菜单（0.1.89）。
      ref.listen(nodesProvider, (_, _) => _syncTrayState());
      ref.listen(favoritesProvider, (_, _) => _syncTrayState());
    }
    if (Platform.isWindows || Platform.isMacOS) {
      // 系统代理偏好/mixed 端口变化即同步进插件存储（桌面
      // 单点，见 windows_system_proxy.dart /
      // macos_system_proxy.dart）：设置异步读回、改端口都
      // 覆盖，核心下次启动时按最新值应用。
      ref.listen(settingsProvider, (_, _) {
        syncWindowsSystemProxyPreference(ref);
        syncMacosSystemProxyPreference(ref);
      });
      ref.listen(lanProxyProvider, (_, _) {
        syncWindowsSystemProxyPreference(ref);
        syncMacosSystemProxyPreference(ref);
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
        scaffoldMessengerKey: _messengerKey,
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
