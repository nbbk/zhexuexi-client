import 'package:dio/dio.dart';

import 'semver.dart';
import 'update_http.dart';
import 'update_source.dart';
import '../../l10n/l10n.dart';

/// 版本描述 JSON 通道（0.1.37：三通道更新的阿里云 OSS 与自托管共用）。
///
/// 服务端只须静态托管（OSS）或简单接口（自托管服务器）回一份 JSON：
/// ```json
/// {
///   "version": "0.1.37",
///   "release_notes": "...",
///   "download_url": "https://.../app-arm64-v8a-release.apk",
///   "sha256": "<64 位小写 hex>",
///   "android": {"download_url": "...", "sha256": "..."},
///   "windows": {"download_url": "...", "sha256": "..."},
///   "macos": {
///     "arm64": {"download_url": "...-arm64.dmg", "sha256": "..."},
///     "x64": {"download_url": "...-x64.dmg", "sha256": "..."}
///   }
/// }
/// ```
/// - 顶层 `download_url` / `sha256` 是安卓默认（自托管旧契约
///   `{version, download_url, sha256, release_notes}` 原样可用）；
/// - `android` / `windows` 对象按平台覆盖（Windows 优先取
///   `windows`，没有时回落顶层；安卓同理）；
/// - `macos` 对象按架构分 `arm64` / `x64` 两个子对象（0.1.89
///   应用内更新）；也认扁平写法 `macos: {download_url, sha256}`
///   （单架构部署）。没有 `macos` 节或没有本机架构的包时回落
///   浏览器打开 Release 页手动下载（0.1.88 及以前的服务器
///   version.json 就是这样，兼容不破）；
/// - `sha256` 须是 64 位 hex 才认，不合规当作没给（下载后走
///   “无校验值”确认，不拿脏值比对；与 GitHub 的 parseSha256Text
///   同口径）。
///
/// 查版只做 GET（10 秒超时），不发任何写请求。
class VersionJsonUpdateSource implements UpdateSource {
  VersionJsonUpdateSource({
    required this.sourceName,
    required this.baseUrl,
    required this.versionPath,
    UpdateHttp? http,
    Dio? dio,
    this.windows = false,
    this.macos = false,
    this.macosArch,
    this.macosReleasePageUrl = '',
  }) : _http = http ?? UpdateHttp(coreRunning: () => false, directDio: dio);

  /// 通道名（`阿里云 OSS` / `自托管`）。
  final String sourceName;

  /// 基地址（如 OSS 的 `https://<bucket>.oss-cn-guangzhou.aliyuncs.com`
  /// 或自托管的 `https://update.example.com`）；为空表示未配置。
  final String baseUrl;

  /// 版本描述路径（如 `/version.json` 或 `/api/v1/client/version`）。
  final String versionPath;

  /// Windows 分支开关（provider 按 Platform.isWindows 传；测试注入）。
  final bool windows;

  /// macOS 分支开关（0.1.77 第一批只查版；0.1.89 起 version.json
  /// 有 macos 节就应用内下载 DMG，没有才回落 Release 页手动下）。
  final bool macos;

  /// 本机架构（`arm64` / `x64`，provider 按进程 ABI 传；测试注入）。
  /// 为 null 时不选包、回落手动下载。
  final String? macosArch;

  /// macOS 手动下载页（provider 按配置仓库拼，换品牌跟着走）。
  final String macosReleasePageUrl;

  final UpdateHttp _http;

  static const Duration requestTimeout = Duration(seconds: 10);

  /// 配了地址才算启用；没配时查版直接报“尚未启用”，不发请求。
  bool get enabled => baseUrl.isNotEmpty && versionPath.isNotEmpty;

  @override
  String get name => sourceName;

  @override
  Future<UpdateReleaseInfo> checkLatest() async {
    if (!enabled) {
      throw UpdateException.notEnabled(
        trf('{0} 更新通道尚未启用（远程配置里没填地址），不影响其他通道。', [sourceName]),
      );
    }
    final url = _join(baseUrl, versionPath);
    final Map<String, dynamic> json;
    try {
      final response = await _http.get<Map<String, dynamic>>(
        url,
        options: Options(
          sendTimeout: requestTimeout,
          receiveTimeout: requestTimeout,
        ),
      );
      if (response.statusCode == 404) {
        throw UpdateException.notFound(
          trf('{0} 上还没有版本信息（{1} 回 404）。', [sourceName, url]),
        );
      }
      if (response.statusCode != 200 || response.data == null) {
        throw UpdateException.network(
          trf('{0} 返回 {1}。', [sourceName, response.statusCode ?? tr('未知状态')]),
        );
      }
      json = response.data!;
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) {
        throw UpdateException.notFound(
          trf('{0} 上还没有版本信息（{1} 回 404）。', [sourceName, url]),
        );
      }
      throw UpdateException.network(trf('连不上 {0}：{1}', [sourceName, _dioErrorReason(e)]));
    } on UpdateException {
      rethrow;
    } catch (e) {
      throw UpdateException.network(trf('连不上 {0}：{1}', [sourceName, e]));
    }
    final info = parseVersionJson(
      json,
      windows: windows,
      macos: macos,
      macosArch: macosArch,
      macosReleasePageUrl: macosReleasePageUrl,
      sourceName: sourceName,
    );
    if (info == null) {
      throw UpdateException.parse(
        tr('版本信息解析不了（字段缺失或格式不对）。'),
      );
    }
    return info;
  }

  /// 拼地址：base 末尾的 `/` 与 path 开头的 `/` 不重复。
  static String _join(String base, String path) {
    final b = base.endsWith('/') ? base.substring(0, base.length - 1) : base;
    final p = path.startsWith('/') ? path : '/$path';
    return '$b$p';
  }

  /// 从版本描述 JSON 解析出版本信息（纯函数，可单测，不碰网络）。
  /// 顶层无 `version` 或无下载地址时返回 null。
  static UpdateReleaseInfo? parseVersionJson(
    Map<String, dynamic> json, {
    required bool windows,
    bool macos = false,
    String? macosArch,
    String macosReleasePageUrl = '',
    required String sourceName,
  }) {
    final version = json['version'] as String?;
    if (version == null || version.trim().isEmpty) return null;
    if (macos) {
      // macOS（0.1.89）：取 macos 节里本机架构的 DMG 应用内下载；
      // 节缺失/架构包缺失/地址为空时回落 Release 页手动下载
      // （旧服务器 version.json 没有 macos 节，兼容不破），
      // 绝不拿 android/windows 的 APK/zip 地址充数。
      final entry = _macosEntry(json['macos'], macosArch);
      final dmgUrl = entry?['download_url'] as String?;
      if (entry != null && dmgUrl != null && dmgUrl.isNotEmpty) {
        return UpdateReleaseInfo(
          version: normalizeSemver(version),
          downloadUrl: dmgUrl,
          sha256: _validSha256(entry['sha256'] as String?),
          releaseNotes: json['release_notes'] as String? ?? '',
          sourceName: sourceName,
        );
      }
      return UpdateReleaseInfo(
        version: normalizeSemver(version),
        downloadUrl: macosReleasePageUrl,
        releaseNotes: json['release_notes'] as String? ?? '',
        sourceName: sourceName,
        openExternally: true,
      );
    }
    Map<String, dynamic>? branch;
    final rawBranch = json[windows ? 'windows' : 'android'];
    if (rawBranch is Map<String, dynamic>) branch = rawBranch;
    final downloadUrl = branch?['download_url'] as String? ??
        json['download_url'] as String?;
    if (downloadUrl == null || downloadUrl.isEmpty) return null;
    final sha = branch?['sha256'] as String? ?? json['sha256'] as String?;
    return UpdateReleaseInfo(
      version: normalizeSemver(version),
      downloadUrl: downloadUrl,
      sha256: _validSha256(sha),
      releaseNotes: json['release_notes'] as String? ?? '',
      sourceName: sourceName,
    );
  }

  /// macos 节里本机架构的条目：优先 `macos.<arch>` 子对象，
  /// 其次扁平 `macos.download_url`（单架构部署）；都没有返回
  /// null（回落手动下载）。架构未知（null）时只认扁平写法。
  static Map<String, dynamic>? _macosEntry(Object? macos, String? arch) {
    if (macos is! Map<String, dynamic>) return null;
    if (arch != null) {
      final byArch = macos[arch];
      if (byArch is Map<String, dynamic>) return byArch;
    }
    if (macos['download_url'] is String) return macos;
    return null;
  }

  /// 64 位 hex 才认，否则当作没给校验值。
  static String? _validSha256(String? sha) {
    if (sha == null) return null;
    final hex = sha.trim().toLowerCase();
    if (hex.length != 64 || !RegExp(r'^[0-9a-f]{64}$').hasMatch(hex)) {
      return null;
    }
    return hex;
  }

  static String _dioErrorReason(DioException e) {
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.sendTimeout ||
        e.type == DioExceptionType.receiveTimeout) {
      return tr('连接超时');
    }
    if (e.type == DioExceptionType.connectionError) return tr('网络不通');
    final code = e.response?.statusCode;
    if (code != null) return trf('服务器返回 {0}', [code]);
    return e.message ?? e.toString();
  }
}
