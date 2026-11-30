// Windows 单实例（0.1.29）的单测：决策逻辑（纯 Dart）与守卫接线
// （fake 包调用，不碰真插件、不碰真窗口）。
//
// 真机行为（第二份进程唤醒已有窗口、不多开；更新流程不受影响）
// 沙箱测不了，由用户真机验，见 029-changes.md。
import 'package:flutter_test/flutter_test.dart';
import 'package:zhexuexi_client/services/windows_single_instance.dart';

/// fake 包调用：[isFirstInstance] 为假时模拟已有实例在跑；
/// [simulateSecondLaunch] 模拟第二份进程启动，触发已登记的唤醒回调。
class _FakeSingleInstanceOps implements SingleInstanceOps {
  _FakeSingleInstanceOps({this.isFirstInstance = true});

  bool isFirstInstance;
  void Function()? onSecondInstance;
  String? pipeName;
  int ensureCalls = 0;

  void simulateSecondLaunch() => onSecondInstance?.call();

  @override
  Future<bool> ensureSingleInstance({
    required String pipeName,
    required void Function() onSecondInstance,
  }) async {
    ensureCalls++;
    this.pipeName = pipeName;
    this.onSecondInstance = onSecondInstance;
    return isFirstInstance;
  }
}

void main() {
  group('SingleInstancePolicy（纯逻辑）', () {
    test('唯一实例 → 继续启动', () {
      expect(
        SingleInstancePolicy().onEnsureResult(true),
        SingleInstanceStartupAction.proceed,
      );
    });

    test('已有实例在跑 → 本进程退出', () {
      expect(
        SingleInstancePolicy().onEnsureResult(false),
        SingleInstanceStartupAction.exit,
      );
    });
  });

  group('WindowsSingleInstanceGuard 接线（fake）', () {
    test('唯一实例：返回 true，管道名固定，不触发唤醒', () async {
      final ops = _FakeSingleInstanceOps();
      final wakeCalls = <String>[];
      final guard = WindowsSingleInstanceGuard(
        ops: ops,
        onSecondInstance: () => wakeCalls.add('wake'),
        // 测试跑在 Linux 上：守卫默认按 Platform.isWindows 短路，
        // Windows 行为须显式把 isWindows 置 true。
        isWindows: () => true,
      );
      expect(await guard.ensureFirstInstance(), isTrue);
      expect(ops.ensureCalls, 1);
      expect(ops.pipeName, WindowsSingleInstanceGuard.pipeName);
      expect(ops.pipeName, 'zhexuexi-single-instance');
      expect(wakeCalls, isEmpty);
    });

    test('已有实例在跑：返回 false（调用方 exit），不触发唤醒', () async {
      final ops = _FakeSingleInstanceOps(isFirstInstance: false);
      final wakeCalls = <String>[];
      final guard = WindowsSingleInstanceGuard(
        ops: ops,
        onSecondInstance: () => wakeCalls.add('wake'),
        isWindows: () => true,
      );
      expect(await guard.ensureFirstInstance(), isFalse);
      expect(ops.ensureCalls, 1);
      // 第二份进程自己不唤醒窗口（唤醒是已有实例那边的事）。
      expect(wakeCalls, isEmpty);
    });

    test('第二份进程启动时：已有实例唤醒窗口（调登记的回调）', () async {
      final ops = _FakeSingleInstanceOps();
      final wakeCalls = <String>[];
      final guard = WindowsSingleInstanceGuard(
        ops: ops,
        onSecondInstance: () => wakeCalls.add('wake'),
        isWindows: () => true,
      );
      expect(await guard.ensureFirstInstance(), isTrue);
      ops.simulateSecondLaunch();
      expect(wakeCalls, ['wake']);
    });

    test('非 Windows：不调包调用，直接返回 true', () async {
      final ops = _FakeSingleInstanceOps();
      final guard = WindowsSingleInstanceGuard(
        ops: ops,
        isWindows: () => false,
      );
      expect(await guard.ensureFirstInstance(), isTrue);
      expect(ops.ensureCalls, 0);
    });

    test('只登记一次：第二次调直接返回 true，不重复调包', () async {
      final ops = _FakeSingleInstanceOps();
      final guard = WindowsSingleInstanceGuard(
        ops: ops,
        isWindows: () => true,
      );
      expect(await guard.ensureFirstInstance(), isTrue);
      expect(await guard.ensureFirstInstance(), isTrue);
      expect(ops.ensureCalls, 1);
    });
  });
}
