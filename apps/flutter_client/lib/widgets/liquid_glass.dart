import 'dart:typed_data';
import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import '../core/app_motion.dart';
import '../core/app_theme.dart';
import '../core/app_tokens.dart';
import 'refractive_glass.dart';

/// 苹果液态玻璃工具库（0.1.62 起，0.1.63 修）：样图「液态玻璃 UI 样图」落码用。
///
/// 参数全部取自样图实测值（见 `031-invest/062-changes.md` 与
/// `031-invest/063-changes.md`，样图检查 inspection_id
/// `18f7d645-5df5-4a32-b7b2-ef8ff8b5c788`），0.1.64 按用户反馈往回收
/// （不要凭印象改）：
/// - 通用玻璃（卡片/导航/置顶栏）：暗色白面渐变 0.1.95
///   `[.18 / .08 / .04]`＋`blur(22px) saturate(185%)`，暗色边框白
///   `.20`、顶部高光 `.06`，外阴影 `0 10px 34px rgba(13,38,66,.16)`。
///   0.1.94 撤折射后暗色回退到 0.1.64 的 blur 面 `[.42 / .15 / .08]`
///   ＋边框 `.45`＋高光 `.14`，而原折射面暗色白只有
///   `.10 / .04 / .02`——白了约四倍，真机暗色十套卡片发白刺眼；
///   0.1.95 顶档降 57%、中/末档约降一半，仍略高于原折射面
///   （blur 面没有折射边缘补层次），过渡保持三档递减。亮色十套
///   白面 `[.62 / .45 / .35]`、深色细边与高光 `.14` 一字不动。
///   各主题的档位走 token（[AppThemeTokens.glassBarStops]，为空时
///   按亮度回落共享值）。
/// - 弹窗玻璃（菜单/弹窗/弹层）：白面 `.94 / .90` 不透下限＋`blur(48px)
///   saturate(190%) brightness(1.05)`，暗色边框白 `.30`（0.1.95，
///   原 `.78` 在深 navy 面上过亮；亮色走主文字色细边不动）；深色档面用主题
///   深 navy 两档（0.1.66：不再用亮蓝的 deepBlue 两档——在夜晚底上是
///   一块亮蓝平板，跟主题不搭；见 [LiquidGlass.darkNavyFaceGradient]）。
/// - 主弹簧 `cubic-bezier(.34,1.56,.64,1)`、0.5s（见 [AppMotion.spring]）。
/// - 顶栏（0.1.63）：pinned [LiquidGlassSliverAppBar]（玻璃背景放
///   flexibleSpace，内容在视口里从栏下滑过、被模糊，初始布局与 0.1.61
///   一致）；标准 [LiquidGlassAppBar] 只留给宽屏与扫码页（不 extendBody）。
///   0.1.62 的 `extendBodyBehindAppBar`＋顶部内边距已撤（探针证实它把
///   AppBar 高 double-count，首卡顶被顶到 152、留出 72dp 空地）。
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
    // 缺省 expand（见 [LiquidGlass.bar]）：无 child 的玻璃面不塌 0 尺寸。
    this.child = const SizedBox.expand(),
    required this.solid,
    this.dense = false,
    this.flat = false,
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
  ///
  /// child 缺省时用 [SizedBox.expand]（不是 shrink）：玻璃面是 Stack，
  /// 内容（非定位孩子）定 Stack 尺寸——child 为空时内容塌成
  /// 0 尺寸，BackdropFilter 的 Positioned.fill 也随之 0 尺寸，
  /// 整块玻璃不可见（0.1.63 探针：SliverAppBar flexibleSpace 里
  /// 不传 child 的 LiquidGlass.bar 在滚动时栏内只剩原色条纹，
  /// 加 SizedBox.expand 孩子后模糊立刻出来；见 031-invest/063-changes.md）。
  /// 面本身是 Positioned.fill、填满 Stack（0.1.66：不再按 child
  /// 取尺寸，六个框大小不一的根因）；有 child 时 Stack 按 child 走，
  /// 不影响卡片/分段等已有用法。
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
      child: child ?? const SizedBox.expand(),
    );
  }

  /// 弹窗玻璃面（菜单/弹窗/弹层）：白面 .94/.90 兜底＋blur 48＋saturate 1.90。
  ///
  /// child 缺省同 [LiquidGlass.bar]：用 [SizedBox.expand]，不传
  /// child 的玻璃面不会塌成 0 尺寸（见上）。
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
      child: child ?? const SizedBox.expand(),
    );
  }

  /// 平面玻璃面（0.1.95 前台峰值）：与 [LiquidGlass.bar] 同款
  /// 白面渐变（暗色 [.18/.08/.04]、亮色 [.62/.45/.35]）、边框、
  /// 顶部高光与外阴影，只是不挂 [BackdropFilter]——不做背景
  /// 拷贝＋模糊＋饱和。给数量多、底下只有平滑渐变的面用
  /// （节点行、首页六卡）：渐变模糊后还是渐变，观感与真玻璃
  /// 面接近（像素对比见 perf_095_flat_glass_test），但滚动/
  /// 展开/切换时不再逐行逐卡重采样背景，Intel 核显上这正是
  /// 前台操作 CPU/GPU 瞬时拉满的主因。悬浮 chrome（顶栏/
  /// 底栏/弹窗/菜单，底下有滚动内容经过）仍走真玻璃。
  ///
  /// child 缺省同 [LiquidGlass.bar]。
  factory LiquidGlass.flat({
    Key? key,
    Widget? child,
    double? borderRadius,
    EdgeInsetsGeometry? margin,
    EdgeInsetsGeometry? padding,
  }) {
    return LiquidGlass._(
      key: key,
      solid: false,
      flat: true,
      filter: _barFilter,
      colorFilter: _barColorFilter,
      gradient: _barGradient,
      borderColor: _barBorderColor,
      borderRadius: borderRadius,
      shadowColor: _barShadowColor,
      margin: margin,
      padding: padding,
      child: child ?? const SizedBox.expand(),
    );
  }

  /// 加实顶栏面（0.1.66）：深 navy 高不透明度（.92/.88）＋blur 32，
  /// 滑过去的内容糊到读不出来为止，仍保留玻璃感。只给
  /// [LiquidGlassSliverAppBar] 用（内容从栏下滑过）；标准 AppBar
  /// （内容不从栏下过）不用通用淡面以外的面。
  ///
  /// child 缺省同 [LiquidGlass.bar]。
  factory LiquidGlass.barDense({
    Key? key,
    Widget? child,
    double? borderRadius,
    EdgeInsetsGeometry? margin,
    EdgeInsetsGeometry? padding,
  }) {
    return LiquidGlass._(
      key: key,
      solid: false,
      dense: true,
      filter: _denseFilter,
      colorFilter: _barColorFilter,
      gradient: _barGradient,
      borderColor: _barBorderColor,
      borderRadius: borderRadius,
      shadowColor: _barShadowColor,
      margin: margin,
      padding: padding,
      child: child ?? const SizedBox.expand(),
    );
  }

  final Widget child;

  /// true = 弹窗面（白面 .94/.90 兜底），false = 通用面（暗色白面
  /// .18/.08/.04，亮色 .62/.45/.35）。
  /// 只影响深色档的弹窗面底色：深色弹窗面用主题深 navy 两档（白 .94 在深色
  /// 底上会整块发亮）；通用面七套主题共用白面档（见文件头注释）。
  final bool solid;

  /// true = 加实顶栏面（深 navy .92/.88＋blur 32，见 [LiquidGlass.barDense]）。
  final bool dense;

  /// true = 平面玻璃面（同款面/边框/高光/阴影，不挂
  /// [BackdropFilter]，见 [LiquidGlass.flat]）。
  final bool flat;

  /// 模糊滤镜（按亮度在 build 时取，见 [_barFilter]/[_solidFilter]）。
  final ImageFilter Function(Brightness brightness) filter;

  /// 饱和滤镜（只包模糊后的背景，见文件头注释）：通用面 saturate 1.85，
  /// 弹窗面 saturate 1.90＋brightness 1.05。
  final ColorFilter Function(Brightness brightness) colorFilter;

  /// 白面渐变（按主题档位取：build 里把 token 的档位解析后传进来，
  /// 见 [_barGradient]/[_solidGradient]）。
  final LinearGradient Function(List<double> stops) gradient;

  /// 边框色（七套主题共用样图值，不分亮度）。
  final Color borderColor;

  /// 圆角（不传时卡片 22、由调用方按样图给：卡片 20–24、胶囊 999、
  /// 弹窗 28、菜单 20）。
  final double? borderRadius;

  /// 外阴影色（七套主题共用样图值，null 时不画阴影）。
  final Color? shadowColor;

  final double shadowBlur;

  final Offset shadowOffset;

  final EdgeInsetsGeometry? margin;

  final EdgeInsetsGeometry? padding;

  /// 通用玻璃滤镜：blur 22（饱和见 [_barColorFilter]，[ImageFilter.matrix]
  /// 是几何变换、接不了颜色矩阵，不要再往这里拼矩阵）。
  static ImageFilter _barFilter(Brightness brightness) =>
      ImageFilter.blur(sigmaX: 14, sigmaY: 14);

  /// 通用玻璃饱和：saturate 1.85。
  static ColorFilter _barColorFilter(Brightness brightness) =>
      ColorFilter.matrix(_saturationMatrix(1.85));

  /// 弹窗玻璃滤镜：blur 48（饱和＋提亮见 [_solidColorFilter]）。
  static ImageFilter _solidFilter(Brightness brightness) =>
      ImageFilter.blur(sigmaX: 24, sigmaY: 24);

  /// 弹窗玻璃饱和＋提亮：saturate 1.90＋brightness 1.05。
  static ColorFilter _solidColorFilter(Brightness brightness) =>
      ColorFilter.matrix(_saturationMatrix(1.90, 1.05));

  /// 加实顶栏滤镜：blur 32（通用面 22、弹窗面 48 之间；强模糊，
  /// 滑过去的字糊到读不出来）。
  static ImageFilter _denseFilter(Brightness brightness) =>
      ImageFilter.blur(sigmaX: 18, sigmaY: 18);

  /// 样图加实顶栏面共享值：深 navy／白面 .92/.88（比弹窗面 .94/.90
  /// 略透一点，顶栏不至于看着像一块实色板）。
  static const List<double> sharedDenseStops = [0.92, 0.88];

  /// 深色档实面／加实面的底色：跟主题走的深 navy（background＋
  /// backgroundGradient[1]），不再用亮蓝的 deepBlue 两档。
  /// 0.1.66：deepBlue #082E63 在夜晚底 #061B3D 上是一块亮蓝平板，
  /// 跟主题不搭；background 就是页面底色，面与底同色相、只亮一档。
  /// [RefractiveGlass] 的折射路径 solid／dense 面共用这个方法，
  /// 两处改色只改这一处。
  static LinearGradient darkNavyFaceGradient(
    AppThemeTokens tokens,
    double firstAlpha,
    double secondAlpha,
  ) {
    final second = tokens.backgroundGradient.length > 1
        ? tokens.backgroundGradient[1]
        : tokens.background;
    return LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        tokens.background.withValues(alpha: firstAlpha),
        second.withValues(alpha: secondAlpha),
      ],
    );
  }

  /// 加实顶栏面渐变（0.1.66）：深色档走 [darkNavyFaceGradient]
  /// （.92/.88），浅色档走白面 .92／#F6FAFE .88。
  static LinearGradient denseFaceGradient(AppThemeTokens tokens, bool dark) {
    if (dark) {
      return darkNavyFaceGradient(
        tokens,
        sharedDenseStops[0],
        sharedDenseStops[1],
      );
    }
    return LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        Colors.white.withValues(alpha: sharedDenseStops[0]),
        const Color(0xFFF6FAFE).withValues(alpha: sharedDenseStops[1]),
      ],
    );
  }

  /// 通用玻璃白面共享值（暗色十套共用，0.1.95）：[.18, .08, .04]。
  /// 0.1.94 撤折射后回退的 0.1.64 blur 面是 [.42, .15, .08]，而原
  /// 折射面暗色白只有 [.10, .04, .02]，白了约四倍、真机刺眼不自然；
  /// 本档顶档降 57%、中档降 47%、末档降 50%，仍略高于原折射面
  /// （blur 面靠白面本身分卡与底），三档递减、过渡自然。
  static const List<double> sharedBarStops = [0.18, 0.08, 0.04];

  /// 亮色主题通用玻璃白面档位（0.1.73，0.1.95 不动）：浅底上暗色档
  /// 卡片与底分不开，抬到白玻璃档（与折射面亮色档 .55/.40/.30
  /// 同口径，blur 回退略实一点补没有折射的层次）。
  static const List<double> sharedLightBarStops = [0.62, 0.45, 0.35];

  /// 样图弹窗玻璃白面共享值（七套主题共用）。
  static const List<double> sharedSolidStops = [0.94, 0.90];

  /// 通用玻璃白面（135deg，三档停在 0 / 42% / 100%）：档位由调用方
  /// 从主题 token 解析后传进来（主题为空时按亮度回落共享值）。
  static LinearGradient _barGradient(List<double> stops) {
    return LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      stops: const [0.0, 0.42, 1.0],
      colors: [for (final a in stops) Colors.white.withValues(alpha: a)],
    );
  }

  /// 弹窗玻璃白面（白 → #F6FAFE，两档停在 0 / 100%）：档位由调用方
  /// 从主题 token 解析后传进来。深色档面用主题深蓝两档（见 build 里
  /// 的处理，不走这里）。
  static LinearGradient _solidGradient(List<double> stops) {
    return LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        Colors.white.withValues(alpha: stops[0]),
        const Color(0xFFF6FAFE)
            .withValues(alpha: stops.length > 1 ? stops[1] : stops[0]),
      ],
    );
  }

  /// 通用玻璃暗色边框：白 .20（0.1.95，原 .45 随白面一起过亮）。
  /// 只在暗色分支使用（见 build）；亮色走主文字色细边 .10，不受影响。
  static final Color _barBorderColor = Colors.white.withValues(alpha: 0.20);

  /// 弹窗玻璃暗色边框：白 .30（0.1.95，原 .78 在深 navy 面上过亮）。
  /// 只在暗色分支使用；亮色走主文字色细边 .12，不受影响。
  static final Color _solidBorderColor = Colors.white.withValues(alpha: 0.30);

  /// 通用玻璃外阴影（样图值，不分亮度）：
  /// `0 10px 34px rgba(13,38,66,.16)`。
  static const Color _barShadowColor = Color(0x290D2642);

  /// 弹窗玻璃外阴影（样图值，不分亮度）：
  /// `0 20px 48px rgba(8,30,58,.30)`。
  static const Color _solidShadowColor = Color(0x4D081E3A);

  /// 主题给的玻璃档位解析：给了且长度对就用它，否则回落样图共享值。
  static List<double> _resolveStops(List<double>? stops, List<double> shared) {
    if (stops == null || stops.length != shared.length) return shared;
    return stops;
  }

  /// 单色饱和（与 [_saturationMatrix] 同一 Rec.709 公式，
  /// CPU 侧算一个颜色用）：平面面暗色补色派生面色。
  static Color _saturateColor(Color color, double saturation) {
    final lum = 0.2126 * color.r + 0.7152 * color.g + 0.0722 * color.b;
    double channel(double v) => (lum + (v - lum) * saturation).clamp(0.0, 1.0);
    return Color.from(
      alpha: 1,
      red: channel(color.r),
      green: channel(color.g),
      blue: channel(color.b),
    );
  }

  /// 暗色平面面渐变（0.1.95）：主题背景渐变逐档 saturate
  /// 1.85（与真玻璃的饱和层同倍率）后按白面档位混白
  /// （.16/.10/.06，接近白面 [.18/.08/.04] 的提亮量），
  /// 高不透明度（.92/.88/.84）贴面——底下渐变只透一点，
  /// 面色由派生色定，与真玻璃面像素接近（见
  /// home_traffic_095_test 像素对比）。方向与通用面一致
  /// （左上→右下），与页面渐变同向、层次不乱。
  static LinearGradient _flatDarkGradient(AppThemeTokens tokens) {
    const whiteMix = [0.16, 0.10, 0.06];
    const alphas = [0.92, 0.88, 0.84];
    final bg = tokens.backgroundGradient;
    return LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      stops: const [0.0, 0.42, 1.0],
      colors: [
        for (var i = 0; i < 3; i++)
          Color.lerp(
            _saturateColor(bg[i.clamp(0, bg.length - 1)], 1.85),
            Colors.white,
            whiteMix[i],
          )!.withValues(alpha: alphas[i]),
      ],
    );
  }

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
    final radius = BorderRadius.circular(borderRadius ?? AppTokens.radiusLarge);
    final tokens = appThemeTokensOf(context);
    // 玻璃面档位走主题 token（给了且长度对就用它）；为空时回落
    // 共享值——暗色 [.18,.08,.04]（0.1.95）、亮色 [.62,.45,.35]（0.1.73，
    // 浅底上卡片要白玻璃才与底分得开）。
    final barStops = _resolveStops(
      tokens.glassBarStops,
      brightness == Brightness.dark ? sharedBarStops : sharedLightBarStops,
    );
    final solidStops = _resolveStops(tokens.glassSolidStops, sharedSolidStops);
    // 深色档的实面／加实面用当前主题深 navy 两档（见
    // [darkNavyFaceGradient]）；浅色档加实面用白面 .92/.88。
    // 0.1.66：深色实面不再用亮蓝的 deepBlue 两档。
    // 平面面暗色补色（0.1.95 像素对比实测）：真玻璃面是
    // saturate(1.85) 增艳过的底色透过白面 [.18/.08/.04]，
    // 平面面若只留白面会偏灰（墨蓝 B 通道差 23，截图一眼
    // 看得出）。暗色 flat 面改由主题渐变色逐档饱和后混白
    // 派生、高不透明度贴面，结果与真玻璃面接近且逐主题
    // 跟随；亮色底近白、增艳差异小，保持白面不动。
    final surfaceGradient = flat && brightness == Brightness.dark
        ? _flatDarkGradient(tokens)
        : brightness == Brightness.dark && (solid || dense)
        ? darkNavyFaceGradient(
            tokens,
            solid ? solidStops[0] : sharedDenseStops[0],
            solid
                ? (solidStops.length > 1 ? solidStops[1] : solidStops[0])
                : sharedDenseStops[1],
          )
        : dense
        ? denseFaceGradient(tokens, false)
        : gradient(solid ? solidStops : barStops);
    final shadow = shadowColor;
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
        // 0.1.66：面不再是 Stack 里的非定位孩子（按 child 尺寸走，
        // 内容多宽面多宽——六个框大小不一的根因）。现在面是
        // Positioned.fill、填满 Stack；内容是唯一的非定位孩子，
        // Stack 按内容定尺寸（约束松时面贴内容），内容在面内居中。
        // 约束紧时（六个框的 Expanded＋定高）Stack 本身就是格子大，
        // 面撑满格子；约束松时（弹窗、菜单）Stack 按内容定，面贴内容。
        // Positioned 的孩子不参与 Stack 的固有尺寸计算，所以
        // AlertDialog 的 IntrinsicWidth 量内容时不会量到无限宽
        // （0.1.66 曾考虑的 SizedBox(width: double.infinity) 包面
        // 会让固有宽变无限、弹窗变满宽，已否掉）。
        child: Stack(
          alignment: Alignment.center,
          children: [
            // 底层：只对模糊后的背景做饱和（＋弹窗面提亮）。面与内容是
            // 上面的兄弟层，不在 ColorFiltered 里，不会被改色。
            // 0.1.95 内存：饱和矩阵并入 BackdropFilter 的复合滤镜
            // （先模糊、后饱和，顺序与 CSS blur() saturate() 一致），
            // 不再外包 ColorFiltered——每块玻璃少一层全卡 saveLayer
            // 与中间纹理，节点页十余行玻璃时层数减半。
            // 0.1.95 前台峰值：flat 面整层不挂（见 [LiquidGlass.flat]），
            // 节点行/首页六卡滚动展开时零背景重采样。
            if (!flat)
              Positioned.fill(
                child: BackdropFilter(
                  filter: ImageFilter.compose(
                    outer: colorFilter(brightness),
                    inner: filter(brightness),
                  ),
                  child: const SizedBox.expand(),
                ),
              ),
            // 面：填满 Stack。边框暗色白边（通用 .20／弹窗 .30，
            // 0.1.95）；亮色
            // （0.1.73）白边在浅底上看不见，改主文字色细边
            // （solid .12、通用 .10，与折射面同口径）。
            Positioned.fill(
              child: Container(
                decoration: BoxDecoration(
                  gradient: surfaceGradient,
                  borderRadius: radius,
                  border: Border.all(
                    color: brightness == Brightness.dark
                        ? borderColor
                        : tokens.primaryText.withValues(
                            alpha: solid ? 0.12 : 0.10,
                          ),
                    width: 1,
                  ),
                ),
              ),
            ),
            // 顶部高光（样图 inset 顶光的等价做法：Flutter 没有 inset
            // 阴影，用一层顶部渐白盖在面上；不另占布局）。
            // 暗色白 .06（0.1.95，原 .14 叠在白面上一起刺眼）；
            // 亮色保持 .14 逐像素不变。
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.0, 0.3],
                    colors: [
                      Colors.white.withValues(
                        alpha: brightness == Brightness.dark ? 0.06 : 0.14,
                      ),
                      Colors.white.withValues(alpha: 0.0),
                    ],
                  ),
                ),
              ),
            ),
            // 内容：透明 Material（面里的 ListTile/InkWell 要有 Material
            // 祖先，同 GlassCard 0.1.2 的教训）。内边距包在内容外，
            // 不占面的尺寸（面由 Stack 定）。
            // 0.1.66：内边距要把 1px 边框也算进去——旧代码里边框是面
            // Container 的 BoxDecoration 边框，Container 会把边框尺寸
            // 叠进内边距（BoxDecoration.padding == border.dimensions，
            // Container._paddingIncludingDecoration），内容顶距面顶是
            // 内边距＋1；本版把边框挪到了 Positioned.fill 的面 Container
            // 上（不再参与尺寸），内容 Padding 若不补这 1px，分段会从 48
            // 变成 46、六格数值顶距卡顶会从 17 变成 16（全量 0.1.66 初版
            // 29 失败里 8 个是这 1px 丢的）。边框宽固定 1，补
            // EdgeInsets.all(1) 即可。
            Padding(
              padding: (padding ?? EdgeInsets.zero).add(
                const EdgeInsets.all(1),
              ),
              child: Material(
                type: MaterialType.transparency,
                borderRadius: radius,
                clipBehavior: Clip.antiAlias,
                child: child,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 窄屏（手机）时 tab 页自己用 [LiquidGlassSliverAppBar] 画顶栏；
/// 宽屏（桌面/平板）时顶栏由 [AppShell] 的标准 [LiquidGlassAppBar] 提供，
/// tab 页不再另画顶栏（避免双栏）。
/// 推入页（节点详情/订阅管理/登录/公告/分应用代理）是全屏页，
/// 始终自己画 [LiquidGlassSliverAppBar]，不走这个判断。
bool liquidGlassPageOwnsAppBar(BuildContext context) =>
    MediaQuery.sizeOf(context).width < AppTokens.navBreakpoint;

/// 常驻玻璃顶栏（0.1.62，0.1.63 起只留给宽屏与扫码页）：标准 AppBar，
/// 玻璃条盖满整个 AppBar 区域（含状态栏那一段），不再用深蓝实色 AppBar。
///
/// 0.1.63：窄屏 tab 页与推入页改走 pinned [LiquidGlassSliverAppBar]
/// （内容在视口里从栏下滑过、被模糊，初始布局与 0.1.61 一致）；
/// 这个标准 AppBar 不再配 `extendBodyBehindAppBar`（0.1.62 的做法把
/// AppBar 高 double-count，首卡顶被顶到 152、留出 72dp 空地，见
/// `031-invest/063-changes.md`），内容从栏下开始、不从玻璃下经过。
/// 标题与图标色走主题主文字色：暗色白、亮色深墨（玻璃面上可读）。
class LiquidGlassAppBar extends StatelessWidget implements PreferredSizeWidget {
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
    // 标题/图标走主文字色：暗色白（现行值）、亮色深墨（0.1.73）。
    final foreground = tokens.primaryText;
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
      flexibleSpace: RefractiveGlass(borderRadius: 0),
    );
  }
}

/// 常驻玻璃顶栏（0.1.63，pinned Sliver 版）：窄屏 tab 页与推入页用它。
///
/// 玻璃背景放 flexibleSpace（[LiquidGlass.bar]，圆角 0 盖满栏区），
/// 内容在视口里从栏下滑过、被模糊（就是折射效果）；初始布局与 0.1.61
/// 一致（首卡在栏下 16，不用再留顶部内边距——栏本身占着视口顶部）。
/// 标题与图标色走主题主文字色：暗色白、亮色深墨（玻璃面上可读）。
/// 0.1.66：顶栏面改走加实面（dense，深 navy .92/.88＋强模糊）——
/// 通用淡面（.10/.04/.02）盖不住滑过去的公告跑马灯，字透出来跟标题
/// 叠在一起；加实只改顶栏这一处，标准 AppBar（内容不从栏下过）不动。
class LiquidGlassSliverAppBar extends StatelessWidget {
  const LiquidGlassSliverAppBar({
    super.key,
    required this.title,
    this.actions,
    this.leading,
    this.centerTitle,
    this.bottom,
  });

  final Widget title;

  final List<Widget>? actions;

  final Widget? leading;

  final bool? centerTitle;

  /// 栏下固定的一行（如节点页的搜索框）：随栏一起 pinned，
  /// 列表从它下面开始滚、从它下面糊过。
  final PreferredSizeWidget? bottom;

  @override
  Widget build(BuildContext context) {
    final tokens = appThemeTokensOf(context);
    // 标题/图标走主文字色：暗色白（现行值）、亮色深墨（0.1.73）。
    final foreground = tokens.primaryText;
    return SliverAppBar(
      pinned: true,
      title: title,
      actions: actions,
      leading: leading,
      centerTitle: centerTitle,
      bottom: bottom,
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      foregroundColor: foreground,
      iconTheme: IconThemeData(color: foreground),
      actionsIconTheme: IconThemeData(color: foreground),
      flexibleSpace: RefractiveGlass(borderRadius: 0, dense: true),
    );
  }
}

/// 液态玻璃分段控件（0.1.62）：替代 [SegmentedButton]。
///
/// 底是玻璃条面，选中态是一块白片 thumb（暗色白 .85／亮色白 .92
/// ＋柔和阴影，0.1.95 暗色降一档、选中深色字仍可读），以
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
    return RefractiveGlass(
      borderRadius: 999,
      padding: const EdgeInsets.all(3),
      // 0.1.64：内层高 40，总高 40＋内边距 6＋边框 2＝48，与 0.1.61 的
      // SegmentedButton 一致（最小高 40＋触摸目标补 8）。
      // 注意：Container 会把 BoxDecoration 的边框（每边 1）也算进
      // 尺寸——内层 42 时实测总高 50，不是 48；40 才是对的。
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
              duration: reduceMotion ? Duration.zero : AppMotion.segmentThumb,
              curve: AppMotion.spring,
              child: FractionallySizedBox(
                widthFactor: count == 0 ? 0 : 1 / count,
                heightFactor: 1,
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    color: Colors.white.withValues(
                      alpha: Theme.of(context).brightness == Brightness.dark
                          ? 0.85
                          : 0.92,
                    ),
                    // 亮色（0.1.73）：白片在白玻璃条上靠阴影不够，
                    // 加一圈主文字色细边分开；暗色不加（现行样子）。
                    border: Theme.of(context).brightness == Brightness.light
                        ? Border.all(
                            color: tokens.primaryText.withValues(alpha: 0.10),
                          )
                        : null,
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0x330A2850).withValues(alpha: 0.20),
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
            child: RefractiveGlass(
              solid: true,
              borderRadius: 20,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: screen.height - 16),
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
                            padding: const EdgeInsets.fromLTRB(11, 10, 11, 10),
                            child: Text(
                              entry.title!,
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: Theme.of(context).colorScheme.onSurface,
                              ),
                            ),
                          )
                        else
                          Material(
                            type: MaterialType.transparency,
                            child: InkWell(
                              key: entry.key,
                              borderRadius: BorderRadius.circular(13),
                              hoverColor: const Color(0x170B4DA2),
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
            position: Tween<Offset>(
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
