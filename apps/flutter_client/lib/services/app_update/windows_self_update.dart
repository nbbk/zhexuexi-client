import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:path_provider/path_provider.dart';

import 'semver.dart';
import 'update_source.dart';
import '../../l10n/l10n.dart';

/// Windows 应用内更新：下载好的 zip → 解压到 staging → 脚本替换重启
/// （六项优化第 ⑥ 项，0.1.26；安卓流程不动）。
///
/// 为什么要脚本：Windows 上正在运行的 exe 自己换不了自己（哲学系.exe
/// 与 flutter_windows.dll 都被本进程锁着，data/ 里 icudtl.dat 等也被
/// 引擎 mmap 着）。做法是 Dart 侧只做到“下好、验好、解压好、脚本写好”，
/// 然后经 cmd /c start 起一个 PowerShell 脚本、自己退出（0.1.34；
/// 0.1.26–0.1.33 用的是 Process.start detached，0.1.32 与 0.1.33
/// 两例真机实证：detached 的 PowerShell 子进程根本没执行脚本）；
/// 脚本等主进程退出后再动手复制覆盖、最后把新版拉起来。
///
/// 0.1.39（0.1.37→0.1.38 真机：更新本身全程成功，但更新后留下一个
/// 黑窗口、关掉它客户端也跟着关；Documents\updates 里 updater-0.1.36/
/// 0.1.37/0.1.38.ps1 三个脚本全在，一个都没自删）：
/// - 成因是客户端 main.cpp 的 AttachConsole(ATTACH_PARENT_PROCESS)：
///   脚本经 Start-Process 拉起的新版是更新脚本 PowerShell 的子进程，
///   启动时挂到了父控制台上；PowerShell 退出后控制台本该关掉，但客
///   户端还挂在上面、控制台就一直留着，用户一关窗口，CTRL_CLOSE_EVENT
///   把客户端一起杀掉。修法两层：脚本经 `cmd /c start` 脱离控制台拉
///   起新版（父进程 cmd.exe 退出得比客户端初始化快），且拉起时带
///   `--no-console`、新版 main.cpp 见到标记跳过 AttachConsole（确定
///   性保险，Dart 层看不到这个标记）；回滚拉起旧版同款走 cmd /c
///   start（不带标记——旧版不认它）。
/// - 更新脚本的 PowerShell 窗口彻底隐藏：`cmd /c start /min` 只最小
///   化、任务栏里还看得见，powershell 再加 `-WindowStyle Hidden`；
///   cmd /c start 这条路本身不动（0.1.32/0.1.33 的教训），拉起后等
///   日志出现才退出的逻辑也不动。
/// - 脚本自删本来就靠不住：执行中的脚本文件被锁着，finally 里
///   SilentlyContinue 白跑了；且 _cleanStale 在下次更新准备时删旧
///   脚本也会撞上同一把锁（旧更新脚本的 PowerShell 进程还活着）。
///   改成应用侧兜底：每次启动时清掉 Documents\updates 里残留的
///   updater-*.ps1 与 staging-*（见 cleanStaleUpdateFiles）。
///
/// 不碰的东西：
/// - 核心与 helper 服务不动：sing-box.exe / clash_sing_helper.exe 跑
///   在应用缓存目录（`ProfileStorage.getStorageDirectory()`），不在安
///   装文件夹里，替换安装文件夹时不会撞锁；新版核心二进制由插件
///   init() 下次启动时自己从新版资产里释放（已有 .old 降级机制）。
/// - 替换范围是整个安装文件夹的内容（哲学系.exe＋flutter_windows.dll
///   ＋data/＋其余文件），不是单个 exe；备份是整个旧文件夹的内容。
/// - 脚本是 UTF-8 带 BOM 写盘（路径里可能有中文，如“桌面”；没 BOM 时
///   PowerShell 5.1 按系统代码页读，中文路径与 exe 名会乱码）。
/// - 失败回滚：复制新版失败时把已复制的清掉、备份搬回来；回滚本身
///   也是 best-effort，真回滚不动时备份目录留在原地，可手动恢复。
///   backup 目录只留最新一份（下次更新先清掉更旧的 backup-*）。
/// 一次 Windows 自更新的失败标记（updater 脚本失败时写
/// `update-<版本>.failed`；应用重开后读它，把原因显示给用户，
/// 而不是让用户在“更新并重启→还是旧版”的循环里猜）。
/// 0.1.31（0.1.29→0.1.30 真机：脚本静默失败、无任何提示）。
class UpdateFailure {
  const UpdateFailure({
    required this.version,
    required this.message,
    required this.logPath,
    required this.filePath,
  });

  /// 失败的那次更新的目标版本号（从标记文件名 `update-<版本>.failed` 来）。
  final String version;

  /// 脚本写的失败原因（标记文件全文，已 trim）。
  final String message;

  /// 本次更新的日志文件路径（按版本号与 updates 目录拼出来）。
  final String logPath;

  /// 标记文件本身的路径（显示过后清掉它用）。
  final String filePath;
}

class WindowsSelfUpdater {
  WindowsSelfUpdater({
    Future<Directory> Function()? downloadDir,
    ZipExtractor? extractor,
    WindowsUpdateRunner? runner,
    bool? isWindows,
    int Function()? currentPid,
    String Function()? executablePath,
    // 更新重启前跑的收尾（0.1.31）：停核心、不留孤儿占 2080 / 锁
    // 安装文件夹。应用在 provider 里接 CoreService.shutdownForExit
    //（停代理＋杀残留测速核心）；不接时行为与以前一致。
    // 收尾失败 / 超时不拦更新（[beforeExitTimeout] 兜底，默认 15 秒）。
    this.beforeExit,
    this.beforeExitTimeout = const Duration(seconds: 15),
  })  : _downloadDir = downloadDir ?? _defaultDownloadDir,
        _extractor = extractor ?? const PowerShellZipExtractor(),
        _runner = runner ?? PowerShellWindowsUpdateRunner(),
        _isWindows = isWindows ?? Platform.isWindows,
        _currentPid = currentPid ?? _defaultPid,
        _executablePath =
            executablePath ?? _defaultExecutablePath;

  final Future<Directory> Function() _downloadDir;
  final ZipExtractor _extractor;
  final WindowsUpdateRunner _runner;
  final bool _isWindows;
  final int Function() _currentPid;
  final String Function() _executablePath;
  final Future<void> Function()? beforeExit;
  final Duration beforeExitTimeout;

  /// 安装包里的关键文件：缺任何一个都不更新（包不全，宁可不装）。
  static const String exeFileName = '哲学系.exe';
  static const String dllFileName = 'flutter_windows.dll';
  static const String dataDirName = 'data';
  static const String flutterAssetsDirName = 'flutter_assets';

  /// CI 写进 Release 文件夹的 exe 哈希文件名（Get-FileHash 的产物，
  /// 与 zip 一起发；解压后拿它再核一次解出来的 exe）。
  static const String exeSha256FileName = '哲学系.exe.sha256';

  static Future<Directory> _defaultDownloadDir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/updates');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  static int _defaultPid() => pid;

  static String _defaultExecutablePath() => Platform.resolvedExecutable;

  /// 下载好的 zip 应用到本机：解压 → 校验 staging → 写 updater 脚本
  /// → 调起脚本并退出当前应用（脚本随后替换文件、拉起新版）。
  ///
  /// 调用方（`AppUpdater.install`）保证 zip 已验过 SHA-256；这里
  /// 再验一次解压结果（包齐不齐、exe 与包内附带的哈希对不对得上）。
  /// 抛 [UpdateException]，人话原因，调用方直接显示。
  Future<void> applyUpdate({
    required File zipFile,
    required String version,
  }) async {
    if (!_isWindows) {
      throw UpdateException.unsupported(
        tr('Windows 应用内更新只在 Windows 上可用。'),
      );
    }
    if (!await zipFile.exists()) {
      throw UpdateException.install(tr('安装包找不到了，请重新下载。'));
    }
    final updatesDir = await _downloadDir();
    await _cleanStale(updatesDir, keepBackupDirName: 'backup-$version');
    final stagingDir = Directory('${updatesDir.path}/staging-$version');
    if (await stagingDir.exists()) {
      await stagingDir.delete(recursive: true);
    }
    await stagingDir.create(recursive: true);
    try {
      await _extractor.extract(zipFile, stagingDir);
    } catch (e) {
      // 解压失败：删 staging，不动安装目录。
      try {
        await stagingDir.delete(recursive: true);
      } catch (_) {}
      if (e is UpdateException) rethrow;
      throw UpdateException.install(trf('解压安装包失败：{0}', [e]));
    }
    // staging 校验不过时 staging 留着（供排查），下次更新开头会清掉。
    await validateStaging(stagingDir);
    final installDir = File(_executablePath()).parent;
    final exeName = _executablePath().split(RegExp(r'[\\/]')).last;
    final script = buildUpdaterScript(
      pid: _currentPid(),
      stagingDir: stagingDir.path,
      installDir: installDir.path,
      exeName: exeName,
      backupDir: '${updatesDir.path}/backup-$version',
      logFile: '${updatesDir.path}/update-$version.log',
      // 失败标记（0.1.31）：脚本失败时写，应用重开后读它弹原因。
      failedFile: '${updatesDir.path}/update-$version.failed',
      version: version,
    );
    final scriptFile = File('${updatesDir.path}/updater-$version.ps1');
    // UTF-8 带 BOM 写盘（见文件头注释：没 BOM 中文路径会乱码）。
    await scriptFile.writeAsBytes(
      <int>[0xEF, 0xBB, 0xBF, ...utf8.encode(script)],
    );
    // 更新重启前先停核心（0.1.31）：exit(0) 是真退进程，没人替你
    // 杀子进程；残留的 sing-box 既锁安装文件夹（④）、又占 2080
    //（⑤）。收尾失败 / 超时不拦更新——脚本里还有 taskkill 兜底。
    final beforeExit = this.beforeExit;
    if (beforeExit != null) {
      try {
        await beforeExit().timeout(beforeExitTimeout);
      } catch (_) {}
    }
    // 0.1.34：旧日志先清掉——调起后轮询只认本次启动新写的日志；
    // 重试同一版本时上次残留的日志会让轮询立刻“看到”、直接退出，
    // 等于没验（删不掉也不拦更新，轮询会按超时处理）。
    final logFile = File('${updatesDir.path}/update-$version.log');
    try {
      if (await logFile.exists()) await logFile.delete();
    } catch (_) {}
    await _runner.launchUpdaterAndExit(scriptFile.path, logFile: logFile);
  }

  /// 读上次 Windows 自更新的失败标记（没有时返回 null）。
  ///
  /// 标记是 updater 脚本失败时写的 `update-<版本>.failed`（与日志、
  /// staging、备份在同一个 updates 目录里）。多个标记时取目标版本
  /// 最高的那个（最新一次想升的版本）；文件名不合规矩的跳过。
  /// 读不到 / 目录不存在时返回 null，不抛错（标记读不到不能阻断启动）。
  static Future<UpdateFailure?> readUpdateFailure({
    Directory? updatesDir,
  }) async {
    try {
      final dir = updatesDir ?? await _defaultDownloadDir();
      if (!await dir.exists()) return null;
      UpdateFailure? best;
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final name = entity.path.split(RegExp(r'[\\/]')).last;
        final match =
            RegExp(r'^update-(.+)\.failed$').firstMatch(name);
        if (match == null) continue;
        final version = match.group(1)!;
        if (best != null &&
            compareSemver(version, best.version) <= 0) {
          continue;
        }
        final message = (await entity.readAsString()).trim();
        if (message.isEmpty) continue;
        best = UpdateFailure(
          version: version,
          message: message,
          logPath: '${dir.path}/update-$version.log',
          filePath: entity.path,
        );
      }
      return best;
    } catch (_) {
      return null;
    }
  }

  /// 清掉一条失败标记（已显示过，不再重复弹；清不掉也不抛错）。
  static Future<void> clearUpdateFailure(UpdateFailure failure) async {
    try {
      await File(failure.filePath).delete();
    } catch (_) {}
  }

  /// 启动时清掉上次 Windows 自更新残留的 updater 脚本与 staging
  /// 目录（0.1.39；main.dart 启动时调一次，best-effort、不阻断启动）。
  ///
  /// 为什么要启动时清：脚本自己删自己靠不住——执行中的脚本文件被
  /// 锁着，finally 里 SilentlyContinue 白跑了（0.1.38 真机：
  /// updater-0.1.36/0.1.37/0.1.38.ps1 全堆在 Documents\updates
  /// 里）；下次更新准备时的 _cleanStale 也会撞上同一把锁（旧更新
  /// 脚本的 PowerShell 进程还活着）。启动时更新脚本早已跑完、锁已
  /// 经放掉，这里删得掉。只清 updater-*.ps1 与 staging-*：失败标
  /// 记 update-*.failed 与日志 update-*.log 留着（启动时还要读标
  /// 记弹原因），backup-* 留给下次更新准备时的 _cleanStale（它要
  /// 留最新一份，本次更新的备份目标目录不动）。
  static Future<void> cleanStaleUpdateFiles({
    Directory? updatesDir,
  }) async {
    try {
      final dir = updatesDir ?? await _defaultDownloadDir();
      // 非 Windows 且没传目录时不碰磁盘（测试传显式目录时放行）。
      if (updatesDir == null && !Platform.isWindows) return;
      if (!await dir.exists()) return;
      await for (final entity in dir.list()) {
        final name = entity.path.split(RegExp(r'[\\/]')).last;
        final isStaleScript = entity is File &&
            name.startsWith('updater-') &&
            name.endsWith('.ps1');
        final isStaleStaging =
            entity is Directory && name.startsWith('staging-');
        if (isStaleScript || isStaleStaging) {
          try {
            await entity.delete(recursive: true);
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  /// 清掉上次更新残留的 staging 与 updater 脚本，以及比本次旧的
  /// backup（各步 best-effort，一步失败不拦另一步、不阻断更新）。
  /// 本次的 backup 目标目录不动（脚本里要写它）。
  Future<void> _cleanStale(
    Directory updatesDir, {
    required String keepBackupDirName,
  }) async {
    await cleanStaleUpdateFiles(updatesDir: updatesDir);
    try {
      await for (final entity in updatesDir.list()) {
        final name = entity.path.split(RegExp(r'[\\/]')).last;
        final isOldBackup = entity is Directory &&
            name.startsWith('backup-') &&
            name != keepBackupDirName;
        if (isOldBackup) {
          try {
            await entity.delete(recursive: true);
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  /// 校验解压出来的 staging：关键文件齐全；包内附带的 exe 哈希文件
  /// 在时，解出来的 exe 哈希必须对得上（对不上＝包被改过或解坏了）。
  /// 抛 [UpdateException.install]，人话原因。
  static Future<void> validateStaging(Directory staging) async {
    final exe = File('${staging.path}/$exeFileName');
    if (!await exe.exists()) {
      throw UpdateException.install(
        trf('安装包不完整：里面没有找到 {0}，不更新。', [exeFileName]),
      );
    }
    final dll = File('${staging.path}/$dllFileName');
    if (!await dll.exists()) {
      throw UpdateException.install(
        trf('安装包不完整：里面没有找到 {0}，不更新。', [dllFileName]),
      );
    }
    final assetsDir = Directory(
      '${staging.path}/$dataDirName/$flutterAssetsDirName',
    );
    if (!await assetsDir.exists()) {
      throw UpdateException.install(
        trf('安装包不完整：里面没有找到 data/{0}，不更新。', [flutterAssetsDirName]),
      );
    }
    final shaFile = File('${staging.path}/$exeSha256FileName');
    if (await shaFile.exists()) {
      final expected =
          (await shaFile.readAsString()).trim().toLowerCase();
      if (expected.length == 64 &&
          RegExp(r'^[0-9a-f]{64}$').hasMatch(expected)) {
        final actual = await _sha256Hex(exe);
        if (actual != expected) {
          throw UpdateException.install(
            trf('安装包里的 {0} 校验没通过（与包内哈希对不上），不更新。', [exeFileName]),
          );
        }
      }
      // 哈希文件格式不对时不拦更新（zip 的 SHA-256 已在下载时核过，
      // 这里只是第二道；脏值不拿去比对）。
    }
  }

  /// 生成 updater 脚本（纯函数，可单测，不碰磁盘与进程）。
  /// 流程：等主进程退出（最多 60 秒）→ 备份旧版 → 复制新版 →
  /// 失败回滚旧版 → 拉起新版 → 脚本自删；全程写日志。
  ///
  /// 0.1.31（0.1.29→0.1.30 真机失败：点“更新并重启”后应用退出、
  /// 全程无报错、重开还是旧版、无限循环——脚本静默失败、用户无从
  /// 得知原因）：
  /// - 备份与复制逐项搬、每项最多重试 3 次（杀毒软件 / 索引瞬间锁
  ///   文件是常态，一次失败就全盘放弃是头号嫌疑；以前 Move-Item /
  ///   Copy-Item 一次失败就抛到外层 catch、直接收场）；
  /// - 备份搬一半失败时把已搬的搬回去再报错，不留半空的安装目录
  ///   （以前备份步没有回滚，搬一半失败就扔下半空目录走人）；
  /// - 失败也写失败标记（`update-<版本>.failed`，含原因与日志路径）
  ///   并把旧版拉起来（以前失败就静默收场：应用没了、重开还是旧
  ///   版、不知道失败了；现在重开后应用读到标记、把原因弹给用户）；
  /// - 日志写不进不杀更新（`Write-UpdateLog` 内部 try/catch：
  ///   日志本身失败不能成为更新失败的原因）；
  /// - 等主进程按 PID＋exe 路径双重确认（PID 可能被别的进程复用，
  ///   只看 PID 会空等 60 秒；PID 不见了、或 PID 已是别的程序，
  ///   都算退了）。
  ///
  /// 0.1.34（拉起失败只在 0.1.32 手动跑时出现过一次：文件换了、日志
  /// 写“更新成功”，但窗口没拉起来；0.1.33 手动跑正常拉起，是单次偶
  /// 发、不是稳定复现；工作目录已排除——启动那几步都不依赖工作目录，
  /// 原因仍未定。这里的验进程只是诊断手段，不是主修）：
  /// - “拉起新版”那步 Start-Process 加 `-WorkingDirectory $installDir`
  /// （脚本从 updates 目录起，子进程默认继承它的工作目录）；
  /// - 拉起后等 2 秒、验一下新进程在不在（Get-Process），结果写进
  /// 日志——拉起失败在日志里可见，不再静默；回滚拉起旧版那两处也
  /// 同款加 -WorkingDirectory。
  ///
  /// 0.1.39（0.1.37→0.1.38 真机：更新成功后留下一个黑窗口，关掉它
  /// 客户端也跟着关）：
  /// - “拉起新版”与两处回滚改走 `cmd /c start`：Start-Process 拉起
  /// 的新进程是脚本 PowerShell 的子进程，客户端 main.cpp 的
  /// AttachConsole(ATTACH_PARENT_PROCESS) 会挂到父控制台上，控制台
  /// 一关客户端跟着死；`cmd /c start` 起的新进程父进程是随即退出
  /// 的 cmd.exe，跟更新脚本的控制台、进程树彻底没关系。start 的标
  /// 题不能留空：PowerShell 5.1 调原生命令时会丢掉空字符串参数，
  /// 空标题会被当成程序名、exe 路径被误读成标题。
  /// 0.1.43：标题必须含空格（写死 `zhexuexi update`）。5.1 调原生
  /// 命令时还会把不含空格的参数的引号剥掉——0.1.39 的 `zhexuexi-update`
  /// 不含空格，cmd 收到的是 `start zhexuexi-update /d …`，start 把
  /// 第一个裸词当程序名，0.1.42 真机更新完弹“Windows 找不到文件
  /// 'zhexuexi-update'”、客户端没拉起来；带空格时 5.1 会把引号保留
  /// 下来，cmd 收到的标题仍是带引号的，start 才认作标题。
  /// - 新版拉起时带 `--no-console`：新版 main.cpp 见到标记跳过
  /// AttachConsole（确定性保险，Dart 层看不到这个标记）；回滚拉起
  /// 的是旧版、不认这个标记，所以回滚那两处不带它。
  /// - `cmd /c start` 不回进程对象，拉起后等 2 秒、按 exe 路径查
  /// Get-Process 验进程在不在（不只认 PID），结果写进日志。
  /// 注意：脚本是运行中的版本生成的，0.1.34 里的脚本改动只在从
  /// 0.1.34 往后更新时才生效；0.1.33→0.1.34 这一跳用的是新启动方式
  ///（cmd /c start＋拉起后验日志），不在脚本里。
  static String buildUpdaterScript({
    required int pid,
    required String stagingDir,
    required String installDir,
    required String exeName,
    required String backupDir,
    required String logFile,
    required String failedFile,
    required String version,
  }) {
    String q(String value) => "'${value.replaceAll("'", "''")}'";
    return '''
# 哲学系客户端 Windows 自更新脚本（0.1.26 自动生成，0.1.31 加固，0.1.34 拉起加 WorkingDirectory＋拉起后验进程；跑完自删）
# 等主进程退出 → 备份旧版 → 复制新版 → 失败回滚旧版 → 拉起新版
\$ErrorActionPreference = 'Stop'
\$pidToWait = $pid
\$stagingDir = ${q(stagingDir)}
\$installDir = ${q(installDir)}
\$exeName = ${q(exeName)}
\$exePath = Join-Path \$installDir \$exeName
\$backupDir = ${q(backupDir)}
\$logFile = ${q(logFile)}
\$failedFile = ${q(failedFile)}
\$version = ${q(version)}
function Write-UpdateLog([string]\$message) {
  # 日志写不进不杀更新：日志本身失败不能成为更新失败的原因。
  try {
    \$line = "\$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') \$message"
    Add-Content -LiteralPath \$logFile -Value \$line -Encoding UTF8 -ErrorAction Stop
  } catch { }
}
function Write-FailedMarker([string]\$message) {
  # 失败标记：重开后应用读它，把原因显示给用户（0.1.31：以前失败只写
  # 日志，用户看不到、无限循环点“更新并重启”）。写不进也不拦拉起旧版。
  try {
    \$text = "\$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') v\$version 更新失败：\$message`n日志：\$logFile"
    Set-Content -LiteralPath \$failedFile -Value \$text -Encoding UTF8 -ErrorAction Stop
  } catch { }
}
try {
  Write-UpdateLog "开始更新到 v\$version（PowerShell \$(\$PSVersionTable.PSVersion)，等主进程 \$pidToWait 退出）"
  \$waited = 0
  while (\$true) {
    \$proc = Get-Process -Id \$pidToWait -ErrorAction SilentlyContinue
    if (-not \$proc) { break }
    if (\$proc.Path -and (\$proc.Path -ne \$exePath)) {
      Write-UpdateLog "PID \$pidToWait 已被其它程序复用（\$(\$proc.Path)），不再等"
      break
    }
    if (\$waited -ge 60) { throw "主进程 \$pidToWait 在 60 秒内没有退出，取消更新" }
    if ((\$waited % 10) -eq 0 -and \$waited -gt 0) {
      Write-UpdateLog "还在等主进程退出（已等 \$waited 秒）"
    }
    Start-Sleep -Seconds 1
    \$waited++
  }
  Write-UpdateLog '主进程已退出，备份旧版'
  # 先清掉残留的核心进程（0.1.31）：旧版退出时 sing-box 没跟着退，
  # 残留进程既锁安装文件夹、又占着 2080；taskkill 是 best-effort，
  # 杀不掉（如 SYSTEM 服务的子进程、权限不够）也不拦更新，只记日志
  #（应用侧更新前已停过一次核心，这里是给崩溃 / 旧版留下的兜底）。
  Write-UpdateLog '清理残留的核心进程（sing-box.exe）'
  try {
    \$killed = taskkill /F /IM sing-box.exe 2>&1
    Write-UpdateLog "taskkill sing-box.exe：\$killed"
  } catch {
    Write-UpdateLog "清理残留 sing-box 失败（继续更新）：\$_"
  }
  Start-Sleep -Seconds 2
  if (Test-Path -LiteralPath \$backupDir) {
    Remove-Item -LiteralPath \$backupDir -Recurse -Force
  }
  New-Item -ItemType Directory -Path \$backupDir | Out-Null
  \$moved = @()
  try {
    foreach (\$item in (Get-ChildItem -LiteralPath \$installDir -Force)) {
      for (\$i = 1; \$i -le 3; \$i++) {
        try {
          Move-Item -LiteralPath \$item.FullName -Destination \$backupDir -Force -ErrorAction Stop
          break
        } catch {
          if (\$i -eq 3) { throw }
          Start-Sleep -Seconds 2
        }
      }
      \$moved += \$item.Name
    }
  } catch {
    Write-UpdateLog "备份旧版失败，搬回已备份的文件：\$_"
    foreach (\$name in \$moved) {
      try {
        Move-Item -LiteralPath (Join-Path \$backupDir \$name) -Destination \$installDir -Force -ErrorAction Stop
      } catch { }
    }
    throw "备份旧版失败：\$_"
  }
  try {
    Write-UpdateLog '复制新版文件'
    foreach (\$item in (Get-ChildItem -LiteralPath \$stagingDir -Force)) {
      for (\$i = 1; \$i -le 3; \$i++) {
        try {
          Copy-Item -LiteralPath \$item.FullName -Destination \$installDir -Recurse -Force -ErrorAction Stop
          break
        } catch {
          if (\$i -eq 3) { throw }
          Start-Sleep -Seconds 2
        }
      }
    }
  } catch {
    Write-UpdateLog "复制新版失败，恢复旧版：\$_"
    Get-ChildItem -LiteralPath \$installDir -Force |
      Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    Get-ChildItem -LiteralPath \$backupDir -Force |
      Move-Item -Destination \$installDir -Force
    throw "复制新版失败，已恢复旧版：\$_"
  }
  Write-UpdateLog '拉起新版'
  # 0.1.39：经 cmd /c start 脱离控制台拉起（0.1.34 的 Start-Process
  # 拉起的新进程是脚本 PowerShell 的子进程，客户端 main.cpp 的
  # AttachConsole(ATTACH_PARENT_PROCESS) 会挂到父控制台上——控制台
  # 一关客户端跟着死；0.1.38 真机实证）。start 的父进程 cmd.exe
  # 退出得比客户端初始化快，且新版 main.cpp 见到 --no-console 会
  # 跳过 AttachConsole，两层保险。/d 指到安装目录（0.1.34 的
  # -WorkingDirectory 同款作用）；标题不能留空（PowerShell 5.1
  # 调原生命令时会丢掉空字符串参数，空标题会被当成程序名），且
  # 0.1.43 起标题必须含空格（不含空格的引号 5.1 也会剥掉，cmd
  # 收到 `start zhexuexi-update …` 会把标题当程序名——0.1.42 真机
  # 弹“找不到文件 'zhexuexi-update'”就是这么来的）。
  # start 不回进程对象，拉起后按 exe 路径验进程在不在——拉起失败
  # 要写进日志、不再静默（这里是诊断手段，不是主修）。
  cmd /c start "zhexuexi update" /d "\$installDir" "\$exePath" --no-console
  Start-Sleep -Seconds 2
  \$procName = [System.IO.Path]::GetFileNameWithoutExtension(\$exeName)
  \$newProc = Get-Process -Name \$procName -ErrorAction SilentlyContinue | Where-Object { \$_.Path -eq \$exePath } | Select-Object -First 1
  if (\$newProc) {
    Write-UpdateLog "新版已拉起（PID \$(\$newProc.Id)）"
  } else {
    Write-UpdateLog "新版拉起后进程不在，请手动双击 \$exePath 启动"
  }
  Write-UpdateLog "更新成功：已替换为 v\$version"
} catch {
  Write-UpdateLog "更新失败：\$_"
  Write-FailedMarker "\$_"
  # 失败也要把旧版拉起来（0.1.31：以前失败就静默收场，用户只看到
  # 应用没了、重开还是旧版，不知道失败了；现在旧版拉起来后应用
  # 读到失败标记、把原因弹给用户）。回滚也走 cmd /c start（0.1.39：
  # 同款脱离控制台；不带 --no-console——旧版不认这个标记）。
  \$oldExe = Join-Path \$installDir \$exeName
  if (Test-Path -LiteralPath \$oldExe) {
    cmd /c start "zhexuexi update" /d "\$installDir" "\$oldExe"
  } elseif (Test-Path -LiteralPath (Join-Path \$backupDir \$exeName)) {
    # 安装目录已空（备份搬走了、复制没成）：先把备份搬回来再拉起。
    Get-ChildItem -LiteralPath \$backupDir -Force |
      Move-Item -Destination \$installDir -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath \$oldExe) { cmd /c start "zhexuexi update" /d "\$installDir" "\$oldExe" }
  }
} finally {
  Remove-Item -LiteralPath \$PSCommandPath -Force -ErrorAction SilentlyContinue
}
''';
  }

  /// 流式算文件 SHA-256（不整包读进内存；与 AppUpdater 同款写法）。
  static Future<String> _sha256Hex(File file) async {
    final sink = Sha256().newHashSink();
    await for (final chunk in file.openRead()) {
      sink.add(chunk);
    }
    sink.close();
    final digest = await sink.hash();
    return digest.bytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
  }
}

/// zip 解压接口（可注入 fake 做测试；真机走 PowerShell）。
abstract class ZipExtractor {
  Future<void> extract(File zipFile, Directory targetDir);
}

/// Windows 实现：PowerShell `Expand-Archive`（PS 5.0 起自带，
/// Win10/11 都有；不用另装解压工具、不引新依赖）。
class PowerShellZipExtractor implements ZipExtractor {
  const PowerShellZipExtractor();

  @override
  Future<void> extract(File zipFile, Directory targetDir) async {
    if (!Platform.isWindows) {
      throw UpdateException.unsupported(tr('解压只在 Windows 上可用。'));
    }
    String q(String value) => "'${value.replaceAll("'", "''")}'";
    final result = await Process.run('powershell', [
      '-NoProfile',
      '-ExecutionPolicy',
      'Bypass',
      '-Command',
      'Expand-Archive -LiteralPath ${q(zipFile.path)} '
          '-DestinationPath ${q(targetDir.path)} -Force',
    ]);
    if (result.exitCode != 0) {
      final detail = (result.stderr as String?)?.trim() ?? '';
      throw UpdateException.install(
        trf('解压安装包失败{0}', [detail.isEmpty ? '' : '：$detail']),
      );
    }
  }
}

/// 调起 updater 脚本并退出当前应用的接口（可注入 fake 做测试；
/// 真机走 cmd /c start 起 powershell，然后 exit(0)）。
abstract class WindowsUpdateRunner {
  /// [logFile] 是脚本第一行动作就写的日志（`update-<版本>.log`）：
  /// 调起后轮询它最多 [logWaitTimeout]，出现了才 exit(0)；一直没
  /// 出现说明脚本根本没跑起来，抛 [UpdateException]（不静默退，
  /// 调用方把原因与手动跑脚本的命令显示给用户）。
  Future<void> launchUpdaterAndExit(
    String scriptPath, {
    required File logFile,
    Duration logWaitTimeout = const Duration(seconds: 5),
  });
}

/// 调起命令的函数类型（可注入 fake 做测试；真机走 Process.start）。
typedef LaunchCommand = Future<void> Function(List<String> command);

/// Windows 实现：cmd /c start 起 powershell 跑脚本，等脚本日志出现
/// 才退出当前应用（0.1.34；0.1.26–0.1.33 用的是 Process.start
/// detached，0.1.32 与 0.1.33 两例真机实证：detached 的 PowerShell
/// 子进程根本没执行脚本，应用 exit(0) 后什么都没发生、无日志无
/// 标记；cmd /c start 起的进程不是 Dart 进程的子进程，父进程退出
/// 后照常跑）。
class PowerShellWindowsUpdateRunner implements WindowsUpdateRunner {
  PowerShellWindowsUpdateRunner({
    LaunchCommand? launchCommand,
    bool? isWindows,
    void Function(int code)? exitApp,
  })  : _launchCommand = launchCommand ?? _defaultLaunchCommand,
        _isWindows = isWindows ?? Platform.isWindows,
        _exitApp = exitApp ?? exit;

  final LaunchCommand _launchCommand;
  final bool _isWindows;
  final void Function(int code) _exitApp;

  static Future<void> _defaultLaunchCommand(List<String> command) async {
    await Process.start(command.first, command.sublist(1));
  }

  /// cmd /c start 的完整 argv（纯函数，可单测）：空字符串是 start
  /// 的窗口标题占位——start 会把第一个带引号的参数当成标题，不占
  /// 位的话带空格的脚本路径可能被误读；powershell 本身不带引号、
  /// 从 PATH 解析。/min 让 PowerShell 窗口最小化起，不闪黑框；
  /// 0.1.39 再加 `-WindowStyle Hidden`——/min 只最小化、任务栏里
  /// 还看得见，Hidden 才让更新全程一个窗口都不出现。cmd /c start
  /// 这条路本身不动（0.1.32/0.1.33 的教训：detached 起 PowerShell
  /// 曾静默失败），拉起后等日志出现才退出的逻辑也不动。
  static List<String> buildLaunchCommand(String scriptPath) => [
        'cmd.exe',
        '/c',
        'start',
        '/min',
        '',
        'powershell',
        '-WindowStyle',
        'Hidden',
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        scriptPath,
      ];

  /// 等日志文件出现（脚本第一行动作就是写日志，跑起来 1 秒内就该
  /// 有；最多等 [timeout]）。返回 true＝出现了，false＝超时。
  /// 纯 Dart，可单测（轮询间隔 250ms）。
  static Future<bool> waitForLogFile(
    File logFile, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (await logFile.exists()) return true;
      await Future.delayed(const Duration(milliseconds: 250));
    }
    return logFile.exists();
  }

  @override
  Future<void> launchUpdaterAndExit(
    String scriptPath, {
    required File logFile,
    Duration logWaitTimeout = const Duration(seconds: 5),
  }) async {
    if (!_isWindows) {
      throw UpdateException.unsupported(
        tr('Windows 自更新只在 Windows 上可用。'),
      );
    }
    await _launchCommand(buildLaunchCommand(scriptPath));
    if (!await waitForLogFile(logFile, timeout: logWaitTimeout)) {
      // 0.1.32／0.1.33 的教训：脚本没跑起来时应用一声不吭就退了，
      // 用户只看到“应用没了、还是旧版”。这里不退，抛给调用方显示
      // 原因＋手动跑脚本的命令。
      final logName = logFile.path.split(RegExp(r'[\\/]')).last;
      throw UpdateException.install(
        trf('更新脚本没有启动（等了 {0} 秒，{1} 没出现）。请手动跑一次更新脚本：powershell -NoProfile -ExecutionPolicy Bypass -File "{2}"，跑完重开客户端。', [logWaitTimeout.inSeconds, logName, scriptPath]),
      );
    }
    _exitApp(0);
  }
}
