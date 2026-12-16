// 0.1.89 macOS 应用内更新定向测试：version.json macos 节选包、
// GitHub DMG 资产选包、DMG 下载校验、staging/交换脚本/回滚口径、
// 失败分型（停核心前判完）。不碰真网络与真 hdiutil：下载用本机
// 回环 HttpServer，挂载/复制用假进程执行器。
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zhexuexi_client/services/app_update/app_updater.dart';
import 'package:zhexuexi_client/services/app_update/github_update_source.dart';
import 'package:zhexuexi_client/services/app_update/macos_self_update.dart';
import 'package:zhexuexi_client/services/app_update/update_source.dart';
import 'package:zhexuexi_client/services/app_update/version_json_update_source.dart';

/// DMG 测试字节（SHA-256 用系统 sha256sum 算好写死）：
/// `printf 'zhexuexi-update-test-dmg' | sha256sum` =
/// 34fb35fd962a1b5c115ce2b7b8f05d79f561279714f1ad9fce596c554e481c88
final _dmgBytes = utf8.encode('zhexuexi-update-test-dmg');
const _dmgSha256 =
    '34fb35fd962a1b5c115ce2b7b8f05d79f561279714f1ad9fce596c554e481c88';

void main() {
  group('架构判定', () {
    test('macosArm64→arm64、macosX64→x64、其他→null 不猜', () {
      expect(macosArchFromAbi(Abi.macosArm64), 'arm64');
      expect(macosArchFromAbi(Abi.macosX64), 'x64');
      expect(macosArchFromAbi(Abi.linuxX64), isNull);
      expect(macosArchFromAbi(Abi.windowsX64), isNull);
    });
  });

  group('version.json macos 节选包', () {
    Map<String, dynamic> json() => {
          'version': '0.1.89',
          'release_notes': 'notes',
          'download_url': 'https://example.com/app.apk',
          'sha256': 'a' * 64,
          'windows': {
            'download_url': 'https://example.com/win.zip',
            'sha256': 'b' * 64,
          },
          'macos': {
            'arm64': {
              'download_url':
                  'https://example.com/zhexuexi-macos-0.1.89-arm64.dmg',
              'sha256': 'c' * 64,
            },
            'x64': {
              'download_url':
                  'https://example.com/zhexuexi-macos-0.1.89-x64.dmg',
              'sha256': 'd' * 64,
            },
          },
        };

    UpdateReleaseInfo? parse(Map<String, dynamic> j, String? arch) =>
        VersionJsonUpdateSource.parseVersionJson(
          j,
          windows: false,
          macos: true,
          macosArch: arch,
          macosReleasePageUrl: 'https://example.com/releases/latest',
          sourceName: '自托管',
        );

    test('arm64 取 arm64 DMG＋哈希，应用内下载', () {
      final info = parse(json(), 'arm64')!;
      expect(info.openExternally, isFalse);
      expect(info.isMacosDmg, isTrue);
      expect(info.downloadUrl, endsWith('-arm64.dmg'));
      expect(info.sha256, 'c' * 64);
    });

    test('x64 取 x64 DMG＋哈希', () {
      final info = parse(json(), 'x64')!;
      expect(info.downloadUrl, endsWith('-x64.dmg'));
      expect(info.sha256, 'd' * 64);
    });

    test('没有 macos 节（旧服务器）→ 回落下载页手动下载，不拿 APK 地址', () {
      final j = json()..remove('macos');
      final info = parse(j, 'arm64')!;
      expect(info.openExternally, isTrue);
      expect(info.downloadUrl, 'https://example.com/releases/latest');
      expect(info.sha256, isNull);
    });

    test('只有另一架构的包 → 回落手动下载，不给错架构包', () {
      final j = json();
      (j['macos'] as Map).remove('x64');
      final info = parse(j, 'x64')!;
      expect(info.openExternally, isTrue);
    });

    test('扁平 macos 写法（单架构部署）可认', () {
      final j = json();
      j['macos'] = {
        'download_url': 'https://example.com/zhexuexi-macos-0.1.89-arm64.dmg',
        'sha256': 'e' * 64,
      };
      final info = parse(j, 'arm64')!;
      expect(info.openExternally, isFalse);
      expect(info.sha256, 'e' * 64);
    });

    test('哈希不合规当没给（下载后走无校验值确认）', () {
      final j = json();
      ((j['macos'] as Map)['arm64'] as Map)['sha256'] = 'not-a-hash';
      final info = parse(j, 'arm64')!;
      expect(info.openExternally, isFalse);
      expect(info.sha256, isNull);
    });

    test('架构未知且无扁平写法 → 回落手动下载', () {
      final info = parse(json(), null)!;
      expect(info.openExternally, isTrue);
    });
  });

  group('GitHub macOS DMG 选包', () {
    Map<String, dynamic> release({bool withDmg = true}) => {
          'tag_name': 'v0.1.89',
          'html_url': 'https://example.com/releases/tag/v0.1.89',
          'body': 'notes',
          'assets': [
            {
              'name': 'app-arm64-v8a-release.apk',
              'browser_download_url': 'https://example.com/app.apk',
            },
            if (withDmg) ...[
              {
                'name': 'zhexuexi-macos-0.1.89-arm64.dmg',
                'browser_download_url':
                    'https://example.com/zhexuexi-macos-0.1.89-arm64.dmg',
              },
              {
                'name': 'zhexuexi-macos-0.1.89-arm64.dmg.sha256',
                'browser_download_url':
                    'https://example.com/zhexuexi-macos-0.1.89-arm64.dmg.sha256',
              },
              {
                'name': 'zhexuexi-macos-0.1.89-x64.dmg',
                'browser_download_url':
                    'https://example.com/zhexuexi-macos-0.1.89-x64.dmg',
              },
            ],
          ],
        };

    test('arm64 取 arm64 DMG＋sha256 资产地址', () {
      final info =
          GitHubUpdateSource.parseReleaseJsonMacos(release(), arch: 'arm64')!;
      expect(info.openExternally, isFalse);
      expect(info.isMacosDmg, isTrue);
      expect(info.downloadUrl, endsWith('-arm64.dmg'));
      expect(info.sha256Url, endsWith('-arm64.dmg.sha256'));
    });

    test('x64 取 x64 DMG，无 sha256 资产时 sha256Url 为空', () {
      final info =
          GitHubUpdateSource.parseReleaseJsonMacos(release(), arch: 'x64')!;
      expect(info.downloadUrl, endsWith('-x64.dmg'));
      expect(info.sha256Url, isNull);
    });

    test('Release 没有 DMG → 回落 Release 页手动下载', () {
      final info = GitHubUpdateSource.parseReleaseJsonMacos(
        release(withDmg: false),
        arch: 'arm64',
      )!;
      expect(info.openExternally, isTrue);
      expect(info.downloadUrl, contains('/releases/tag/v0.1.89'));
    });
  });

  group('bundle 路径推导', () {
    test('.app 布局推得出 bundle', () {
      expect(
        MacosSelfUpdater.bundlePathFromExecutable(
          '/Applications/哲学系.app/Contents/MacOS/哲学系',
        ),
        '/Applications/哲学系.app',
      );
    });

    test('非 .app 布局返回 null', () {
      expect(
        MacosSelfUpdater.bundlePathFromExecutable('/usr/local/bin/app'),
        isNull,
      );
      expect(
        MacosSelfUpdater.bundlePathFromExecutable('relative/哲学系.app/Contents/MacOS/哲学系'),
        isNull,
      );
    });
  });

  group('交换脚本', () {
    final script = MacosSelfUpdater.buildUpdaterScript(
      pid: 4242,
      bundlePath: '/Applications/哲学系.app',
      stagedAppPath: '/tmp/updates/staging-0.1.89/哲学系.app',
      backupAppPath: '/tmp/updates/backup-0.1.89/哲学系.app',
      logFile: '/tmp/updates/update-0.1.89.log',
      failedFile: '/tmp/updates/update-0.1.89.failed',
      version: '0.1.89',
    );

    test('等主进程、备份、交换、清隔离、拉起、回滚、失败标记齐全', () {
      expect(script, contains('kill -0'));
      expect(script, contains('PID_TO_WAIT=4242'));
      expect(script, contains('mv "\$BUNDLE" "\$BACKUP"'));
      expect(script, contains('mv "\$STAGED" "\$BUNDLE"'));
      expect(script, contains('xattr -dr com.apple.quarantine'));
      expect(script, contains('open "\$BUNDLE"'));
      expect(script, contains('已恢复旧版'));
      expect(script, contains('FAILED_FILE='));
      expect(script, contains('update-0.1.89.failed'));
    });

    test('sh -n 语法校验通过', () async {
      final tmp = await Directory.systemTemp.createTemp('macos-upd-sh-');
      try {
        final f = File('${tmp.path}/updater.sh');
        await f.writeAsString(script);
        final result = await Process.run('sh', ['-n', f.path]);
        expect(result.exitCode, 0, reason: '${result.stderr}');
      } finally {
        await tmp.delete(recursive: true);
      }
    });
  });

  group('applyUpdate（假进程执行器）', () {
    late Directory tmpDir;
    late Directory appsDir;
    late File dmgFile;
    late List<List<String>> commands;
    late _FakeMacosUpdateRunner runner;
    var beforeExitCalls = 0;
    var stagedExistedAtBeforeExit = false;

    // 假执行器：hdiutil attach 在挂载点造 .app，ditto 真复制，
    // xattr/detach 直接成功。attachFail 时挂载失败。
    MacosProcessRunner fakeRunner({
      bool attachFail = false,
      bool withApp = true,
      bool completeApp = true,
    }) {
      return (exe, args) async {
        commands.add([exe, ...args]);
        if (exe == 'hdiutil' && args.first == 'attach') {
          if (attachFail) {
            return ProcessResult(0, 1, '', 'hdiutil: attach failed');
          }
          final mount = args[args.indexOf('-mountpoint') + 1];
          if (withApp) {
            final app = Directory('$mount/哲学系.app');
            await Directory('${app.path}/Contents/MacOS')
                .create(recursive: true);
            if (completeApp) {
              await File('${app.path}/Contents/Info.plist')
                  .writeAsString('<plist/>');
            }
          }
          return ProcessResult(0, 0, '', '');
        }
        if (exe == 'ditto') {
          final src = Directory(args[0]);
          final dst = Directory(args[1]);
          await Directory('${dst.path}/Contents/MacOS')
              .create(recursive: true);
          final plist = File('${src.path}/Contents/Info.plist');
          if (await plist.exists()) {
            await plist.copy('${dst.path}/Contents/Info.plist');
          }
          return ProcessResult(0, 0, '', '');
        }
        return ProcessResult(0, 0, '', '');
      };
    }

    MacosSelfUpdater updater(MacosProcessRunner processRunner) {
      return MacosSelfUpdater(
        downloadDir: () async => Directory('${tmpDir.path}/updates'),
        processRunner: processRunner,
        runner: runner,
        isMacOS: true,
        currentPid: () => 4242,
        executablePath: () => '${appsDir.path}/哲学系.app/Contents/MacOS/哲学系',
        beforeExit: () async {
          beforeExitCalls++;
          stagedExistedAtBeforeExit = await Directory(
            '${tmpDir.path}/updates/staging-0.1.89/哲学系.app',
          ).exists();
        },
      );
    }

    setUp(() async {
      tmpDir = await Directory.systemTemp.createTemp('macos-upd-089-');
      appsDir = Directory('${tmpDir.path}/Applications');
      await Directory('${appsDir.path}/哲学系.app/Contents/MacOS')
          .create(recursive: true);
      dmgFile = File('${tmpDir.path}/zhexuexi-macos-0.1.89-arm64.dmg');
      await dmgFile.writeAsBytes(_dmgBytes);
      commands = [];
      runner = _FakeMacosUpdateRunner();
      beforeExitCalls = 0;
      stagedExistedAtBeforeExit = false;
    });

    tearDown(() async {
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    });

    test('成功：staging 校验后才停核心，脚本写好并调起', () async {
      await updater(fakeRunner()).applyUpdate(
        dmgFile: dmgFile,
        version: '0.1.89',
      );
      expect(beforeExitCalls, 1);
      expect(stagedExistedAtBeforeExit, isTrue);
      expect(runner.launchedScript, endsWith('updater-0.1.89.sh'));
      final script =
          await File(runner.launchedScript!).readAsString();
      expect(script, contains('${appsDir.path}/哲学系.app'));
      expect(script, contains('backup-0.1.89'));
      // 挂载→复制→清隔离→卸载都发生了。
      final flat = commands.map((c) => c.join(' ')).join('\n');
      expect(flat, contains('hdiutil attach'));
      expect(flat, contains('ditto'));
      expect(flat, contains('xattr -dr com.apple.quarantine'));
      expect(flat, contains('hdiutil detach'));
    });

    test('DMG 挂载失败：分型报错、不停核心、staging 清掉', () async {
      await expectLater(
        updater(fakeRunner(attachFail: true))
            .applyUpdate(dmgFile: dmgFile, version: '0.1.89'),
        throwsA(isA<UpdateException>()
            .having((e) => e.message, 'message', contains('打开安装包失败'))),
      );
      expect(beforeExitCalls, 0);
      expect(runner.launchedScript, isNull);
      expect(
        await Directory('${tmpDir.path}/updates/staging-0.1.89').exists(),
        isFalse,
      );
    });

    test('包内无 .app：分型报错、不停核心', () async {
      await expectLater(
        updater(fakeRunner(withApp: false))
            .applyUpdate(dmgFile: dmgFile, version: '0.1.89'),
        throwsA(isA<UpdateException>()
            .having((e) => e.message, 'message', contains('没有找到应用'))),
      );
      expect(beforeExitCalls, 0);
    });

    test('包结构不完整（缺 Info.plist）：分型报错、不停核心', () async {
      await expectLater(
        updater(fakeRunner(completeApp: false))
            .applyUpdate(dmgFile: dmgFile, version: '0.1.89'),
        throwsA(isA<UpdateException>()
            .having((e) => e.message, 'message', contains('结构不完整'))),
      );
      expect(beforeExitCalls, 0);
    });

    test('DMG 文件没了：分型报错', () async {
      await dmgFile.delete();
      await expectLater(
        updater(fakeRunner()).applyUpdate(dmgFile: dmgFile, version: '0.1.89'),
        throwsA(isA<UpdateException>()
            .having((e) => e.message, 'message', contains('安装包找不到了'))),
      );
      expect(beforeExitCalls, 0);
    });

    test('非 .app 运行位置：分型报错、不停核心', () async {
      final u = MacosSelfUpdater(
        downloadDir: () async => Directory('${tmpDir.path}/updates'),
        processRunner: fakeRunner(),
        runner: runner,
        isMacOS: true,
        executablePath: () => '/usr/local/bin/zhexuexi',
        beforeExit: () async => beforeExitCalls++,
      );
      await expectLater(
        u.applyUpdate(dmgFile: dmgFile, version: '0.1.89'),
        throwsA(isA<UpdateException>()
            .having((e) => e.message, 'message', contains('不是应用包'))),
      );
      expect(beforeExitCalls, 0);
    });
  });

  group('AppUpdater DMG 下载与安装分发', () {
    late HttpServer server;
    late Directory tmpDir;

    setUp(() async {
      tmpDir = await Directory.systemTemp.createTemp('app-update-mac89-');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        request.response.add(_dmgBytes);
        await request.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    });

    UpdateReleaseInfo dmgInfo({String? sha256}) => UpdateReleaseInfo(
          version: '0.1.89',
          downloadUrl:
              'http://127.0.0.1:${server.port}/zhexuexi-macos-0.1.89-arm64.dmg',
          sha256: sha256,
          sourceName: 'GitHub',
        );

    test('校验对上 → 存为 .dmg 名，sha256Verified 为真', () async {
      final updater = AppUpdater(
        sources: const [],
        currentVersionReader: () async => '0.1.88',
        downloadDir: () async => tmpDir,
      );
      final downloaded = await updater.download(dmgInfo(sha256: _dmgSha256));
      expect(downloaded.sha256Verified, isTrue);
      expect(downloaded.file.path, endsWith('zhexuexi-macos-0.1.89-arm64.dmg'));
    });

    test('校验对不上 → 抛 checksum，文件已删，不安装', () async {
      final updater = AppUpdater(
        sources: const [],
        currentVersionReader: () async => '0.1.88',
        downloadDir: () async => tmpDir,
      );
      await expectLater(
        updater.download(dmgInfo(sha256: '0' * 64)),
        throwsA(isA<UpdateException>()
            .having((e) => e.kind, 'kind', UpdateFailureKind.checksum)),
      );
      expect(await tmpDir.list().toList(), isEmpty);
    });

    test('install .dmg 分发到 macOS 自更新', () async {
      final fake = _FakeMacosSelfUpdater();
      final updater = AppUpdater(
        sources: const [],
        currentVersionReader: () async => '0.1.88',
        downloadDir: () async => tmpDir,
        macosSelfUpdater: fake,
      );
      final file = File('${tmpDir.path}/zhexuexi-macos-0.1.89-arm64.dmg');
      await file.writeAsBytes(_dmgBytes);
      await updater.install(
        DownloadedApk(file: file, sha256Verified: true, version: '0.1.89'),
      );
      expect(fake.appliedVersion, '0.1.89');
      expect(fake.appliedDmgPath, file.path);
    });

    test('没接 macOS 自更新时 install .dmg 报不支持', () async {
      final updater = AppUpdater(
        sources: const [],
        currentVersionReader: () async => '0.1.88',
        downloadDir: () async => tmpDir,
      );
      final file = File('${tmpDir.path}/x.dmg');
      await file.writeAsBytes(_dmgBytes);
      await expectLater(
        updater.install(
          DownloadedApk(file: file, sha256Verified: true, version: '0.1.89'),
        ),
        throwsA(isA<UpdateException>()
            .having((e) => e.kind, 'kind', UpdateFailureKind.unsupported)),
      );
    });
  });
}

class _FakeMacosUpdateRunner implements MacosUpdateRunner {
  String? launchedScript;

  @override
  Future<void> launchUpdaterAndExit(
    String scriptPath, {
    required File logFile,
    Duration logWaitTimeout = const Duration(seconds: 5),
  }) async {
    launchedScript = scriptPath;
  }
}

class _FakeMacosSelfUpdater extends MacosSelfUpdater {
  _FakeMacosSelfUpdater() : super(isMacOS: true);

  String? appliedDmgPath;
  String? appliedVersion;

  @override
  Future<void> applyUpdate({
    required File dmgFile,
    required String version,
  }) async {
    appliedDmgPath = dmgFile.path;
    appliedVersion = version;
  }
}
