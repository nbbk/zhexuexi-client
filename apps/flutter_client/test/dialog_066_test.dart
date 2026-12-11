// 0.1.66 复现测试：弹窗几乎满屏高、颜色与主题不搭（bug ③）。
//
// 现象（用户 2026-12-11 Windows 截图实测）：点首页“当前出口”卡片弹出的
// 详情弹窗，框是 383×865（窗口才 464×881），内容只有标题＋两行字＋
// 一个“关闭”，全挤在框中间；以前是贴着内容的小弹窗。用户原话：
// “现在所有弹窗都是直接弹窗整个屏幕这么大，跟以前也不一样，
// 并且颜色和主题也不搭”。
//
// 根因（已核 SDK 代码）：弹窗面不是内容撑高的，是 Dialog 自身撑高的——
// Dialog.build 里 dialogChild 外包了一层 Align（无 widthFactor／
// heightFactor 时 RenderAlign 按 constraints.biggest 取尺寸），
// AlertDialog 的外框＝进来的全部约束（384×833），而看得见的 Material
// 卡片在里面按内容定尺寸（约 280×200）；玻璃面（RefractiveGlass／
// LiquidGlass）包在 AlertDialog 外面、按 child（＝AlertDialog 外框）
// 取尺寸，于是面也画成 384×833。0.1.61 没有外层玻璃，Align 的透明
// 外框看不见，只剩内容卡片，所以看着是小弹窗。
//
// 二分（本文件 V2／V3，修前修后都应成立，是根因证据不是回归门）:
// - V2：玻璃换成普通 Container，高度照样 384×833——不是玻璃层在撑高；
// - V3：裸 showDialog＋AlertDialog，看得见的 Material 卡片只有约 200 高
//   ——卡片本身就是贴内容的，是外框（Align）在撑高。
//
// 修法（showAppDialog，唯一入口，不逐个弹窗改）：玻璃里面包一层
// _DialogGlass（app_motion.dart）——每帧后量一次看得见的卡片
// （Dialog 里的第一个 Material）的实际尺寸，把玻璃面做成一块同尺寸
// 的盒子、居中叠在卡片位置上（玻璃与弹窗是 Stack 里的两兄弟，玻璃
// 在下、弹窗在上；弹窗本身按路由约束正常布局，玻璃不约束它）。
// 量的是已布局好的尺寸，不是固有尺寸：0.1.66 初版用的是
// IntrinsicWidth＋IntrinsicHeight，全量当场红 12 个——节点选择弹窗的
// ListView 是 RenderShrinkWrappingViewport，向它要固有尺寸直接抛
// “does not support returning intrinsic dimensions”（AlertDialog 自己的
// 文档也写了：ListView 这类懒加载件必须包一个定尺寸的 widget 才能进
// AlertDialog）。第二版把弹窗包进定死尺寸的 SizedBox 里量也错了：
// 卡片尺寸被 SizedBox 定死，节点弹窗展开分组后量到的还是旧尺寸、
// 玻璃永远长不大，节点行在 ListView 可视区外没建出来，8 个测试红。
// 两兄弟的做法量到的是弹窗正常布局下的真实卡片尺寸，展开变大、
// 收起变小，玻璃跟着变。
// 主测试须多 pump 一次：第一帧玻璃还没出现（还没量），post-frame
// 回调量到卡片后 setState，第二帧才出现并收紧。
//
// 颜色（③b）：弹窗面深色档现在是主题深蓝两档（deepBlue .94／
// deepBlueLight .90），在夜晚底 #061B3D 上是一块亮蓝平板，跟主题不搭；
// 改成跟主题走的深 navy 面（background .94／backgroundGradient[1] .90）。
// 本测试断言夜晚主题下弹窗面渐变的第一档是 background（#061B3D），
// 不是 deepBlue（#082E63）。
//
// 视口 464×881（用户 Windows 截图的窗口尺寸），dpr 1.0。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zhexuexi_client/core/app_motion.dart';
import 'package:zhexuexi_client/core/app_theme.dart';
import 'package:zhexuexi_client/services/nodes_notifier.dart';
import 'package:zhexuexi_client/widgets/egress_detail_dialog.dart';
import 'package:zhexuexi_client/widgets/refractive_glass.dart';

/// 节点列表桩：空节点、无 userinfo（EgressDetailDialog 只读 selectedNode，
/// 为 null 时显示“未选择”＋“还没检测”，内容仍是短的两行字）。
class _StubNodesNotifier extends NodesNotifier {
  @override
  NodesState build() =>
      const NodesState(nodes: [], status: NodesStatus.loaded);
}

void main() {
  /// 464×881（用户 Windows 截图的窗口尺寸）。
  void setViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(464, 881);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  /// 玻璃面 decoration：子树里带渐变＋边框的第一个 Container
  /// （抄 liquid_glass_test.dart 的 _glassDecoration）。
  BoxDecoration? glassDecoration(WidgetTester tester) {
    final containers = tester.widgetList<Container>(find.byType(Container));
    for (final c in containers) {
      final d = c.decoration;
      if (d is BoxDecoration && d.gradient is LinearGradient) {
        return d;
      }
    }
    return null;
  }

  /// 最小泵：一个按钮，点开 showAppDialog＋EgressDetailDialog。
  Future<void> pumpDialogHost(
    WidgetTester tester, {
    AppThemeDefinition theme = AppThemes.night,
  }) async {
    setViewport(tester);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [nodesProvider.overrideWith(() => _StubNodesNotifier())],
        child: MaterialApp(
          theme: theme.themeData,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showAppDialog<void>(
                  context: context,
                  builder: (context) => const EgressDetailDialog(),
                ),
                child: const Text('打开弹窗'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('打开弹窗'));
    // showAppDialog 是 500ms 主弹簧转场，600ms 后落定。
    await tester.pump(const Duration(milliseconds: 600));
  }

  group('弹窗高度贴内容（0.1.66，bug ③a）', () {
    testWidgets('showAppDialog＋EgressDetailDialog：面高贴内容，不满屏', (
      tester,
    ) async {
      await pumpDialogHost(tester);
      // _DialogGlass 第一帧还没玻璃（还没量），post-frame 量到卡片后
      // setState，第二帧玻璃才出现并收紧（多 pump 一次防抖）。
      await tester.pump();
      await tester.pump();
      expect(find.text('当前出口'), findsOneWidget);
      expect(find.text('还没检测，点卡片上的检测先测一次'), findsOneWidget);
      final glassSize = tester.getSize(find.byType(RefractiveGlass));
      // 看得见的卡片（Dialog 里的第一个 Material）；AlertDialog 外框
      // （Dialog 的 Align）仍是满约束尺寸——两兄弟做法里弹窗本身按路由
      // 约束正常布局，只有玻璃面是贴内容的，不以外框论。
      final cardSize = tester.getSize(
        find
            .descendant(
              of: find.byType(Dialog),
              matching: find.byType(Material),
            )
            .first,
      );
      // ignore: avoid_print
      print('0.1.66 弹窗玻璃面: $glassSize，看见的卡片: $cardSize');
      // 修前：玻璃面 384×833（视口 464×881 减 Padding 40／24）；
      // 修后：玻璃面贴卡片，宽＜400、高＜400，且与卡片同尺寸。
      expect(glassSize.width, lessThan(400));
      expect(glassSize.height, lessThan(400));
      expect(cardSize.width, lessThan(400));
      expect(cardSize.height, lessThan(400));
      expect(glassSize.width, closeTo(cardSize.width, 1));
      expect(glassSize.height, closeTo(cardSize.height, 1));
    });

    testWidgets('二分 V2：玻璃换普通 Container，高度照样满屏（不是玻璃层在撑高）', (
      tester,
    ) async {
      // 复刻 showAppDialog 的 pageBuilder，只把 RefractiveGlass 换成
      // 普通 Container：Container 同样按 child（AlertDialog 外框）取尺寸。
      setViewport(tester);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [nodesProvider.overrideWith(() => _StubNodesNotifier())],
          child: MaterialApp(
            theme: AppThemes.night.themeData,
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showGeneralDialog<void>(
                    context: context,
                    barrierDismissible: true,
                    barrierLabel: MaterialLocalizations.of(
                      context,
                    ).modalBarrierDismissLabel,
                    barrierColor: Colors.black54,
                    transitionDuration: const Duration(milliseconds: 500),
                    pageBuilder: (context, animation, secondaryAnimation) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 40,
                          vertical: 24,
                        ),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 480),
                            child: Container(
                              key: const Key('dialog-066-plain-shell'),
                              child: Theme(
                                data: Theme.of(context).copyWith(
                                  dialogTheme: const DialogThemeData(
                                    backgroundColor: Colors.transparent,
                                    surfaceTintColor: Colors.transparent,
                                    elevation: 0,
                                    insetPadding: EdgeInsets.zero,
                                  ),
                                ),
                                child: const EgressDetailDialog(),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                  child: const Text('打开弹窗'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('打开弹窗'));
      await tester.pump(const Duration(milliseconds: 600));
      final shellSize = tester.getSize(
        find.byKey(const Key('dialog-066-plain-shell')),
      );
      // ignore: avoid_print
      print('0.1.66 二分 V2 普通 Container 壳: $shellSize');
      // 玻璃不在场，高度仍接近视口高（833）——撑高的是 Dialog 的 Align，
      // 不是玻璃层。
      expect(shellSize.height, greaterThan(700));
    });

    testWidgets('二分 V3：裸 showDialog＋AlertDialog，看得见的卡片只有约 200 高', (
      tester,
    ) async {
      setViewport(tester);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [nodesProvider.overrideWith(() => _StubNodesNotifier())],
          child: MaterialApp(
            theme: AppThemes.night.themeData,
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (context) => const EgressDetailDialog(),
                  ),
                  child: const Text('打开弹窗'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('打开弹窗'));
      await tester.pump(const Duration(milliseconds: 600));
      // Dialog 外框（Align）仍是满约束高；卡片 Material（第一个
      // Material 后代）是内容高。
      final dialogSize = tester.getSize(find.byType(Dialog));
      final cardSize = tester.getSize(
        find
            .descendant(
              of: find.byType(Dialog),
              matching: find.byType(Material),
            )
            .first,
      );
      // ignore: avoid_print
      print('0.1.66 二分 V3 Dialog 外框: $dialogSize，可见卡片: $cardSize');
      expect(dialogSize.height, greaterThan(700));
      expect(cardSize.height, lessThan(400));
    });
  });

  group('弹窗面颜色跟主题走（0.1.66，bug ③b）', () {
    testWidgets('夜晚主题弹窗面是深 navy（background），不是亮蓝平板（deepBlue）', (
      tester,
    ) async {
      await pumpDialogHost(tester, theme: AppThemes.night);
      // 玻璃第一帧还没出现（见主测试的注释），多 pump 一次等它出来。
      await tester.pump();
      await tester.pump();
      final decoration = glassDecoration(tester);
      expect(decoration, isNotNull);
      final gradient = decoration!.gradient as LinearGradient;
      // ignore: avoid_print
      print('0.1.66 弹窗面渐变: ${gradient.colors}');
      expect(gradient.colors, [
        // 0.94／0.90 是 double 档位（withValues 直传），不要写死 8 位
        // 十六进制（见 liquid_glass_test.dart 同款注释）。
        AppThemes.night.tokens.background.withValues(alpha: 0.94),
        AppThemes.night.tokens.backgroundGradient[1].withValues(alpha: 0.90),
      ]);
    });
  });
}
