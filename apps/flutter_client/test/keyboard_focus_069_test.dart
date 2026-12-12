import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:zhexuexi_client/widgets/dismiss_keyboard.dart';

/// 0.1.69 第 3(a) 项：点输入框以外的区域收起焦点／键盘。
///
/// 锁死的三条约定（见 lib/widgets/dismiss_keyboard.dart 的注释）：
/// 1. 点输入框获得焦点；点空白处失焦；再点输入框又获得焦点。
/// 2. 点按钮照常触发 onPressed，同时失焦（Listener.onPointerDown 绕过
///    手势竞技场，按钮点的 tap 不会把失焦吞掉——GestureDetector.onTap
///    方案在这里失败过：按钮赢了竞技场，外层 onTap 不触发）。
/// 3. 框内点下不失焦：框内点按与拖选（定位光标、选词）不受影响。
void main() {
  Widget wrap(Widget body) {
    return MaterialApp(
      home: DismissKeyboard(child: Scaffold(body: body)),
    );
  }

  bool fieldHasFocus(WidgetTester tester, {Key? key}) {
    final finder = key == null
        ? find.byType(EditableText)
        : find.descendant(
            of: find.byKey(key),
            matching: find.byType(EditableText),
          );
    return tester.state<EditableTextState>(finder).widget.focusNode.hasFocus;
  }

  testWidgets('点输入框获得焦点，点空白处失焦，再点输入框又获得焦点', (tester) async {
    await tester.pumpWidget(
      wrap(
        const Column(
          children: [
            TextField(key: Key('field')),
            Expanded(child: SizedBox()),
          ],
        ),
      ),
    );
    final field = find.byKey(const Key('field'));
    // 点输入框：获得焦点。
    await tester.tap(field);
    await tester.pump();
    expect(fieldHasFocus(tester), isTrue);
    // 点空白处（测试面默认 800×600，(200,500) 在下方空白区）：失焦。
    // 失焦后 primaryFocus 回到根 FocusScopeNode（不是 null），
    // 所以只断言输入框本身丢了焦点。
    await tester.tapAt(const Offset(200, 500));
    await tester.pump();
    expect(fieldHasFocus(tester), isFalse);
    // 再点输入框：又获得焦点（失焦逻辑没有把输入框点坏）。
    await tester.tap(field);
    await tester.pump();
    expect(fieldHasFocus(tester), isTrue);
  });

  testWidgets('点按钮触发 onPressed，同时失焦', (tester) async {
    var tapped = false;
    await tester.pumpWidget(
      wrap(
        Column(
          children: [
            const TextField(key: Key('field')),
            ElevatedButton(
              onPressed: () => tapped = true,
              child: const Text('按钮'),
            ),
            const Expanded(child: SizedBox()),
          ],
        ),
      ),
    );
    // 先让输入框获得焦点。
    await tester.tap(find.byKey(const Key('field')));
    await tester.pump();
    expect(fieldHasFocus(tester), isTrue);
    // 点按钮：按钮照常触发，同时失焦。
    await tester.tap(find.text('按钮'));
    await tester.pump();
    expect(tapped, isTrue);
    expect(fieldHasFocus(tester), isFalse);
  });

  testWidgets('框内点下不失焦：点按与拖选不受影响', (tester) async {
    await tester.pumpWidget(
      wrap(
        const Column(
          children: [
            TextField(key: Key('field')),
            Expanded(child: SizedBox()),
          ],
        ),
      ),
    );
    final field = find.byKey(const Key('field'));
    await tester.tap(field);
    await tester.pump();
    expect(fieldHasFocus(tester), isTrue);
    // 框内点下（不抬起，模拟拖选的起点）：不失焦。
    final gesture = await tester.startGesture(tester.getCenter(field));
    await tester.pump();
    expect(fieldHasFocus(tester), isTrue);
    // 框内拖动（模拟拖选）：仍不失焦。
    await gesture.moveBy(const Offset(20, 0));
    await tester.pump();
    expect(fieldHasFocus(tester), isTrue);
    await gesture.up();
    await tester.pump();
    expect(fieldHasFocus(tester), isTrue);
  });

  testWidgets('点另一个输入框：旧框失焦，新框获得焦点', (tester) async {
    await tester.pumpWidget(
      wrap(
        const Column(
          children: [
            TextField(key: Key('field1')),
            TextField(key: Key('field2')),
            Expanded(child: SizedBox()),
          ],
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('field1')));
    await tester.pump();
    expect(
      fieldHasFocus(tester, key: const Key('field1')),
      isTrue,
    );
    await tester.tap(find.byKey(const Key('field2')));
    await tester.pump();
    expect(
      fieldHasFocus(tester, key: const Key('field1')),
      isFalse,
    );
    expect(
      fieldHasFocus(tester, key: const Key('field2')),
      isTrue,
    );
  });
}
