import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// 规则模式的 geoip 规则库（0.1.35）。
///
/// 库是 SagerNet/sing-geoip 的 `geoip-cn.db`（只有中国 IP 段，约
/// 210KB；规则模式只用 `geoip: ["cn"]` 这一条，不用 3.6MB 全量库），
/// 随应用打包在 `assets/geoip-cn.db` 里。核心（sing-box）只认磁盘
/// 文件路径、不认 Flutter 资产，所以启动配置前要先把资产拷到应用
/// 支持目录，配置里 `route.geoip.path` 指到拷出来的文件。
///
/// 更新办法：发版前跑 `tool/update_geoip_db.py`（从 sing-geoip 最新
/// Release 下载、验 SHA-256 后写盘）；库旧了只会让新 IP 分错（中国
/// IP 匹配不到就落 final=Proxy，能通、只是走了代理），不会断网。
///
/// 缺库是 loud 失败，不是静默回直连：[ensure] 拷不出来就抛错，
/// CoreService.applyNodes 接住后返回 `ok: false`（旧配置继续跑，
/// 界面显示原因）；SingboxConfigBuilder.build 没拿到路径时也绝不
/// 写 `final=direct`，而是 fail-closed 到 `final=Proxy`（见 builder
/// 的注释）。全局／直连模式不用这个库，库坏了也不影响切过去。
class GeoipDatabase {
  GeoipDatabase({
    Future<ByteData> Function(String path)? assetLoader,
    Future<Directory> Function()? supportDir,
  }) : _assetLoader = assetLoader ?? rootBundle.load,
       _supportDir = supportDir ?? getApplicationSupportDirectory;

  /// 资产路径（pubspec.yaml 里登记过）。
  static const String assetPath = 'assets/geoip-cn.db';

  /// 落盘文件名（与资产同名，一眼认出是哪份库）。
  static const String fileName = 'geoip-cn.db';

  final Future<ByteData> Function(String path) _assetLoader;
  final Future<Directory> Function() _supportDir;

  /// 确保库文件已落盘，返回它的绝对路径（喂给配置的
  /// `route.geoip.path`）。
  ///
  /// 文件已在且与资产逐字节一致时不重写（省一次闪存写入）；缺失或
  /// 内容不一样（应用更新带了新库）时重写。资产读不到或写盘失败时
  /// 抛错——调用方不要吞掉改走直连（见类注释）。
  Future<String> ensure() async {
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
  Future<String?> existingPath() async {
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
