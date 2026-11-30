import 'dart:io';

/// 占着某个 TCP 端口的进程（Windows 诊断用）。
class PortOwner {
  const PortOwner({required this.pid, required this.imageName});

  /// 进程 PID。
  final int pid;

  /// 镜像名（如 `sing-box.exe`；拿不到时为空串）。
  final String imageName;

  /// 是不是自家的 sing-box（旧版残留的判断口径：镜像名就是它；
  /// 外来的 sing-box 同名也会被当成自家——误杀概率极低，且
  /// taskkill 只杀这一个 PID，不扫射整个镜像名）。
  bool get isSingBox => imageName.toLowerCase() == 'sing-box.exe';
}

/// 查某个本机 TCP 端口被谁占着（Windows）。
///
/// 用 `netstat -ano -p TCP` 找 LISTENING 的 PID，再用 `tasklist`
/// 拿镜像名。两个命令都是系统自带，不用 PowerShell 启动开销。
/// 命令跑不起来 / 没人占 / 解析失败时返回 null，不抛错（诊断本身
/// 失败不能成为新的报错原因）。
///
/// 0.1.31：主核心启动报 bind 失败时（2080 被占），靠它分清是“被
/// 自己的旧 sing-box 占了”（可回收）还是“被别的程序占了”
/// （报进程名给用户），别只甩一串英文。
typedef PortCommandRunner =
    Future<ProcessResult> Function(String executable, List<String> args);

class WindowsPortOwner {
  WindowsPortOwner({PortCommandRunner? runner, bool? isWindows})
    : _runner = runner ?? Process.run,
      _isWindows = isWindows ?? Platform.isWindows;

  final PortCommandRunner _runner;
  final bool _isWindows;

  /// 查 [port] 的 LISTENING 归属；没人占时返回 null。
  Future<PortOwner?> findOwner(int port) async {
    if (!_isWindows) return null;
    try {
      final netstat = await _runner('netstat', ['-ano', '-p', 'TCP']);
      if (netstat.exitCode != 0) return null;
      final pid = parseNetstatPid(netstat.stdout as String? ?? '', port);
      if (pid == null) return null;
      final tasklist = await _runner('tasklist', [
        '/FI',
        'PID eq $pid',
        '/FO',
        'CSV',
        '/NH',
      ]);
      final image = tasklist.exitCode == 0
          ? parseTasklistImage(tasklist.stdout as String? ?? '')
          : '';
      return PortOwner(pid: pid, imageName: image ?? '');
    } catch (_) {
      return null;
    }
  }

  /// 按 PID 强杀一个进程（回收自家残留 sing-box 用）。
  /// 成功返回 true；杀不掉（如 SYSTEM 服务的子进程、权限不够）
  /// 返回 false，不抛错。
  Future<bool> killPid(int pid) async {
    if (!_isWindows) return false;
    try {
      final result = await _runner('taskkill', [
        '/F',
        '/PID',
        '$pid',
      ]);
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  /// 从 `netstat -ano -p TCP` 的输出里找监听 [port] 的 PID。
  /// 匹配本地地址端口是 [port] 且状态为 LISTENING 的行；
  /// 127.0.0.1 与 0.0.0.0（局域网代理开着时 mixed 听 0.0.0.0）
  /// 都算。找不到返回 null。
  static int? parseNetstatPid(String output, int port) {
    for (final line in output.split('\n')) {
      final parts = line.trim().split(RegExp(r'\s+'));
      // TCP 本地地址 远端地址 状态 PID
      if (parts.length < 5 || parts[0] != 'TCP') continue;
      if (parts[3] != 'LISTENING') continue;
      final local = parts[1];
      final colon = local.lastIndexOf(':');
      if (colon < 0) continue;
      if (int.tryParse(local.substring(colon + 1)) != port) continue;
      return int.tryParse(parts[4]);
    }
    return null;
  }

  /// 从 `tasklist /FO CSV /NH` 的输出里拿镜像名（第一列）。
  /// 没有匹配任务（INFO 行）时返回 null。
  static String? parseTasklistImage(String output) {
    for (final line in output.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty || trimmed.startsWith('INFO:')) continue;
      final match = RegExp(r'^"([^"]+)"').firstMatch(trimmed);
      if (match != null) return match.group(1);
      return null;
    }
    return null;
  }
}
