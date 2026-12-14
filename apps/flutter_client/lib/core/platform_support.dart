import 'package:flutter/foundation.dart';

/// 扫码插件（mobile_scanner）支持的平台：Android / iOS / macOS。
/// Windows 与 Linux 插件无实现，入口必须隐藏，点了只会静默失败
/// 或抛 MissingPluginException（0.1.83）。
bool scanSupportedFor(TargetPlatform platform) =>
    platform == TargetPlatform.android ||
    platform == TargetPlatform.iOS ||
    platform == TargetPlatform.macOS;

/// 当前平台能不能扫码（测试可用 debugDefaultTargetPlatformOverride 注入）。
bool get scanSupported => scanSupportedFor(defaultTargetPlatform);
