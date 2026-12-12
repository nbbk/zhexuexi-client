import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:zhexuexi_client/core/app_motion.dart';
import 'package:zhexuexi_client/core/app_theme.dart';
import 'package:zhexuexi_client/widgets/refractive_glass.dart';

/// 0.1.69 第 3(b) 项：键盘弹出时，弹窗里的输入框必须始终在键盘上方、
/// 仍在弹窗（玻璃面）内可见。
///
/// 回归的根因（SDK dialog.dart 核过）：Dialog 外层 AnimatedPadding 的
/// padding ＝ viewInsets ＋ insetPadding——键盘一开卡片整体上移
/// keyboardH，而 _DialogGlass 的玻璃面是 Stack 里的兄弟、居中不动，
/// 两者错位 keyboardH/2；标题甚至会被顶出玻璃面外（用户 2026-12-12
/// 真机截图：管理订阅→编辑订阅→重命名，键盘占下半屏，重命名弹窗的
/// 输入框贴卡片顶部、下方大段空白、按钮被压到下沿，背后的编辑订阅
/// 弹窗也被顶得只剩一半）。
///
/// 修法（app_motion.dart）：键盘位移改由路由层统一做（玻璃与卡片一起
/// 移），内层 Dialog 用 removeViewInsets 中和它自己的位移。
/// 键盘用 tester.view.viewInsets 模拟（dialog_066_test.dart 同款做法），
/// 断言输入框在玻璃面内、且底边在键盘顶沿之上；单层与叠层都覆盖。
void main() {
  const testSize = Size(800, 600);
  const keyboardHeight = 300.0;

  /// 800×600（测试面默认尺寸），dpr 1.0；用完复位，不污染别的测试。
  void setViewport(WidgetTester tester) {
    tester.view.physicalSize = testSize;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  /// 最小泵：夜晚主题（与真机一致），一个按钮点开弹窗。
  Future<void> pumpHost(WidgetTester tester, Widget home) async {
    setViewport(tester);
    await tester.pumpWidget(
      MaterialApp(theme: AppThemes.night.themeData, home: home),
    );
    await tester.pump();
  }

  /// 键盘开／合后落定：_DialogKeyboardPadding 的位移动画 300ms，
  /// _DialogGlass 的量尺寸回调也在其间完成。
  Future<void> settleKeyboard(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
  }

  /// 断言：输入框在玻璃面内、且底边在键盘顶沿之上。
  void expectFieldVisible(
    WidgetTester tester, {
    required Key fieldKey,
    required double keyboardTop,
  }) {
    final fieldRect = tester.getRect(find.byKey(fieldKey));
    final glassRect = tester.getRect(find.byType(RefractiveGlass).last);
    expect(
      fieldRect.top,
      greaterThanOrEqualTo(glassRect.top - 1.0),
      reason: '输入框顶边不能超出玻璃面顶边（旧 bug：被顶出玻璃面外）',
    );
    expect(
      fieldRect.bottom,
      lessThanOrEqualTo(glassRect.bottom + 1.0),
      reason: '输入框底边不能超出玻璃面底边',
    );
    expect(
      fieldRect.bottom,
      lessThanOrEqualTo(keyboardTop),
      reason: '输入框底边必须在键盘顶沿之上',
    );
  }

  testWidgets('单层弹窗：键盘弹出后输入框仍在玻璃面内、键盘上方', (tester) async {
    const fieldKey = Key('rename-field');
    await pumpHost(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showAppDialog<void>(
              context: context,
              builder: (_) => AlertDialog(
                title: const Text('改名'),
                content: const TextField(key: fieldKey, autofocus: true),
                actions: [
                  TextButton(onPressed: () {}, child: const Text('取消')),
                  TextButton(onPressed: () {}, child: const Text('保存')),
                ],
              ),
            ),
            child: const Text('打开弹窗'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开弹窗'));
    await tester.pumpAndSettle();
    // 键盘没开时：输入框在玻璃面内（sanity，旧代码这里也过）。
    expectFieldVisible(
      tester,
      fieldKey: fieldKey,
      keyboardTop: testSize.height,
    );

    // 键盘打开：viewInsets 底边 300。
    tester.view.viewInsets = const FakeViewPadding(bottom: keyboardHeight);
    await settleKeyboard(tester);
    expectFieldVisible(
      tester,
      fieldKey: fieldKey,
      keyboardTop: testSize.height - keyboardHeight,
    );

    // 键盘收起：输入框回到原位，仍在玻璃面内。
    tester.view.resetViewInsets();
    await settleKeyboard(tester);
    expectFieldVisible(
      tester,
      fieldKey: fieldKey,
      keyboardTop: testSize.height,
    );
  });

  testWidgets('叠层弹窗（用户 exact 流程）：编辑订阅→重命名→键盘，输入框仍在玻璃面内', (
    tester,
  ) async {
    const editFieldKey = Key('edit-link-field');
    const renameFieldKey = Key('rename-field');
    await pumpHost(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showAppDialog<void>(
              context: context,
              builder: (editContext) => AlertDialog(
                // 与真 _EditSubscriptionDialog 一致：内容偏高，scrollable
                // 兜底（键盘压矮可用高度时改走滚动，不溢出）。
                scrollable: true,
                title: const Text('编辑订阅'),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const TextField(key: editFieldKey, maxLines: 3),
                    TextButton(
                      onPressed: () => showAppDialog<void>(
                        context: editContext,
                        builder: (_) => AlertDialog(
                          title: const Text('改名'),
                          content: const TextField(
                            key: renameFieldKey,
                            autofocus: true,
                          ),
                          actions: [
                            TextButton(
                              onPressed: () {},
                              child: const Text('取消'),
                            ),
                            TextButton(
                              onPressed: () {},
                              child: const Text('保存'),
                            ),
                          ],
                        ),
                      ),
                      child: const Text('重命名'),
                    ),
                  ],
                ),
                actions: [
                  TextButton(onPressed: () {}, child: const Text('取消')),
                  TextButton(onPressed: () {}, child: const Text('保存')),
                ],
              ),
            ),
            child: const Text('编辑订阅'),
          ),
        ),
      ),
    );
    // 管理订阅 → 编辑订阅 → 重命名。
    await tester.tap(find.text('编辑订阅'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重命名'));
    await tester.pumpAndSettle();
    expect(find.byKey(renameFieldKey), findsOneWidget);

    // 点输入框、弹键盘：viewInsets 底边 300。
    tester.view.viewInsets = const FakeViewPadding(bottom: keyboardHeight);
    await settleKeyboard(tester);
    // 重命名弹窗（最上层）的输入框在它自己的玻璃面内、键盘上方。
    expectFieldVisible(
      tester,
      fieldKey: renameFieldKey,
      keyboardTop: testSize.height - keyboardHeight,
    );
    // 底下那层编辑订阅弹窗的输入框也在它自己的玻璃面内（两层各做各的位移）。
    final editFieldRect = tester.getRect(find.byKey(editFieldKey));
    final editGlassRect = tester.getRect(find.byType(RefractiveGlass).first);
    expect(editFieldRect.top, greaterThanOrEqualTo(editGlassRect.top - 1.0));
    expect(
      editFieldRect.bottom,
      lessThanOrEqualTo(editGlassRect.bottom + 1.0),
    );
  });
}
