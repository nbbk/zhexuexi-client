import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:path_provider/path_provider.dart';

import 'update_source.dart';

/// Windows 应用内更新：下载好的 zip → 解压到 staging → 脚本替换重启
/// （六项优化第 ⑥ 项，0.1.26；安卓流程不动）。
///
/// 为什么要脚本：Windows 上正在运行的 exe 自己换不了自己（哲学系.exe
/// 与 flutter_windows.dll 都被本进程锁着，data/ 里 icudtl.dat 等也被
/// 引擎 mmap 着）。做法是 Dart 侧只做到“下好、验好、解压好、脚本写好”，
/// 然后 detached 起一个 PowerShell 脚本、自己退出；脚本等主进程退出
/// 后再动手复制覆盖、最后把新版拉起来。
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
class WindowsSelfUpdater {
  WindowsSelfUpdater({
    Future<Directory> Function()? downloadDir,
    ZipExtractor? extractor,
    WindowsUpdateRunner? runner,
    bool? isWindows,
    int Function()? currentPid,
    String Function()? executablePath,
  })  : _downloadDir = downloadDir ?? _defaultDownloadDir,
        _extractor = extractor ?? const PowerShellZipExtractor(),
        _runner = runner ?? const PowerShellWindowsUpdateRunner(),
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
      throw const UpdateException.unsupported(
        'Windows 应用内更新只在 Windows 上可用。',
      );
    }
    if (!await zipFile.exists()) {
      throw const UpdateException.install('安装包找不到了，请重新下载。');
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
      throw UpdateException.install('解压安装包失败：$e');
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
      version: version,
    );
    final scriptFile = File('${updatesDir.path}/updater-$version.ps1');
    // UTF-8 带 BOM 写盘（见文件头注释：没 BOM 中文路径会乱码）。
    await scriptFile.writeAsBytes(
      <int>[0xEF, 0xBB, 0xBF, ...utf8.encode(script)],
    );
    await _runner.launchUpdaterAndExit(scriptFile.path);
  }

  /// 清掉上次更新残留的 staging 与 updater 脚本，以及比本次旧的
  /// backup（各步 best-effort，一步失败不拦另一步、不阻断更新）。
  /// 本次的 backup 目标目录不动（脚本里要写它）。
  Future<void> _cleanStale(
    Directory updatesDir, {
    required String keepBackupDirName,
  }) async {
    try {
      await for (final entity in updatesDir.list()) {
        final name = entity.path.split(RegExp(r'[\\/]')).last;
        final isStaleStaging = entity is Directory &&
            name.startsWith('staging-');
        final isStaleScript =
            entity is File && name.startsWith('updater-') &&
                name.endsWith('.ps1');
        final isOldBackup = entity is Directory &&
            name.startsWith('backup-') &&
            name != keepBackupDirName;
        if (isStaleStaging || isStaleScript || isOldBackup) {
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
      throw const UpdateException.install(
        '安装包不完整：里面没有找到 $exeFileName，不更新。',
      );
    }
    final dll = File('${staging.path}/$dllFileName');
    if (!await dll.exists()) {
      throw const UpdateException.install(
        '安装包不完整：里面没有找到 $dllFileName，不更新。',
      );
    }
    final assetsDir = Directory(
      '${staging.path}/$dataDirName/$flutterAssetsDirName',
    );
    if (!await assetsDir.exists()) {
      throw const UpdateException.install(
        '安装包不完整：里面没有找到 data/$flutterAssetsDirName，不更新。',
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
          throw const UpdateException.install(
            '安装包里的 $exeFileName 校验没通过（与包内哈希对不上），不更新。',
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
  static String buildUpdaterScript({
    required int pid,
    required String stagingDir,
    required String installDir,
    required String exeName,
    required String backupDir,
    required String logFile,
    required String version,
  }) {
    String q(String value) => "'${value.replaceAll("'", "''")}'";
    return '''
# 哲学系客户端 Windows 自更新脚本（0.1.26 自动生成；跑完自删）
# 等主进程退出 → 备份旧版 → 复制新版 → 失败回滚旧版 → 拉起新版
\$ErrorActionPreference = 'Stop'
\$pidToWait = $pid
\$stagingDir = ${q(stagingDir)}
\$installDir = ${q(installDir)}
\$exeName = ${q(exeName)}
\$backupDir = ${q(backupDir)}
\$logFile = ${q(logFile)}
\$version = ${q(version)}
function Write-UpdateLog([string]\$message) {
  \$line = "\$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') \$message"
  Add-Content -LiteralPath \$logFile -Value \$line -Encoding UTF8
}
try {
  Write-UpdateLog "开始更新到 v\$version（等主进程 \$pidToWait 退出）"
  \$waited = 0
  while (Get-Process -Id \$pidToWait -ErrorAction SilentlyContinue) {
    if (\$waited -ge 60) { throw "主进程 \$pidToWait 在 60 秒内没有退出，取消更新" }
    Start-Sleep -Seconds 1
    \$waited++
  }
  Write-UpdateLog '主进程已退出，备份旧版'
  if (Test-Path -LiteralPath \$backupDir) {
    Remove-Item -LiteralPath \$backupDir -Recurse -Force
  }
  New-Item -ItemType Directory -Path \$backupDir | Out-Null
  Get-ChildItem -LiteralPath \$installDir -Force |
    Move-Item -Destination \$backupDir -Force
  try {
    Write-UpdateLog '复制新版文件'
    Get-ChildItem -LiteralPath \$stagingDir -Force |
      Copy-Item -Destination \$installDir -Recurse -Force
  } catch {
    Write-UpdateLog "复制新版失败，恢复旧版：\$_"
    Get-ChildItem -LiteralPath \$installDir -Force |
      Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    Get-ChildItem -LiteralPath \$backupDir -Force |
      Move-Item -Destination \$installDir -Force
    throw "复制新版失败，已恢复旧版：\$_"
  }
  Write-UpdateLog '拉起新版'
  Start-Process -FilePath (Join-Path \$installDir \$exeName)
  Write-UpdateLog "更新成功：已替换为 v\$version"
} catch {
  Write-UpdateLog "更新失败：\$_"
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
      throw const UpdateException.unsupported('解压只在 Windows 上可用。');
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
        '解压安装包失败${detail.isEmpty ? '' : '：$detail'}',
      );
    }
  }
}

/// 调起 updater 脚本并退出当前应用的接口（可注入 fake 做测试；
/// 真机走 PowerShell detached 起脚本，然后 exit(0)）。
abstract class WindowsUpdateRunner {
  Future<void> launchUpdaterAndExit(String scriptPath);
}

/// Windows 实现：detached 起 powershell 跑脚本（父进程退出后脚本
/// 继续跑），然后立刻退出当前应用，让脚本等进程退出后动手替换。
class PowerShellWindowsUpdateRunner implements WindowsUpdateRunner {
  const PowerShellWindowsUpdateRunner();

  @override
  Future<void> launchUpdaterAndExit(String scriptPath) async {
    if (!Platform.isWindows) {
      throw const UpdateException.unsupported(
        'Windows 自更新只在 Windows 上可用。',
      );
    }
    await Process.start(
      'powershell',
      [
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        scriptPath,
      ],
      mode: ProcessStartMode.detached,
    );
    exit(0);
  }
}
