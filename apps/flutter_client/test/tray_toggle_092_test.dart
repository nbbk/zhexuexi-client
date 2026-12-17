// 托盘/状态栏「系统代理」对称主开关语义（0.1.92）：
// 目标按点击时真实状态（applied 回读）翻转，不按偏好翻转。
// 覆盖常态点两次才开、代理开启关不掉、残留清理、回读不可用
// 回落、连续两次点击目标翻转两次。

import 'package:flutter_test/flutter_test.dart';
import 'package:zhexuexi_client/services/windows_tray_controller.dart';

void main() {
  group('traySystemProxyTarget（0.1.92）', () {
    test('核心关＋偏好开＋applied 关（常态）：目标开，一次到位', () {
      expect(
        traySystemProxyTarget(
          coreRunning: false,
          preference: true,
          applied: false,
        ),
        isTrue,
      );
    });

    test('核心开＋applied 开：目标关（停核心，偏好不动）', () {
      expect(
        traySystemProxyTarget(
          coreRunning: true,
          preference: true,
          applied: true,
        ),
        isFalse,
      );
      // 偏好关但 applied 开（手动/残留叠加）同样目标关。
      expect(
        traySystemProxyTarget(
          coreRunning: true,
          preference: false,
          applied: true,
        ),
        isFalse,
      );
    });

    test('核心没跑但 applied 残留开：目标关（清残留）', () {
      expect(
        traySystemProxyTarget(
          coreRunning: false,
          preference: true,
          applied: true,
        ),
        isFalse,
      );
      expect(
        traySystemProxyTarget(
          coreRunning: false,
          preference: false,
          applied: true,
        ),
        isFalse,
      );
    });

    test('核心开＋applied 关（只 TUN/系统代理未应用）：目标开', () {
      expect(
        traySystemProxyTarget(
          coreRunning: true,
          preference: false,
          applied: false,
        ),
        isTrue,
      );
      expect(
        traySystemProxyTarget(
          coreRunning: true,
          preference: true,
          applied: false,
        ),
        isTrue,
      );
    });

    test('核心关＋偏好关＋applied 关：目标开', () {
      expect(
        traySystemProxyTarget(
          coreRunning: false,
          preference: false,
          applied: false,
        ),
        isTrue,
      );
    });

    test('applied null 回落核心＋偏好', () {
      // 核心开＋偏好开 → 真实开 → 目标关。
      expect(
        traySystemProxyTarget(
          coreRunning: true,
          preference: true,
          applied: null,
        ),
        isFalse,
      );
      // 核心开＋偏好关 → 真实关 → 目标开。
      expect(
        traySystemProxyTarget(
          coreRunning: true,
          preference: false,
          applied: null,
        ),
        isTrue,
      );
      // 核心关（偏好开/关都一样）→ 真实关 → 目标开。
      expect(
        traySystemProxyTarget(
          coreRunning: false,
          preference: true,
          applied: null,
        ),
        isTrue,
      );
      expect(
        traySystemProxyTarget(
          coreRunning: false,
          preference: false,
          applied: null,
        ),
        isTrue,
      );
    });

    test('连续两次点击：目标翻转两次（串行队列执行时现算）', () {
      // 常态起步：核心关、偏好开、applied 关。
      var coreRunning = false;
      var preference = true;
      var applied = false;
      // 第一次点击：目标开 → 记偏好开＋联动启动核心，
      // applied 随核心启动落地为开。
      final first = traySystemProxyTarget(
        coreRunning: coreRunning,
        preference: preference,
        applied: applied,
      );
      expect(first, isTrue);
      preference = true;
      coreRunning = true;
      applied = true;
      // 第二次点击（排队到第一次执行完才算）：目标关 →
      // 停核心、偏好保持开、applied 恢复为关。
      final second = traySystemProxyTarget(
        coreRunning: coreRunning,
        preference: preference,
        applied: applied,
      );
      expect(second, isFalse);
      coreRunning = false;
      applied = false;
      // 第三次点击回到开：偏好未被关掉，一次到位不打转。
      expect(
        traySystemProxyTarget(
          coreRunning: coreRunning,
          preference: preference,
          applied: applied,
        ),
        isTrue,
      );
    });
  });
}
