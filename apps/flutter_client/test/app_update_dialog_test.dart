// 更新弹窗“已下载入口”的 widget 测试（单独成文件）。
//
// 必须单独放：flutter_test 的 TestWidgetsFlutterBinding 一旦启用，
// 同文件里所有真实 HttpClient 请求都会被 mock 成 400——回环下载
// 测试在 app_update_test.dart 里，必须和 widget 测试分文件。
//
// 注意：testWidgets 里真实异步 I/O（建临时目录、写文件）必须包在
// tester.runAsync 里，不然假异步区会把它吞掉、永远等不到完成。
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zhexuexi_client/features/update/app_update_dialog.dart';
import 'package:zhexuexi_client/services/app_update/app_updater.dart';
import 'package:zhexuexi_client/services/app_update/external_link_opener.dart';
import 'package:zhexuexi_client/services/app_update/update_source.dart';
import 'package:zhexuexi_client/services/app_update/windows_self_update.dart';

/// 记数的 fake 安装器：只记调了几次、最后一次传的文件路径，不调系统安装。
class _FakeInstaller implements AppInstaller {
  int calls = 0;
  String? lastPath;

  @override
  Future<void> installApk(File apk) async {
    calls++;
    lastPath = apk.path;
  }
}

/// 记数的 fake 外部链接开启器：只记调了几次、最后一次传的 URL，
/// 不真开浏览器；[error] 非空时抛错（测打不开的分支）。
class _FakeLinkOpener implements ExternalLinkOpener {
  int calls = 0;
  String? lastUrl;
  UpdateException? error;

  @override
  Future<void> open(String url) async {
    calls++;
    lastUrl = url;
    if (error != null) throw error!;
  }
}

/// 记数的 fake Windows 自更新：只记调了几次，不解压、不写脚本、
/// 不退出应用（弹窗测试用）。
class _RecordingWindowsSelfUpdater extends WindowsSelfUpdater {
  _RecordingWindowsSelfUpdater() : super(isWindows: true);

  int calls = 0;

  @override
  Future<void> applyUpdate({
    required File zipFile,
    required String version,
  }) async {
    calls++;
  }
}

/// 记数的 fake 更新器（弹窗测试用）：download 直接回预先给好的
/// [downloadResult]，不发请求、不写文件；[cancelled] 为真时等取消
/// 令牌触发再抛 cancelled（测“取消下载”回提示相）。install 走真的
/// AppUpdater.install（zip 进 fake 自更新，APK 进 fake 安装器）。
class _FakeAppUpdater extends AppUpdater {
  _FakeAppUpdater({
    this.downloadResult,
    this.cancelled = false,
    super.windowsSelfUpdater,
  }) : super(
          sources: const [],
          currentVersionReader: () async => '1.0.0',
        );

  final DownloadedApk? downloadResult;
  final bool cancelled;

  @override
  Future<DownloadedApk> download(
    UpdateReleaseInfo info, {
    void Function(double progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    if (cancelled) {
      await cancelToken?.whenCancel;
      throw const UpdateException.cancelled('已取消下载，安装包已删除。');
    }
    return downloadResult!;
  }
}

void main() {
  group('更新弹窗：已下载入口（0.1.17）', () {
    testWidgets('已下载时直接显示安装入口，点安装调起安装、不下载',
        (tester) async {
      final installer = _FakeInstaller();
      late Directory tmpDir;
      late File file;
      await tester.runAsync(() async {
        tmpDir =
            await Directory.systemTemp.createTemp('app-update-dialog-test-');
        file = File('${tmpDir.path}/app-arm64-v8a-release.apk');
        await file.writeAsBytes([1, 2, 3, 4]);
      });
      addTearDown(
        () => tester.runAsync(() async {
          if (await tmpDir.exists()) {
            await tmpDir.delete(recursive: true);
          }
        }),
      );
      final apk = DownloadedApk(file: file, sha256Verified: true);
      final updater = AppUpdater(
        sources: const [],
        installer: installer,
        currentVersionReader: () async => '1.0.0',
      );
      const info = UpdateReleaseInfo(
        version: '1.2.3',
        downloadUrl: 'https://example.com/app.apk',
        sourceName: 'GitHub',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              return TextButton(
                onPressed: () => showAppUpdateDialog(
                  context: context,
                  updater: updater,
                  info: info,
                  alreadyDownloaded: apk,
                ),
                child: const Text('打开更新弹窗'),
              );
            },
          ),
        ),
      );
      await tester.tap(find.text('打开更新弹窗'));
      // 定长 pump：350ms 入场动画跑完即可；不用 pumpAndSettle
      //（它在 showGeneralDialog 下可能一直等不到 settle）。
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.textContaining('已下载 v1.2.3'), findsOneWidget);
      expect(find.text('重新下载'), findsOneWidget);
      await tester.tap(find.text('安装'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(installer.calls, 1);
      expect(installer.lastPath, file.path);
    });
  });

  group('更新弹窗：Windows 分支（0.1.22）', () {
    const windowsInfo = UpdateReleaseInfo(
      version: '1.2.3',
      downloadUrl: 'https://example.com/windows-1.2.3.zip',
      openExternally: true,
      releaseNotes: '新版说明',
      sourceName: 'GitHub',
    );

    Future<void> pumpWindowsDialog(
      WidgetTester tester,
      _FakeLinkOpener opener, {
      _FakeInstaller? installer,
    }) async {
      final effectiveInstaller = installer ?? _FakeInstaller();
      final updater = AppUpdater(
        sources: const [],
        installer: effectiveInstaller,
        currentVersionReader: () async => '1.0.0',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              return TextButton(
                onPressed: () => showAppUpdateDialog(
                  context: context,
                  updater: updater,
                  info: windowsInfo,
                  linkOpener: opener,
                ),
                child: const Text('打开更新弹窗'),
              );
            },
          ),
        ),
      );
      await tester.tap(find.text('打开更新弹窗'));
      await tester.pump(const Duration(milliseconds: 500));
    }

    testWidgets('点“去下载”开浏览器，不下载、不调安装', (tester) async {
      final opener = _FakeLinkOpener();
      final installer = _FakeInstaller();
      await pumpWindowsDialog(tester, opener, installer: installer);
      expect(find.text('去下载'), findsOneWidget);
      expect(find.text('立即更新'), findsNothing);
      expect(find.textContaining('浏览器'), findsOneWidget);
      await tester.tap(find.text('去下载'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(opener.calls, 1);
      expect(opener.lastUrl, 'https://example.com/windows-1.2.3.zip');
      expect(find.textContaining('已在浏览器打开下载页'), findsOneWidget);
      expect(installer.calls, 0);
    });

    testWidgets('打不开浏览器时报错里带上下载地址，点重试再开一次',
        (tester) async {
      final opener = _FakeLinkOpener()
        ..error = const UpdateException.install(
          '打不开浏览器，请手动打开：https://example.com/windows-1.2.3.zip',
        );
      await pumpWindowsDialog(tester, opener);
      await tester.tap(find.text('去下载'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(opener.calls, 1);
      expect(
        find.textContaining('https://example.com/windows-1.2.3.zip'),
        findsOneWidget,
      );
      expect(find.text('重试'), findsOneWidget);
      await tester.tap(find.text('重试'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(opener.calls, 2);
      expect(opener.lastUrl, 'https://example.com/windows-1.2.3.zip');
    });
  });

  group('更新弹窗：Windows 应用内更新（0.1.26）', () {
    const windowsZipInfo = UpdateReleaseInfo(
      version: '1.2.3',
      downloadUrl: 'https://example.com/windows-1.2.3.zip',
      releaseNotes: '新版说明',
      sourceName: 'GitHub',
    );

    Future<File> makeZipFile(WidgetTester tester) async {
      late Directory tmpDir;
      late File file;
      await tester.runAsync(() async {
        tmpDir =
            await Directory.systemTemp.createTemp('app-update-dialog-win-');
        file = File('${tmpDir.path}/windows-1.2.3.zip');
        await file.writeAsBytes([1, 2, 3, 4]);
      });
      addTearDown(
        () => tester.runAsync(() async {
          if (await tmpDir.exists()) {
            await tmpDir.delete(recursive: true);
          }
        }),
      );
      return file;
    }

    Future<void> pumpWindowsZipDialog(
      WidgetTester tester,
      AppUpdater updater, {
      DownloadedApk? alreadyDownloaded,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              return TextButton(
                onPressed: () => showAppUpdateDialog(
                  context: context,
                  updater: updater,
                  info: windowsZipInfo,
                  alreadyDownloaded: alreadyDownloaded,
                ),
                child: const Text('打开更新弹窗'),
              );
            },
          ),
        ),
      );
      await tester.tap(find.text('打开更新弹窗'));
      await tester.pump(const Duration(milliseconds: 500));
    }

    testWidgets('点“立即更新”下载后直接走自更新，不弹浏览器', (tester) async {
      final zip = await makeZipFile(tester);
      final selfUpdater = _RecordingWindowsSelfUpdater();
      final updater = _FakeAppUpdater(
        downloadResult:
            DownloadedApk(file: zip, sha256Verified: true, version: '1.2.3'),
        windowsSelfUpdater: selfUpdater,
      );
      await pumpWindowsZipDialog(tester, updater);
      expect(find.text('立即更新'), findsOneWidget);
      expect(find.text('去下载'), findsNothing);
      expect(find.textContaining('下载完自动替换并重启'), findsOneWidget);
      await tester.tap(find.text('立即更新'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(selfUpdater.calls, 1);
      expect(find.textContaining('已拉起更新程序'), findsOneWidget);
    });

    testWidgets('无校验值时先提示，确认按钮是“仍要更新”', (tester) async {
      final zip = await makeZipFile(tester);
      final selfUpdater = _RecordingWindowsSelfUpdater();
      final updater = _FakeAppUpdater(
        downloadResult: DownloadedApk(
          file: zip,
          sha256Verified: false,
          version: '1.2.3',
        ),
        windowsSelfUpdater: selfUpdater,
      );
      await pumpWindowsZipDialog(tester, updater);
      await tester.tap(find.text('立即更新'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.textContaining('没有提供校验值'), findsOneWidget);
      expect(find.text('仍要更新'), findsOneWidget);
      expect(find.text('仍要安装'), findsNothing);
      await tester.tap(find.text('仍要更新'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(selfUpdater.calls, 1);
    });

    testWidgets('下载中点“取消下载”回提示相，提示里有已取消', (tester) async {
      final selfUpdater = _RecordingWindowsSelfUpdater();
      final updater = _FakeAppUpdater(
        cancelled: true,
        windowsSelfUpdater: selfUpdater,
      );
      await pumpWindowsZipDialog(tester, updater);
      await tester.tap(find.text('立即更新'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('取消下载'), findsOneWidget);
      await tester.tap(find.text('取消下载'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('立即更新'), findsOneWidget);
      expect(find.textContaining('已取消下载'), findsOneWidget);
      expect(selfUpdater.calls, 0);
    });

    testWidgets('已下载时按钮是“更新并重启”，点它直接走自更新',
        (tester) async {
      final zip = await makeZipFile(tester);
      final selfUpdater = _RecordingWindowsSelfUpdater();
      final updater = _FakeAppUpdater(
        windowsSelfUpdater: selfUpdater,
      );
      await pumpWindowsZipDialog(
        tester,
        updater,
        alreadyDownloaded:
            DownloadedApk(file: zip, sha256Verified: true, version: '1.2.3'),
      );
      expect(find.textContaining('已下载 v1.2.3'), findsOneWidget);
      expect(find.text('更新并重启'), findsOneWidget);
      expect(find.text('安装'), findsNothing);
      await tester.tap(find.text('更新并重启'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(selfUpdater.calls, 1);
      expect(find.textContaining('已拉起更新程序'), findsOneWidget);
    });
  });
}
