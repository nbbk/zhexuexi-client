// 应用内更新（三通道：GitHub＋阿里云 OSS＋自托管，0.1.37）的单元测试。
// 不碰真网络：GitHub 用拦截器 fake Dio，下载用本机回环 HttpServer。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zhexuexi_client/services/app_update/app_update_provider.dart';
import 'package:zhexuexi_client/services/app_update/app_updater.dart';
import 'package:zhexuexi_client/services/app_update/github_update_source.dart';
import 'package:zhexuexi_client/services/app_update/pending_update_store.dart';
import 'package:zhexuexi_client/services/app_update/self_hosted_update_source.dart';
import 'package:zhexuexi_client/services/app_update/semver.dart';
import 'package:zhexuexi_client/services/app_update/update_http.dart';
import 'package:zhexuexi_client/services/app_update/update_source.dart';
import 'package:zhexuexi_client/services/app_update/windows_self_update.dart';

/// APK 测试字节（内容固定，SHA-256 用系统 sha256sum 算好写死，
/// 不用被测的库自证）：
/// `printf 'zhexuexi-update-test-apk' | sha256sum` =
/// 3642405d4aaa43c829c74f5269b48bf6249fee7d950d4e064881a3717082a582
final _apkBytes = utf8.encode('zhexuexi-update-test-apk');
const _apkSha256 =
    '3642405d4aaa43c829c74f5269b48bf6249fee7d950d4e064881a3717082a582';

class _StubSource implements UpdateSource {
  _StubSource({this.name = 'Stub', this.info, this.error});

  @override
  final String name;
  final UpdateReleaseInfo? info;
  final UpdateException? error;
  int calls = 0;

  @override
  Future<UpdateReleaseInfo> checkLatest() async {
    calls++;
    if (error != null) throw error!;
    return info!;
  }
}

Dio _fakeGitHubDio({
  required Map<String, dynamic> releaseJson,
  String? sha256Text,
  int statusCode = 200,
  DioExceptionType? failWith,
}) {
  final dio = Dio();
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        if (failWith != null) {
          handler.reject(
            DioException(requestOptions: options, type: failWith),
          );
          return;
        }
        if (options.path.contains('releases/latest')) {
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: statusCode,
              data: releaseJson,
            ),
          );
        } else if (sha256Text != null) {
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: sha256Text,
            ),
          );
        } else {
          handler.resolve(
            Response(requestOptions: options, statusCode: 404, data: ''),
          );
        }
      },
    ),
  );
  return dio;
}

Map<String, dynamic> _releaseJson({
  String tag = 'v1.2.3',
  String body = '新版说明',
  bool withApk = true,
  bool withSha256 = true,
}) {
  final assets = <Map<String, dynamic>>[];
  if (withApk) {
    assets.add({
      'name': 'app-arm64-v8a-release.apk',
      'browser_download_url':
          'https://github.com/nbbk/zhexuexi-client/releases/download/v1.2.3/app-arm64-v8a-release.apk',
    });
  }
  if (withSha256) {
    assets.add({
      'name': 'app-arm64-v8a-release.apk.sha256',
      'browser_download_url':
          'https://github.com/nbbk/zhexuexi-client/releases/download/v1.2.3/app-arm64-v8a-release.apk.sha256',
    });
  }
  return {'tag_name': tag, 'body': body, 'assets': assets};
}

/// Windows 分支用的 Release JSON：带 zhexuexi-windows zip 资产（可关掉、
/// 可改名测兜底），APK 默认也带上（Windows 解析不该理它）。
/// [withZipSha256] 为真时再加 `<zip 名>.sha256` 资产（发版时挂的
/// zip 校验值，0.1.26 起 Windows 查版会拉它）。
/// [legacyZip] 为真时只放旧名 `windows-1.2.3.zip`（0.1.27 过渡，
/// 0.1.26 靠它升级）；[withLegacyZip] 为真时新旧名都放（0.1.27
/// 双份资产，测新名优先）；[oldNameZip] 为真时再放一个
/// `zhexuexi-1.2.3.zip`（0.1.27–0.1.28 的过渡名，测第三档兜底）。
Map<String, dynamic> _releaseJsonWindows({
  String tag = 'v1.2.3',
  String body = '新版说明',
  bool withZip = true,
  bool exactZipName = true,
  bool withApk = true,
  bool withZipSha256 = true,
  bool legacyZip = false,
  bool withLegacyZip = false,
  bool oldNameZip = false,
}) {
  final assets = <Map<String, dynamic>>[];
  if (withApk) {
    assets.add({
      'name': 'app-arm64-v8a-release.apk',
      'browser_download_url':
          'https://github.com/nbbk/zhexuexi-client/releases/download/v1.2.3/app-arm64-v8a-release.apk',
    });
  }
  String? zipName;
  if (withZip) {
    zipName = exactZipName
        ? (legacyZip ? 'windows-1.2.3.zip' : 'zhexuexi-windows-1.2.3.zip')
        : (legacyZip
              ? 'windows-1.2.3-rc.zip'
              : 'zhexuexi-windows-1.2.3-rc.zip');
    assets.add({
      'name': zipName,
      'browser_download_url':
          'https://github.com/nbbk/zhexuexi-client/releases/download/v1.2.3/$zipName',
    });
  }
  if (withZipSha256 && zipName != null) {
    assets.add({
      'name': '$zipName.sha256',
      'browser_download_url':
          'https://github.com/nbbk/zhexuexi-client/releases/download/v1.2.3/$zipName.sha256',
    });
  }
  if (oldNameZip) {
    const oldName = 'zhexuexi-1.2.3.zip';
    assets.add({
      'name': oldName,
      'browser_download_url':
          'https://github.com/nbbk/zhexuexi-client/releases/download/v1.2.3/$oldName',
    });
    if (withZipSha256) {
      assets.add({
        'name': '$oldName.sha256',
        'browser_download_url':
            'https://github.com/nbbk/zhexuexi-client/releases/download/v1.2.3/$oldName.sha256',
      });
    }
  }
  if (withLegacyZip) {
    assets.add({
      'name': 'windows-1.2.3.zip',
      'browser_download_url':
          'https://github.com/nbbk/zhexuexi-client/releases/download/v1.2.3/windows-1.2.3.zip',
    });
    assets.add({
      'name': 'windows-1.2.3.zip.sha256',
      'browser_download_url':
          'https://github.com/nbbk/zhexuexi-client/releases/download/v1.2.3/windows-1.2.3.zip.sha256',
    });
  }
  return {'tag_name': tag, 'body': body, 'assets': assets};
}

/// 记数的 fake Dio：onRequest 里数一次，按 [failWith] 拒绝或按
/// [resolveData] 回包。用来断言一次请求走了代理 Dio 还是直连 Dio。
/// [failStatusCode] 非空时拒绝带上该状态码的 Response（407/404 等）。
class _CountingDio {
  _CountingDio({
    this.failWith,
    this.failStatusCode,
    this.resolveData,
  }) {
    dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          calls++;
          if (failWith != null) {
            handler.reject(
              DioException(
                requestOptions: options,
                type: failWith!,
                response: failStatusCode == null
                    ? null
                    : Response(
                        requestOptions: options,
                        statusCode: failStatusCode,
                      ),
              ),
            );
            return;
          }
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: resolveData,
            ),
          );
        },
      ),
    );
  }

  final DioExceptionType? failWith;
  final int? failStatusCode;
  final Object? resolveData;
  late final Dio dio;
  int calls = 0;
}

/// 最小 HTTP 转发代理（只给真代理端到端测试用）：收绝对形式
/// 的请求行，原样转发给目标地址再把响应搬回来；只支持 HTTP，
/// 不做 CONNECT 隧道。收到请求就数一次。
class _ForwardProxy {
  late HttpServer server;
  int requests = 0;

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      requests++;
      final target = request.requestedUri;
      final client = HttpClient();
      try {
        final fwd = await client.getUrl(target);
        final resp = await fwd.close();
        request.response.statusCode = resp.statusCode;
        request.response.headers.contentType = ContentType.text;
        await request.response.addStream(resp);
      } catch (_) {
        request.response.statusCode = 502;
      } finally {
        client.close();
        await request.response.close();
      }
    });
  }

  int get port => server.port;

  Future<void> stop() => server.close(force: true);
}

/// 内存版待安装记录存储（待安装测试用；不碰 SharedPreferences）。
class _MemoryPendingUpdateStore implements PendingUpdateStore {
  PendingUpdate? record;
  final Set<String> _reminded = {};

  @override
  Future<void> save(PendingUpdate value) async => record = value;

  @override
  Future<PendingUpdate?> read() async => record;

  @override
  Future<void> clear() async => record = null;

  @override
  Future<bool> remindedToday(String version) async =>
      _reminded.contains(version);

  @override
  Future<void> markRemindedToday(String version) async {
    _reminded.add(version);
  }
}

/// Windows zip 测试字节（内容固定，SHA-256 用系统 sha256sum 算好写死，
/// 不用被测的库自证）：
/// `printf 'fake-windows-zip-bytes' | sha256sum` =
/// 6b18e1658af73704356c31c833e97253299b19d7600f9cdc8509311a9e96f53a
final _zipBytes = utf8.encode('fake-windows-zip-bytes');
const _zipSha256 =
    '6b18e1658af73704356c31c833e97253299b19d7600f9cdc8509311a9e96f53a';

/// staging 里假 exe 的字节与哈希：
/// `printf 'fake-windows-exe' | sha256sum` =
/// abdaa64b55aca8564db11ede45828000c4d0e954877290eadb80855da7862cd1
final _exeBytes = utf8.encode('fake-windows-exe');
const _exeSha256 =
    'abdaa64b55aca8564db11ede45828000c4d0e954877290eadb80855da7862cd1';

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

/// 记数的 fake 解压器：按 [filesToWrite] 把文件写进 staging，
/// 不真解压；[error] 非空时抛错。
class _FakeZipExtractor implements ZipExtractor {
  _FakeZipExtractor({this.filesToWrite, this.error});

  final Map<String, List<int>>? filesToWrite;
  final UpdateException? error;
  int calls = 0;
  String? lastZipPath;
  String? lastTargetPath;

  @override
  Future<void> extract(File zipFile, Directory targetDir) async {
    calls++;
    lastZipPath = zipFile.path;
    lastTargetPath = targetDir.path;
    if (error != null) throw error!;
    final files = filesToWrite ?? _fullStagingFiles();
    for (final entry in files.entries) {
      final file = File('${targetDir.path}/${entry.key}');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(entry.value);
    }
  }
}

/// 齐全的 staging 文件：exe＋dll＋data/flutter_assets＋包内 exe 哈希
///（哈希文件按 CI 的写法：大写 hex＋换行）。
Map<String, List<int>> _fullStagingFiles() => {
      '哲学系.exe': _exeBytes,
      'flutter_windows.dll': utf8.encode('fake-dll'),
      'data/flutter_assets/AssetManifest.json': utf8.encode('{}'),
      '哲学系.exe.sha256': utf8.encode('${_exeSha256.toUpperCase()}\n'),
    };

/// 记数的 fake 更新脚本调起器：只记调了几次、最后一次传的脚本路径
/// 与日志文件，不真起 powershell、不退出应用。
class _FakeWindowsUpdateRunner implements WindowsUpdateRunner {
  int calls = 0;
  String? lastScriptPath;
  File? lastLogFile;

  @override
  Future<void> launchUpdaterAndExit(
    String scriptPath, {
    required File logFile,
    Duration logWaitTimeout = const Duration(seconds: 5),
  }) async {
    calls++;
    lastScriptPath = scriptPath;
    lastLogFile = logFile;
  }
}

/// 记数的 fake Windows 自更新：只记调了几次、最后一次传的 zip 与版本，
/// 不解压、不写脚本、不退出应用（AppUpdater.install 分支测试用）。
class _RecordingWindowsSelfUpdater extends WindowsSelfUpdater {
  _RecordingWindowsSelfUpdater() : super(isWindows: true);

  int calls = 0;
  File? lastZip;
  String? lastVersion;

  @override
  Future<void> applyUpdate({
    required File zipFile,
    required String version,
  }) async {
    calls++;
    lastZip = zipFile;
    lastVersion = version;
  }
}

void main() {
  group('版本号比对（semver 口径）', () {
    test('相等：同版 / 缺段补 0 / v 前缀 / +build 忽略', () {
      expect(compareSemver('1.0.0', '1.0.0'), 0);
      expect(compareSemver('1.0', '1.0.0'), 0);
      expect(compareSemver('v1.2.3', '1.2.3'), 0);
      expect(compareSemver('1.0.0+2', '1.0.0'), 0);
      expect(compareSemver('1.0.0+2', '1.0.0+5'), 0);
    });

    test('更新：大版本 / 小版本 / 补丁 / 1.10 > 1.9（不是字典序）', () {
      expect(compareSemver('1.0.1', '1.0.0'), greaterThan(0));
      expect(compareSemver('1.2.0', '1.1.9'), greaterThan(0));
      expect(compareSemver('2.0.0', '1.9.9'), greaterThan(0));
      expect(compareSemver('1.10.0', '1.9.0'), greaterThan(0));
    });

    test('更旧：反向比对为负', () {
      expect(compareSemver('1.0.0', '1.0.1'), lessThan(0));
      expect(compareSemver('0.9.9', '1.0.0'), lessThan(0));
    });

    test('预发布：alpha < alpha.1 < alpha.beta < beta < beta.2 < beta.11 < rc.1 < 正式版', () {
      const ordered = [
        '1.0.0-alpha',
        '1.0.0-alpha.1',
        '1.0.0-alpha.beta',
        '1.0.0-beta',
        '1.0.0-beta.2',
        '1.0.0-beta.11',
        '1.0.0-rc.1',
        '1.0.0',
      ];
      for (var i = 0; i < ordered.length - 1; i++) {
        expect(
          compareSemver(ordered[i], ordered[i + 1]),
          lessThan(0),
          reason: '${ordered[i]} 应小于 ${ordered[i + 1]}',
        );
      }
    });
  });

  group('GitHub Release JSON 解析', () {
    test('取 arm64 APK 与 .sha256 资产地址，tag 去 v 前缀', () {
      final info = GitHubUpdateSource.parseReleaseJson(_releaseJson());
      expect(info, isNotNull);
      expect(info!.version, '1.2.3');
      expect(info.downloadUrl, contains('app-arm64-v8a-release.apk'));
      expect(info.sha256Url, contains('.sha256'));
      expect(info.sha256, isNull); // 文本还没拉，校验值先是 null
      expect(info.releaseNotes, '新版说明');
      expect(info.sourceName, 'GitHub');
    });

    test('没有 arm64 APK 资产时返回 null', () {
      expect(
        GitHubUpdateSource.parseReleaseJson(_releaseJson(withApk: false)),
        isNull,
      );
    });

    test('没有 .sha256 资产时 sha256Url 为 null（下载后走“无校验值”分支）', () {
      final info =
          GitHubUpdateSource.parseReleaseJson(_releaseJson(withSha256: false));
      expect(info, isNotNull);
      expect(info!.sha256Url, isNull);
    });

    test('.sha256 文本解析：单行 / 两列取第一列 / 脏值返回 null', () {
      expect(GitHubUpdateSource.parseSha256Text('$_apkSha256\n'), _apkSha256);
      expect(
        GitHubUpdateSource.parseSha256Text(
          '$_apkSha256  app-arm64-v8a-release.apk\n',
        ),
        _apkSha256,
      );
      expect(
        GitHubUpdateSource.parseSha256Text(_apkSha256.toUpperCase()),
        _apkSha256,
      );
      expect(GitHubUpdateSource.parseSha256Text('不是哈希'), isNull);
      expect(GitHubUpdateSource.parseSha256Text(''), isNull);
    });
  });

  group('GitHub 通道查版（fake Dio，不碰真网）', () {
    test('拉到 Release＋.sha256 文本时 sha256 填好', () async {
      final source = GitHubUpdateSource(
        dio: _fakeGitHubDio(
          releaseJson: _releaseJson(),
          sha256Text: '$_apkSha256\n',
        ),
      );
      final info = await source.checkLatest();
      expect(info.version, '1.2.3');
      expect(info.sha256, _apkSha256);
    });

    test('.sha256 拉不到时 sha256 保持 null，不阻断查版', () async {
      final source = GitHubUpdateSource(
        dio: _fakeGitHubDio(releaseJson: _releaseJson()),
      );
      final info = await source.checkLatest();
      expect(info.version, '1.2.3');
      expect(info.sha256, isNull);
    });

    test('404 时报 notFound（GitHub 上还没有 Release）', () async {
      final source = GitHubUpdateSource(
        dio: _fakeGitHubDio(releaseJson: {}, statusCode: 404),
      );
      await expectLater(
        source.checkLatest(),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.kind,
            'kind',
            UpdateFailureKind.notFound,
          ),
        ),
      );
    });

    test('断网时报 network', () async {
      final source = GitHubUpdateSource(
        dio: _fakeGitHubDio(
          releaseJson: {},
          failWith: DioExceptionType.connectionError,
        ),
      );
      await expectLater(
        source.checkLatest(),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.kind,
            'kind',
            UpdateFailureKind.network,
          ),
        ),
      );
    });
  });

  group('自托管通道（0.1.37 已接线）', () {
    Dio fakeDio(Map<String, dynamic> json, {int statusCode = 200}) {
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: statusCode,
                data: json,
              ),
            );
          },
        ),
      );
      return dio;
    }

    test('没配地址报“尚未启用”，不崩、不发请求', () async {
      final source = SelfHostedUpdateSource(baseUrl: '', versionPath: '');
      await expectLater(
        source.checkLatest(),
        throwsA(
          isA<UpdateException>()
              .having((e) => e.kind, 'kind', UpdateFailureKind.notEnabled)
              .having((e) => e.message, 'message', contains('尚未启用')),
        ),
      );
    });

    test('配了地址：拉 version.json 拿到新版（旧契约四字段原样可用）', () async {
      final source = SelfHostedUpdateSource(
        baseUrl: 'https://update.example.com',
        versionPath: '/api/v1/client/version',
        dio: fakeDio({
          'version': '1.2.3',
          'download_url': 'https://update.example.com/app.apk',
          'sha256': _apkSha256,
          'release_notes': '新版说明',
        }),
      );
      final info = await source.checkLatest();
      expect(info.version, '1.2.3');
      expect(info.downloadUrl, 'https://update.example.com/app.apk');
      expect(info.sha256, _apkSha256);
      expect(info.releaseNotes, '新版说明');
      expect(info.sourceName, '自托管');
    });

    test('配了地址＋404：报 notFound，不说网络问题', () async {
      final source = SelfHostedUpdateSource(
        baseUrl: 'https://update.example.com',
        versionPath: '/version.json',
        dio: fakeDio({}, statusCode: 404),
      );
      await expectLater(
        source.checkLatest(),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.kind,
            'kind',
            UpdateFailureKind.notFound,
          ),
        ),
      );
    });

    test('Windows 分支：有 windows 对象时取它，没有时回落顶层', () async {
      final withBranch = SelfHostedUpdateSource(
        baseUrl: 'https://update.example.com',
        versionPath: '/version.json',
        windows: true,
        dio: fakeDio({
          'version': '1.2.3',
          'download_url': 'https://update.example.com/app.apk',
          'sha256': _apkSha256,
          'windows': {
            'download_url': 'https://update.example.com/win.zip',
            'sha256': _apkSha256,
          },
        }),
      );
      expect(
        (await withBranch.checkLatest()).downloadUrl,
        'https://update.example.com/win.zip',
      );
      final noBranch = SelfHostedUpdateSource(
        baseUrl: 'https://update.example.com',
        versionPath: '/version.json',
        windows: true,
        dio: fakeDio({
          'version': '1.2.3',
          'download_url': 'https://update.example.com/app.apk',
          'sha256': _apkSha256,
        }),
      );
      expect(
        (await noBranch.checkLatest()).downloadUrl,
        'https://update.example.com/app.apk',
      );
    });
  });

  group('更新器：三通道顺序', () {
    AppUpdater updaterWith({
      required List<UpdateSource> sources,
      String current = '1.0.0',
    }) {
      return AppUpdater(
        sources: sources,
        currentVersionReader: () async => current,
      );
    }

    UpdateReleaseInfo info(String version, {String sourceName = 'Stub'}) =>
        UpdateReleaseInfo(
          version: version,
          downloadUrl: 'https://example.com/app.apk',
          sourceName: sourceName,
        );

    test('主通道有新版 → available，不再试备通道', () async {
      final github = _StubSource(name: 'GitHub', info: info('1.2.3'));
      final selfHosted = _StubSource(
        name: '自托管',
        error: const UpdateException.notEnabled('尚未启用'),
      );
      final result = await updaterWith(
        sources: [github, selfHosted],
      ).checkLatest();
      expect(result.status, AppUpdateCheckStatus.available);
      expect(result.latest!.version, '1.2.3');
      expect(selfHosted.calls, 0);
    });

    test('主通道已是最新 → upToDate，备通道也不试', () async {
      final github = _StubSource(name: 'GitHub', info: info('1.0.0'));
      final selfHosted = _StubSource(name: '自托管', info: info('9.9.9'));
      final result = await updaterWith(
        sources: [github, selfHosted],
      ).checkLatest();
      expect(result.status, AppUpdateCheckStatus.upToDate);
      expect(result.currentVersion, '1.0.0');
      expect(selfHosted.calls, 0);
    });

    test('主通道失败 → 走备通道；备通道也失败时两条原因都带上', () async {
      final github = _StubSource(
        name: 'GitHub',
        error: const UpdateException.notFound('GitHub 上还没有 Release。'),
      );
      final selfHosted = SelfHostedUpdateSource(
        baseUrl: '',
        versionPath: '',
      );
      final result = await updaterWith(
        sources: [github, selfHosted],
      ).checkLatest();
      expect(result.status, AppUpdateCheckStatus.failed);
      expect(result.failures, hasLength(2));
      expect(result.failureMessage, contains('GitHub'));
      expect(result.failureMessage, contains('自托管'));
    });

    test('主通道失败、备通道有新版 → 用备通道的结果', () async {
      final github = _StubSource(
        name: 'GitHub',
        error: const UpdateException.network('网络不通'),
      );
      final selfHosted = _StubSource(
        name: '自托管',
        info: info('1.1.0', sourceName: '自托管'),
      );
      final result = await updaterWith(
        sources: [github, selfHosted],
      ).checkLatest();
      expect(result.status, AppUpdateCheckStatus.available);
      expect(result.latest!.sourceName, '自托管');
    });

    test('三通道：OSS 与 GitHub 都失败 → 走自托管（0.1.37）', () async {
      final oss = _StubSource(
        name: '阿里云 OSS',
        error: const UpdateException.network('网络不通'),
      );
      final github = _StubSource(
        name: 'GitHub',
        error: const UpdateException.notFound('GitHub 上还没有 Release。'),
      );
      final selfHosted = _StubSource(
        name: '自托管',
        info: info('1.1.0', sourceName: '自托管'),
      );
      final result = await updaterWith(
        sources: [oss, github, selfHosted],
      ).checkLatest();
      expect(result.status, AppUpdateCheckStatus.available);
      expect(result.latest!.sourceName, '自托管');
      expect(oss.calls, 1);
      expect(github.calls, 1);
      expect(selfHosted.calls, 1);
    });

    test('三通道全失败：三条原因都带上（0.1.37）', () async {
      final oss = _StubSource(
        name: '阿里云 OSS',
        error: const UpdateException.notEnabled('阿里云 OSS 更新通道尚未启用'),
      );
      final github = _StubSource(
        name: 'GitHub',
        error: const UpdateException.network('网络不通'),
      );
      final selfHosted = _StubSource(
        name: '自托管',
        error: const UpdateException.notEnabled('自托管更新通道尚未启用'),
      );
      final result = await updaterWith(
        sources: [oss, github, selfHosted],
      ).checkLatest();
      expect(result.status, AppUpdateCheckStatus.failed);
      expect(result.failures, hasLength(3));
      expect(result.failureMessage, contains('阿里云 OSS'));
      expect(result.failureMessage, contains('GitHub'));
      expect(result.failureMessage, contains('自托管'));
    });
  });

  group('更新器：下载与 SHA-256 校验（本机回环服务器）', () {
    late HttpServer server;
    late Directory tmpDir;

    setUp(() async {
      tmpDir = await Directory.systemTemp.createTemp('app-update-test-');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        request.response.headers.contentType =
            ContentType('application', 'octet-stream');
        request.response.add(_apkBytes);
        await request.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    });

    test('校验对得上 → 下好文件，sha256Verified 为真', () async {
      final apkUrl = 'http://127.0.0.1:${server.port}/app.apk';
      final updater = AppUpdater(
        sources: const [],
        currentVersionReader: () async => '1.0.0',
        downloadDir: () async => tmpDir,
      );
      final apk = await updater.download(
        UpdateReleaseInfo(
          version: '1.2.3',
          downloadUrl: apkUrl,
          sha256: _apkSha256,
          sourceName: 'GitHub',
        ),
      );
      expect(apk.sha256Verified, isTrue);
      expect(await apk.file.readAsBytes(), _apkBytes);
    });

    test('校验对不上 → 抛 checksum，文件已删，不安装', () async {
      final apkUrl = 'http://127.0.0.1:${server.port}/app.apk';
      final updater = AppUpdater(
        sources: const [],
        currentVersionReader: () async => '1.0.0',
        downloadDir: () async => tmpDir,
      );
      await expectLater(
        updater.download(
          UpdateReleaseInfo(
            version: '1.2.3',
            downloadUrl: apkUrl,
            sha256: '0' * 64,
            sourceName: 'GitHub',
          ),
        ),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.kind,
            'kind',
            UpdateFailureKind.checksum,
          ),
        ),
      );
      expect(await tmpDir.list().toList(), isEmpty);
    });

    test('源没给校验值 → 下好文件，sha256Verified 为假（由界面让用户决定）', () async {
      final apkUrl = 'http://127.0.0.1:${server.port}/app.apk';
      final updater = AppUpdater(
        sources: const [],
        currentVersionReader: () async => '1.0.0',
        downloadDir: () async => tmpDir,
      );
      final apk = await updater.download(
        UpdateReleaseInfo(
          version: '1.2.3',
          downloadUrl: apkUrl,
          sourceName: 'GitHub',
        ),
      );
      expect(apk.sha256Verified, isFalse);
      expect(await apk.file.exists(), isTrue);
    });
  });

  group('更新状态管理（Provider）', () {
    test('checkQuiet：有新版时状态为 available；已是最新时不留状态', () async {
      final withUpdate = ProviderContainer(
        overrides: [
          appUpdaterProvider.overrideWithValue(
            AppUpdater(
              sources: [
                _StubSource(
                  name: 'GitHub',
                  info: const UpdateReleaseInfo(
                    version: '1.2.3',
                    downloadUrl: 'https://example.com/app.apk',
                    sourceName: 'GitHub',
                  ),
                ),
              ],
              currentVersionReader: () async => '1.0.0',
            ),
          ),
        ],
      );
      addTearDown(withUpdate.dispose);
      await withUpdate.read(appUpdateProvider.notifier).checkQuiet();
      expect(
        withUpdate.read(appUpdateProvider).status,
        AppUpdateStatus.available,
      );
      expect(withUpdate.read(appUpdateProvider).latest!.version, '1.2.3');

      final upToDate = ProviderContainer(
        overrides: [
          appUpdaterProvider.overrideWithValue(
            AppUpdater(
              sources: [
                _StubSource(
                  name: 'GitHub',
                  info: const UpdateReleaseInfo(
                    version: '1.0.0',
                    downloadUrl: 'https://example.com/app.apk',
                    sourceName: 'GitHub',
                  ),
                ),
              ],
              currentVersionReader: () async => '1.0.0',
            ),
          ),
        ],
      );
      addTearDown(upToDate.dispose);
      await upToDate.read(appUpdateProvider.notifier).checkQuiet();
      // 安静规则：已是最新时不留“有新版”状态，也不留失败状态。
      expect(upToDate.read(appUpdateProvider).status, AppUpdateStatus.idle);
    });
  });

  group('更新下载走代理（0.1.16：代理优先、失败回落直连）', () {
    test('核心开着 → 走代理，不走直连', () async {
      final proxy = _CountingDio(resolveData: {'ok': true});
      final direct = _CountingDio(resolveData: {'ok': false});
      final http = UpdateHttp(
        coreRunning: () => true,
        proxiedDio: proxy.dio,
        directDio: direct.dio,
      );
      final resp =
          await http.get<Map<String, dynamic>>('https://example.com/x');
      expect(resp.data, {'ok': true});
      expect(proxy.calls, 1);
      expect(direct.calls, 0);
    });

    test('核心开着、代理连不上 → 同一请求重试一次直连', () async {
      final proxy =
          _CountingDio(failWith: DioExceptionType.connectionError);
      final direct = _CountingDio(resolveData: {'ok': true});
      final http = UpdateHttp(
        coreRunning: () => true,
        proxiedDio: proxy.dio,
        directDio: direct.dio,
      );
      final resp =
          await http.get<Map<String, dynamic>>('https://example.com/x');
      expect(resp.data, {'ok': true});
      expect(proxy.calls, 1);
      expect(direct.calls, 1);
    });

    test('核心关着 → 直接直连，不碰代理', () async {
      final proxy = _CountingDio(resolveData: {'ok': false});
      final direct = _CountingDio(resolveData: {'ok': true});
      final http = UpdateHttp(
        coreRunning: () => false,
        proxiedDio: proxy.dio,
        directDio: direct.dio,
      );
      final resp =
          await http.get<Map<String, dynamic>>('https://example.com/x');
      expect(resp.data, {'ok': true});
      expect(proxy.calls, 0);
      expect(direct.calls, 1);
    });

    test('代理通但服务器回 404 → 不回落，直接抛错', () async {
      final proxy = _CountingDio(
        failWith: DioExceptionType.badResponse,
        failStatusCode: 404,
      );
      final direct = _CountingDio(resolveData: {'ok': true});
      final http = UpdateHttp(
        coreRunning: () => true,
        proxiedDio: proxy.dio,
        directDio: direct.dio,
      );
      await expectLater(
        http.get<Map<String, dynamic>>('https://example.com/x'),
        throwsA(isA<DioException>()),
      );
      expect(direct.calls, 0);
    });

    test('代理要鉴权（407）→ 回落直连', () async {
      final proxy = _CountingDio(
        failWith: DioExceptionType.badResponse,
        failStatusCode: 407,
      );
      final direct = _CountingDio(resolveData: {'ok': true});
      final http = UpdateHttp(
        coreRunning: () => true,
        proxiedDio: proxy.dio,
        directDio: direct.dio,
      );
      final resp =
          await http.get<Map<String, dynamic>>('https://example.com/x');
      expect(resp.data, {'ok': true});
      expect(proxy.calls, 1);
      expect(direct.calls, 1);
    });

    test('GitHub 查版走代理：核心开着时 releases/latest 走代理 Dio', () async {
      final proxy =
          _CountingDio(resolveData: _releaseJson(withSha256: false));
      final direct = _CountingDio(resolveData: <String, dynamic>{});
      final source = GitHubUpdateSource(
        http: UpdateHttp(
          coreRunning: () => true,
          proxiedDio: proxy.dio,
          directDio: direct.dio,
        ),
      );
      final info = await source.checkLatest();
      expect(info.version, '1.2.3');
      expect(proxy.calls, 1);
      expect(direct.calls, 0);
    });

    test('GitHub 查版代理失败 → 回落直连，照样查到版', () async {
      final proxy =
          _CountingDio(failWith: DioExceptionType.connectionError);
      final direct =
          _CountingDio(resolveData: _releaseJson(withSha256: false));
      final source = GitHubUpdateSource(
        http: UpdateHttp(
          coreRunning: () => true,
          proxiedDio: proxy.dio,
          directDio: direct.dio,
        ),
      );
      final info = await source.checkLatest();
      expect(info.version, '1.2.3');
      expect(proxy.calls, 1);
      expect(direct.calls, 1);
    });
  });

  group('更新下载走代理：下载回落（本机回环服务器）', () {
    late HttpServer server;
    late Directory tmpDir;

    setUp(() async {
      tmpDir = await Directory.systemTemp.createTemp('app-update-proxy-test-');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        request.response.headers.contentType =
            ContentType('application', 'octet-stream');
        request.response.add(_apkBytes);
        await request.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    });

    test('核心开着、代理下载连不上 → 回落直连下完，SHA 照旧核对', () async {
      final proxy =
          _CountingDio(failWith: DioExceptionType.connectionError);
      final apkUrl = 'http://127.0.0.1:${server.port}/app.apk';
      final updater = AppUpdater(
        sources: const [],
        http: UpdateHttp(
          coreRunning: () => true,
          proxiedDio: proxy.dio,
          directDio: Dio(),
        ),
        currentVersionReader: () async => '1.0.0',
        downloadDir: () async => tmpDir,
      );
      final apk = await updater.download(
        UpdateReleaseInfo(
          version: '1.2.3',
          downloadUrl: apkUrl,
          sha256: _apkSha256,
          sourceName: 'GitHub',
        ),
      );
      expect(apk.sha256Verified, isTrue);
      expect(await apk.file.readAsBytes(), _apkBytes);
      expect(proxy.calls, 1);
    });
  });

  group('更新下载走代理：真代理端到端（本机转发代理）', () {
    late HttpServer target;
    late _ForwardProxy proxyServer;

    setUp(() async {
      target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      target.listen((request) async {
        request.response.headers.contentType = ContentType.text;
        request.response.write('pong');
        await request.response.close();
      });
      proxyServer = _ForwardProxy();
      await proxyServer.start();
    });

    tearDown(() async {
      await proxyServer.stop();
      await target.close(force: true);
    });

    test('核心开着 → 真走 127.0.0.1 代理，请求经过转发代理', () async {
      final http = UpdateHttp(
        coreRunning: () => true,
        proxyPort: proxyServer.port,
      );
      final resp = await http.get<String>(
        'http://127.0.0.1:${target.port}/ping',
        options: Options(responseType: ResponseType.plain),
      );
      expect(resp.data, 'pong');
      expect(proxyServer.requests, 1);
    });

    test('代理端口没人听 → 回落直连，照样拿到响应', () async {
      final closed = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final deadPort = closed.port;
      await closed.close(force: true);
      final http = UpdateHttp(
        coreRunning: () => true,
        proxyPort: deadPort,
      );
      final resp = await http.get<String>(
        'http://127.0.0.1:${target.port}/ping',
        options: Options(responseType: ResponseType.plain),
      );
      expect(resp.data, 'pong');
    });
  });

  group('待安装记录（0.1.17）：下载后持久化、错过提示不用重下', () {
    late HttpServer server;
    late Directory tmpDir;
    var hits = 0;

    setUp(() async {
      hits = 0;
      tmpDir = await Directory.systemTemp.createTemp('app-update-pending-');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        hits++;
        request.response.headers.contentType =
            ContentType('application', 'octet-stream');
        request.response.add(_apkBytes);
        await request.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    });

    UpdateReleaseInfo info(String version) => UpdateReleaseInfo(
          version: version,
          downloadUrl: 'http://127.0.0.1:${server.port}/app.apk',
          sha256: _apkSha256,
          sourceName: 'GitHub',
        );

    AppUpdater updaterWithStore(
      _MemoryPendingUpdateStore store, {
      String current = '1.0.0',
      List<UpdateSource> sources = const [],
    }) {
      return AppUpdater(
        sources: sources,
        currentVersionReader: () async => current,
        downloadDir: () async => tmpDir,
        pendingStore: store,
      );
    }

    test('下载完校验通过 → 记录已存（版本＋路径＋SHA），文件还在', () async {
      final store = _MemoryPendingUpdateStore();
      final updater = updaterWithStore(store);
      final apk = await updater.download(info('1.2.3'));
      expect(apk.sha256Verified, isTrue);
      final record = await store.read();
      expect(record, isNotNull);
      expect(record!.version, '1.2.3');
      expect(record.filePath, apk.file.path);
      expect(record.sha256, _apkSha256);
      expect(await apk.file.exists(), isTrue);
    });

    test('有效记录 → pendingInstall 直接给同一文件，不再发下载请求', () async {
      final store = _MemoryPendingUpdateStore();
      final updater = updaterWithStore(store);
      final apk = await updater.download(info('1.2.3'));
      expect(hits, 1);
      final pending = await updater.pendingInstall();
      expect(pending, isNotNull);
      expect(pending!.file.path, apk.file.path);
      expect(pending.sha256Verified, isTrue);
      expect(hits, 1);
    });

    test('文件丢了 → pendingInstall 返回 null，记录已清（再点就重新下载）',
        () async {
      final store = _MemoryPendingUpdateStore();
      final updater = updaterWithStore(store);
      final apk = await updater.download(info('1.2.3'));
      await apk.file.delete();
      expect(await updater.pendingInstall(), isNull);
      expect(await store.read(), isNull);
    });

    test('文件被改过、SHA 对不上 → 返回 null，坏包已删、记录已清', () async {
      final store = _MemoryPendingUpdateStore();
      final updater = updaterWithStore(store);
      final apk = await updater.download(info('1.2.3'));
      await apk.file.writeAsBytes(utf8.encode('被人改过的包'));
      expect(await updater.pendingInstall(), isNull);
      expect(await apk.file.exists(), isFalse);
      expect(await store.read(), isNull);
    });

    test('源没给校验值 → 不存待安装记录（重调安装时核不了 SHA）', () async {
      final store = _MemoryPendingUpdateStore();
      final updater = updaterWithStore(store);
      await updater.download(
        UpdateReleaseInfo(
          version: '1.2.3',
          downloadUrl: 'http://127.0.0.1:${server.port}/app.apk',
          sourceName: 'GitHub',
        ),
      );
      expect(await store.read(), isNull);
    });
  });

  group('待安装记录（0.1.17）：查版时对账、装完删包', () {
    late HttpServer server;
    late Directory tmpDir;

    setUp(() async {
      tmpDir = await Directory.systemTemp.createTemp('app-update-reconcile-');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        request.response.headers.contentType =
            ContentType('application', 'octet-stream');
        request.response.add(_apkBytes);
        await request.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    });

    UpdateReleaseInfo info(String version) => UpdateReleaseInfo(
          version: version,
          downloadUrl: 'http://127.0.0.1:${server.port}/app.apk',
          sha256: _apkSha256,
          sourceName: 'GitHub',
        );

    AppUpdater updaterWithStore(
      _MemoryPendingUpdateStore store, {
      required String current,
      UpdateSource? source,
    }) {
      return AppUpdater(
        sources: source == null ? const [] : [source],
        currentVersionReader: () async => current,
        downloadDir: () async => tmpDir,
        pendingStore: store,
      );
    }

    test('版本追上（本机已是记录里的版本）→ 记录清除、安装包文件删除', () async {
      final store = _MemoryPendingUpdateStore();
      final downloadUpdater = updaterWithStore(store, current: '1.0.0');
      final apk = await downloadUpdater.download(info('1.2.3'));
      expect(await apk.file.exists(), isTrue);
      // 模拟装完：本机版本变成 1.2.3，再查一次版。
      final installedUpdater = updaterWithStore(
        store,
        current: '1.2.3',
        source: _StubSource(name: 'GitHub', info: info('1.2.3')),
      );
      final result = await installedUpdater.checkLatest();
      expect(result.status, AppUpdateCheckStatus.upToDate);
      expect(await store.read(), isNull);
      expect(await apk.file.exists(), isFalse);
    });

    test('更新待装时（本机比记录旧）→ 查版 available，文件保留、记录还在',
        () async {
      final store = _MemoryPendingUpdateStore();
      final downloadUpdater = updaterWithStore(store, current: '1.0.0');
      final apk = await downloadUpdater.download(info('1.2.3'));
      final checkUpdater = updaterWithStore(
        store,
        current: '1.0.0',
        source: _StubSource(name: 'GitHub', info: info('1.2.3')),
      );
      final result = await checkUpdater.checkLatest();
      expect(result.status, AppUpdateCheckStatus.available);
      expect(await apk.file.exists(), isTrue);
      expect((await store.read())!.version, '1.2.3');
    });

    test('出了更新的版本 → 旧记录作废：文件删除、记录清除', () async {
      final store = _MemoryPendingUpdateStore();
      final downloadUpdater = updaterWithStore(store, current: '1.0.0');
      final apk = await downloadUpdater.download(info('1.2.3'));
      final checkUpdater = updaterWithStore(
        store,
        current: '1.0.0',
        source: _StubSource(name: 'GitHub', info: info('1.2.4')),
      );
      final result = await checkUpdater.checkLatest();
      expect(result.status, AppUpdateCheckStatus.available);
      expect(result.latest!.version, '1.2.4');
      expect(await store.read(), isNull);
      expect(await apk.file.exists(), isFalse);
    });
  });

  group('待安装记录存储（SharedPreferences 真实现）', () {
    test('save/read/clear 往返；提醒一天一次按版本记', () async {
      SharedPreferences.setMockInitialValues({});
      final store = SharedPreferencesPendingUpdateStore();
      expect(await store.read(), isNull);
      await store.save(
        const PendingUpdate(
          version: '1.2.3',
          filePath: '/tmp/x.apk',
          sha256: 'abc',
        ),
      );
      final record = await store.read();
      expect(record, isNotNull);
      expect(record!.version, '1.2.3');
      expect(record.filePath, '/tmp/x.apk');
      expect(record.sha256, 'abc');
      expect(await store.remindedToday('1.2.3'), isFalse);
      await store.markRemindedToday('1.2.3');
      expect(await store.remindedToday('1.2.3'), isTrue);
      expect(await store.remindedToday('1.2.4'), isFalse);
      await store.clear();
      expect(await store.read(), isNull);
    });
  });

  group('更新状态管理：待安装入口（0.1.17）', () {
    test('checkManual 有新版且已下载 → pendingReady 为真、fromManualCheck 为真',
        () async {
      final tmpDir =
          await Directory.systemTemp.createTemp('app-update-provider-');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        request.response.headers.contentType =
            ContentType('application', 'octet-stream');
        request.response.add(_apkBytes);
        await request.response.close();
      });
      final store = _MemoryPendingUpdateStore();
      final updater = AppUpdater(
        sources: [
          _StubSource(
            name: 'GitHub',
            info: UpdateReleaseInfo(
              version: '1.2.3',
              downloadUrl: 'http://127.0.0.1:${server.port}/app.apk',
              sha256: _apkSha256,
              sourceName: 'GitHub',
            ),
          ),
        ],
        currentVersionReader: () async => '1.0.0',
        downloadDir: () async => tmpDir,
        pendingStore: store,
      );
      // 先下载一次（模拟用户上次下载完错过了安装提示）。
      await updater.download(
        UpdateReleaseInfo(
          version: '1.2.3',
          downloadUrl: 'http://127.0.0.1:${server.port}/app.apk',
          sha256: _apkSha256,
          sourceName: 'GitHub',
        ),
      );
      final container = ProviderContainer(
        overrides: [appUpdaterProvider.overrideWithValue(updater)],
      );
      addTearDown(container.dispose);
      final result =
          await container.read(appUpdateProvider.notifier).checkManual();
      expect(result.status, AppUpdateCheckStatus.available);
      final state = container.read(appUpdateProvider);
      expect(state.pendingReady, isTrue);
      expect(state.pendingVersion, '1.2.3');
      expect(state.fromManualCheck, isTrue);
      expect(
        container.read(appUpdateProvider.notifier).pendingApk,
        isNotNull,
      );
    });

    test('checkQuiet 有新版 → fromManualCheck 为假（启动安静查）', () async {
      final container = ProviderContainer(
        overrides: [
          appUpdaterProvider.overrideWithValue(
            AppUpdater(
              sources: [
                _StubSource(
                  name: 'GitHub',
                  info: const UpdateReleaseInfo(
                    version: '1.2.3',
                    downloadUrl: 'https://example.com/app.apk',
                    sourceName: 'GitHub',
                  ),
                ),
              ],
              currentVersionReader: () async => '1.0.0',
              pendingStore: _MemoryPendingUpdateStore(),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      await container.read(appUpdateProvider.notifier).checkQuiet();
      final state = container.read(appUpdateProvider);
      expect(state.status, AppUpdateStatus.available);
      expect(state.fromManualCheck, isFalse);
      expect(state.pendingReady, isFalse);
    });
  });

  group('GitHub Release JSON 解析（Windows，0.1.22；0.1.26 改应用内下载；0.1.27 改名 zhexuexi-*.zip；0.1.29 再改名 zhexuexi-windows-*.zip）', () {
    test('精确匹配 zhexuexi-windows-<版本>.zip，openExternally 为假、带 zip 的 .sha256 地址', () {
      final info = GitHubUpdateSource.parseReleaseJsonWindows(
        _releaseJsonWindows(),
      );
      expect(info, isNotNull);
      expect(info!.version, '1.2.3');
      expect(info.downloadUrl, contains('zhexuexi-windows-1.2.3.zip'));
      expect(info.openExternally, isFalse);
      expect(info.sha256, isNull); // 文本还没拉，校验值先是 null
      expect(info.sha256Url, contains('zhexuexi-windows-1.2.3.zip.sha256'));
      expect(info.releaseNotes, '新版说明');
      expect(info.sourceName, 'GitHub');
    });

    test('没有精确名时兜底 zhexuexi-windows-*.zip；APK 资产不影响 Windows 解析', () {
      final info = GitHubUpdateSource.parseReleaseJsonWindows(
        _releaseJsonWindows(exactZipName: false),
      );
      expect(info, isNotNull);
      expect(info!.downloadUrl, contains('zhexuexi-windows-1.2.3-rc.zip'));
      expect(info.openExternally, isFalse);
      expect(info.sha256Url, contains('zhexuexi-windows-1.2.3-rc.zip.sha256'));
    });

    test('只有旧名 windows-*.zip 时仍兜底（0.1.27 过渡，0.1.26 靠它升级）', () {
      final info = GitHubUpdateSource.parseReleaseJsonWindows(
        _releaseJsonWindows(legacyZip: true),
      );
      expect(info, isNotNull);
      expect(info!.downloadUrl, contains('windows-1.2.3.zip'));
      expect(info.openExternally, isFalse);
      expect(info.sha256Url, contains('windows-1.2.3.zip.sha256'));
    });

    test('新旧名同时在时优先 zhexuexi-windows-<版本>.zip（0.1.27 双份资产）', () {
      final info = GitHubUpdateSource.parseReleaseJsonWindows(
        _releaseJsonWindows(withLegacyZip: true),
      );
      expect(info, isNotNull);
      expect(info!.downloadUrl, contains('zhexuexi-windows-1.2.3.zip'));
      // 旧名那条是 .../windows-1.2.3.zip（斜杠后直接是 windows），
      // 新名是 .../zhexuexi-windows-1.2.3.zip——子串 'windows-1.2.3.zip'
      // 两边都有，不能拿它区分，要带上斜杠断言。
      expect(info.downloadUrl, isNot(contains('/windows-1.2.3.zip')));
      expect(info.sha256Url, contains('zhexuexi-windows-1.2.3.zip.sha256'));
    });

    test('只有过渡名 zhexuexi-<版本>.zip 时第三档兜底（0.1.27–0.1.28 发过的包）', () {
      final info = GitHubUpdateSource.parseReleaseJsonWindows(
        _releaseJsonWindows(withZip: false, oldNameZip: true),
      );
      expect(info, isNotNull);
      expect(info!.downloadUrl, contains('zhexuexi-1.2.3.zip'));
      expect(info.downloadUrl, isNot(contains('zhexuexi-windows-')));
      expect(info.sha256Url, contains('zhexuexi-1.2.3.zip.sha256'));
    });

    test('Release 里同时有 zhexuexi-windows-0.1.29.zip 与 zhexuexi-windows-0.1.28.zip 时选中 0.1.29 那个', () {
      // 0.1.29：精确名优先；0.1.28 的包故意放前面，证明不按资产顺序拿旧的。
      Map<String, dynamic> asset(String name) => {
        'name': name,
        'browser_download_url':
            'https://github.com/nbbk/zhexuexi-client/releases/download/v0.1.29/$name',
      };
      final info = GitHubUpdateSource.parseReleaseJsonWindows({
        'tag_name': 'v0.1.29',
        'body': '新版说明',
        'assets': [
          asset('zhexuexi-windows-0.1.28.zip'),
          asset('zhexuexi-windows-0.1.28.zip.sha256'),
          asset('zhexuexi-windows-0.1.29.zip'),
          asset('zhexuexi-windows-0.1.29.zip.sha256'),
        ],
      });
      expect(info, isNotNull);
      expect(info!.version, '0.1.29');
      expect(info.downloadUrl, contains('zhexuexi-windows-0.1.29.zip'));
      expect(info.downloadUrl, isNot(contains('0.1.28')));
      expect(info.sha256Url, contains('zhexuexi-windows-0.1.29.zip.sha256'));
    });

    test('没有 zip 资产时返回 null（不给 Release 页地址当下载链接）', () {
      expect(
        GitHubUpdateSource.parseReleaseJsonWindows(
          _releaseJsonWindows(withZip: false),
        ),
        isNull,
      );
    });

    test('有 zip、没有 .sha256 资产时 sha256Url 为 null（下载后走“无校验值”分支）', () {
      final info = GitHubUpdateSource.parseReleaseJsonWindows(
        _releaseJsonWindows(withZipSha256: false),
      );
      expect(info, isNotNull);
      expect(info!.sha256Url, isNull);
    });

    test('tag 缺失时返回 null', () {
      expect(
        GitHubUpdateSource.parseReleaseJsonWindows(
          {'tag_name': '', 'assets': []},
        ),
        isNull,
      );
      expect(
        GitHubUpdateSource.parseReleaseJsonWindows({'assets': []}),
        isNull,
      );
    });

    test('安卓解析不受影响：Windows JSON 里 APK 还在时安卓仍取 APK', () {
      final info = GitHubUpdateSource.parseReleaseJson(
        _releaseJsonWindows(),
      );
      expect(info, isNotNull);
      expect(info!.downloadUrl, contains('app-arm64-v8a-release.apk'));
      expect(info.openExternally, isFalse);
    });
  });

  group('GitHub 通道查版（Windows，0.1.26；fake Dio，不碰真网）', () {
    test('拉到 Release＋zip 的 .sha256 文本时 sha256 填好', () async {
      final source = GitHubUpdateSource(
        windows: true,
        dio: _fakeGitHubDio(
          releaseJson: _releaseJsonWindows(),
          sha256Text: '$_apkSha256\n',
        ),
      );
      final info = await source.checkLatest();
      expect(info.version, '1.2.3');
      expect(info.downloadUrl, contains('zhexuexi-windows-1.2.3.zip'));
      expect(info.openExternally, isFalse);
      expect(info.sha256, _apkSha256);
    });

    test('没有 zip 的 .sha256 资产时只发一次请求，sha256 保持 null', () async {
      final counting = _CountingDio(
        resolveData: _releaseJsonWindows(withZipSha256: false),
      );
      final source = GitHubUpdateSource(
        windows: true,
        http: UpdateHttp(
          coreRunning: () => false,
          directDio: counting.dio,
        ),
      );
      final info = await source.checkLatest();
      expect(info.version, '1.2.3');
      expect(info.sha256, isNull);
      expect(counting.calls, 1);
    });

    test('有 zip 的 .sha256 资产时发两次请求（查版＋拉校验值）', () async {
      var calls = 0;
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            calls++;
            if (options.path.contains('.sha256')) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: '$_apkSha256\n',
                ),
              );
            } else {
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: _releaseJsonWindows(),
                ),
              );
            }
          },
        ),
      );
      final source = GitHubUpdateSource(
        windows: true,
        http: UpdateHttp(
          coreRunning: () => false,
          directDio: dio,
        ),
      );
      final info = await source.checkLatest();
      expect(info.version, '1.2.3');
      expect(info.sha256, _apkSha256);
      expect(calls, 2);
    });

    test('404 时报 notFound（与安卓同一条错误路径）', () async {
      final source = GitHubUpdateSource(
        windows: true,
        dio: _fakeGitHubDio(releaseJson: {}, statusCode: 404),
      );
      await expectLater(
        source.checkLatest(),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.kind,
            'kind',
            UpdateFailureKind.notFound,
          ),
        ),
      );
    });
  });

  group('更新器：Windows 分支（0.1.22）', () {
    test('Windows 源有新版 → available，latest 带 openExternally', () async {
      final result = await AppUpdater(
        sources: [
          _StubSource(
            name: 'GitHub',
            info: const UpdateReleaseInfo(
              version: '1.2.3',
              downloadUrl:
                  'https://example.com/windows-1.2.3.zip',
              openExternally: true,
              sourceName: 'GitHub',
            ),
          ),
        ],
        currentVersionReader: () async => '1.0.0',
      ).checkLatest();
      expect(result.status, AppUpdateCheckStatus.available);
      expect(result.latest!.openExternally, isTrue);
      expect(result.latest!.downloadUrl, contains('windows-1.2.3.zip'));
    });

    test('openExternally 的信息调 download → 直接报不支持，不发请求', () async {
      final tmpDir =
          await Directory.systemTemp.createTemp('app-update-win-guard-');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });
      final updater = AppUpdater(
        sources: const [],
        currentVersionReader: () async => '1.0.0',
        downloadDir: () async => tmpDir,
      );
      await expectLater(
        updater.download(
          const UpdateReleaseInfo(
            version: '1.2.3',
            downloadUrl: 'https://example.com/windows-1.2.3.zip',
            openExternally: true,
            sourceName: 'GitHub',
          ),
        ),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.kind,
            'kind',
            UpdateFailureKind.unsupported,
          ),
        ),
      );
      expect(await tmpDir.list().toList(), isEmpty);
    });
  });

  group('Windows 应用内更新（0.1.26）：staging 校验与脚本生成', () {
    test('缺 exe / 缺 dll / 缺 data/flutter_assets 都报 install', () async {
      final tmpDir =
          await Directory.systemTemp.createTemp('app-update-win26-stage-');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });
      Future<void> expectMissing(
        Map<String, List<int>> files,
        String messageSnippet,
      ) async {
        final staging = Directory('${tmpDir.path}/staging');
        if (await staging.exists()) {
          await staging.delete(recursive: true);
        }
        await staging.create(recursive: true);
        for (final entry in files.entries) {
          final file = File('${staging.path}/${entry.key}');
          await file.parent.create(recursive: true);
          await file.writeAsBytes(entry.value);
        }
        await expectLater(
          WindowsSelfUpdater.validateStaging(staging),
          throwsA(
            isA<UpdateException>()
                .having((e) => e.kind, 'kind', UpdateFailureKind.install)
                .having((e) => e.message, 'message', contains(messageSnippet)),
          ),
        );
      }

      final full = _fullStagingFiles();
      await expectMissing(
        Map.of(full)..remove('哲学系.exe'),
        '哲学系.exe',
      );
      await expectMissing(
        Map.of(full)..remove('flutter_windows.dll'),
        'flutter_windows.dll',
      );
      await expectMissing(
        Map.of(full)..remove('data/flutter_assets/AssetManifest.json'),
        'flutter_assets',
      );
    });

    test('exe 哈希对上就过、对不上就报 install；哈希文件格式不对时不拦',
        () async {
      final tmpDir =
          await Directory.systemTemp.createTemp('app-update-win26-hash-');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });
      Future<Directory> stagingWith(Map<String, List<int>> files) async {
        final staging = Directory('${tmpDir.path}/staging');
        if (await staging.exists()) {
          await staging.delete(recursive: true);
        }
        await staging.create(recursive: true);
        for (final entry in files.entries) {
          final file = File('${staging.path}/${entry.key}');
          await file.parent.create(recursive: true);
          await file.writeAsBytes(entry.value);
        }
        return staging;
      }

      // 齐全＋哈希对上（大写 hex＋换行，按 CI 的写法）→ 过。
      await WindowsSelfUpdater.validateStaging(
        await stagingWith(_fullStagingFiles()),
      );
      // 哈希对不上 → 报 install。
      final wrong = Map.of(_fullStagingFiles())
        ..['哲学系.exe.sha256'] = utf8.encode('${'0' * 64}\n');
      await expectLater(
        WindowsSelfUpdater.validateStaging(await stagingWith(wrong)),
        throwsA(
          isA<UpdateException>()
              .having((e) => e.kind, 'kind', UpdateFailureKind.install)
              .having((e) => e.message, 'message', contains('校验没通过')),
        ),
      );
      // 哈希文件是脏值（不是 64 位 hex）→ 不拿去比对，不拦更新。
      final dirty = Map.of(_fullStagingFiles())
        ..['哲学系.exe.sha256'] = utf8.encode('不是哈希\n');
      await WindowsSelfUpdater.validateStaging(
        await stagingWith(dirty),
      );
      // 没有哈希文件 → 只验文件齐全，也过。
      final noSha = Map.of(_fullStagingFiles())
        ..remove('哲学系.exe.sha256');
      await WindowsSelfUpdater.validateStaging(
        await stagingWith(noSha),
      );
    });

    test('updater 脚本生成：等进程、备份、复制、回滚、拉起、自删都在', () {
      final script = WindowsSelfUpdater.buildUpdaterScript(
        pid: 12345,
        stagingDir: r'C:\app\staging-1.2.3',
        installDir: r'D:\哲学系',
        exeName: '哲学系.exe',
        backupDir: r'C:\app\backup-1.2.3',
        logFile: r'C:\app\update-1.2.3.log',
        failedFile: r'C:\app\update-1.2.3.failed',
        version: '1.2.3',
      );
      expect(script, contains(r'$pidToWait = 12345'));
      expect(script, contains(r'Get-Process -Id $pidToWait'));
      expect(script, contains('60 秒内没有退出'));
      expect(script, contains(r'C:\app\staging-1.2.3'));
      expect(script, contains(r'D:\哲学系'));
      expect(script, contains(r'C:\app\backup-1.2.3'));
      expect(script, contains(r'C:\app\update-1.2.3.log'));
      expect(script, contains(r'C:\app\update-1.2.3.failed'));
      expect(script, contains('哲学系.exe'));
      expect(script, contains(r'Move-Item -LiteralPath $item.FullName'));
      expect(script, contains(r'-Destination $backupDir'));
      expect(script, contains(r'Copy-Item -LiteralPath $item.FullName'));
      expect(script, contains(r'-Destination $installDir'));
      expect(script, contains('已恢复旧版'));
      // 0.1.39：拉起改走 cmd /c start（Start-Process 的新进程是脚本
      // PowerShell 的子进程，客户端会 AttachConsole 挂到父控制台上，
      // 控制台一关客户端跟着死；0.1.38 真机实证）。注释里还会提到
      // Start-Process，所以按可执行行的完整形态断言。
      expect(script, contains('cmd /c start'));
      expect(script, contains('--no-console'));
      expect(script, isNot(contains('Start-Process -FilePath')));
      expect(
        script,
        contains(r'Remove-Item -LiteralPath $PSCommandPath'),
      );
      // 0.1.31 加固：失败写标记＋拉起旧版、备份搬一半能搬回、
      // 每项重试 3 次、等进程按 PID＋exe 路径双重确认。
      expect(script, contains('Write-FailedMarker'));
      expect(script, contains('update-1.2.3.failed'));
      expect(script, contains('备份旧版失败，搬回已备份的文件'));
      expect(script, contains('失败也要把旧版拉起来'));
      expect(script, contains(r'$i -le 3'));
      expect(script, contains('已被其它程序复用'));
      // 0.1.31（⑤）：替换文件前先杀残留 sing-box——应用退出时没退
      // 干净的旧核心既锁安装文件夹、又占着 2080，脚本里再杀一次兜底。
      expect(script, contains('taskkill /F /IM sing-box.exe'));
    });

    test('updater 脚本生成：路径里的单引号按 PowerShell 规矩双写', () {
      final script = WindowsSelfUpdater.buildUpdaterScript(
        pid: 1,
        stagingDir: r"C:\app's\staging",
        installDir: r'C:\app',
        exeName: '哲学系.exe',
        backupDir: r'C:\app\backup',
        logFile: r'C:\app\update.log',
        failedFile: r'C:\app\update.failed',
        version: '1.2.3',
      );
      expect(script, contains(r"'C:\app''s\staging'"));
    });
  });

  group('Windows 应用内更新（0.1.26）：applyUpdate', () {
    late Directory tmpDir;
    late Directory installDir;

    setUp(() async {
      tmpDir = await Directory.systemTemp.createTemp('app-update-win26-');
      installDir = Directory('${tmpDir.path}/install');
      await installDir.create(recursive: true);
      await File('${installDir.path}/old.txt').writeAsString('old');
    });

    tearDown(() async {
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    });

    WindowsSelfUpdater updaterWith({
      ZipExtractor? extractor,
      WindowsUpdateRunner? runner,
      bool isWindows = true,
      Future<void> Function()? beforeExit,
      Duration? beforeExitTimeout,
    }) {
      return WindowsSelfUpdater(
        downloadDir: () async => tmpDir,
        extractor: extractor ?? _FakeZipExtractor(),
        runner: runner ?? _FakeWindowsUpdateRunner(),
        isWindows: isWindows,
        currentPid: () => 12345,
        executablePath: () => '${installDir.path}/哲学系.exe',
        beforeExit: beforeExit,
        beforeExitTimeout: beforeExitTimeout ?? const Duration(seconds: 15),
      );
    }

    test('全流程：脚本写盘带 BOM、调起一次、安装目录不动', () async {
      final extractor = _FakeZipExtractor();
      final runner = _FakeWindowsUpdateRunner();
      final zip = File('${tmpDir.path}/windows-1.2.3.zip');
      await zip.writeAsBytes(_zipBytes);
      await updaterWith(
        extractor: extractor,
        runner: runner,
      ).applyUpdate(zipFile: zip, version: '1.2.3');
      expect(extractor.calls, 1);
      expect(extractor.lastZipPath, zip.path);
      expect(runner.calls, 1);
      final scriptPath = runner.lastScriptPath!;
      expect(scriptPath, endsWith('updater-1.2.3.ps1'));
      final scriptFile = File(scriptPath);
      expect(await scriptFile.exists(), isTrue);
      final bytes = await scriptFile.readAsBytes();
      // UTF-8 带 BOM 写盘（没 BOM 中文路径会乱码）。
      expect(bytes.sublist(0, 3), [0xEF, 0xBB, 0xBF]);
      final script = utf8.decode(bytes.sublist(3));
      expect(script, contains('12345'));
      expect(script, contains('staging-1.2.3'));
      expect(script, contains(installDir.path));
      expect(script, contains('哲学系.exe'));
      // 0.1.31：脚本里带失败标记路径（失败时写标记、重开后应用读它）。
      expect(script, contains('update-1.2.3.failed'));
      // fake 调起器没真跑脚本：安装目录里的旧文件还在。
      expect(
        await File('${installDir.path}/old.txt').readAsString(),
        'old',
      );
      expect(
        await File('${tmpDir.path}/staging-1.2.3/哲学系.exe').exists(),
        isTrue,
      );
    });

    test('更新前收尾（0.1.31⑤）：beforeExit 在调起脚本之前跑', () async {
      final runner = _FakeWindowsUpdateRunner();
      var beforeExitRan = false;
      final zip = File('${tmpDir.path}/windows-1.2.3.zip');
      await zip.writeAsBytes(_zipBytes);
      await updaterWith(
        runner: runner,
        beforeExit: () async {
          // 收尾跑时脚本还没调起（runner.calls 还是 0）。
          expect(runner.calls, 0);
          beforeExitRan = true;
        },
      ).applyUpdate(zipFile: zip, version: '1.2.3');
      expect(beforeExitRan, isTrue);
      expect(runner.calls, 1);
    });

    test('更新前收尾抛错也不拦更新', () async {
      final runner = _FakeWindowsUpdateRunner();
      final zip = File('${tmpDir.path}/windows-1.2.3.zip');
      await zip.writeAsBytes(_zipBytes);
      await updaterWith(
        runner: runner,
        beforeExit: () async {
          throw StateError('停核心失败');
        },
      ).applyUpdate(zipFile: zip, version: '1.2.3');
      expect(runner.calls, 1);
    });

    test('更新前收尾挂起时超时后仍继续更新（不用等 15 秒）', () async {
      final runner = _FakeWindowsUpdateRunner();
      final zip = File('${tmpDir.path}/windows-1.2.3.zip');
      await zip.writeAsBytes(_zipBytes);
      final stopwatch = Stopwatch()..start();
      await updaterWith(
        runner: runner,
        beforeExit: () => Completer<void>().future,
        beforeExitTimeout: const Duration(milliseconds: 100),
      ).applyUpdate(zipFile: zip, version: '1.2.3');
      stopwatch.stop();
      expect(runner.calls, 1);
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 5)));
    });

    test('解压失败 → staging 已删、脚本没调起', () async {
      final runner = _FakeWindowsUpdateRunner();
      final zip = File('${tmpDir.path}/windows-1.2.3.zip');
      await zip.writeAsBytes(_zipBytes);
      await expectLater(
        updaterWith(
          extractor: _FakeZipExtractor(
            error: const UpdateException.install('解压安装包失败。'),
          ),
          runner: runner,
        ).applyUpdate(zipFile: zip, version: '1.2.3'),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.kind,
            'kind',
            UpdateFailureKind.install,
          ),
        ),
      );
      expect(runner.calls, 0);
      expect(
        await Directory('${tmpDir.path}/staging-1.2.3').exists(),
        isFalse,
      );
    });

    test('staging 校验不过 → 脚本没调起', () async {
      final runner = _FakeWindowsUpdateRunner();
      final zip = File('${tmpDir.path}/windows-1.2.3.zip');
      await zip.writeAsBytes(_zipBytes);
      await expectLater(
        updaterWith(
          extractor: _FakeZipExtractor(
            filesToWrite: {
              'flutter_windows.dll': utf8.encode('fake-dll'),
            },
          ),
          runner: runner,
        ).applyUpdate(zipFile: zip, version: '1.2.3'),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.kind,
            'kind',
            UpdateFailureKind.install,
          ),
        ),
      );
      expect(runner.calls, 0);
    });

    test('非 Windows 直接报不支持，不解压', () async {
      final extractor = _FakeZipExtractor();
      final zip = File('${tmpDir.path}/windows-1.2.3.zip');
      await zip.writeAsBytes(_zipBytes);
      await expectLater(
        updaterWith(
          extractor: extractor,
          isWindows: false,
        ).applyUpdate(zipFile: zip, version: '1.2.3'),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.kind,
            'kind',
            UpdateFailureKind.unsupported,
          ),
        ),
      );
      expect(extractor.calls, 0);
    });

    test('清掉上次残留的 staging／脚本／旧 backup', () async {
      final runner = _FakeWindowsUpdateRunner();
      final zip = File('${tmpDir.path}/windows-1.2.3.zip');
      await zip.writeAsBytes(_zipBytes);
      await Directory(
        '${tmpDir.path}/staging-0.1.0',
      ).create(recursive: true);
      await File(
        '${tmpDir.path}/updater-0.1.0.ps1',
      ).writeAsString('old script');
      await Directory(
        '${tmpDir.path}/backup-0.1.0',
      ).create(recursive: true);
      await updaterWith(runner: runner).applyUpdate(
        zipFile: zip,
        version: '1.2.3',
      );
      expect(
        await Directory('${tmpDir.path}/staging-0.1.0').exists(),
        isFalse,
      );
      expect(
        await File('${tmpDir.path}/updater-0.1.0.ps1').exists(),
        isFalse,
      );
      expect(
        await Directory('${tmpDir.path}/backup-0.1.0').exists(),
        isFalse,
      );
      expect(runner.calls, 1);
    });
  });

  group('Windows 应用内更新（0.1.34）：cmd/start 启动＋拉起后验日志', () {
    late Directory tmpDir;

    setUp(() async {
      tmpDir =
          await Directory.systemTemp.createTemp('app-update-win34-');
    });

    tearDown(() async {
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    });

    test('buildLaunchCommand：cmd /c start /min＋空标题＋powershell（0.1.39 加 -WindowStyle Hidden）', () {
      const script = r'D:\Users\Documents\updates\updater-0.1.49.ps1';
      expect(
        PowerShellWindowsUpdateRunner.buildLaunchCommand(script),
        [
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
          script,
        ],
      );
    });

    test('buildLaunchCommand：带空格的脚本路径原样透传', () {
      const script = r'C:\Users\John Doe\updates\updater-0.1.49.ps1';
      final command =
          PowerShellWindowsUpdateRunner.buildLaunchCommand(script);
      expect(command.last, script);
      // 标题占位仍在：start 不会把带空格的路径误读成标题。
      expect(command[4], '');
    });

    test('waitForLogFile：日志已在 → 立刻返回 true', () async {
      final log = File('${tmpDir.path}/update-0.1.49.log');
      await log.writeAsString('line1');
      final stopwatch = Stopwatch()..start();
      expect(
        await PowerShellWindowsUpdateRunner.waitForLogFile(log),
        isTrue,
      );
      stopwatch.stop();
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 1)));
    });

    test('waitForLogFile：日志中途出现 → 返回 true', () async {
      final log = File('${tmpDir.path}/update-0.1.49.log');
      final waiting = PowerShellWindowsUpdateRunner.waitForLogFile(
        log,
        timeout: const Duration(seconds: 2),
      );
      await Future.delayed(const Duration(milliseconds: 300));
      await log.writeAsString('started');
      expect(await waiting, isTrue);
    });

    test('waitForLogFile：日志一直不出现 → 超时返回 false', () async {
      final log = File('${tmpDir.path}/update-0.1.49.log');
      final stopwatch = Stopwatch()..start();
      expect(
        await PowerShellWindowsUpdateRunner.waitForLogFile(
          log,
          timeout: const Duration(milliseconds: 300),
        ),
        isFalse,
      );
      stopwatch.stop();
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test('启动器：脚本跑起来（日志出现）→ 调起命令是 cmd/start、exit(0)',
        () async {
      final scriptPath = '${tmpDir.path}/updater-0.1.49.ps1';
      final logFile = File('${tmpDir.path}/update-0.1.49.log');
      List<String>? launched;
      int? exitCode;
      final runner = PowerShellWindowsUpdateRunner(
        isWindows: true,
        launchCommand: (command) async {
          launched = command;
          // 模拟脚本启动：第一行动作写日志。
          await logFile.writeAsString('started');
        },
        exitApp: (code) => exitCode = code,
      );
      await runner.launchUpdaterAndExit(scriptPath, logFile: logFile);
      expect(
        launched,
        PowerShellWindowsUpdateRunner.buildLaunchCommand(scriptPath),
      );
      expect(exitCode, 0);
    });

    test('启动器：脚本没跑起来（日志一直不出现）→ 抛错、不退出', () async {
      final scriptPath = '${tmpDir.path}/updater-0.1.49.ps1';
      final logFile = File('${tmpDir.path}/update-0.1.49.log');
      var exitCalled = false;
      final runner = PowerShellWindowsUpdateRunner(
        isWindows: true,
        // 模拟 0.1.32／0.1.33 的 detached 失败：调起了、但脚本一行没执行。
        launchCommand: (_) async {},
        exitApp: (_) => exitCalled = true,
      );
      await expectLater(
        runner.launchUpdaterAndExit(
          scriptPath,
          logFile: logFile,
          logWaitTimeout: const Duration(milliseconds: 300),
        ),
        throwsA(
          isA<UpdateException>()
              .having((e) => e.kind, 'kind', UpdateFailureKind.install)
              .having(
                (e) => e.message,
                'message',
                allOf(
                  contains('没有启动'),
                  contains('powershell'),
                  contains(scriptPath),
                ),
              ),
        ),
      );
      expect(exitCalled, isFalse);
    });

    test('启动器：非 Windows 直接报不支持', () async {
      final runner = PowerShellWindowsUpdateRunner(isWindows: false);
      await expectLater(
        runner.launchUpdaterAndExit(
          'updater-0.1.49.ps1',
          logFile: File('${tmpDir.path}/update-0.1.49.log'),
        ),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.kind,
            'kind',
            UpdateFailureKind.unsupported,
          ),
        ),
      );
    });

    test('脚本生成：拉起新版走 cmd /c start＋--no-console＋按路径验进程（0.1.43）', () {
      final script = WindowsSelfUpdater.buildUpdaterScript(
        pid: 12345,
        stagingDir: '${tmpDir.path}/staging-0.1.49',
        installDir: '${tmpDir.path}/install',
        exeName: '哲学系.exe',
        backupDir: '${tmpDir.path}/backup-0.1.49',
        logFile: '${tmpDir.path}/update-0.1.49.log',
        failedFile: '${tmpDir.path}/update-0.1.49.failed',
        version: '0.1.49',
      );
      // 三处拉起都走 cmd /c start（拉起新版＋回滚两处），都不再用
      // Start-Process；标题写死 `zhexuexi update`（不能留空：PowerShell
      // 5.1 调原生命令时会丢掉空字符串参数；0.1.43 起标题还必须含空格：
      // 不含空格的引号 5.1 也会剥掉，cmd 收到 `start zhexuexi-update …`
      // 会把标题当程序名——0.1.42 真机更新完弹“找不到文件
      // 'zhexuexi-update'”就是这么来的）。注释里也会提到这些词，
      // 所以按可执行行的完整形态断言。
      expect(
        'cmd /c start "zhexuexi update"'.allMatches(script).length,
        3,
      );
      // 回归：旧的不含空格标题一个都不许留（带引号的旧标题形态）。
      // 上面已断言新标题形态一共三处（拉起新版＋回滚两处），注释里
      // 出现 `cmd /c start` 不带标题、不计入。
      expect(script, isNot(contains('start "zhexuexi-update"')));
      expect(script, isNot(contains('Start-Process -FilePath')));
      expect(script, isNot(contains('-WorkingDirectory \$installDir')));
      // 新版拉起带 --no-console（main.cpp 见到跳过 AttachConsole），
      // 回滚拉起旧版不带（旧版不认这个标记）。
      expect(r'"$exePath" --no-console'.allMatches(script).length, 1);
      // 拉起后按 exe 路径验进程在不在（start 不回进程对象）。
      expect(script, contains(r'Get-Process -Name $procName'));
      expect(script, contains(r'$_.Path -eq $exePath'));
      expect(script, contains('新版已拉起'));
      expect(script, contains('新版拉起后进程不在'));
      // 工作目录仍指到安装目录（0.1.34 的 -WorkingDirectory 同款作用）。
      expect(script, contains(r'/d "$installDir"'));
    });

    test('applyUpdate：旧日志先清掉、调起器拿到日志路径', () async {
      final runner = _FakeWindowsUpdateRunner();
      final zip = File('${tmpDir.path}/windows-1.2.3.zip');
      await zip.writeAsBytes(_zipBytes);
      // 上次同版本残留的日志：不删的话轮询会立刻“看到”、等于没验。
      final staleLog = File('${tmpDir.path}/update-1.2.3.log');
      await staleLog.writeAsString('old run');
      await WindowsSelfUpdater(
        downloadDir: () async => tmpDir,
        extractor: _FakeZipExtractor(),
        runner: runner,
        isWindows: true,
        currentPid: () => 12345,
        executablePath: () => '${tmpDir.path}/install/哲学系.exe',
      ).applyUpdate(zipFile: zip, version: '1.2.3');
      expect(await staleLog.exists(), isFalse);
      expect(runner.calls, 1);
      expect(runner.lastLogFile?.path, '${tmpDir.path}/update-1.2.3.log');
    });

    test('启动清理（0.1.39）：只清旧 updater 脚本与 staging，标记/日志/备份不动', () async {
      // 0.1.38 真机：updater-0.1.36/0.1.37/0.1.38.ps1 全堆在
      // Documents\updates 里——脚本自己删自己靠不住（执行中的脚本
      // 文件被锁着），下次更新准备时的 _cleanStale 也撞同一把锁。
      await File('${tmpDir.path}/updater-0.1.36.ps1')
          .writeAsString('old script');
      await File('${tmpDir.path}/updater-0.1.37.ps1')
          .writeAsString('old script');
      await File('${tmpDir.path}/updater-0.1.38.ps1')
          .writeAsString('old script');
      await Directory('${tmpDir.path}/staging-0.1.37').create();
      // 这些不动：失败标记与日志（启动时还要读标记弹原因）、backup
      // （留给下次更新准备时的 _cleanStale，它要留最新一份）。
      await File('${tmpDir.path}/update-0.1.37.failed')
          .writeAsString('failed');
      await File('${tmpDir.path}/update-0.1.37.log')
          .writeAsString('log');
      await Directory('${tmpDir.path}/backup-0.1.37').create();
      await WindowsSelfUpdater.cleanStaleUpdateFiles(updatesDir: tmpDir);
      expect(
        await File('${tmpDir.path}/updater-0.1.36.ps1').exists(),
        isFalse,
      );
      expect(
        await File('${tmpDir.path}/updater-0.1.37.ps1').exists(),
        isFalse,
      );
      expect(
        await File('${tmpDir.path}/updater-0.1.38.ps1').exists(),
        isFalse,
      );
      expect(
        await Directory('${tmpDir.path}/staging-0.1.37').exists(),
        isFalse,
      );
      expect(
        await File('${tmpDir.path}/update-0.1.37.failed').exists(),
        isTrue,
      );
      expect(
        await File('${tmpDir.path}/update-0.1.37.log').exists(),
        isTrue,
      );
      expect(
        await Directory('${tmpDir.path}/backup-0.1.37').exists(),
        isTrue,
      );
    });
  });

  group('Windows 自更新失败标记（0.1.31）：脚本失败留标记、重开后读出来', () {
    late Directory tmpDir;

    setUp(() async {
      tmpDir =
          await Directory.systemTemp.createTemp('app-update-win31-fail-');
    });

    tearDown(() async {
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    });

    Future<void> writeMarker(String version, String content) async {
      await File(
        '${tmpDir.path}/update-$version.failed',
      ).writeAsString(content);
    }

    test('没有标记时返回 null', () async {
      expect(
        await WindowsSelfUpdater.readUpdateFailure(updatesDir: tmpDir),
        isNull,
      );
    });

    test('一个标记：读出版本、原因与日志路径', () async {
      await writeMarker(
        '0.1.30',
        '2026-12-01 01:19:00 v0.1.30 更新失败：备份旧版失败\n'
        '日志：${tmpDir.path}/update-0.1.30.log\n',
      );
      final failure =
          await WindowsSelfUpdater.readUpdateFailure(updatesDir: tmpDir);
      expect(failure, isNotNull);
      expect(failure!.version, '0.1.30');
      expect(failure.message, contains('备份旧版失败'));
      expect(failure.logPath, '${tmpDir.path}/update-0.1.30.log');
      expect(failure.filePath, '${tmpDir.path}/update-0.1.30.failed');
    });

    test('多个标记时取目标版本最高的那个', () async {
      await writeMarker('0.1.29', '旧的失败');
      await writeMarker('0.1.30', '新的失败');
      final failure =
          await WindowsSelfUpdater.readUpdateFailure(updatesDir: tmpDir);
      expect(failure!.version, '0.1.30');
      expect(failure.message, contains('新的失败'));
    });

    test('文件名不合规矩、内容为空的标记跳过', () async {
      await File('${tmpDir.path}/update-0.1.30.log')
          .writeAsString('日志不是标记');
      await File('${tmpDir.path}/random.failed').writeAsString('乱文件');
      await writeMarker('0.1.30', '   \n');
      expect(
        await WindowsSelfUpdater.readUpdateFailure(updatesDir: tmpDir),
        isNull,
      );
    });

    test('清掉标记后不再读到', () async {
      await writeMarker('0.1.30', '失败原因');
      final failure =
          await WindowsSelfUpdater.readUpdateFailure(updatesDir: tmpDir);
      expect(failure, isNotNull);
      await WindowsSelfUpdater.clearUpdateFailure(failure!);
      expect(
        await File('${tmpDir.path}/update-0.1.30.failed').exists(),
        isFalse,
      );
      expect(
        await WindowsSelfUpdater.readUpdateFailure(updatesDir: tmpDir),
        isNull,
      );
    });
  });

  group('Windows 应用内更新（0.1.26）：下载 zip 与取消', () {
    late HttpServer server;
    late Directory tmpDir;

    setUp(() async {
      tmpDir = await Directory.systemTemp.createTemp('app-update-win26-dl-');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        request.response.headers.contentType =
            ContentType('application', 'octet-stream');
        request.response.add(_zipBytes);
        await request.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    });

    UpdateReleaseInfo zipInfo({String? sha256}) => UpdateReleaseInfo(
          version: '1.2.3',
          downloadUrl: 'http://127.0.0.1:${server.port}/windows-1.2.3.zip',
          sha256: sha256,
          sourceName: 'GitHub',
        );

    AppUpdater updater() => AppUpdater(
          sources: const [],
          currentVersionReader: () async => '1.0.0',
          downloadDir: () async => tmpDir,
        );

    test('校验对上 → 存为 windows-<版本>.zip，sha256Verified 为真', () async {
      final downloaded =
          await updater().download(zipInfo(sha256: _zipSha256));
      expect(downloaded.sha256Verified, isTrue);
      expect(downloaded.version, '1.2.3');
      expect(downloaded.file.path, endsWith('windows-1.2.3.zip'));
      expect(await downloaded.file.readAsBytes(), _zipBytes);
    });

    test('校验对不上 → 抛 checksum，文件已删', () async {
      await expectLater(
        updater().download(zipInfo(sha256: '0' * 64)),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.kind,
            'kind',
            UpdateFailureKind.checksum,
          ),
        ),
      );
      expect(await tmpDir.list().toList(), isEmpty);
    });

    test('源没给校验值 → sha256Verified 为假（弹窗让用户决定）', () async {
      final downloaded = await updater().download(zipInfo());
      expect(downloaded.sha256Verified, isFalse);
      expect(await downloaded.file.exists(), isTrue);
    });

    test('预先取消的令牌 → 抛 cancelled，不留文件', () async {
      final token = CancelToken()..cancel();
      await expectLater(
        updater().download(zipInfo(sha256: _zipSha256), cancelToken: token),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.kind,
            'kind',
            UpdateFailureKind.cancelled,
          ),
        ),
      );
      expect(await tmpDir.list().toList(), isEmpty);
    });

    test('下到一半取消 → 抛 cancelled，下了一半的文件已删', () async {
      // 慢速服务器：先给 10 字节、等 5 秒再给剩下的；测试在第一个
      // 进度回调里取消，验证“更新中途取消停干净”。
      final slow = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => slow.close(force: true));
      slow.listen((request) async {
        try {
          request.response.headers.contentType =
              ContentType('application', 'octet-stream');
          request.response.headers.contentLength = _zipBytes.length;
          request.response.add(_zipBytes.sublist(0, 10));
          await request.response.flush();
          await Future<void>.delayed(const Duration(seconds: 5));
          request.response.add(_zipBytes.sublist(10));
          await request.response.close();
        } catch (_) {
          // 客户端已取消：写剩下的会抛错，忽略。
        }
      });
      final token = CancelToken();
      var sawProgress = false;
      final future = updater().download(
        UpdateReleaseInfo(
          version: '1.2.3',
          downloadUrl:
              'http://127.0.0.1:${slow.port}/windows-1.2.3.zip',
          sha256: _zipSha256,
          sourceName: 'GitHub',
        ),
        cancelToken: token,
        onProgress: (p) {
          if (p > 0 && !sawProgress) {
            sawProgress = true;
            token.cancel();
          }
        },
      );
      await expectLater(
        future,
        throwsA(
          isA<UpdateException>().having(
            (e) => e.kind,
            'kind',
            UpdateFailureKind.cancelled,
          ),
        ),
      );
      expect(sawProgress, isTrue);
      expect(await tmpDir.list().toList(), isEmpty);
    });

    test('pendingInstall：zip 记录带版本号（install 时拼目录名用）', () async {
      final store = _MemoryPendingUpdateStore();
      final withStore = AppUpdater(
        sources: const [],
        currentVersionReader: () async => '1.0.0',
        downloadDir: () async => tmpDir,
        pendingStore: store,
      );
      await withStore.download(zipInfo(sha256: _zipSha256));
      final pending = await withStore.pendingInstall();
      expect(pending, isNotNull);
      expect(pending!.version, '1.2.3');
      expect(pending.file.path, endsWith('windows-1.2.3.zip'));
    });
  });

  group('Windows 应用内更新（0.1.26）：install 分支', () {
    test('zip 走自更新（版本号带过去）；没接自更新时报不支持', () async {
      final tmpDir =
          await Directory.systemTemp.createTemp('app-update-win26-inst-');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });
      final zip = File('${tmpDir.path}/windows-1.2.3.zip');
      await zip.writeAsBytes(_zipBytes);
      final recording = _RecordingWindowsSelfUpdater();
      final updater = AppUpdater(
        sources: const [],
        currentVersionReader: () async => '1.0.0',
        downloadDir: () async => tmpDir,
        windowsSelfUpdater: recording,
      );
      await updater.install(
        DownloadedApk(file: zip, sha256Verified: true, version: '1.2.3'),
      );
      expect(recording.calls, 1);
      expect(recording.lastZip, zip);
      expect(recording.lastVersion, '1.2.3');

      final noWindows = AppUpdater(
        sources: const [],
        currentVersionReader: () async => '1.0.0',
        downloadDir: () async => tmpDir,
      );
      await expectLater(
        noWindows.install(
          DownloadedApk(file: zip, sha256Verified: true, version: '1.2.3'),
        ),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.kind,
            'kind',
            UpdateFailureKind.unsupported,
          ),
        ),
      );
    });

    test('APK 仍走安装器，不受 Windows 自更新影响', () async {
      final tmpDir =
          await Directory.systemTemp.createTemp('app-update-win26-apk-');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });
      final apk = File('${tmpDir.path}/app-arm64-v8a-release.apk');
      await apk.writeAsBytes(_apkBytes);
      final installer = _FakeInstaller();
      final recording = _RecordingWindowsSelfUpdater();
      final updater = AppUpdater(
        sources: const [],
        installer: installer,
        currentVersionReader: () async => '1.0.0',
        downloadDir: () async => tmpDir,
        windowsSelfUpdater: recording,
      );
      await updater.install(
        DownloadedApk(file: apk, sha256Verified: true, version: '1.2.3'),
      );
      expect(installer.calls, 1);
      expect(installer.lastPath, apk.path);
      expect(recording.calls, 0);
    });
  });
}
