import 'version_json_update_source.dart';
import '../../l10n/l10n.dart';

/// 自托管通道（0.1.37 接线；0.1.36 前只留空实现，未启用时如实报
/// [UpdateFailureKind.notEnabled]，不假装能用）。
///
/// 配置位在远程配置里（`RemoteConfig.updateServerBaseUrl` /
/// `updateVersionPath`，见 `lib/brand/remote_config.dart`）：
/// - `updateServerBaseUrl`：自托管更新服务器基地址，
///   如 `https://update.example.com`；
/// - `updateVersionPath`：版本描述接口路径，
///   如 `/api/v1/client/version`。
/// 服务端回版本描述 JSON（字段见 [VersionJsonUpdateSource]：
/// `{version, download_url, sha256, release_notes}`，另可按平台
/// 分 `android` / `windows` 对象）。
///
/// 两字段都空时报“尚未启用”，不发请求、不影响其他通道。
/// 自托管服务器地址是运营方配的、不一定在公网，这里不走代理
/// （不传 UpdateHttp，基类默认直连 Dio），只直连。
class SelfHostedUpdateSource extends VersionJsonUpdateSource {
  SelfHostedUpdateSource({
    required super.baseUrl,
    required super.versionPath,
    super.dio,
    super.windows,
    super.macos,
    super.macosArch,
    super.macosReleasePageUrl,
  }) : super(sourceName: tr('自托管'));
}
