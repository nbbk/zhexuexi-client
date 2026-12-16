import 'package:flutter_sing_box/flutter_sing_box.dart';

/// macOS 平台相关常量（文件名 / 资产路径）。
abstract class MacosConstants {
  /// sing-box 内核可执行文件名（无扩展名，CI 编 darwin 版放进资产）。
  static const String singBoxFileName = 'sing-box';

  /// sing-box 资产路径。CI 按目标架构（arm64 / x64 分开出 DMG）
  /// 把对应架构的打补丁版二进制放到这个位置，运行时不分架构。
  static const String singBoxAsset =
      '${FlutterSingBoxConstants.assetBasePath}macos/$singBoxFileName';

  /// 核心进程 pid 文件名（崩溃自愈：下次启动认出上次遗留的核心）。
  static const String corePidFileName = 'sing-box.pid';

  /// 系统代理原设置备份文件名（开启前存、关闭时按它恢复）。
  static const String systemProxyBackupFileName = 'system-proxy-backup.json';

  /// TUN 的 DNS 原设置备份文件名（0.1.89，开启前存、关闭恢复）。
  static const String dnsBackupFileName = 'dns-backup.json';
}
