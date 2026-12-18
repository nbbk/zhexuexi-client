// 0.1.99 定向测试：窗口失焦（inactive）但可见时首页实时
// 速率照常刷新，最小化/挂后台（hidden/paused）才停渲染。
import 'dart:ui' show AppLifecycleState;

import 'package:flutter_test/flutter_test.dart';
import 'package:zhexuexi_client/core/app_visibility.dart';

void main() {
  group('lifecycleAllowsRealtime', () {
    test('resumed（当前窗口）允许实时刷新', () {
      expect(lifecycleAllowsRealtime(AppLifecycleState.resumed), isTrue);
    });

    test('inactive（失焦但可见）允许实时刷新', () {
      // Windows 切到别的窗口时 Flutter 投递 inactive，
      // 窗口仍在屏幕上，实时速率必须照常变动。
      expect(lifecycleAllowsRealtime(AppLifecycleState.inactive), isTrue);
    });

    test('hidden（最小化/关窗挂后台）停渲染省电', () {
      expect(lifecycleAllowsRealtime(AppLifecycleState.hidden), isFalse);
    });

    test('paused（切后台）停渲染省电', () {
      expect(lifecycleAllowsRealtime(AppLifecycleState.paused), isFalse);
    });

    test('detached 停渲染', () {
      expect(lifecycleAllowsRealtime(AppLifecycleState.detached), isFalse);
    });

    test('null（启动初期未投递）按可见处理', () {
      expect(lifecycleAllowsRealtime(null), isTrue);
    });
  });
}
