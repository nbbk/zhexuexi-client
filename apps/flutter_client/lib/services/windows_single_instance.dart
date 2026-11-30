// Windows 单实例（0.1.29）：点 × 藏托盘后，再点启动不再多开。
//
// 机制：windows_single_instance 1.2.0（命名 Mutex + 命名管道）：
// - 第一份进程建互斥体并守着管道；第二份进程建互斥体失败，往管道
//   写一笔、然后 exit(0)——在初始化核心/窗口/托盘之前就退出，不会
//   再建托盘图标；第一份进程收到管道消息后把窗口带到前台（原生
//   bringToFront：SWP_SHOWWINDOW 会把藏起的窗口重新显示，再
//   SetForegroundWindow 聚焦），同时 Dart 侧 onSecondWindow 回调
//   再调一次托盘控制器的显示窗口（双保险）。
// - 锁是进程级的命名 Mutex：进程退出（托盘“完全退出”的 destroy、
//   应用内更新的 exit(0)、崩溃）时操作系统自动释放，下次启动能
//   正常进；更新脚本等主进程退出 60 秒的流程不受影响。
// - 守卫失败（插件不可用）不阻断启动：main() 里包 try/catch，
//   失败就按单实例未接管继续启动（最坏是多开，不丢启动）。
//
// 结构与 windows_tray_controller.dart 同款：决策逻辑抽在纯 Dart
// 的 [SingleInstancePolicy] 里（可单测）；包调用走可注入的
// [SingleInstanceOps]，测试用 fake；只在 Windows 上接，其它平台
// 直接返回“唯一实例”。

import 'dart:async';
import 'dart:io';

import 'package:windows_single_instance/windows_single_instance.dart';

import 'windows_tray_controller.dart';

/// 单实例启动决策（纯逻辑，可单测）。
enum SingleInstanceStartupAction {
  /// 本进程是唯一实例，继续启动。
  proceed,

  /// 已有实例在跑，本进程退出（第二份进程不初始化核心/窗口/托盘）。
  exit,
}

class SingleInstancePolicy {
  SingleInstanceStartupAction onEnsureResult(bool isFirstInstance) =>
      isFirstInstance
          ? SingleInstanceStartupAction.proceed
          : SingleInstanceStartupAction.exit;
}

/// 单实例包调用（生产走 windows_single_instance，测试走 fake）。
abstract class SingleInstanceOps {
  /// 返回 true = 本进程是唯一实例；false = 已有实例在跑。
  /// [onSecondInstance] 只在唯一实例上登记：第二份进程启动时触发，
  /// 已有实例把窗口显示出来。
  /// 生产实现里第二份进程在包内 exit(0)，Future 不会正常返回 false；
  /// false 只出现在 fake（测试）里，以及包行为变化时的兜底。
  Future<bool> ensureSingleInstance({
    required String pipeName,
    required void Function() onSecondInstance,
  });
}

class _RealSingleInstanceOps implements SingleInstanceOps {
  @override
  Future<bool> ensureSingleInstance({
    required String pipeName,
    required void Function() onSecondInstance,
  }) async {
    await WindowsSingleInstance.ensureSingleInstance(
      const [],
      pipeName,
      // 原生先把窗口带到前台（显示＋聚焦），Dart 回调再调一次
      // 托盘控制器的显示窗口，双保险。
      bringWindowToFront: true,
      onSecondWindow: (_) => onSecondInstance(),
    );
    // 走到这里就是唯一实例：第二份进程已在包内 exit(0)，没机会返回。
    return true;
  }
}

class WindowsSingleInstanceGuard {
  WindowsSingleInstanceGuard({
    SingleInstancePolicy? policy,
    SingleInstanceOps? ops,
    void Function()? onSecondInstance,
    bool Function()? isWindows,
  }) : _policy = policy ?? SingleInstancePolicy(),
       _ops = ops ?? _RealSingleInstanceOps(),
       _onSecondInstance =
           onSecondInstance ??
           (() => WindowsTrayController.instance.showWindow()),
       _isWindows = isWindows ?? (() => Platform.isWindows);

  static final WindowsSingleInstanceGuard instance =
      WindowsSingleInstanceGuard();

  /// 管道名（须全局唯一；插件在后面拼 `.win.mutex` 作互斥体名）。
  static const String pipeName = 'zhexuexi-single-instance';

  final SingleInstancePolicy _policy;
  final SingleInstanceOps _ops;
  final void Function() _onSecondInstance;
  final bool Function() _isWindows;
  bool _checked = false;

  /// 在 main() 里最先调（MMKV/托盘/核心初始化之前）。返回 true =
  /// 本进程是唯一实例，继续启动；false = 已有实例在跑，调用方
  /// 应立即退出（生产里包内已 exit(0)，这里是兜底）。
  /// 只调一次；非 Windows 直接返回 true。
  Future<bool> ensureFirstInstance() async {
    if (!_isWindows() || _checked) return true;
    _checked = true;
    final isFirst = await _ops.ensureSingleInstance(
      pipeName: pipeName,
      onSecondInstance: _onSecondInstance,
    );
    switch (_policy.onEnsureResult(isFirst)) {
      case SingleInstanceStartupAction.proceed:
        return true;
      case SingleInstanceStartupAction.exit:
        return false;
    }
  }
}
