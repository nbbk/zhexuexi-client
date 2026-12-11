// 0.1.68 回归测试：折射面不再给显式宽高（0.1.66 空白页的根因）。
//
// 根因（已钉死，见 031-invest/068-changes.md）：0.1.66 给折射面 Container
// 加显式宽高（width/height 只在约束紧时给）＋alignment topCenter，会让
// Impeller 整页空白——Linux 桌面 Impeller 窄屏 390×844 已复现：0.1.66
// 代码复现出与用户安卓截图一模一样的故障（四个 tab 在屏幕最上方、下面
// 全是空白深 navy），只把面 Container 的显式宽高回退到 0.1.65 写法即
// 恢复正常。修法：面改走与 LiquidGlass 0.1.66 同款的 Positioned.fill
// （面填满 Stack、内容是唯一的非定位孩子），不再给面显式尺寸。
//
// 诚实说明：折射路径本身在测试环境不可跑（测试光栅器上
// `isShaderFilterSupported` 是 false，RefractiveGlass 一律走 blur 回
// 退），所以本文件守的是回退路径上的同一条几何不变量——面填满格子、
// 不按内容取尺寸；折射路径的回归判据是 Linux 桌面 Impeller 窄屏复现
// （步骤见 068-changes.md §4），不是本文件。本文件在 0.1.65 代码上
// 会红（回退路径的面按内容取尺寸），在 0.1.66／0.1.68 代码上绿。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zhexuexi_client/core/app_theme.dart';
import 'package:zhexuexi_client/widgets/refractive_glass.dart';

/// 玻璃面：子树里带边框＋渐变的那一个 Container（抄
/// glass_face_066_test.dart 的找面法：外层阴影 Container 只有
/// boxShadow、没有 gradient，不算；顶部高光是 DecoratedBox，不是
/// Container）。
Finder faceFinder() => find.byWidgetPredicate((w) {
      if (w is! Container) return false;
      final d = w.decoration;
      return d is BoxDecoration && d.gradient != null && d.border != null;
    });

Future<void> pumpGlass(WidgetTester tester, {required Widget child}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppThemes.night.themeData,
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 114,
            height: 102,
            child: RefractiveGlass(
              borderRadius: 16,
              child: child,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  group('0.1.68 折射面 Positioned.fill（0.1.66 空白页根因）', () {
    testWidgets('面填满格子：内容再短，面也是 114×102，不按内容取尺寸',
        (tester) async {
      // 0.1.65 的行为：面按内容取尺寸，短内容（一个“—”）的面只有
      // 内容宽；0.1.68 的行为：面是 Positioned.fill，填满 114×102。
      await pumpGlass(tester, child: const Text('—'));
      final faces = faceFinder();
      expect(faces, findsOneWidget, reason: '玻璃面应恰有一个');
      expect(tester.getSize(faces.first), const Size(114, 102));
    });

    testWidgets('面填满格子：内容换成长文本，面仍是 114×102', (tester) async {
      await pumpGlass(tester, child: const Text('已用 / 总量 28.8 GB'));
      final faces = faceFinder();
      expect(faces, findsOneWidget, reason: '玻璃面应恰有一个');
      expect(tester.getSize(faces.first), const Size(114, 102));
    });

    testWidgets('没预载 shader 也能渲染：内容可见，不空白、不抛错',
        (tester) async {
      // 不调 RefractiveGlass.precache：program 为 null 时必须走 blur
      // 回退、照常显示内容，而不是空白或抛错（0.1.68 的兜底与之同款：
      // 折射构建任何异常都退回 blur 面）。
      await pumpGlass(tester, child: const Text('兜底'));
      expect(find.text('兜底'), findsOneWidget);
      expect(faceFinder(), findsOneWidget);
    });
  });
}
