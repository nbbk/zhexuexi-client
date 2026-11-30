import 'dart:async';
import 'dart:io';

/// 测速核心子进程登记（0.1.31）。
///
/// 测速起的 sing-box 是应用直属子进程（`Process.start`，不走
/// clash_sing_service），配置里 mixed 入站照样绑 127.0.0.1:2080。
/// 应用退出（托盘“完全退出”/ 更新重启走 exit(0)）时没人杀它，
/// 它就变孤儿留在后台：既占着 2080 让新版主核心起不来（bind 失败，
/// 2026-12-01 用户 0.1.30 真机：`listen tcp 127.0.0.1:2080: bind`），
/// 又锁安装文件夹让更新脚本替换失败回滚（④的另一半根因）。
///
/// 登记与杀都在这里，不依赖任何业务代码（CoreService 与
/// SpeedTestCore 都调它，反向依赖会循环引用）。
/// 自然退出的进程自己从登记里摘掉；[killAll] 是退出收尾的兜底。
class MeasurementCoreTracker {
  static final Set<Process> _live = {};

  /// 当前登记在册的活进程数（测试用）。
  static int get liveCount => _live.length;

  /// 登记一个刚起的子进程；它自然退出后自动摘掉。
  static void track(Process process) {
    _live.add(process);
    unawaited(
      process.exitCode
          .then((_) => _live.remove(process))
          .catchError((_) => false),
    );
  }

  /// 杀掉全部登记在册的子进程（退出收尾用）。
  ///
  /// 各步 best-effort：杀不掉也不抛；等退出最多 [timeout]，
  /// 超时就放手、不拦应用退出（孤儿由更新脚本 / 启动诊断再收）。
  static Future<void> killAll({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final processes = _live.toList();
    if (processes.isEmpty) return;
    for (final process in processes) {
      try {
        process.kill();
      } catch (_) {}
    }
    try {
      await Future.wait(
        processes.map((p) => p.exitCode.catchError((_) => -1)),
      ).timeout(timeout);
    } catch (_) {
      // 超时：放手，不拦退出。
    }
    _live.clear();
  }

  /// 测试用：清掉登记（不杀进程）。
  static void resetForTest() => _live.clear();
}
