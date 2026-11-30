// 0.1.31：测速核心子进程登记（退出收尾杀孤儿）的测试。
//
// 真进程（sleep）实测：登记 → killAll 杀掉 → 不在册；
// 自然退出的进程自己摘掉。只在非 Windows 跑（sleep 是 Unix 命令）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zhexuexi_client/core/measurement_core_tracker.dart';

void main() {
  setUp(MeasurementCoreTracker.resetForTest);
  tearDown(MeasurementCoreTracker.resetForTest);

  test('killAll 杀掉登记在册的子进程', () async {
    final process = await Process.start('sleep', ['30']);
    MeasurementCoreTracker.track(process);
    expect(MeasurementCoreTracker.liveCount, 1);
    await MeasurementCoreTracker.killAll();
    expect(MeasurementCoreTracker.liveCount, 0);
    final code = await process.exitCode;
    // 被 kill 掉：退出码不是 0（SIGTERM 下 Dart 报 -15）。
    expect(code, isNot(0));
  });

  test('没有登记时 killAll 是空操作', () async {
    await MeasurementCoreTracker.killAll();
    expect(MeasurementCoreTracker.liveCount, 0);
  });

  test('自然退出的进程自己从登记里摘掉', () async {
    final process = await Process.start('sleep', ['0']);
    MeasurementCoreTracker.track(process);
    await process.exitCode;
    // 给 exitCode 的 then 回调一拍跑完。
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(MeasurementCoreTracker.liveCount, 0);
  });
}
