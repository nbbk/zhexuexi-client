import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../widgets/refractive_glass.dart';
import 'app_tokens.dart';

/// 全端共用的动效规范：时长统一 200–300ms，别有的快有的慢。
///
/// - 页面切换：淡入＋从右滑入（[fadeSlideRoute] / [appPageRoute]），300ms；
/// - 按压反馈：Material 自带的 splash 与 highlight，或
///   [AnimatedScale] 按压缩放，200ms；
/// - 列表增删：[AnimatedList]，250ms；首次入场逐项间隔 80ms；
/// - 状态切换（选中态、开关开/关）：[AnimatedContainer]，250ms；
/// - 节点进详情（[OpenContainer]）：450ms；
/// - 卡片展开 / 弹窗：300–400ms（[showAppDialog] 用 350ms）。
///
/// 0.1.62 液态玻璃：主弹簧 [spring]（样图 `--spring`
/// `cubic-bezier(.34,1.56,.64,1)`、0.5s）——弹窗、分段滑块、底栏白片、
/// 菜单的进出都走它（[springDuration]／[segmentThumb]／[tabThumb]）；
/// 按压回弹仍用 [press]（200ms，样图按压 .45–.5s 弹簧，见
/// [BreathingPowerButton]）。
///
/// 跟随系统减弱动态：系统开了“减弱动态”时所有动效归零
///（[AppMotion.effective]）；呼吸、转圈等循环动画也停住。
class AppMotion {
  AppMotion._();

  /// 液态玻璃主弹簧（0.1.62）：样图 `--spring`，带回弹的过冲曲线。
  static const Cubic spring = Cubic(0.34, 1.56, 0.64, 1.0);

  /// 底部 sheet 滑入弹簧（0.1.72）：主弹簧的收敛版——过冲从 1.56
  /// 收到 1.25。sheet 是整块平移，行程有几百 dp，主弹簧的过冲量
  /// 换算成位移太夸张（冲过头几十 dp 再落回）；收敛版只轻轻过冲
  /// 一点点，还是弹簧手感，不跳。
  static const Cubic sheetSpring = Cubic(0.34, 1.25, 0.64, 1.0);

  /// 主弹簧时长：0.5s（样图手感）。
  static const Duration springDuration = Duration(milliseconds: 500);

  /// 分段滑块白片滑动时长：.55s 主弹簧。
  static const Duration segmentThumb = Duration(milliseconds: 550);

  /// 底栏白片滑动时长：.6s 主弹簧。
  static const Duration tabThumb = Duration(milliseconds: 600);

  /// 大开关按压缩放时长：.6s 主弹簧（样图 `.orb :active`）。
  static const Duration pressSpring = Duration(milliseconds: 600);

  /// 页面切换时长。
  static const Duration page = Duration(milliseconds: 300);

  /// 按压反馈时长。
  static const Duration press = Duration(milliseconds: 200);

  /// 列表增删过渡时长。
  static const Duration list = Duration(milliseconds: 250);

  /// 状态切换（选中态、开关开/关、渐变淡入淡出）时长。
  static const Duration state = Duration(milliseconds: 250);

  /// 列表首次入场逐项间隔（第 n 行晚 n×80ms 出现，只首次）。
  static const Duration stagger = Duration(milliseconds: 80);

  /// 节点进详情（OpenContainer）时长。
  static const Duration detail = Duration(milliseconds: 450);

  /// 卡片展开 / 弹窗时长。
  static const Duration expand = Duration(milliseconds: 350);

  /// 跟随系统减弱动态：系统开了“减弱动态”时动效归零，
  /// 否则返回原时长。所有动效入口都走它。
  static Duration effective(BuildContext context, Duration duration) {
    return MediaQuery.of(context).disableAnimations ? Duration.zero : duration;
  }

  /// 当前是否减弱动态（循环动画用它决定要不要转）。
  static bool animationsDisabled(BuildContext context) {
    return MediaQuery.of(context).disableAnimations;
  }
}

/// 平滑转场：淡入＋从右滑入（300ms），页面切换不要直接跳变。
/// 多订阅管理页等新开的页面都走这个，不要直接用 [MaterialPageRoute]。
/// iOS 右滑返回见 [appPageRoute]。
PageRouteBuilder<T> fadeSlideRoute<T>(
  WidgetBuilder builder, {
  Duration duration = AppMotion.page,
}) {
  return PageRouteBuilder<T>(
    transitionDuration: duration,
    reverseTransitionDuration: duration,
    pageBuilder: (context, animation, secondaryAnimation) => builder(context),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final fade = CurvedAnimation(parent: animation, curve: Curves.easeOut);
      final slide = Tween<Offset>(
        begin: const Offset(0.08, 0),
        end: Offset.zero,
      ).animate(fade);
      return FadeTransition(
        opacity: fade,
        child: SlideTransition(position: slide, child: child),
      );
    },
  );
}

/// 页面路由（统一入口）：淡入＋轻微右滑，300ms。
///
/// iOS 走 [_FadeSlideCupertinoRoute]（[CupertinoPageRoute] 子类），
/// 转场同样是淡入＋右滑 300ms，但保留原生右滑返回手势；
/// 其他端走 [fadeSlideRoute]。减弱动态时两档时长都归零。
PageRoute<T> appPageRoute<T>(BuildContext context, WidgetBuilder builder) {
  final duration = AppMotion.effective(context, AppMotion.page);
  if (defaultTargetPlatform == TargetPlatform.iOS) {
    return _FadeSlideCupertinoRoute<T>(
      builder: builder,
      routeDuration: duration,
    );
  }
  return fadeSlideRoute<T>(builder, duration: duration);
}

/// iOS 页面路由：淡入＋右滑 300ms，同时保留原生右滑返回。
///
/// [CupertinoPageRoute] 的右滑返回手势与转场实现无关，
/// 只改 [buildTransitions] 不影响手势。
class _FadeSlideCupertinoRoute<T> extends CupertinoPageRoute<T> {
  _FadeSlideCupertinoRoute({
    required super.builder,
    required this.routeDuration,
  });

  final Duration routeDuration;

  @override
  Duration get transitionDuration => routeDuration;

  @override
  Duration get reverseTransitionDuration => routeDuration;

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final fade = CurvedAnimation(parent: animation, curve: Curves.easeOut);
    final slide = Tween<Offset>(
      begin: const Offset(0.08, 0),
      end: Offset.zero,
    ).animate(fade);
    return FadeTransition(
      opacity: fade,
      child: SlideTransition(position: slide, child: child),
    );
  }
}

/// 键盘位移改由路由层统一做（0.1.69 第 3(b) 项）：弹窗整页（含玻璃面与
/// 卡片）随键盘上移，玻璃与卡片不错位；键盘收起时一起落回。
/// 内层 Dialog 自己的 viewInsets 位移由 [showAppDialog] 里
/// MediaQuery.removeViewInsets 中和掉，不然两处位移会叠加。
class _DialogKeyboardPadding extends StatelessWidget {
  const _DialogKeyboardPadding({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final double bottom = MediaQuery.viewInsetsOf(context).bottom;
    return AnimatedPadding(
      padding: EdgeInsets.only(bottom: bottom),
      duration: AppMotion.page,
      curve: Curves.easeOut,
      child: child,
    );
  }
}

/// 弹窗（统一入口）：0.1.62 起是液态玻璃实面＋主弹簧。
///
/// 代替裸 [showDialog]：弹窗不要瞬间跳出来；减弱动态时归零。
/// [builder] 返回的一般是 [AlertDialog]，居中由它自己定。
/// 玻璃实面（[RefractiveGlass] solid 面，白面 .94/.90＋折射）包在透明
/// [AlertDialog] 外：路由本身在顶层 Overlay，模糊采样不受嵌套影响
///（结构铁律）；[AlertDialog] 自身的实色背景用主题覆盖清掉，
/// 否则实色会把玻璃面盖住。
/// 0.1.66：玻璃面贴内容收紧——[AlertDialog] 的外框是 Dialog 的 Align
///（无宽高因子时按进来的全部约束取尺寸，384×833），看得见的 Material
/// 卡片在里面按内容定尺寸（约 280×220）；玻璃面按 child（＝AlertDialog
/// 外框）取尺寸，不收紧，面就画成满屏高（0.1.65 弹窗 383×865 的根因）。
/// 收紧靠 [_DialogGlass]：每帧后量一次看得见的卡片（Dialog 里的第一个
/// Material）的实际尺寸，把玻璃面做成一块同尺寸的盒子、居中叠在卡片
/// 位置上（玻璃与弹窗是 Stack 里的两兄弟，玻璃在下、弹窗在上；弹窗
/// 本身按路由约束正常布局，玻璃不约束它——若把弹窗包进定死尺寸的
/// SizedBox 里量，卡片尺寸就被定死了，节点弹窗展开分组后量到的还是
/// 旧尺寸、玻璃永远长不大）。
/// 不用 [IntrinsicWidth]＋[IntrinsicHeight]：0.1.66 初版就是这么包的，
/// 全量当场红 12 个——节点选择弹窗的 ListView 是
/// RenderShrinkWrappingViewport，向它要固有尺寸直接抛
/// “does not support returning intrinsic dimensions”（SDK viewport.dart；
/// AlertDialog 自己的文档也写了：ListView 这类懒加载件必须包一个定尺寸
/// 的 widget 才能进 AlertDialog）。量已布局好的卡片尺寸（不是固有尺寸）
/// 就没这个问题；卡片尺寸是布局的不动点（短内容按内容定、ListView 在
/// 卡片高度内滚动），量一次就收敛；内容动态变高（节点弹窗展开分组）
/// 时下一帧重新量、玻璃跟着变。
Future<T?> showAppDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) {
  final duration = AppMotion.effective(context, AppMotion.springDuration);
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black54,
    transitionDuration: duration,
    pageBuilder: (context, animation, secondaryAnimation) {
      // 0.1.69 第 3(b) 项：键盘把弹窗内容顶出玻璃面的根因在 Dialog 自己
      // 身上（SDK dialog.dart：Dialog 外层 AnimatedPadding 的 padding
      // ＝ viewInsets ＋ insetPadding——键盘一开卡片整体上移 keyboardH，
      // 而 _DialogGlass 的玻璃面是 Stack 里的兄弟、居中不动，两者错位
      // keyboardH/2；标题甚至会被顶出玻璃面外）。修法是键盘位移改由路由
      // 层统一做（[_DialogKeyboardPadding]，玻璃与卡片一起移），内层
      // Dialog 用 MediaQuery.removeViewInsets 中和它自己的位移；
      // 再给弹窗加 maxHeight（屏高－键盘－上下边距 48），高弹窗不溢出。
      // 两层弹窗叠加时每层路由各做各的位移，键盘已开时后开的那层首帧
      // 就在正确位置（用户 2026-12-12 截图的 exact 流程：管理订阅→
      // 编辑订阅→重命名→点输入框→弹键盘）。
      final media = MediaQuery.of(context);
      final maxHeight = media.size.height - media.viewInsets.bottom - 48;
      return _DialogKeyboardPadding(
        child: Padding(
          // 0.1.64：水平边距回 0.1.61 的 40（AlertDialog 默认 inset；
          // 0.1.62 改成 24 后窄屏弹窗比原来宽 32dp）。
          padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
          child: Center(
            child: ConstrainedBox(
              constraints:
                  BoxConstraints(maxWidth: 480, maxHeight: maxHeight),
              child: _DialogGlass(
                child: Theme(
                  data: Theme.of(context).copyWith(
                    dialogTheme: const DialogThemeData(
                      backgroundColor: Colors.transparent,
                      surfaceTintColor: Colors.transparent,
                      elevation: 0,
                      insetPadding: EdgeInsets.zero,
                    ),
                  ),
                  child: MediaQuery.removeViewInsets(
                    context: context,
                    removeBottom: true,
                    child: Builder(
                      builder: (dialogContext) => builder(dialogContext),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: AppMotion.spring,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.92, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

/// 底部 sheet（统一入口，0.1.72）：从屏幕底部滑出，玻璃实面。
///
/// 用户 2026-12-12 给的参照图：点「界面主题」，选择框从下面滑出、
/// 贴底、四周留小边距、圆角，底下内容糊成色块。与 [showAppDialog]
/// 同一套玻璃实面（[RefractiveGlass] solid 面，半透磨砂、底下内容
/// 糊到不干扰阅读），只是进场方式不同：居中缩放换成底部滑入
/// （[AppMotion.sheetSpring]，减弱动态时归零）。
/// 关法三种：点遮罩、下滑拖拽、内容自己的关闭入口；下滑靠
/// [showModalBottomSheet] 自带的拖拽（内容可滚动时先滚内容，
/// 抓标题区/非滚动区下滑即关，与系统 sheet 一致）。
/// 高度贴内容（不撑满屏），上限屏高减顶部安全区再减 48，
/// 内容超高时由内容自己滚动；宽屏时宽度封顶
/// [AppTokens.desktopContentMaxWidth] 并居中，不横贯整个窗口。
/// [builder] 返回 sheet 的内容（标题＋正文），玻璃面与边距由
/// 这里统一包，内容不要再自己包卡片。
Future<T?> showAppBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) {
  final duration = AppMotion.effective(context, AppMotion.springDuration);
  return showModalBottomSheet<T>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black54,
    isScrollControlled: true,
    sheetAnimationStyle: AnimationStyle(
      duration: duration,
      reverseDuration: duration,
      curve: AppMotion.sheetSpring,
      reverseCurve: Curves.easeInCubic,
    ),
    builder: (sheetContext) {
      final media = MediaQuery.of(sheetContext);
      final maxHeight = media.size.height - media.padding.top - 48;
      return Padding(
        // 参照图：左右与底部各留一圈小边距，sheet 像一块浮在
        // 底部的玻璃卡；底部再叠安全区（手势条不压内容）。
        padding: EdgeInsets.fromLTRB(
          12,
          0,
          12,
          12 + media.padding.bottom,
        ),
        child: Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: AppTokens.desktopContentMaxWidth,
              maxHeight: maxHeight,
            ),
            child: RefractiveGlass(
              solid: true,
              borderRadius: AppTokens.radiusXLarge,
              child: builder(sheetContext),
            ),
          ),
        ),
      );
    },
  );
}

/// 把玻璃面做成跟看得见的卡片一样大的一块、盖在卡片位置上（见 [showAppDialog]）。
///
/// [AlertDialog] 的外框（Dialog 的 Align）是满约束尺寸，玻璃若包在它外面、
/// 按它取尺寸，就会画成满屏高；看得见的卡片（Dialog 里的第一个 [Material]）
/// 才是内容尺寸。本 widget 每帧后量一次卡片尺寸，量到了就把玻璃面做成
/// 一块同尺寸的盒子、居中叠在卡片位置上（玻璃与弹窗是 Stack 里的两兄弟，
/// 玻璃在下、弹窗在上）。
///
/// 玻璃与弹窗必须是两兄弟、不能是父子：若把弹窗包进一个定死成卡片尺寸的
/// SizedBox 里量，卡片尺寸就被这个 SizedBox 定死了——内容再变（节点弹窗
/// 展开分组），量到的还是旧尺寸，玻璃永远长不大（0.1.66 第二版就是这么
/// 冻住的，节点弹窗 8 个测试全红：展开后节点行在 ListView 可视区外，
/// 根本没建出来）。两兄弟时弹窗按路由的有限约束正常布局，卡片尺寸就是
/// 内容的真实尺寸（展开变大、收起变小、ListView 在卡片高度内滚动），
/// 量到的才准；玻璃只是一块按量到的尺寸画的面，跟着变。
///
/// 量的是已布局好的尺寸（[RenderBox.size]），不是固有尺寸——
/// ListView 的固有尺寸量不得（见 showAppDialog 的注释），已布局好的
/// 尺寸量得到。卡片尺寸是布局的不动点：短内容按内容定、ListView 在
/// 卡片高度内滚动，所以量一次就收敛，不会来回抖；只有尺寸真的变了
/// （>0.5 才认，避免浮点抖动）才 setState。内容动态变（节点弹窗展开
/// 分组）时，下一帧重新量，玻璃跟着变。弹窗关掉后 widget 销毁，回调里
/// [State.mounted] 为 false 就停，不再注册。
///
/// 量不到卡片（builder 返回的不是 AlertDialog、或里面没有 Material）
/// 时退回 0.1.65 的做法（满屏玻璃包着弹窗，不崩）；第一帧还没量到时
/// 先只显示弹窗内容（玻璃下一帧才出现，进场动画里看不出来）。
class _DialogGlass extends StatefulWidget {
  const _DialogGlass({required this.child});

  final Widget child;

  @override
  State<_DialogGlass> createState() => _DialogGlassState();
}

class _DialogGlassState extends State<_DialogGlass> {
  final _contentKey = GlobalKey();

  Size? _cardSize;
  bool _measured = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(_measure);
  }

  void _measure(Duration _) {
    if (!mounted) return;
    final size = _findCardSize();
    final first = !_measured;
    _measured = true;
    if (size != null &&
        (_cardSize == null ||
            (size.width - _cardSize!.width).abs() > 0.5 ||
            (size.height - _cardSize!.height).abs() > 0.5)) {
      setState(() => _cardSize = size);
    } else if (first) {
      // 第一次量完（量到卡片或确认没有卡片）：重建一次，离开“还没量到”
      // 的分支（进 Stack 或退回分支）；之后没变化就不再 setState，
      // 不然每帧都重建、停不下来。
      setState(() {});
    }
    WidgetsBinding.instance.addPostFrameCallback(_measure);
  }

  /// Dialog 子树里第一个 [Material] 的已布局尺寸——Dialog.build 里
  /// Align > ConstrainedBox > Material，第一个 Material 就是看得见的卡片；
  /// 卡片里的按钮等 Material 都在它里面，后找到。
  Size? _findCardSize() {
    final element = _contentKey.currentContext;
    if (element == null) return null;
    Element? found;
    void visit(Element e) {
      if (found != null) return;
      if (e.widget is Material) {
        found = e;
        return;
      }
      e.visitChildElements(visit);
    }

    element.visitChildElements(visit);
    final renderObject = found?.renderObject;
    if (renderObject is RenderBox && renderObject.hasSize) {
      final size = renderObject.size;
      if (size.width > 0 && size.height > 0) return size;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final dialog = KeyedSubtree(key: _contentKey, child: widget.child);
    if (!_measured) return dialog;
    if (_cardSize == null) {
      // 没有卡片可量：退回 0.1.65（满屏玻璃包着弹窗）。
      return RefractiveGlass(
        solid: true,
        borderRadius: AppTokens.radiusXLarge,
        child: dialog,
      );
    }
    // 玻璃与弹窗是 Stack 里的两兄弟：玻璃是一块按卡片尺寸做的面，
    // 居中叠在卡片位置上；弹窗本身按路由约束正常布局、不受玻璃约束。
    return Stack(
      alignment: Alignment.center,
      children: [
        SizedBox(
          width: _cardSize!.width,
          height: _cardSize!.height,
          child: RefractiveGlass(
            solid: true,
            borderRadius: AppTokens.radiusXLarge,
            // 玻璃面里没有内容（内容在弹窗那一边画在它上面），
            // 只要一块撑满的面。
            child: const SizedBox.expand(),
          ),
        ),
        dialog,
      ],
    );
  }
}
