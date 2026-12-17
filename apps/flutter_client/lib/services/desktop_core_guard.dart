// 桌面核心守卫（0.1.89）：核心意外退出自动重启（看门狗）＋
// mixed 端口冲突自动换空闲端口＋状态栏网速格式化。
// 只桌面双平台接线，安卓不变；判定逻辑纯函数可单测，
// 实际启停/换端口动作由 main 与首页调用。

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/core_provider.dart';
import '../core/singbox_core.dart';
import '../l10n/l10n.dart';
import 'lan_proxy_notifier.dart';
import 'macos_system_proxy.dart';
import 'windows_system_proxy.dart';

/// 看门狗一次判定结果。
enum WatchdogAction {
  /// 不动作。
  none,

  /// 延迟 [WatchdogDecision.delay] 后自动重启核心。
  restart,

  /// 重启次数用完：停下报错，等用户手动处理。
  giveUp,
}

class WatchdogDecision {
  const WatchdogDecision(this.action, {this.delay = Duration.zero});

  final WatchdogAction action;
  final Duration delay;
}

/// 看门狗状态机（纯逻辑，可单测）。
///
/// 口径：
/// - 只有「在跑（started）→ 异常停止（error）」算意外退出，
///   自动重启；用户手动停（stopped）不重启；启动阶段失败
///   （starting→error，如端口冲突/配置问题）不走看门狗，
///   由启动路径本身报错/换端口处理，避免死循环拉起。
/// - 最多连重启 [maxAttempts] 次，退避 2s/5s/15s；核心稳定
///   运行满 [stableAfter] 后计数清零，下次崩溃重新计。
/// - 手动重启（菜单「重启核心」）期间 [suppress] 置位，
///   停的那一下不触发自动重启。
class CoreWatchdog {
  CoreWatchdog({
    this.maxAttempts = 3,
    this.stableAfter = const Duration(seconds: 60),
  });

  final int maxAttempts;
  final Duration stableAfter;

  static const List<Duration> backoffs = [
    Duration(seconds: 2),
    Duration(seconds: 5),
    Duration(seconds: 15),
  ];

  int _attempts = 0;
  DateTime? _startedAt;

  int get attempts => _attempts;

  /// 手动启停期间抑制自动重启（菜单重启核心/退出收尾）。
  bool suppress = false;

  /// 状态变化判定。[now] 可注入测试。
  WatchdogDecision onStatus(CoreStatus prev, CoreStatus next, DateTime now) {
    if (next == CoreStatus.started) {
      _startedAt = now;
      return const WatchdogDecision(WatchdogAction.none);
    }
    if (prev == CoreStatus.started && next == CoreStatus.stopped) {
      // 手动停：计数清零，下次手动启动后崩溃重新计。
      _attempts = 0;
      _startedAt = null;
      return const WatchdogDecision(WatchdogAction.none);
    }
    if (prev != CoreStatus.started || next != CoreStatus.error) {
      return const WatchdogDecision(WatchdogAction.none);
    }
    if (suppress) {
      return const WatchdogDecision(WatchdogAction.none);
    }
    // 稳定运行够久才崩：视为新一轮故障，计数清零再计。
    final startedAt = _startedAt;
    if (startedAt != null && now.difference(startedAt) >= stableAfter) {
      _attempts = 0;
    }
    _startedAt = null;
    if (_attempts >= maxAttempts) {
      return const WatchdogDecision(WatchdogAction.giveUp);
    }
    final delay = backoffs[_attempts.clamp(0, backoffs.length - 1)];
    _attempts++;
    return WatchdogDecision(WatchdogAction.restart, delay: delay);
  }

  /// 用户手动启动成功后调用：清计数（手动干预即新一轮）。
  void reset() {
    _attempts = 0;
    _startedAt = null;
  }
}

/// 端口是否空闲（纯判定可注入替身）：试绑回环 TCP，
/// 绑得上即空闲并立即释放。局域网代理开时 mixed 听
/// 0.0.0.0，回环试绑同样能查出冲突。
Future<bool> isTcpPortFree(int port) async {
  try {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
    await socket.close();
    return true;
  } catch (_) {
    return false;
  }
}

/// 找一个空闲端口：绑 0 让系统分配，读出端口后释放。
/// 释放到核心真正监听之间有竞态窗口，实际冲突概率极低；
/// 真撞上时核心 bind 失败报错，用户再点一次会再换。
Future<int?> findFreeTcpPort() async {
  try {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    return port;
  } catch (_) {
    return null;
  }
}

/// 启动前确保 mixed 端口可用（桌面，0.1.89）。
///
/// 端口空闲返回 null 不动任何设置；被占时等 1 秒复查一次
/// （刚停的自家核心释放端口的窗口），仍被占就换一个系统
/// 分配的空闲端口：写回局域网代理端口偏好（mixed 入站
/// 端口同一源）、同步系统代理指向、返回给用户看的提示
/// 文案（调用方弹 snack，换端口对用户可见）。调用方随后
/// 照常 applyNodes＋start，配置与系统代理都用新端口；
/// 托盘「复制环境变量」读同一端口偏好，口径自动一致。
///
/// 核心正在跑时不查（端口就是自家核心占的）。
/// [portFree]/[freePort] 可注入测试替身。
Future<String?> ensureMixedPortFree(
  WidgetRef ref, {
  Future<bool> Function(int port)? portFree,
  Future<int?> Function()? freePort,
  Duration recheckDelay = const Duration(seconds: 1),
  bool? isDesktop,
}) async {
  if (!(isDesktop ?? (Platform.isWindows || Platform.isMacOS))) return null;
  if (ref.read(coreServiceProvider).status != CoreStatus.stopped) {
    return null;
  }
  final check = portFree ?? isTcpPortFree;
  var port = ref.read(lanProxyProvider).port;
  // 端口稳定（0.1.96）：曾因真外部占用换过端口时记下原
  // 偏好端口，原端口空出来就换回，不长期漂移。
  final prefs = await SharedPreferences.getInstance();
  final original = prefs.getInt('mixed_port_original');
  if (original != null && original != port && await check(original)) {
    await ref.read(lanProxyProvider.notifier).setPort(original);
    await prefs.remove('mixed_port_original');
    syncWindowsSystemProxyPreference(ref);
    syncMacosSystemProxyPreference(ref);
    port = original;
  }
  if (await check(port)) return null;
  // TUN 切换/刚停核心时旧进程释放 mixed 端口需要时间：
  // 多轮复查（默认 5×1 秒）仍被占才换端口，避免自家
  // 端口被自己占的误判换端口、系统代理指向漂移。
  for (var attempt = 0; attempt < 5; attempt++) {
    await Future<void>.delayed(recheckDelay);
    if (await check(port)) return null;
  }
  // 真被外部占用才换：从偏好端口往上确定性扫描空闲端口
  // （不再随机分配临时端口，每次切换端口都不同），并记下
  // 原偏好端口待空出后换回。
  int? next;
  if (freePort != null) {
    next = await freePort();
  } else {
    for (var candidate = port + 1; candidate <= port + 200; candidate++) {
      if (candidate > 65535) break;
      if (await check(candidate)) {
        next = candidate;
        break;
      }
    }
    next ??= await findFreeTcpPort();
  }
  if (next == null || next == port) return null;
  if (original == null) await prefs.setInt('mixed_port_original', port);
  await ref.read(lanProxyProvider.notifier).setPort(next);
  syncWindowsSystemProxyPreference(ref);
  syncMacosSystemProxyPreference(ref);
  return trf('端口 {0} 被占用，已自动换到 {1}，系统代理与环境变量已同步', [port, next]);
}

/// 状态栏网速紧凑格式（纯逻辑，可单测）：`↓1.2M ↑300K`。
/// 单位 B/K/M/G（1024 进制），一位小数、整数不带小数点，
/// 状态栏宽度克制。
String formatTraySpeed(int bytesPerSecond) {
  if (bytesPerSecond < 1024) return '${bytesPerSecond}B';
  const units = ['K', 'M', 'G'];
  var value = bytesPerSecond / 1024;
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final text = value >= 100
      ? value.round().toString()
      : value.toStringAsFixed(1).replaceAll(RegExp(r'\.0$'), '');
  return '$text${units[unit]}';
}

/// 状态栏标题：下行在前、上行在后（与 ClashX/Verge 口径
/// 一致）。
String traySpeedTitle({required int up, required int down}) =>
    '↓${formatTraySpeed(down)} ↑${formatTraySpeed(up)}';
