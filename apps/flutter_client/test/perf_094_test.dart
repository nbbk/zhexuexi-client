// 0.1.94 性能定向测试：大开关开态呼吸动画在窗口不可见
// （hidden/paused）时停转、恢复可见续跑；Logo 图片限
// cacheWidth 解码不占全尺寸内存。
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zhexuexi_client/core/app_theme.dart';
import 'package:zhexuexi_client/widgets/power_button.dart';

void main() {
  testWidgets('开态呼吸：可见时转、hidden 停、resumed 续', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemes.byId(AppThemes.defaultId).themeData,
        home: Scaffold(
          body: Center(
            child: BreathingPowerButton(
              isOn: true,
              enabled: true,
              onPressed: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    AnimatedBuilder builder() => tester.widget<AnimatedBuilder>(
      find
          .descendant(
            of: find.byType(BreathingPowerButton),
            matching: find.byType(AnimatedBuilder),
          )
          .last,
    );
    final controller = builder().animation as AnimationController;
    expect(controller.isAnimating, isTrue);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    expect(controller.isAnimating, isFalse);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(controller.isAnimating, isTrue);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(controller.isAnimating, isFalse);
  });

  testWidgets('Logo 图片 cacheWidth 限 512 解码', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: PowerButtonIcon(size: 120, isOn: true)),
      ),
    );
    final images = tester.widgetList<Image>(find.byType(Image)).toList();
    expect(images, isNotEmpty);
    expect(
      images.every(
        (i) => i.image is ResizeImage && (i.image as ResizeImage).width == 512,
      ),
      isTrue,
    );
  });
}
