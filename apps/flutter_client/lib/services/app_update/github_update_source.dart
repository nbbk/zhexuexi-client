import 'package:dio/dio.dart';

import 'semver.dart';
import 'update_http.dart';
import 'update_source.dart';
import '../../l10n/l10n.dart';

/// GitHub 通道：调公开仓最新 Release 取 arm64 APK。
///
/// - 接口：`GET https://api.github.com/repos/nbbk/zhexuexi-client/releases/latest`
///   （公开仓，不用鉴权；未鉴权限流 60 次/小时，启动时查一次够用）。
/// - APK 资产名按 CI（`.github/workflows/build.yml`，`--split-per-abi`）
///   的产物名匹配：`app-arm64-v8a-release.apk`（精确匹配优先；
///   兜底匹配以 `-arm64-v8a-release.apk` 结尾的资产，防包名前缀改名）。
/// - 校验值取同名 `.sha256` 资产（CI 里每个 APK 都带一个同名
///   `.sha256` 文件，内容是 hash 单行，也可能写成 `hash  文件名`
///   两列，都只取第一列）；没有该资产时 [UpdateReleaseInfo.sha256]
///   为 null，下载后须让用户决定是否继续，不悄悄跳过校验。
///
/// Windows 分支（0.1.22 只给下载链接，0.1.26 起应用内下载）：同一
/// 接口，取 `zhexuexi-windows-<版本号>.zip` 资产的下载地址，并拉同名
/// `.sha256` 资产（`zhexuexi-windows-<版本号>.zip.sha256`，发版时须挂到
/// Release 上，见 docs/release-checklist.md §2）做下载校验；
/// 没挂时 sha256 为 null，下载后走“无校验值”确认（与安卓同一口径）。
/// 0.1.27 起改名（原来叫 `windows-<版本号>.zip`；0.1.27 的 Release
/// 同时挂旧名一份，只为让 0.1.26 能升上来，仅此一版），找包时
/// `windows-*.zip` 仍作旧版兼容兜底。0.1.29 再改名：`zhexuexi-windows-`
/// 全拼（`zhexuexi-<版本号>.zip` 是 0.1.27–0.1.28 的过渡名；0.1.28 的
/// Release 资产事后已改名成 `zhexuexi-windows-0.1.28.zip`，内容没变）。
/// 找包顺序：精确 `zhexuexi-windows-<版本号>.zip` → 兜底
/// `zhexuexi-windows-*.zip` → 兜底 `zhexuexi-*.zip`（已改名的 0.1.28
/// 与旧名包）→ 旧版兼容兜底 `windows-*.zip`。版本号比对与代理回落与
/// 安卓同一套。
///
/// 注意（发版前置条件）：CI 现在只把 APK 上传为 Actions 产物，
/// 不建 GitHub Release；`releases/latest` 在有人把 APK 挂到 Release
/// 上之前会 404，更新器会如实报“GitHub 上还没有 Release”。
/// 发版时须把 `app-arm64-v8a-release.apk` 与同名 `.sha256` 挂到
/// Release 上（见 docs/release-checklist.md §2）。
class GitHubUpdateSource implements UpdateSource {
  /// [http] 不给时用 [dio] 当直连 Dio（核心没开、或测试注入 fake
  /// Dio 时走这条；生产由 provider 传配好代理的 [UpdateHttp]）。
  /// 查版与 .sha256 拉取都走 [UpdateHttp]：核心开着先走本机
  /// 127.0.0.1:2080 代理，代理不通回落直连（见 [UpdateHttp]）。
  /// [windows] 为真时走 Windows 分支（取 zip 下载链接、不下载）。
  GitHubUpdateSource({UpdateHttp? http, Dio? dio, this.windows = false, this.macos = false, this.macosArch})
      : _http = http ??
            UpdateHttp(coreRunning: () => false, directDio: dio);

  final UpdateHttp _http;

  /// Windows 分支开关（provider 按 Platform.isWindows 传；测试注入）。
  final bool windows;

  /// macOS 分支开关（0.1.77 第一批只查版；0.1.89 起取对应架构
  /// DMG 应用内下载，Release 里没有该架构 DMG 时回落 Release
  /// 页手动下载）。
  final bool macos;

  /// 本机架构（`arm64` / `x64`，provider 按进程 ABI 传；测试注入）。
  final String? macosArch;

  static const String repoOwner = 'nbbk';
  static const String repoName = 'zhexuexi-client';

  /// CI 产出的 arm64 APK 文件名。
  static const String arm64ApkName = 'app-arm64-v8a-release.apk';

  static const Duration requestTimeout = Duration(seconds: 10);

  @override
  String get name => 'GitHub';

  @override
  Future<UpdateReleaseInfo> checkLatest() async {
    final Map<String, dynamic> json;
    try {
      final response = await _http.get<Map<String, dynamic>>(
        'https://api.github.com/repos/$repoOwner/$repoName/releases/latest',
        options: Options(
          headers: {
            'Accept': 'application/vnd.github+json',
            'User-Agent': 'zhexuexi-client',
          },
          sendTimeout: requestTimeout,
          receiveTimeout: requestTimeout,
        ),
      );
      if (response.statusCode != 200 || response.data == null) {
        throw UpdateException.notFound(tr('GitHub 上还没有发布新版本。'));
      }
      json = response.data!;
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) {
        throw UpdateException.notFound(
          tr('GitHub 上还没有 Release（发版时须把 APK 挂到 Release 上）。'),
        );
      }
      throw UpdateException.network(trf('连不上 GitHub：{0}', [_dioErrorReason(e)]));
    } on UpdateException {
      rethrow;
    } catch (e) {
      throw UpdateException.network(trf('连不上 GitHub：{0}', [e]));
    }
    if (macos) {
      final info = parseReleaseJsonMacos(json, arch: macosArch);
      if (info == null) {
        throw UpdateException.parse(
          tr('GitHub Release 信息不完整。'),
        );
      }
      // DMG 的 .sha256 资产有地址时拉一次文本（与 Windows 同口径）；
      // 拉不到按“没给校验值”处理，下载完由用户决定是否继续。
      if (info.sha256Url != null) {
        final sha = await _fetchSha256(info.sha256Url!);
        if (sha != null) {
          return UpdateReleaseInfo(
            version: info.version,
            downloadUrl: info.downloadUrl,
            sha256: sha,
            sha256Url: info.sha256Url,
            releaseNotes: info.releaseNotes,
            sourceName: info.sourceName,
          );
        }
      }
      return info;
    }
    if (windows) {
      // Windows 分支（0.1.26）：取 zip 下载地址＋拉 zip 的 .sha256。
      final info = parseReleaseJsonWindows(json);
      if (info == null) {
        throw UpdateException.parse(
          tr('GitHub Release 里没有找到 Windows 安装包。'),
        );
      }
      // .sha256 资产有地址时拉一次文本（很小，10 秒超时）；
      // 拉不到、格式不对都不阻断查版，校验值按“没给”处理，
      // 下载完如实告诉用户，由用户决定是否继续更新。
      if (info.sha256Url != null) {
        final sha = await _fetchSha256(info.sha256Url!);
        if (sha != null) {
          return UpdateReleaseInfo(
            version: info.version,
            downloadUrl: info.downloadUrl,
            sha256: sha,
            sha256Url: info.sha256Url,
            releaseNotes: info.releaseNotes,
            sourceName: info.sourceName,
          );
        }
      }
      return info;
    }
    final info = parseReleaseJson(json);
    if (info == null) {
      throw UpdateException.parse(
        tr('GitHub Release 里没有找到 arm64 安装包。'),
      );
    }
    // .sha256 资产有地址时拉一次文本（很小，10 秒超时）；
    // 拉不到、格式不对都不阻断查版，校验值按“没给”处理，
    // 下载完如实告诉用户，由用户决定是否继续安装。
    if (info.sha256Url != null) {
      final sha = await _fetchSha256(info.sha256Url!);
      if (sha != null) {
        return UpdateReleaseInfo(
          version: info.version,
          downloadUrl: info.downloadUrl,
          sha256: sha,
          sha256Url: info.sha256Url,
          releaseNotes: info.releaseNotes,
          sourceName: info.sourceName,
        );
      }
    }
    return info;
  }

  Future<String?> _fetchSha256(String url) async {
    try {
      final response = await _http.get<String>(
        url,
        options: Options(
          responseType: ResponseType.plain,
          sendTimeout: requestTimeout,
          receiveTimeout: requestTimeout,
        ),
      );
      if (response.statusCode != 200 || response.data == null) return null;
      return parseSha256Text(response.data!);
    } catch (_) {
      return null;
    }
  }

  /// 从 `/releases/latest` 的 JSON 解析出版本信息（纯函数，可单测，
  /// 不碰网络）。没找到 arm64 APK 资产时返回 null。
  static UpdateReleaseInfo? parseReleaseJson(Map<String, dynamic> json) {
    final tag = json['tag_name'] as String?;
    if (tag == null || tag.isEmpty) return null;
    final assets = json['assets'];
    if (assets is! List) return null;
    Map<String, dynamic>? apkAsset;
    for (final asset in assets) {
      if (asset is! Map<String, dynamic>) continue;
      final name = asset['name'] as String?;
      if (name == null) continue;
      if (name == arm64ApkName) {
        apkAsset = asset;
        break;
      }
      if (apkAsset == null && name.endsWith('-arm64-v8a-release.apk')) {
        apkAsset = asset;
      }
    }
    if (apkAsset == null) return null;
    final downloadUrl = apkAsset['browser_download_url'] as String?;
    if (downloadUrl == null || downloadUrl.isEmpty) return null;
    final apkName = apkAsset['name'] as String;
    String? sha256Url;
    for (final asset in assets) {
      if (asset is! Map<String, dynamic>) continue;
      if (asset['name'] == '$apkName.sha256') {
        final url = asset['browser_download_url'] as String?;
        if (url != null && url.isNotEmpty) sha256Url = url;
        break;
      }
    }
    return UpdateReleaseInfo(
      version: normalizeSemver(tag),
      downloadUrl: downloadUrl,
      sha256Url: sha256Url,
      releaseNotes: json['body'] as String? ?? '',
      sourceName: 'GitHub',
    );
  }

  /// macOS 分支（0.1.77 只查版；0.1.89 应用内更新）：找对应
  /// 架构的 DMG 资产 `zhexuexi-macos-<版本号>-<arch>.dmg`
  /// （CI 产物名，精确匹配优先，兜底 `zhexuexi-macos-*-<arch>.dmg`），
  /// 并找同名 `.sha256` 资产；找到 DMG 时 openExternally 为
  /// false（应用内下载→交换 bundle 重启）。Release 里没有该
  /// 架构 DMG（或架构未知）时回落 Release 页地址、
  /// openExternally 手动下载（0.1.88 行为，兼容不破）。
  static UpdateReleaseInfo? parseReleaseJsonMacos(
    Map<String, dynamic> json, {
    String? arch,
  }) {
    final tag = json['tag_name'] as String?;
    if (tag == null || tag.isEmpty) return null;
    final version = normalizeSemver(tag);
    if (arch != null) {
      final assets = json['assets'];
      if (assets is List) {
        String? dmgName;
        String? findDmg(bool Function(String name) matches) {
          for (final asset in assets) {
            if (asset is! Map<String, dynamic>) continue;
            final name = asset['name'] as String?;
            if (name == null || !matches(name)) continue;
            final url = asset['browser_download_url'] as String?;
            if (url != null && url.isNotEmpty) {
              dmgName = name;
              return url;
            }
          }
          return null;
        }

        final dmgUrl =
            findDmg((name) => name == 'zhexuexi-macos-$version-$arch.dmg') ??
                findDmg(
                  (name) =>
                      name.startsWith('zhexuexi-macos-') &&
                      name.endsWith('-$arch.dmg'),
                );
        if (dmgUrl != null && dmgName != null) {
          String? sha256Url;
          for (final asset in assets) {
            if (asset is! Map<String, dynamic>) continue;
            if (asset['name'] == '$dmgName.sha256') {
              final url = asset['browser_download_url'] as String?;
              if (url != null && url.isNotEmpty) sha256Url = url;
              break;
            }
          }
          return UpdateReleaseInfo(
            version: version,
            downloadUrl: dmgUrl,
            sha256Url: sha256Url,
            releaseNotes: json['body'] as String? ?? '',
            sourceName: 'GitHub',
          );
        }
      }
    }
    final pageUrl = json['html_url'] as String?;
    return UpdateReleaseInfo(
      version: version,
      downloadUrl: (pageUrl != null && pageUrl.isNotEmpty)
          ? pageUrl
          : 'https://github.com/$repoOwner/$repoName/releases/latest',
      releaseNotes: json['body'] as String? ?? '',
      sourceName: 'GitHub',
      openExternally: true,
    );
  }

  /// Windows 分支（0.1.26；0.1.27 改名；0.1.29 再改名
  /// `zhexuexi-windows-<版本号>.zip`）：从 `/releases/latest` 的 JSON
  /// 解析出版本信息（纯函数，可单测，不碰网络）。不找 APK，只找
  /// Windows zip 资产：`zhexuexi-windows-<版本号>.zip` 精确匹配优先，
  /// 兜底匹配 `zhexuexi-windows-*.zip`，再兜底 `zhexuexi-*.zip`
  /// （已改名的 0.1.28 与旧名包），最后兜底 `windows-*.zip`
  /// （旧版兼容，0.1.27 的 Release 仍挂一份旧名 zip、仅此一版）；
  /// 都没有时返回 null（查版报“没有找到 Windows 安装包”，不给
  /// Release 页地址当下载链接——那不是 zip，下不了）。同时找
  /// `<zip 名>.sha256` 资产（发版时挂的 zip 校验值），找到时填
  /// [UpdateReleaseInfo.sha256Url]（文本由查版时再拉）；没找到时为
  /// null（下载后走“无校验值”确认）。
  /// 返回的 [UpdateReleaseInfo] 一律 `openExternally: false`：
  /// 0.1.26 起 Windows 走应用内下载（下载 zip → 解压 → 替换重启），
  /// 不再只给下载链接。
  static UpdateReleaseInfo? parseReleaseJsonWindows(
    Map<String, dynamic> json,
  ) {
    final tag = json['tag_name'] as String?;
    if (tag == null || tag.isEmpty) return null;
    final version = normalizeSemver(tag);
    final assets = json['assets'];
    if (assets is! List) return null;
    String? zipName;
    // 0.1.29 起 Windows 压缩包改名 zhexuexi-windows-<版本号>.zip
    // （windows 全拼；0.1.27–0.1.28 的 zhexuexi-<版本号>.zip 是过渡名，
    // 0.1.28 的 Release 资产事后已改名，内容没变）。找包顺序：
    // 精确 zhexuexi-windows-<版本号>.zip → 兜底 zhexuexi-windows-*.zip
    // → 兜底 zhexuexi-*.zip（已改名的 0.1.28 与旧名包）
    // → 旧版兼容兜底 windows-*.zip。
    String? findZip(bool Function(String name) matches) {
      for (final asset in assets) {
        if (asset is! Map<String, dynamic>) continue;
        final name = asset['name'] as String?;
        if (name == null || !matches(name)) continue;
        final url = asset['browser_download_url'] as String?;
        if (url != null && url.isNotEmpty) {
          zipName = name;
          return url;
        }
      }
      return null;
    }

    final zipUrl =
        findZip((name) => name == 'zhexuexi-windows-$version.zip') ??
        findZip(
          (name) =>
              name.startsWith('zhexuexi-windows-') &&
              name.endsWith('.zip'),
        ) ??
        findZip(
          (name) => name.startsWith('zhexuexi-') && name.endsWith('.zip'),
        ) ??
        findZip(
          (name) => name.startsWith('windows-') && name.endsWith('.zip'),
        );
    if (zipUrl == null || zipName == null) return null;
    String? sha256Url;
    for (final asset in assets) {
      if (asset is! Map<String, dynamic>) continue;
      if (asset['name'] == '$zipName.sha256') {
        final url = asset['browser_download_url'] as String?;
        if (url != null && url.isNotEmpty) sha256Url = url;
        break;
      }
    }
    return UpdateReleaseInfo(
      version: version,
      downloadUrl: zipUrl,
      sha256Url: sha256Url,
      releaseNotes: json['body'] as String? ?? '',
      sourceName: 'GitHub',
    );
  }

  /// 解析下载到的 `.sha256` 文件文本：取第一列，须是 64 位 hex，
  /// 否则返回 null（当作没给校验值，不拿脏值去比对）。
  static String? parseSha256Text(String text) {
    final first = text.trim().split(RegExp(r'\s+')).firstOrNull;
    if (first == null) return null;
    final hex = first.toLowerCase();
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
    if (code == 403) return tr('GitHub 限流（未鉴权每小时 60 次），请稍后再试');
    if (code != null) return trf('GitHub 返回 {0}', [code]);
    return e.message ?? e.toString();
  }
}
