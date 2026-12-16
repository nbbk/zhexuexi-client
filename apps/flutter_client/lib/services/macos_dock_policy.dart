// macOS Dock 图标显隐（0.1.89）：关窗挂后台切 accessory
// 隐藏 Dock 图标、只留状态栏；打开面板恢复 regular。
// 原生侧 AppDelegate 的 MethodChannel 只认 accessory/regular
// 两个固定值。仅 macOS 调用，其余平台直接返回。

import 'dart:io';

import 'package:flutter/services.dart';

const MethodChannel _channel = MethodChannel(
  'com.zhexuexi.client/window_policy',
);

/// 切 activation policy：[accessory] 为 true 隐藏 Dock
/// 图标，false 恢复。失败静默（Dock 还在不影响使用）。
Future<void> setMacosDockHidden(bool accessory) async {
  if (!Platform.isMacOS) return;
  try {
    await _channel.invokeMethod<void>(
      'setActivationPolicy',
      accessory ? 'accessory' : 'regular',
    );
  } catch (_) {
    // 通道未接/系统拒绝时保持现状，不打扰用户。
  }
}
