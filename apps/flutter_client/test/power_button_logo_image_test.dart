// 0.1.30：大开关中心图标改成真实 Logo 图。
//
// 用户 2026-11-30 真机报：手绘的 SignalPhilosopherPainter 不像 Logo、
// 有点丑；改成 Logo 本身（assets/logo/logo.png），信号弧也要图里的三道。
// 断言：开关渲染的是 Image（AssetImage logo.png），不是 CustomPaint 的
// SignalPhilosopherPainter；开全彩、关去色变暗。
//
// Golden 首次生成（--update-goldens）后必须人工对照
// assets/logo/logo.png 肉眼验收 48px 与 120px 两档，
// 不得自动通过——golden 只是防回归，不证明像 Logo。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zhexuexi_client/widgets/power_button.dart';

const _nightBg = Color(0xFF070F1C);

Finder _logoImageFinder() => find.byWidgetPredicate(
  (w) =>
      w is Image &&
      w.image is AssetImage &&
      (w.image as AssetImage).assetName == 'assets/logo/logo.png',
);

Finder _painterFinder() => find.byWidgetPredicate(
  (w) => w is CustomPaint && w.painter is SignalPhilosopherPainter,
);

Future<void> _pumpIcon(
  WidgetTester tester, {
  required double size,
  required bool isOn,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        backgroundColor: _nightBg,
        body: Center(
          child: PowerButtonIcon(
            color: const Color(0xFFF4D89A),
            size: size,
            isOn: isOn,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('默认渲染真实 Logo 图，不是手绘 CustomPaint', (tester) async {
    await _pumpIcon(tester, size: 48, isOn: true);
    expect(_logoImageFinder(), findsOneWidget);
    expect(_painterFinder(), findsNothing);
  });

  testWidgets('关态也是 Logo 图（去色变暗），不是手绘', (tester) async {
    await _pumpIcon(tester, size: 48, isOn: false);
    expect(_logoImageFinder(), findsOneWidget);
    expect(_painterFinder(), findsNothing);
  });

  testWidgets('整颗开关：开与关两层都是 Logo 图', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: _nightBg,
          body: const Center(
            child: BreathingPowerButton(
              isOn: false,
              enabled: true,
              onPressed: _noop,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // 亮/暗两层叠加，各一幅 Logo 图。
    expect(_logoImageFinder(), findsNWidgets(2));
    expect(_painterFinder(), findsNothing);
  });

  testWidgets('48px 开态夜晚 golden', (tester) async {
    await _pumpIcon(tester, size: 48, isOn: true);
    await expectLater(
      find.byType(PowerButtonIcon),
      matchesGoldenFile('goldens/power_button_logo_image_48_on_night.png'),
    );
  });

  testWidgets('48px 关态夜晚 golden', (tester) async {
    await _pumpIcon(tester, size: 48, isOn: false);
    await expectLater(
      find.byType(PowerButtonIcon),
      matchesGoldenFile('goldens/power_button_logo_image_48_off_night.png'),
    );
  });

  testWidgets('120px 开态夜晚 golden', (tester) async {
    await _pumpIcon(tester, size: 120, isOn: true);
    await expectLater(
      find.byType(PowerButtonIcon),
      matchesGoldenFile('goldens/power_button_logo_image_120_on_night.png'),
    );
  });

  testWidgets('120px 关态夜晚 golden', (tester) async {
    await _pumpIcon(tester, size: 120, isOn: false);
    await expectLater(
      find.byType(PowerButtonIcon),
      matchesGoldenFile('goldens/power_button_logo_image_120_off_night.png'),
    );
  });

  testWidgets('整颗开关 120px 开态夜晚 golden（看 Logo 在按钮里的比例）', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: _nightBg,
          body: const Center(
            child: BreathingPowerButton(
              isOn: true,
              enabled: true,
              onPressed: _noop,
            ),
          ),
        ),
      ),
    );
    // 呼吸动画在转：泵一帧固定时间，不要 pumpAndSettle（等不到头）。
    await tester.pump(const Duration(milliseconds: 300));
    await expectLater(
      find.byType(BreathingPowerButton),
      matchesGoldenFile('goldens/power_button_logo_image_button_120_on_night.png'),
    );
  });
}

void _noop() {}
