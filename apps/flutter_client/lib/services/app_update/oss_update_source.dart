import 'version_json_update_source.dart';
import '../../l10n/l10n.dart';

/// 阿里云 OSS 通道（0.1.37）：版本描述文件是 OSS 上的静态 JSON。
///
/// 地址走远程配置 `update.oss_base_url` / `update.oss_version_path`
/// （如 `https://<bucket>.oss-cn-guangzhou.aliyuncs.com` ＋
/// `/version.json`）；桶地址没配时报“尚未启用”，不发请求。
/// 路径没填时默认 `/version.json`（配了桶地址就能用，不用再填路径）。
///
/// 查版走 [UpdateHttp]（与 GitHub 同款：核心开着先走本机
/// 127.0.0.1:2080 代理，代理不通回落直连；核心没开直接直连）。
/// OSS 是公网地址，走代理与直连都通，不用像自托管那样只直连。
class OssUpdateSource extends VersionJsonUpdateSource {
  OssUpdateSource({
    required super.baseUrl,
    required String versionPath,
    super.http,
    super.dio,
    super.windows,
    super.macos,
    super.macosArch,
    super.macosReleasePageUrl,
  }) : super(
          sourceName: tr('阿里云 OSS'),
          versionPath: versionPath.isEmpty ? '/version.json' : versionPath,
        );
}
