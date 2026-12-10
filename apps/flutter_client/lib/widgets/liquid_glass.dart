import 'dart:typed_data';
import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import '../core/app_motion.dart';
import '../core/app_theme.dart';
import '../core/app_tokens.dart';
import 'app_icon.dart';

/// 苹果液态玻璃工具库（0.1.62）：样图「液态玻璃 UI 样图」落码用。
///
/// 参数全部取自样图实测值（见 `031-invest/062-changes.md`），不要凭印象改：
/// - 通用玻璃（卡片/导航/置顶栏）：白面渐变 `.62 / .22 / .12`＋`blur(22px)
///   saturate(185%)`；深色档白面 `.20 / .07 / .04`。
/// - 弹窗玻璃（菜单/弹窗/弹层）：白面 `.94 / .90` 不透下限＋`blur(48px)
///   saturate(190%) brightness(1.05)`。
/// - 主弹簧 `cubic-bezier(.34,1.56,.64,1)`、0.5s（见 [AppMotion.spring]）。
///
/// Flutter 里 CSS `blur(Npx)` 与 `ImageFilter.blur(sigma: N)` 按本仓既有
/// 约定 1:1 对应（见 `GlassCard` 0.1.14 的 blur 24）；`saturate`／
/// `brightness` 用 [ColorFilter.matrix]（Rec.709 颜色矩阵）包在
/// [BackdropFilter] 外一层：[ImageFilter.matrix] 是几何变换（只要 16 个
/// 数的 4×4 矩阵），不能接 20 个数的颜色矩阵（0.1.62 实施中踩过这个坑，
/// 直接报 `"matrix4" must have 16 entries`）。饱和层只包模糊后的背景，
/// 面与内容是 Stack 里的兄弟层、不在 [ColorFiltered] 里，不会被改色；
/// 顺序与 CSS `blur() saturate()` 一致（先模糊、后饱和）。
///
/// 结构铁律：所有玻璃浮层（菜单、弹窗、弹层）必须放最外层 Overlay/Stack，
/// 绝不嵌进另一个带模糊或裁剪的祖先里——面板那边已证实嵌套会隔断模糊
/// 采样，客户端不要重演。弹窗/菜单走顶层路由（[showAppDialog]／
/// [showLiquidGlassMenu]），天然满足这一条。
class LiquidGlass extends StatelessWidget {
  const LiquidGlass._({
    super.key,
    this.child = const SizedBox.shrink(),
    required this.solid,
    required this.filter,
    required this.colorFilter,
    required this.gradient,
    required this.borderColor,
    this.borderRadius,
    this.shadowColor,
    this.shadowBlur = 34,
    this.shadowOffset = const Offset(0, 10),
    this.margin,
    this.padding,
  });

  /// 通用玻璃面（卡片/导航/置顶栏）：blur 22＋saturate 1.85。
  factory LiquidGlass.bar({
    Key? key,
    Widget? child,
    double? borderRadius,
    EdgeInsetsGeometry? margin,
    EdgeInsetsGeometry? padding,
  }) {
    return LiquidGlass._(
      key: key,
      solid: false,
      filter: _barFilter,
      colorFilter: _barColorFilter,
      gradient: _barGradient,
      borderColor: _barBorderColor,
      borderRadius: borderRadius,
      shadowColor: _barShadowColor,
      margin: margin,
      padding: padding,
      child: child ?? const SizedBox.shrink(),
    );
  }

  /// 弹窗玻璃面（菜单/弹窗/弹层）：白面 .94/.90 兜底＋blur 48＋saturate 1.90。
  factory LiquidGlass.solid({
    Key? key,
    Widget? child,
    double? borderRadius,
    EdgeInsetsGeometry? margin,
    EdgeInsetsGeometry? padding,
  }) {
    return LiquidGlass._(
      key: key,
      solid: true,
      filter: _solidFilter,
      colorFilter: _solidColorFilter,
      gradient: _solidGradient,
      borderColor: _solidBorderColor,
      borderRadius: borderRadius,
      shadowColor: _solidShadowColor,
      shadowBlur: 48,
      shadowOffset: const Offset(0, 20),
      margin: margin,
      padding: padding,
      child: child ?? const SizedBox.shrink(),
    );
  }

  final Widget child;

  /// true = 弹窗面（白面 .94/.90 兜底），false = 通用面（白面 .62/.22/.12）。
  /// 只影响深色档的渐变底色：深色弹窗面用主题深蓝两档（白 .94 在深色
  /// 底上会整块发亮），深色通用面用白 .20/.07/.04。
  final bool solid;

  /// 模糊滤镜（按亮度在 build 时取，见 [_barFilter]/[_solidFilter]）。
  final ImageFilter Function(Brightness brightness) filter;

  /// 饱和滤镜（只包模糊后的背景，见文件头注释）：通用面 saturate 1.85，
  /// 弹窗面 saturate 1.90＋brightness 1.05。
  final ColorFilter Function(Brightness brightness) colorFilter;

  /// 白面渐变（按亮度取）。
  final LinearGradient Function(Brightness brightness) gradient;

  /// 边框色（按亮度取）。
  final Color Function(Brightness brightness) borderColor;

  /// 圆角（不传时卡片 22、由调用方按样图给：卡片 20–24、胶囊 999、
  /// 弹窗 28、菜单 20）。
  final double? borderRadius;

  /// 外阴影色（按亮度取，null 时不画阴影）。
  final Color Function(Brightness brightness)? shadowColor;

  final double shadowBlur;

  final Offset shadowOffset;

  final EdgeInsetsGeometry? margin;

  final EdgeInsetsGeometry? padding;

  /// 通用玻璃滤镜：blur 22（饱和见 [_barColorFilter]，[ImageFilter.matrix]
  /// 是几何变换、接不了颜色矩阵，不要再往这里拼矩阵）。
  static ImageFilter _barFilter(Brightness brightness) =>
      ImageFilter.blur(sigmaX: 22, sigmaY: 22);

  /// 通用玻璃饱和：saturate 1.85。
  static ColorFilter _barColorFilter(Brightness brightness) =>
      ColorFilter.matrix(_saturationMatrix(1.85));

  /// 弹窗玻璃滤镜：blur 48（饱和＋提亮见 [_solidColorFilter]）。
  static ImageFilter _solidFilter(Brightness brightness) =>
      ImageFilter.blur(sigmaX: 48, sigmaY: 48);

  /// 弹窗玻璃饱和＋提亮：saturate 1.90＋brightness 1.05。
  static ColorFilter _solidColorFilter(Brightness brightness) =>
      ColorFilter.matrix(_saturationMatrix(1.90, 1.05));

  /// 通用玻璃白面：浅色 `.62 / .22 / .12`、深色 `.20 / .07 / .04`
  ///（135deg，三档停在 0 / 42% / 100%）。
  static LinearGradient _barGradient(Brightness brightness) {
    final stops = brightness == Brightness.dark
        ? [0.20, 0.07, 0.04]
        : [0.62, 0.22, 0.12];
    return LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      stops: const [0.0, 0.42, 1.0],
      colors: [
        for (final a in stops) Colors.white.withValues(alpha: a),
      ],
    );
  }

  /// 弹窗玻璃白面：浅色白 `.94 → #F6FAFE .90`、深色用当前主题深蓝两档
  /// `.94 → .90`（深色底上白 .94 会整块发亮，必须用深蓝面）。
  static LinearGradient _solidGradient(Brightness brightness) {
    // 深色档要读主题 token，不能用静态值：调用方在 build 里传。
    // 这里只处理浅色档；深色档由 [_solidGradientFor] 另算。
    return const LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        Color(0xF0FFFFFF),
        Color(0xE6F6FAFE),
      ],
    );
  }

  static Color _barBorderColor(Brightness brightness) =>
      brightness == Brightness.dark
          ? Colors.white.withValues(alpha: 0.28)
          : Colors.white.withValues(alpha: 0.65);

  static Color _solidBorderColor(Brightness brightness) =>
      brightness == Brightness.dark
          ? Colors.white.withValues(alpha: 0.28)
          : Colors.white.withValues(alpha: 0.78);

  static Color _barShadowColor(Brightness brightness) =>
      brightness == Brightness.dark
          ? Colors.black.withValues(alpha: 0.35)
          : const Color(0x290D2642);

  static Color _solidShadowColor(Brightness brightness) =>
      brightness == Brightness.dark
          ? Colors.black.withValues(alpha: 0.40)
          : const Color(0x4D081E3A);

  /// 饱和＋亮度颜色矩阵（4×5 行主序）：先按 Rec.709 亮度算饱和，
  /// 再整体乘亮度。`saturation` 1 为原样，`brightness` 1 为原样。
  /// 给 [ColorFilter.matrix] 用（20 个数）；[ImageFilter.matrix]
  /// 要的是 16 个数的 4×4 几何矩阵，不要混用。
  static Float64List _saturationMatrix(
    double saturation, [
    double brightness = 1.0,
  ]) {
    const lumR = 0.2126;
    const lumG = 0.7152;
    const lumB = 0.0722;
    final s = saturation;
    final b = brightness;
    return Float64List.fromList(<double>[
      (lumR + (1 - lumR) * s) * b,
      (lumG - lumG * s) * b,
      (lumB - lumB * s) * b,
      0,
      0,
      (lumR - lumR * s) * b,
      (lumG + (1 - lumG) * s) * b,
      (lumB - lumB * s) * b,
      0,
      0,
      (lumR - lumR * s) * b,
      (lumG - lumG * s) * b,
      (lumB + (1 - lumB) * s) * b,
      0,
      0,
      0,
      0,
      0,
      1,
      0,
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final radius = BorderRadius.circular(
      borderRadius ?? AppTokens.radiusLarge,
    );
    final tokens = appThemeTokensOf(context);
    // 深色档的弹窗面用当前主题深蓝两档（见 [solid] 注释）。
    final surfaceGradient = solid && brightness == Brightness.dark
        ? LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              tokens.deepBlue.withValues(alpha: 0.94),
              tokens.deepBlueLight.withValues(alpha: 0.90),
            ],
          )
        : gradient(brightness);
    final shadow = shadowColor?.call(brightness);
    return Container(
      margin: margin,
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: shadow == null
            ? null
            : [
                BoxShadow(
                  color: shadow,
                  blurRadius: shadowBlur,
                  offset: shadowOffset,
                ),
              ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(
          children: [
            // 底层：只对模糊后的背景做饱和（＋弹窗面提亮）。面与内容是
            // 上面的兄弟层，不在 ColorFiltered 里，不会被改色。
            Positioned.fill(
              child: ColorFiltered(
                colorFilter: colorFilter(brightness),
                child: BackdropFilter(
                  filter: filter(brightness),
                  child: const SizedBox.expand(),
                ),
              ),
            ),
            Container(
              padding: padding,
              decoration: BoxDecoration(
                gradient: surfaceGradient,
                borderRadius: radius,
                border: Border.all(
                  color: borderColor(brightness),
                  width: 1,
                ),
              ),
              child: Stack(
                children: [
                  // 顶部高光（样图 inset 顶光的等价做法：Flutter 没有 inset
                  // 阴影，用一层顶部渐白盖在面上；不另占布局）。
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: const [0.0, 0.3],
                          colors: [
                            Colors.white.withValues(
                              alpha: brightness == Brightness.dark
                                  ? 0.12
                                  : 0.22,
                            ),
                            Colors.white.withValues(alpha: 0.0),
                          ],
                        ),
                      ),
                    ),
                  ),
                  // 透明 Material：面里的 ListTile/InkWell 要有 Material
                  // 祖先（同 GlassCard 0.1.2 的教训）。
                  Material(
                    type: MaterialType.transparency,
                    borderRadius: radius,
                    clipBehavior: Clip.antiAlias,
                    child: child,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 置顶玻璃栏的高度（AppBar 高＋状态栏高）：各页滚动容器顶部内边距用它，
/// 内容初始在栏下、往上滚时从玻璃下经过。
double liquidGlassTopBarHeight(BuildContext context) =>
    kToolbarHeight + MediaQuery.of(context).padding.top;

/// 各页滚动容器的顶部内边距：玻璃栏高＋16（与页面边距一致）。
EdgeInsets liquidGlassPageTopPadding(BuildContext context) =>
    EdgeInsets.only(top: liquidGlassTopBarHeight(context) + 16);

/// 各页滚动容器的底部内边距：窄屏要给悬浮玻璃底栏留出位置（栏高约 62＋
/// 底边距 16＋呼吸 16≈94，取 96）；宽屏走左侧导航栏，不用留。
EdgeInsets liquidGlassPageBottomPadding(BuildContext context) =>
    MediaQuery.sizeOf(context).width < AppTokens.navBreakpoint
        ? const EdgeInsets.only(bottom: 96)
        : const EdgeInsets.only(bottom: 16);

/// 常驻玻璃顶栏（0.1.62）：各页 AppBar 都用它，不再用深蓝实色 AppBar。
///
/// 玻璃条盖满整个 AppBar 区域（含状态栏那一段），Scaffold 须开
/// `extendBodyBehindAppBar: true`，内容才从玻璃下经过；各页滚动容器
/// 顶部用 [liquidGlassPageTopPadding] 留出栏高。
/// 标题与图标色按亮度走：浅色用主题深蓝、深色用白（玻璃面上可读）。
class LiquidGlassAppBar extends StatelessWidget
    implements PreferredSizeWidget {
  const LiquidGlassAppBar({
    super.key,
    required this.title,
    this.actions,
    this.leading,
    this.centerTitle,
  });

  final Widget title;

  final List<Widget>? actions;

  final Widget? leading;

  final bool? centerTitle;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final tokens = appThemeTokensOf(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final foreground = dark ? Colors.white : tokens.deepBlue;
    return AppBar(
      title: title,
      actions: actions,
      leading: leading,
      centerTitle: centerTitle,
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      foregroundColor: foreground,
      iconTheme: IconThemeData(color: foreground),
      actionsIconTheme: IconThemeData(color: foreground),
      flexibleSpace: LiquidGlass.bar(borderRadius: 0),
    );
  }
}

/// 液态玻璃分段控件（0.1.62）：替代 [SegmentedButton]。
///
/// 底是玻璃条面，选中态是一块白片 thumb（白 .92＋柔和阴影），以
/// left/width .55s 主弹簧滑过去（样图 `.mini-seg` 同款），不是跳变。
/// 选中文字用主题深蓝（白片上可读），未选文字用次要文字色。
class LiquidGlassSegmented<T> extends StatelessWidget {
  const LiquidGlassSegmented({
    super.key,
    required this.segments,
    required this.selected,
    required this.onChanged,
  });

  /// 段定义：值＋文案（等宽排列）。
  final List<({T value, String label})> segments;

  /// 当前选中值（单选）。
  final T selected;

  /// 点选回调；null 时整组禁用。
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = appThemeTokensOf(context);
    final selectedIndex = segments.indexWhere((s) => s.value == selected);
    final index = selectedIndex < 0 ? 0 : selectedIndex;
    final count = segments.length;
    final disabled = onChanged == null;
    final reduceMotion = AppMotion.animationsDisabled(context);
    return LiquidGlass.bar(
      borderRadius: 999,
      padding: const EdgeInsets.all(3),
      child: SizedBox(
        height: 40,
        child: Stack(
          children: [
            // 白片 thumb：按选中段滑过去（.55s 主弹簧；减弱动态时归零）。
            // 不用 LayoutBuilder 量宽：AlertDialog 的 IntrinsicWidth 会
            // 向内容要固有尺寸，LayoutBuilder 在那直接抛
            // “does not support returning intrinsic dimensions”（设置页
            // 自定义规则动作弹窗里真撞上过）。白片宽改走
            // FractionallySizedBox（1/count），固有尺寸不抛错、布局时
            // 照样占满一段。
            AnimatedAlign(
              alignment: count <= 1
                  ? Alignment.center
                  : Alignment(-1 + 2 * index / (count - 1), 0),
              duration: reduceMotion
                  ? Duration.zero
                  : AppMotion.segmentThumb,
              curve: AppMotion.spring,
              child: FractionallySizedBox(
                widthFactor: count == 0 ? 0 : 1 / count,
                heightFactor: 1,
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    color: Colors.white.withValues(alpha: 0.92),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(
                          0x330A2850,
                        ).withValues(alpha: 0.20),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Row(
              children: [
                for (var i = 0; i < count; i++)
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: disabled
                          ? null
                          : () => onChanged!(segments[i].value),
                      child: Center(
                        child: Text(
                          segments[i].label,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: i == index
                                ? tokens.deepBlue
                                : tokens.secondaryText,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 玻璃菜单的一行（0.1.62）：标题栏（不可点）／分隔线／可选项。
typedef LiquidGlassMenuEntry<T> = ({
  String? title,
  bool isDivider,
  T? value,
  String? label,
  Key? key,
});

/// 玻璃菜单（0.1.62）：替代 `showMenu`。
///
/// `showMenu` 的菜单面是实色 Material，做不了背景模糊；这里用
/// `showGeneralDialog`（顶层路由，天然在最外层 Overlay）＋
/// [LiquidGlass.solid] 实面（白面 .94/.90＋blur 48），位置取按下的点、
/// 钳在屏幕内（左右 ≥8px、上下留足菜单高）；打开是 .5s 主弹簧
/// （scale .82＋上移 8px → 归位），与样图新建菜单同款。
/// 菜单项与回调由调用方原样传入，只换皮、不改行为。
Future<T?> showLiquidGlassMenu<T>({
  required BuildContext context,
  required Offset position,
  required List<LiquidGlassMenuEntry<T>> entries,
}) {
  final media = MediaQuery.of(context);
  final screen = media.size;
  const menuWidth = 280.0;
  // 菜单高估算：标题约 3 行 68＋分隔线 9＋每项 48＋上下内边距 12；
  // 估高只用来钳位置，面板本身按内容自适应、超高时内部滚动。
  var estimatedHeight = 12.0;
  for (final entry in entries) {
    if (entry.isDivider) {
      estimatedHeight += 9;
    } else if (entry.title != null) {
      estimatedHeight += 68;
    } else {
      estimatedHeight += 48;
    }
  }
  var left = position.dx;
  if (left + menuWidth > screen.width - 8) {
    left = screen.width - menuWidth - 8;
  }
  if (left < 8) left = 8;
  var top = position.dy;
  if (top + estimatedHeight > screen.height - 8) {
    top = position.dy - estimatedHeight;
  }
  if (top < 8) top = 8;
  final duration = AppMotion.effective(context, AppMotion.springDuration);
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: duration,
    pageBuilder: (context, animation, secondaryAnimation) {
      return Stack(
        children: [
          Positioned(
            left: left,
            top: top,
            width: menuWidth,
            child: LiquidGlass.solid(
              borderRadius: 20,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: screen.height - 16,
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final entry in entries)
                        if (entry.isDivider)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 4),
                            child: Divider(height: 1),
                          )
                        else if (entry.title != null)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                              11,
                              10,
                              11,
                              10,
                            ),
                            child: Text(
                              entry.title!,
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurface,
                              ),
                            ),
                          )
                        else
                          Material(
                            type: MaterialType.transparency,
                            child: InkWell(
                              key: entry.key,
                              borderRadius: BorderRadius.circular(13),
                              hoverColor: const Color(
                                0x170B4DA2,
                              ),
                              onTap: () =>
                                  Navigator.of(context).pop(entry.value),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 11,
                                  vertical: 13,
                                ),
                                child: Text(
                                  entry.label ?? '',
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                          ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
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
          scale: Tween<double>(begin: 0.82, end: 1.0).animate(curved),
          child: SlideTransition(
            position:
                Tween<Offset>(
                  begin: const Offset(0, -0.02),
                  end: Offset.zero,
                ).animate(curved),
            child: child,
          ),
        ),
      );
    },
  );
}

/// 悬浮玻璃底栏胶囊（0.1.62）：窄屏导航用，替代 [BottomNavigationBar]。
///
/// 玻璃条面＋圆角 999，选中态是一块白片 thumb（白 .95→.55 渐变＋柔和
/// 阴影），以 .6s 主弹簧滑到选中项下；未选/选中文字色按亮度走
/// （浅色 `#33506b`／深蓝、深色 `#b9c9da`／白，与样图一致）。
/// Scaffold 须开 `extendBody: true`，各页底部用
/// [liquidGlassPageBottomPadding] 留出位置。
class LiquidGlassBottomNav extends StatelessWidget {
  const LiquidGlassBottomNav({
    super.key,
    required this.currentIndex,
    required this.onTap,
    required this.tabs,
  });

  final int currentIndex;

  final ValueChanged<int> onTap;

  /// 四个 tab（图标＋文案），与旧底栏同一份定义。
  final List<({IconData icon, String label})> tabs;

  @override
  Widget build(BuildContext context) {
    final tokens = appThemeTokensOf(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final selectedColor = dark ? Colors.white : tokens.deepBlue;
    final unselectedColor = dark
        ? const Color(0xFFB9C9DA)
        : const Color(0xFF33506B);
    final count = tabs.length;
    final reduceMotion = AppMotion.animationsDisabled(context);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: LiquidGlass.bar(
          borderRadius: 999,
          padding: const EdgeInsets.all(6),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final thumbWidth = constraints.maxWidth / count;
              return SizedBox(
                height: 52,
                child: Stack(
                  children: [
                    // 白片 thumb：滑到选中项下（.6s 主弹簧）。
                    AnimatedAlign(
                      alignment: count <= 1
                          ? Alignment.center
                          : Alignment(
                              -1 + 2 * currentIndex / (count - 1),
                              0,
                            ),
                      duration: reduceMotion
                          ? Duration.zero
                          : AppMotion.tabThumb,
                      curve: AppMotion.spring,
                      child: SizedBox(
                        width: thumbWidth,
                        height: 52,
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(999),
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.white.withValues(alpha: 0.95),
                                Colors.white.withValues(alpha: 0.55),
                              ],
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(
                                  0x40082E63,
                                ).withValues(alpha: 0.25),
                                blurRadius: 18,
                                offset: const Offset(0, 6),
                              ),
                              const BoxShadow(
                                color: Colors.white,
                                blurRadius: 0,
                                offset: Offset(0, 1),
                                spreadRadius: 0,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Row(
                      children: [
                        for (var i = 0; i < count; i++)
                          Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => onTap(i),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  AppIcon(
                                    icon: tabs[i].icon,
                                    size: AppIconSize.sm,
                                    color: i == currentIndex
                                        ? selectedColor
                                        : unselectedColor,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    tabs[i].label,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: i == currentIndex
                                          ? selectedColor
                                          : unselectedColor,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
