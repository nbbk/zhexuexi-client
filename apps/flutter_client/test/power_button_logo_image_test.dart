// 0.1.31：大开关中心图标——底图去弧、三道弧单独成层、放大 1.2 倍
// （0.1.32 起 1.3 → 1.2，用户说 1.3 看着有些饱满）。
//
// 用户 2026-12-01 真机报：①开关里 Logo 太小，脸要占开关约三分之二
// （0.1.30 是整图 1:1 盖满，脸只有按钮约 38% 宽、50% 高）；
// ②Logo 右边三道信号弧要恢复以前的动态效果（开时逐圈亮起）。
// 改法：底图是去弧版 logo_no_arcs.png，弧是原图像素切出来的三层
// logo_arc_0/1/2.png（内→外），与底图同尺寸同位置叠加；clip 内
// Transform.scale 1.2 倍（脸高占图 50%，1.2 倍后占按钮约 60%）；
// 开且有呼吸控制器时每道弧透明度跟呼吸走、错开 1/3 周期
// （PowerButtonIcon.arcAlpha，旧手绘同式）。
// 断言：开关渲染的是底图＋三道弧层（不是整张 logo.png、不是手绘
// CustomPaint）；开全彩、关去色变暗；arcAlpha 最暗的那道按 0→1→2
// 轮换。
//
// Golden 首次生成（--update-goldens）后必须人工对照
// assets/logo/logo.png 肉眼验收 48px 与 120px 两档，
// 不得自动通过——golden 只是防回归，不证明像 Logo；
// 脸高占比用 Python 量 golden 里金色像素框高度 ÷ 120 验（目标 ≥60%）。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zhexuexi_client/widgets/power_button.dart';

const _nightBg = Color(0xFF070F1C);

/// 底图（去弧版 Logo）。
Finder _baseImageFinder() => find.byWidgetPredicate(
  (w) =>
      w is Image &&
      w.image is AssetImage &&
      (w.image as AssetImage).assetName == 'assets/logo/logo_no_arcs.png',
);

/// 三道弧层（内→外各一张）。
Finder _arcImageFinder() => find.byWidgetPredicate(
  (w) =>
      w is Image &&
      w.image is AssetImage &&
      (w.image as AssetImage).assetName.startsWith('assets/logo/logo_arc_'),
);

Finder _painterFinder() => find.byWidgetPredicate(
  (w) => w is CustomPaint && w.painter is SignalPhilosopherPainter,
);

Future<void> _pumpIcon(
  WidgetTester tester, {
  required double size,
  required bool isOn,
  Animation<double>? animation,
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
            animation: animation,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('默认渲染底图＋三道弧层，不是整张 logo.png、不是手绘', (tester) async {
    await _pumpIcon(tester, size: 48, isOn: true);
    expect(_baseImageFinder(), findsOneWidget);
    expect(_arcImageFinder(), findsNWidgets(3));
    expect(_painterFinder(), findsNothing);
  });

  testWidgets('关态也是底图＋三道弧层（去色变暗），不是手绘', (tester) async {
    await _pumpIcon(tester, size: 48, isOn: false);
    expect(_baseImageFinder(), findsOneWidget);
    expect(_arcImageFinder(), findsNWidgets(3));
    expect(_painterFinder(), findsNothing);
  });

  testWidgets('整颗开关：开与关两层都是底图＋三道弧层', (tester) async {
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
    // 亮/暗两层叠加，各一幅底图＋三道弧。
    expect(_baseImageFinder(), findsNWidgets(2));
    expect(_arcImageFinder(), findsNWidgets(6));
    expect(_painterFinder(), findsNothing);
  });

  testWidgets('整颗开关：图标尺寸＝按钮直径（脸才占得满盘面）', (tester) async {
    // 0.1.31 回归：PowerButtonIcon 默认只有 48，不传 size 时
    // 120 的盘面里脸只有约 26%，1.3 倍也修不到；必须把按钮直径传进去。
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
    // 开着时呼吸控制器 repeat 不停，pumpAndSettle 永远等不到头；
    // 只泵一帧就够断言图标尺寸（树已建好，与透明度动画无关）。
    await tester.pump();
    final icons = tester.widgetList<PowerButtonIcon>(
      find.byType(PowerButtonIcon),
    );
    expect(icons, hasLength(2));
    for (final icon in icons) {
      expect(icon.size, 120);
    }
  });

  group('arcAlpha 错峰（旧手绘同式）', () {
    test('最暗的那道按 0→1→2 轮换', () {
      expect(PowerButtonIcon.arcAlpha(0, 0), closeTo(0.45, 0.001));
      expect(PowerButtonIcon.arcAlpha(1 / 3, 1), closeTo(0.45, 0.001));
      expect(PowerButtonIcon.arcAlpha(2 / 3, 2), closeTo(0.45, 0.001));
    });

    test('三道不同时最暗、都在 0.45–1.0 之间', () {
      for (final progress in [0.0, 0.25, 0.5, 0.75]) {
        final alphas = [
          for (var i = 0; i < 3; i++)
            PowerButtonIcon.arcAlpha(progress, i),
        ];
        for (final alpha in alphas) {
          expect(alpha, greaterThanOrEqualTo(0.45));
          expect(alpha, lessThanOrEqualTo(1.0));
        }
        // 同一时刻三道不全等（错开 1/3 周期才有逐圈亮起）。
        expect(alphas.toSet().length, greaterThan(1));
      }
    });

    test('进度 0.5 时第 0 道最亮（到 1.0）', () {
      expect(PowerButtonIcon.arcAlpha(0.5, 0), closeTo(1.0, 0.001));
      expect(PowerButtonIcon.arcAlpha(0.5, 1), lessThan(1.0));
      expect(PowerButtonIcon.arcAlpha(0.5, 2), lessThan(1.0));
    });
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

  testWidgets('120px 开态呼吸进度 0.0 相位 golden（第 0 道最暗）', (tester) async {
    await _pumpIcon(
      tester,
      size: 120,
      isOn: true,
      animation: const AlwaysStoppedAnimation<double>(0.0),
    );
    await expectLater(
      find.byType(PowerButtonIcon),
      matchesGoldenFile('goldens/power_button_logo_image_120_on_night_p0.png'),
    );
  });

  testWidgets('120px 开态呼吸进度 0.5 相位 golden（第 0 道最亮）', (tester) async {
    await _pumpIcon(
      tester,
      size: 120,
      isOn: true,
      animation: const AlwaysStoppedAnimation<double>(0.5),
    );
    await expectLater(
      find.byType(PowerButtonIcon),
      matchesGoldenFile('goldens/power_button_logo_image_120_on_night_p50.png'),
    );
  });
}

void _noop() {}
