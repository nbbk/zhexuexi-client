// 三通道更新源（0.1.37：阿里云 OSS＋GitHub＋自家服务器）的单元测试。
// 不碰真网络：版本描述 JSON 用拦截器 fake Dio；兜底顺序与固定通道
// 用 _StubSource；通道选择持久化用 mock SharedPreferences。
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zhexuexi_client/brand/remote_config.dart';
import 'package:zhexuexi_client/services/app_update/app_updater.dart';
import 'package:zhexuexi_client/services/app_update/oss_update_source.dart';
import 'package:zhexuexi_client/services/app_update/self_hosted_update_source.dart';
import 'package:zhexuexi_client/services/app_update/update_source.dart';
import 'package:zhexuexi_client/services/app_update/version_json_update_source.dart';
import 'package:zhexuexi_client/services/settings_notifier.dart';

const _sha =
    '3642405d4aaa43c829c74f5269b48bf6249fee7d950d4e064881a3717082a582';

Map<String, dynamic> _versionJson({
  String version = '1.2.3',
  String? downloadUrl = 'https://example.com/app.apk',
  String? sha256 = _sha,
  String? notes = '新版说明',
  Map<String, dynamic>? android,
  Map<String, dynamic>? windows,
}) {
  final json = <String, dynamic>{'version': version};
  if (downloadUrl != null) json['download_url'] = downloadUrl;
  if (sha256 != null) json['sha256'] = sha256;
  if (notes != null) json['release_notes'] = notes;
  if (android != null) json['android'] = android;
  if (windows != null) json['windows'] = windows;
  return json;
}

/// 拦截 GET，按 [respond] 回 JSON 或状态码；记下请求的完整地址。
Dio _fakeDio({
  required Map<String, dynamic> json,
  int statusCode = 200,
  void Function(String url)? onUrl,
}) {
  final dio = Dio();
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        onUrl?.call(options.uri.toString());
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

class _StubSource implements UpdateSource {
  _StubSource({required this.name, this.info, this.error});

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

void main() {
  group('parseVersionJson（纯函数）', () {
    test('顶层四字段原样解析（自托管旧契约）', () {
      final info = VersionJsonUpdateSource.parseVersionJson(
        _versionJson(),
        windows: false,
        sourceName: '自托管',
      );
      expect(info, isNotNull);
      expect(info!.version, '1.2.3');
      expect(info.downloadUrl, 'https://example.com/app.apk');
      expect(info.sha256, _sha);
      expect(info.releaseNotes, '新版说明');
      expect(info.sourceName, '自托管');
    });

    test('安卓取 android 分支，Windows 取 windows 分支，没有分支回落顶层', () {
      final json = _versionJson(
        android: {
          'download_url': 'https://example.com/app-arm64.apk',
          'sha256': _sha,
        },
        windows: {
          'download_url': 'https://example.com/win.zip',
          'sha256': _sha,
        },
      );
      final android = VersionJsonUpdateSource.parseVersionJson(
        json,
        windows: false,
        sourceName: '阿里云 OSS',
      );
      expect(android!.downloadUrl, 'https://example.com/app-arm64.apk');
      final windows = VersionJsonUpdateSource.parseVersionJson(
        json,
        windows: true,
        sourceName: '阿里云 OSS',
      );
      expect(windows!.downloadUrl, 'https://example.com/win.zip');
      final noBranch = VersionJsonUpdateSource.parseVersionJson(
        _versionJson(),
        windows: true,
        sourceName: '阿里云 OSS',
      );
      expect(noBranch!.downloadUrl, 'https://example.com/app.apk');
    });

    test('缺 version 或缺下载地址时返回 null（调用方报解析失败）', () {
      expect(
        VersionJsonUpdateSource.parseVersionJson(
          {'download_url': 'https://example.com/app.apk'},
          windows: false,
          sourceName: '自托管',
        ),
        isNull,
      );
      expect(
        VersionJsonUpdateSource.parseVersionJson(
          {'version': '1.2.3'},
          windows: false,
          sourceName: '自托管',
        ),
        isNull,
      );
      expect(
        VersionJsonUpdateSource.parseVersionJson(
          {'version': '  ', 'download_url': 'https://example.com/app.apk'},
          windows: false,
          sourceName: '自托管',
        ),
        isNull,
      );
    });

    test('sha256 不是 64 位 hex 时当作没给（不拿脏值比对）', () {
      final short = VersionJsonUpdateSource.parseVersionJson(
        _versionJson(sha256: 'abc123'),
        windows: false,
        sourceName: '自托管',
      );
      expect(short!.sha256, isNull);
      final nonHex = VersionJsonUpdateSource.parseVersionJson(
        _versionJson(sha256: 'g' * 64),
        windows: false,
        sourceName: '自托管',
      );
      expect(nonHex!.sha256, isNull);
      // 大写 hex 照收（统一转小写）。
      final upper = VersionJsonUpdateSource.parseVersionJson(
        _versionJson(sha256: _sha.toUpperCase()),
        windows: false,
        sourceName: '自托管',
      );
      expect(upper!.sha256, _sha);
    });
  });

  group('阿里云 OSS 通道', () {
    test('没配桶地址报“尚未启用”，不发请求', () async {
      final source = OssUpdateSource(baseUrl: '', versionPath: '');
      await expectLater(
        source.checkLatest(),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.kind,
            'kind',
            UpdateFailureKind.notEnabled,
          ),
        ),
      );
    });

    test('只配桶地址不配路径时默认走 /version.json', () async {
      var requested = '';
      final source = OssUpdateSource(
        baseUrl: 'https://my-bucket.oss-cn-guangzhou.aliyuncs.com',
        versionPath: '',
        dio: _fakeDio(
          json: _versionJson(),
          onUrl: (url) => requested = url,
        ),
      );
      final info = await source.checkLatest();
      expect(info.version, '1.2.3');
      expect(info.sourceName, '阿里云 OSS');
      expect(
        requested,
        'https://my-bucket.oss-cn-guangzhou.aliyuncs.com/version.json',
      );
    });

    test('404 报 notFound', () async {
      final source = OssUpdateSource(
        baseUrl: 'https://my-bucket.oss-cn-guangzhou.aliyuncs.com',
        versionPath: '/version.json',
        dio: _fakeDio(json: {}, statusCode: 404),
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

  group('自托管通道（直连，不走代理）', () {
    test('配了地址拉 version.json 拿到新版', () async {
      final source = SelfHostedUpdateSource(
        baseUrl: 'https://update.example.com',
        versionPath: '/version.json',
        dio: _fakeDio(json: _versionJson()),
      );
      final info = await source.checkLatest();
      expect(info.version, '1.2.3');
      expect(info.sourceName, '自托管');
    });
  });

  group('通道启用条件（0.1.40：设置页状态复用同一条件）', () {
    test('OSS：只配 baseUrl 即 enabled（versionPath 为空默认 /version.json）', () {
      expect(
        OssUpdateSource(
          baseUrl: 'https://my-bucket.oss-cn-guangzhou.aliyuncs.com',
          versionPath: '',
        ).enabled,
        isTrue,
      );
      expect(
        OssUpdateSource(baseUrl: '', versionPath: '').enabled,
        isFalse,
      );
    });

    test('自托管：只配 baseUrl、versionPath 为空时不 enabled（v4 回归）', () {
      expect(
        SelfHostedUpdateSource(
          baseUrl: 'https://update.example.com',
          versionPath: '',
        ).enabled,
        isFalse,
      );
      expect(
        SelfHostedUpdateSource(
          baseUrl: 'https://update.example.com',
          versionPath: '/version.json',
        ).enabled,
        isTrue,
      );
      expect(
        SelfHostedUpdateSource(baseUrl: '', versionPath: '/version.json')
            .enabled,
        isFalse,
      );
    });
  });

  group('兜底顺序与固定通道（AppUpdater 层）', () {
    AppUpdater updaterWith(List<UpdateSource> sources, {String current = '1.0.0'}) =>
        AppUpdater(sources: sources, currentVersionReader: () async => current);

    UpdateReleaseInfo info(String version, {String sourceName = 'Stub'}) =>
        UpdateReleaseInfo(
          version: version,
          downloadUrl: 'https://example.com/app.apk',
          sourceName: sourceName,
        );

    test('自动：OSS 失败 → GitHub 有新版 → 用 GitHub 的，不再试自托管', () async {
      final oss = _StubSource(
        name: '阿里云 OSS',
        error: const UpdateException.network('网络不通'),
      );
      final github = _StubSource(
        name: 'GitHub',
        info: info('1.2.3', sourceName: 'GitHub'),
      );
      final selfHosted = _StubSource(name: '自托管', info: info('9.9.9'));
      final result = await updaterWith(
        [oss, github, selfHosted],
      ).checkLatest();
      expect(result.status, AppUpdateCheckStatus.available);
      expect(result.latest!.sourceName, 'GitHub');
      expect(oss.calls, 1);
      expect(github.calls, 1);
      expect(selfHosted.calls, 0);
    });

    test('自动：OSS 有新版 → 直接用，不再试后面两条', () async {
      final oss = _StubSource(
        name: '阿里云 OSS',
        info: info('1.2.3', sourceName: '阿里云 OSS'),
      );
      final github = _StubSource(name: 'GitHub', info: info('9.9.9'));
      final selfHosted = _StubSource(name: '自托管', info: info('9.9.9'));
      final result = await updaterWith(
        [oss, github, selfHosted],
      ).checkLatest();
      expect(result.status, AppUpdateCheckStatus.available);
      expect(result.latest!.sourceName, '阿里云 OSS');
      expect(github.calls, 0);
      expect(selfHosted.calls, 0);
    });

    test('固定通道：只走 GitHub，GitHub 失败也不换通道', () async {
      final github = _StubSource(
        name: 'GitHub',
        error: const UpdateException.network('网络不通'),
      );
      final selfHosted = _StubSource(name: '自托管', info: info('9.9.9'));
      // 固定通道时 provider 只给一个源（这里直接传一个源模拟）；
      // 关键是自托管的源根本不在列表里，不会被试到。
      final result = await updaterWith([github]).checkLatest();
      expect(result.status, AppUpdateCheckStatus.failed);
      expect(result.failures, hasLength(1));
      expect(selfHosted.calls, 0);
    });
  });

  group('远程配置 update 段：OSS 字段往返', () {
    test('fromJson 读到 oss 字段，toJson 写回去不变', () {
      final config = RemoteConfig.fromJson({
        'config_version': 5,
        'update': {
          'server_base_url': 'https://update.example.com',
          'version_path': '/version.json',
          'oss_base_url':
              'https://my-bucket.oss-cn-guangzhou.aliyuncs.com',
          'oss_version_path': '/version.json',
        },
      });
      expect(
        config.updateOssBaseUrl,
        'https://my-bucket.oss-cn-guangzhou.aliyuncs.com',
      );
      expect(config.updateOssVersionPath, '/version.json');
      expect(config.updateServerBaseUrl, 'https://update.example.com');
      expect(config.updateVersionPath, '/version.json');
      final roundTripped = RemoteConfig.fromJson(config.toJson());
      expect(roundTripped.updateOssBaseUrl, config.updateOssBaseUrl);
      expect(
        roundTripped.updateOssVersionPath,
        config.updateOssVersionPath,
      );
      expect(roundTripped.updateServerBaseUrl, config.updateServerBaseUrl);
      expect(roundTripped.updateVersionPath, config.updateVersionPath);
    });

    test('没填 update 段时四个字段都空（通道各自报尚未启用）', () {
      final config = RemoteConfig.fromJson({'config_version': 5});
      expect(config.updateOssBaseUrl, isEmpty);
      expect(config.updateOssVersionPath, isEmpty);
      expect(config.updateServerBaseUrl, isEmpty);
      expect(config.updateVersionPath, isEmpty);
    });
  });

  group('更新通道选择持久化', () {
    test('默认自动；选过固定通道后重启仍记住', () async {
      SharedPreferences.setMockInitialValues({});
      final first = ProviderContainer();
      addTearDown(first.dispose);
      expect(first.read(settingsProvider).updateChannel, UpdateChannel.auto);
      await first
          .read(settingsProvider.notifier)
          .setUpdateChannel(UpdateChannel.github);
      expect(
        first.read(settingsProvider).updateChannel,
        UpdateChannel.github,
      );
      first.dispose();

      // 新容器（模拟 App 重启）：读回持久化的 github，不回落自动。
      final second = ProviderContainer();
      addTearDown(second.dispose);
      expect(second.read(settingsProvider).updateChannel, UpdateChannel.auto);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(
        second.read(settingsProvider).updateChannel,
        UpdateChannel.github,
      );
    });

    test('fromKey：未知键回落自动', () {
      expect(UpdateChannel.fromKey('oss'), UpdateChannel.oss);
      expect(UpdateChannel.fromKey('selfhosted'), UpdateChannel.selfHosted);
      expect(UpdateChannel.fromKey('bogus'), UpdateChannel.auto);
      expect(UpdateChannel.fromKey(null), UpdateChannel.auto);
    });
  });
}
