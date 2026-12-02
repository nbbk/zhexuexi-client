import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// 规则模式的 geoip 规则集（0.1.36）与 geosite 规则集（0.1.37）。
///
/// geoip 库是 SagerNet/sing-geoip 的 `geoip-cn.db`（只有中国 IP 段，约
/// 210KB；规则模式只用 `geoip-cn` 这一条规则集，不用 3.6MB 全量库）
/// 经 sing-box `rule-set compile` 编成的二进制 `geoip-cn.srs`
/// （约 34KB），随应用打包在 `assets/geoip-cn.srs` 里。核心
/// （sing-box）只认磁盘文件路径、不认 Flutter 资产，所以启动配置
/// 前要先把资产拷到应用支持目录，配置里 `route.rule_set` 的
/// geoip-cn 这一项用 `type: local` + `format: binary` + `path`
/// 指到拷出来的文件。
///
/// geosite 库（0.1.37）同理：SagerNet/sing-geosite 的 `geosite-cn.db`
///（中国域名表，约 281KB），经 `sing-box geosite export
/// geolocation-cn`（注意：这个库里的分类名是 `geolocation-cn`，
/// 不是 `cn`，export cn 会报 `code cn not exists!`）再
/// `rule-set compile` 编成 `geosite-cn.srs`（约 58KB，18,652 个
/// 域名），随应用打包在 `assets/geosite-cn.srs` 里。规则模式里
/// geoip-cn 按 IP 分、geosite-cn 按域名分，两条规则都指向 direct。
///
/// 为什么是 .srs 不是 .db（0.1.36 的教训）：0.1.35 配的是内联
/// `geoip` 规则，sing-box 1.12 起这个字段直接作废——规则里只要
/// 带 geoip 就报 `geoip database is deprecated in sing-box 1.8.0
/// and removed in sing-box 1.12.0`，跟 `route.geoip.path` 配没配、
/// 库文件对不对都无关；真机 Windows 与安卓都因此起不来。1.12+ 的
/// 正途是 rule_set，所以改成编译好的二进制规则集。
///
/// 更新办法：发版前跑 `tool/update_geoip_db.py`（geoip）与
/// `tool/update_geosite_db.py`（geosite，从 sing-geosite 最新
/// Release 下载 geosite-cn.db、验 SHA-256，再经 sing-box 导出＋编译
/// 成 `assets/geosite-cn.srs`）；库旧了只会让新域名／新 IP 分错
/// （匹配不到就落 final=Proxy，能通、只是走了代理），不会断网。
///
/// 缺库是 loud 失败，不是静默回直连：[ensure] / [ensureGeosite]
/// 拷不出来就抛错，CoreService.applyNodes 接住后返回 `ok: false`
///（旧配置继续跑，界面显示原因）；SingboxConfigBuilder.build 没拿
/// 到路径时也绝不写 `final=direct`，而是 fail-closed 到
/// `final=Proxy`（见 builder 的注释）。全局／直连模式不用这两个库，
/// 库坏了也不影响切过去。
class GeoipDatabase {
  GeoipDatabase({
    Future<ByteData> Function(String path)? assetLoader,
    Future<Directory> Function()? supportDir,
  }) : _assetLoader = assetLoader ?? rootBundle.load,
       _supportDir = supportDir ?? getApplicationSupportDirectory;

  /// 资产路径（pubspec.yaml 里登记过）。
  static const String assetPath = 'assets/geoip-cn.srs';

  /// 落盘文件名（与资产同名，一眼认出是哪份库）。
  static const String fileName = 'geoip-cn.srs';

  /// geosite 资产路径（0.1.37，pubspec.yaml 里登记过）。
  static const String geositeAssetPath = 'assets/geosite-cn.srs';

  /// geosite 落盘文件名（与资产同名）。
  static const String geositeFileName = 'geosite-cn.srs';

  final Future<ByteData> Function(String path) _assetLoader;
  final Future<Directory> Function() _supportDir;

  /// 确保库文件已落盘，返回它的绝对路径（喂给配置的
  /// `route.rule_set` 里 geoip-cn 这一项的 `path`）。
  ///
  /// 文件已在且与资产逐字节一致时不重写（省一次闪存写入）；缺失或
  /// 内容不一样（应用更新带了新库）时重写。资产读不到或写盘失败时
  /// 抛错——调用方不要吞掉改走直连（见类注释）。
  Future<String> ensure() => _ensureFile(assetPath, fileName);

  /// 确保 geosite 库文件已落盘，返回它的绝对路径（喂给配置的
  /// `route.rule_set` 里 geosite-cn 这一项的 `path`）。语义与
  /// [ensure] 相同：拷不出来就抛错，调用方 loud 失败。
  Future<String> ensureGeosite() =>
      _ensureFile(geositeAssetPath, geositeFileName);

  Future<String> _ensureFile(String assetPath, String fileName) async {
    final dir = await _supportDir();
    final file = File('${dir.path}/$fileName');
    final asset = await _assetLoader(assetPath);
    final bytes = asset.buffer.asUint8List(
      asset.offsetInBytes,
      asset.lengthInBytes,
    );
    if (await file.exists()) {
      final current = await file.readAsBytes();
      if (_bytesEqual(current, bytes)) return file.path;
    }
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  /// 库文件已落盘时返回它的绝对路径，没有时返回 null（只读，不写盘）。
  ///
  /// 给诊断导出用：诊断快照要忠实于当前生成配置，有库就带上路径、
  /// 没库（从没生成过配置）就按没路径的 fail-closed 形态出快照。
  Future<String?> existingPath() => _existingFile(fileName);

  /// geosite 库文件已落盘时返回它的绝对路径，没有时返回 null（只读，
  /// 不写盘）。给诊断导出用，与 [existingPath] 同理。
  Future<String?> existingGeositePath() =>
      _existingFile(geositeFileName);

  Future<String?> _existingFile(String fileName) async {
    final dir = await _supportDir();
    final file = File('${dir.path}/$fileName');
    return await file.exists() ? file.path : null;
  }

  static bool _bytesEqual(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
