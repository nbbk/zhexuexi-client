import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'update_source.dart';
import '../../l10n/l10n.dart';

/// macOS 应用内更新（0.1.89）：下载好的 DMG → 挂载取 .app →
/// staging 校验 → 清隔离属性 → 脚本交换 bundle 并重启新版
/// （FlClash 路线，未签名可行；安卓/Windows 流程不动）。
///
/// 为什么要脚本：交换 bundle 时旧版进程必须先退出（正在运行的
/// .app 被系统占着，原地覆盖会留半新半旧）。Dart 侧只做到“下好、
/// 验好、解包好、脚本写好”，然后停核心（恢复系统代理/DNS/TUN，
/// 见 provider 接的 beforeExit）、以 detached 方式起 sh 脚本、
/// 自己 exit(0)；脚本等主进程退出后备份旧 bundle、换上新版、
/// 拉起新版，失败回滚旧版并写失败标记（与 Windows 同一标记
/// 格式，应用重开后读它弹原因，不假成功）。
///
/// 数据保留：订阅/设置/登录态在 Application Support（包外），
/// 交换 bundle 不碰数据目录，覆盖升级天然保留（0.1.84 口径）。
/// 特权助手在 /Library（包外），更新不动它；新版 sing-box 副本
/// 哈希变化时下次开 TUN 授权刷新一次（批次 A 口径）。
///
/// 失败分型（都在停核心之前判完，判不过应用照常运行、核心不
/// 受影响）：DMG 挂载失败、包内无 .app/结构不完整、复制失败、
/// 当前运行位置不是 .app 包、应用所在文件夹不可写。交换阶段
/// 的失败由脚本回滚 + 失败标记兜底。
typedef MacosProcessRunner = Future<ProcessResult> Function(
  String executable,
  List<String> arguments,
);

/// 本机 macOS 架构（更新选包用）：`arm64`（Apple 芯片）或
/// `x64`（Intel）。按当前进程 ABI 判——x64 包在 Apple 芯片上
/// 经 Rosetta 跑时报 x64，更新继续给 x64 包（不悄悄换架构）；
/// arm64 包在 Intel 上跑不起来，不存在误判。非 macOS 返回 null。
String? currentMacosArch() {
  if (!Platform.isMacOS) return null;
  return macosArchFromAbi(Abi.current());
}

/// ABI → 架构名（纯函数，可单测）。认不出的返回 null，调用方
/// 按“源上没有对应包”回落手动下载，不猜。
String? macosArchFromAbi(Abi abi) => switch (abi) {
      Abi.macosArm64 => 'arm64',
      Abi.macosX64 => 'x64',
      _ => null,
    };

class MacosSelfUpdater {
  MacosSelfUpdater({
    Future<Directory> Function()? downloadDir,
    MacosProcessRunner? processRunner,
    MacosUpdateRunner? runner,
    bool? isMacOS,
    int Function()? currentPid,
    String Function()? executablePath,
    // 更新重启前跑的收尾：停核心，插件随之恢复系统代理与 DNS、
    // 停 TUN 的 root 核心（批次 A 口径），不留指向死端口的系统
    // 代理、不留隧道 DNS。provider 里接 CoreService.shutdownForExit；
    // 收尾失败/超时不拦更新（[beforeExitTimeout] 兜底）。
    this.beforeExit,
    this.beforeExitTimeout = const Duration(seconds: 30),
  })  : _downloadDir = downloadDir ?? _defaultDownloadDir,
        _processRunner = processRunner ?? Process.run,
        _runner = runner ?? ShellMacosUpdateRunner(),
        _isMacOS = isMacOS ?? Platform.isMacOS,
        _currentPid = currentPid ?? _defaultPid,
        _executablePath = executablePath ?? _defaultExecutablePath;

  final Future<Directory> Function() _downloadDir;
  final MacosProcessRunner _processRunner;
  final MacosUpdateRunner _runner;
  final bool _isMacOS;
  final int Function() _currentPid;
  final String Function() _executablePath;
  final Future<void> Function()? beforeExit;
  final Duration beforeExitTimeout;

  static Future<Directory> _defaultDownloadDir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/updates');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  static int _defaultPid() => pid;

  static String _defaultExecutablePath() => Platform.resolvedExecutable;

  /// 从可执行文件路径推 bundle 路径：
  /// `/Applications/哲学系.app/Contents/MacOS/哲学系` →
  /// `/Applications/哲学系.app`。不在 .app 布局里（开发直跑、
  /// 被改名拆包）返回 null，调用方分型报错、不硬换。
  static String? bundlePathFromExecutable(String executablePath) {
    final marker = '.app/Contents/MacOS/';
    final index = executablePath.indexOf(marker);
    if (index < 0) return null;
    final bundle = executablePath.substring(0, index + 4);
    if (!bundle.startsWith('/')) return null;
    return bundle;
  }

  /// 下载好的 DMG 应用到本机：挂载 → 取 .app → staging 校验 →
  /// 清隔离 → 写脚本 → 停核心收尾 → 调起脚本并退出当前应用
  /// （脚本随后交换 bundle、拉起新版）。
  ///
  /// 调用方（`AppUpdater.install`）保证 DMG 已验过 SHA-256（源
  /// 没给校验值时用户已确认）；这里再验包结构。抛
  /// [UpdateException]，人话原因，调用方直接显示。
  Future<void> applyUpdate({
    required File dmgFile,
    required String version,
  }) async {
    if (!_isMacOS) {
      throw UpdateException.unsupported(
        tr('macOS 应用内更新只在 macOS 上可用。'),
      );
    }
    if (!await dmgFile.exists()) {
      throw UpdateException.install(tr('安装包找不到了，请重新下载。'));
    }
    final bundlePath = bundlePathFromExecutable(_executablePath());
    if (bundlePath == null) {
      throw UpdateException.install(
        tr('当前运行位置不是应用包，无法自动更新：请手动下载 DMG，把应用拖进「应用程序」文件夹覆盖安装。'),
      );
    }
    final bundleParent = Directory(bundlePath).parent;
    if (!await _isWritable(bundleParent)) {
      throw UpdateException.install(
        tr('应用所在文件夹没有写入权限，无法自动更新：请把应用移到「应用程序」文件夹后重试，或手动下载 DMG 覆盖安装。'),
      );
    }
    final updatesDir = await _downloadDir();
    await _cleanStale(updatesDir, keepBackupDirName: 'backup-$version');
    final stagingDir = Directory('${updatesDir.path}/staging-$version');
    if (await stagingDir.exists()) {
      await stagingDir.delete(recursive: true);
    }
    await stagingDir.create(recursive: true);
    final mountDir = Directory('${stagingDir.path}/mount');
    await mountDir.create(recursive: true);
    final String stagedAppPath;
    try {
      stagedAppPath = await _stageAppFromDmg(
        dmgFile: dmgFile,
        mountDir: mountDir,
        stagingDir: stagingDir,
      );
    } catch (_) {
      // staging 阶段失败：清掉 staging，不动当前应用与核心。
      try {
        await stagingDir.delete(recursive: true);
      } catch (_) {}
      rethrow;
    }
    final bundleName = bundlePath.split('/').last;
    final script = buildUpdaterScript(
      pid: _currentPid(),
      bundlePath: bundlePath,
      stagedAppPath: stagedAppPath,
      backupAppPath: '${updatesDir.path}/backup-$version/$bundleName',
      logFile: '${updatesDir.path}/update-$version.log',
      failedFile: '${updatesDir.path}/update-$version.failed',
      version: version,
    );
    final scriptFile = File('${updatesDir.path}/updater-$version.sh');
    await scriptFile.writeAsString(script);
    // 交换前先停核心（恢复系统代理/DNS、停 TUN root 核心）：
    // exit(0) 是真退进程，没人替你收尾；不收尾会留指向死端口
    // 的系统代理与隧道 DNS。收尾失败/超时不拦更新——新版启动
    // 时的残留自愈还会再收一遍（批次 A 口径）。
    final beforeExit = this.beforeExit;
    if (beforeExit != null) {
      try {
        await beforeExit().timeout(beforeExitTimeout);
      } catch (_) {}
    }
    // 旧日志先清掉：调起后轮询只认本次新写的日志（与 Windows
    // 同口径，防重试同版本时旧日志让轮询假通过）。
    final logFile = File('${updatesDir.path}/update-$version.log');
    try {
      if (await logFile.exists()) await logFile.delete();
    } catch (_) {}
    await _runner.launchUpdaterAndExit(scriptFile.path, logFile: logFile);
  }

  /// 挂载 DMG、取出 .app 复制到 staging、校验结构、清隔离属性，
  /// 返回 staging 里新版 .app 的路径。任何一步失败抛分型
  /// [UpdateException]；挂载点无论成败都卸载。
  Future<String> _stageAppFromDmg({
    required File dmgFile,
    required Directory mountDir,
    required Directory stagingDir,
  }) async {
    final attach = await _processRunner('hdiutil', [
      'attach',
      '-nobrowse',
      '-readonly',
      '-mountpoint',
      mountDir.path,
      dmgFile.path,
    ]);
    if (attach.exitCode != 0) {
      final detail = '${attach.stderr}'.trim();
      throw UpdateException.install(
        detail.isEmpty
            ? tr('打开安装包失败（DMG 损坏或不完整），请重新下载。')
            : trf('打开安装包失败（DMG 损坏或不完整），请重新下载。原始错误：{0}', [detail]),
      );
    }
    try {
      Directory? appInDmg;
      await for (final entity in mountDir.list()) {
        if (entity is Directory && entity.path.endsWith('.app')) {
          appInDmg = entity;
          break;
        }
      }
      if (appInDmg == null) {
        throw UpdateException.install(
          tr('安装包不完整：里面没有找到应用，不更新。'),
        );
      }
      await validateAppBundle(appInDmg);
      final stagedApp = Directory(
        '${stagingDir.path}/${appInDmg.path.split('/').last}',
      );
      // ditto 复制保留 bundle 结构与权限（cp -R 会丢扩展属性）。
      final copy = await _processRunner('ditto', [
        appInDmg.path,
        stagedApp.path,
      ]);
      if (copy.exitCode != 0) {
        final detail = '${copy.stderr}'.trim();
        throw UpdateException.install(
          detail.isEmpty
              ? tr('复制新版应用失败，请确认磁盘空间足够后重试。')
              : trf('复制新版应用失败：{0}', [detail]),
        );
      }
      await validateAppBundle(stagedApp);
      // 清隔离属性：下载来的 DMG 带 quarantine，不清的话新版
      // 首次打开会被 Gatekeeper 拦（未签名包）。best-effort——
      // 没有该属性时 xattr 本身会报错，脚本交换后再清一遍兜底。
      try {
        await _processRunner('xattr', [
          '-dr',
          'com.apple.quarantine',
          stagedApp.path,
        ]);
      } catch (_) {}
      return stagedApp.path;
    } finally {
      try {
        final detach = await _processRunner('hdiutil', [
          'detach',
          mountDir.path,
        ]);
        if (detach.exitCode != 0) {
          await _processRunner('hdiutil', [
            'detach',
            '-force',
            mountDir.path,
          ]);
        }
      } catch (_) {}
    }
  }

  /// 校验 .app 结构：Contents/MacOS 目录与 Contents/Info.plist
  /// 都在才算完整包，缺了不更新（宁可不装、不装半个）。
  static Future<void> validateAppBundle(Directory app) async {
    final macosDir = Directory('${app.path}/Contents/MacOS');
    final plist = File('${app.path}/Contents/Info.plist');
    if (!await macosDir.exists() || !await plist.exists()) {
      throw UpdateException.install(
        tr('安装包不完整：应用结构不完整，不更新。'),
      );
    }
  }

  /// 目录可写探测：建一个临时文件再删掉（比看权限位可靠，
  /// ACL/只读卷都覆盖）。
  static Future<bool> _isWritable(Directory dir) async {
    final probe = File('${dir.path}/.zhexuexi-update-probe');
    try {
      await probe.writeAsString('');
      await probe.delete();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 启动时清掉上次 macOS 自更新残留的 updater 脚本与 staging
  /// 目录（best-effort、不阻断启动；与 Windows 同口径）。
  /// 只清 updater-*.sh 与 staging-*：失败标记与日志留着（启动
  /// 时还要读标记弹原因），backup-* 留给下次更新准备时清。
  static Future<void> cleanStaleUpdateFiles({
    Directory? updatesDir,
  }) async {
    try {
      final dir = updatesDir ?? await _defaultDownloadDir();
      if (updatesDir == null && !Platform.isMacOS) return;
      if (!await dir.exists()) return;
      await for (final entity in dir.list()) {
        final name = entity.path.split('/').last;
        final isStaleScript = entity is File &&
            name.startsWith('updater-') &&
            name.endsWith('.sh');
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

  /// 清掉上次更新残留的 staging 与 updater 脚本，以及比本次旧
  /// 的 backup（各步 best-effort；本次 backup 目标目录不动）。
  Future<void> _cleanStale(
    Directory updatesDir, {
    required String keepBackupDirName,
  }) async {
    await cleanStaleUpdateFiles(updatesDir: updatesDir);
    try {
      await for (final entity in updatesDir.list()) {
        final name = entity.path.split('/').last;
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

  /// 生成 updater 脚本（纯函数，可单测，不碰磁盘与进程）。
  /// 流程：等主进程退出（最多 60 秒，PID＋命令行双重确认防
  /// PID 复用）→ 旧 bundle 搬进备份 → 新 bundle 换上 → 清隔离
  /// 属性 → 拉起新版；任一步失败回滚旧版、写失败标记、拉起
  /// 旧版；全程写日志，跑完自删。
  static String buildUpdaterScript({
    required int pid,
    required String bundlePath,
    required String stagedAppPath,
    required String backupAppPath,
    required String logFile,
    required String failedFile,
    required String version,
  }) {
    String q(String value) => "'${value.replaceAll("'", "'\\''")}'";
    return '''
#!/bin/sh
# 哲学系客户端 macOS 自更新脚本（0.1.89 自动生成，跑完自删）
# 等主进程退出 → 备份旧版 → 换上新版 → 清隔离 → 拉起新版；失败回滚旧版
PID_TO_WAIT=$pid
BUNDLE=${q(bundlePath)}
STAGED=${q(stagedAppPath)}
BACKUP=${q(backupAppPath)}
LOG_FILE=${q(logFile)}
FAILED_FILE=${q(failedFile)}
VERSION=${q(version)}
log() {
  printf '%s %s\\n' "\$(date '+%Y-%m-%d %H:%M:%S')" "\$1" >> "\$LOG_FILE" 2>/dev/null
}
relaunch_old() {
  if [ -d "\$BUNDLE" ]; then
    open "\$BUNDLE" 2>/dev/null
  elif [ -d "\$BACKUP" ]; then
    rm -rf "\$BUNDLE"
    mv "\$BACKUP" "\$BUNDLE" 2>/dev/null
    open "\$BUNDLE" 2>/dev/null
  fi
}
fail() {
  log "更新失败：\$1"
  printf '%s v%s 更新失败：%s\\n日志：%s\\n' "\$(date '+%Y-%m-%d %H:%M:%S')" "\$VERSION" "\$1" "\$LOG_FILE" > "\$FAILED_FILE" 2>/dev/null
  relaunch_old
  rm -f "\$0"
  exit 1
}
log "开始更新到 v\$VERSION（等主进程 \$PID_TO_WAIT 退出）"
WAITED=0
while kill -0 "\$PID_TO_WAIT" 2>/dev/null; do
  CMD=\$(ps -p "\$PID_TO_WAIT" -o command= 2>/dev/null)
  case "\$CMD" in
    *"\$BUNDLE"*) ;;
    *) log "PID \$PID_TO_WAIT 已被其它程序复用，不再等"; break ;;
  esac
  if [ "\$WAITED" -ge 60 ]; then
    fail "主进程在 60 秒内没有退出，取消更新"
  fi
  sleep 1
  WAITED=\$((WAITED + 1))
done
log "主进程已退出，备份旧版"
mkdir -p "\$(dirname "\$BACKUP")" || fail "建备份目录失败"
rm -rf "\$BACKUP"
mv "\$BUNDLE" "\$BACKUP" || fail "备份旧版失败"
log "换上新版"
if ! mv "\$STAGED" "\$BUNDLE"; then
  rm -rf "\$BUNDLE"
  mv "\$BACKUP" "\$BUNDLE" 2>/dev/null
  fail "换上新版失败，已恢复旧版"
fi
xattr -dr com.apple.quarantine "\$BUNDLE" 2>/dev/null
log "拉起新版"
if ! open "\$BUNDLE"; then
  rm -rf "\$BUNDLE"
  mv "\$BACKUP" "\$BUNDLE" 2>/dev/null
  fail "新版拉起失败，已恢复旧版"
fi
sleep 2
if pgrep -f "\$BUNDLE/Contents/MacOS/" >/dev/null 2>&1; then
  log "新版已拉起"
else
  log "新版拉起后进程不在，请手动打开 \$BUNDLE"
fi
log "更新成功：已替换为 v\$VERSION"
rm -f "\$0"
''';
  }
}

/// 调起 updater 脚本并退出当前应用的接口（可注入 fake 做测试；
/// 真机走 detached sh，然后 exit(0)）。
abstract class MacosUpdateRunner {
  /// [logFile] 是脚本第一行动作就写的日志：调起后轮询它最多
  /// [logWaitTimeout]，出现了才 exit(0)；一直没出现说明脚本没
  /// 跑起来，抛 [UpdateException]（不静默退，原因与手动跑脚本
  /// 的命令显示给用户；此时核心已停，提示里写明）。
  Future<void> launchUpdaterAndExit(
    String scriptPath, {
    required File logFile,
    Duration logWaitTimeout = const Duration(seconds: 5),
  });
}

/// macOS 实现：detached 方式起 /bin/sh 跑脚本（父进程退出后
/// 照常跑），等脚本日志出现才退出当前应用。
class ShellMacosUpdateRunner implements MacosUpdateRunner {
  ShellMacosUpdateRunner({
    Future<void> Function(String scriptPath)? launchCommand,
    bool? isMacOS,
    void Function(int code)? exitApp,
  })  : _launchCommand = launchCommand ?? _defaultLaunchCommand,
        _isMacOS = isMacOS ?? Platform.isMacOS,
        _exitApp = exitApp ?? exit;

  final Future<void> Function(String scriptPath) _launchCommand;
  final bool _isMacOS;
  final void Function(int code) _exitApp;

  static Future<void> _defaultLaunchCommand(String scriptPath) async {
    await Process.start(
      '/bin/sh',
      [scriptPath],
      mode: ProcessStartMode.detached,
    );
  }

  /// 等日志文件出现（脚本第一行动作就是写日志；最多等
  /// [timeout]，轮询间隔 250ms）。纯 Dart，可单测。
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
    if (!_isMacOS) {
      throw UpdateException.unsupported(
        tr('macOS 自更新只在 macOS 上可用。'),
      );
    }
    await _launchCommand(scriptPath);
    if (!await waitForLogFile(logFile, timeout: logWaitTimeout)) {
      final logName = logFile.path.split('/').last;
      throw UpdateException.install(
        trf('更新脚本没有启动（等了 {0} 秒，{1} 没出现），代理已停止。请手动跑一次更新脚本：/bin/sh "{2}"，跑完重开客户端。', [logWaitTimeout.inSeconds, logName, scriptPath]),
      );
    }
    _exitApp(0);
  }
}
