import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../core/app_theme.dart';
import 'liquid_glass.dart';

/// 真液态玻璃（0.1.65）：折射 shader，不是模糊＋透明度。
///
/// 0.1.65 范围（用户 2026-12-11 定）：折射只打磨默认的夜晚主题，其它
/// 主题保持 0.1.64 的 blur 玻璃不动（见 [refractiveEnabledFor]），等用户
/// 真机验过夜晚主题再往其它主题铺。0.1.71 十套配色主题全部做进去，
/// 折射同步铺到十套（主题只改配色，玻璃质感十套一致；面色由 token
/// 派生、跟主题走）。0.1.73 亮色十套同样走真折射，面/边框按亮度
/// 派生（亮色白玻璃＋深色细边，暗色路径一字不动）。测试光栅器不
/// 支持 shader filter，测试里所有主题都走 blur 回退，门控只影响
/// 真机（Impeller）。
///
/// 原理：`BackdropFilter`＋`ui.ImageFilter.shader`——引擎把玻璃下已画好
/// 的内容拷成纹理，自动绑到 shader 的第 0 个 sampler（见
/// `assets/shaders/liquid_glass.frag` 的 `uTexture`），shader 在圆角
/// 边缘处沿外法线偏移采样，条纹在边缘弯折。不用 RepaintBoundary 抓
/// 背景，滚动内容实时折射；也不用改树结构，随处可放。
///
/// 约束（实测为准，见 `031-invest/065-changes.md`）：
/// - shader filter 只在 Impeller 下可用：`ui.ImageFilter
///   .isShaderFilterSupported` 为 false（老 GLES／Skia、测试光栅器）
///   时自动退回现有的 blur 玻璃（[LiquidGlass.bar]），不闪退、不黑块；
/// - 程序是异步加载的（`FragmentProgram.fromAsset`）：首帧前调
///   [RefractiveGlass.precache]（main 里或测试里），没载好之前同样
///   先画 blur 玻璃，载好后切折射；
/// - shader 按尺寸／参数签名缓存、变了才重建，旧的 dispose，不每帧新建；
/// - 每块玻璃都是一次 backdrop 拷贝：只用在悬浮 chrome（顶栏／弹窗／
///   开关）与少量卡片上，内容密集区不铺玻璃。
/// - `solid: true` 是弹窗／菜单实面（白面 .94/.90，与
///   [LiquidGlass.solid] 同款面；折射层仍在面下）。
/// 0.1.94：折射 shader 已撤（三端统一 blur 玻璃），
/// 保留实现代码但恒走 blur 回退路径。
const bool _refractionDisabled = true;

class RefractiveGlass extends StatefulWidget {
  const RefractiveGlass({
    super.key,
    this.child = const SizedBox.expand(),
    this.borderRadius,
    this.refract = 10,
    this.band = 24,
    this.frost = 0.35,
    this.tint = 1.0,
    this.solid = false,
    this.dense = false,
    this.flat = false,
    this.margin,
    this.padding,
  });

  final Widget child;

  /// 圆角（逻辑像素，不传时 22）。
  final double? borderRadius;

  /// 边缘最大折射偏移（逻辑像素，默认 10）。
  final double refract;

  /// 折射带宽度：从边缘向内多少逻辑像素衰减到 0（默认 24）。
  final double band;

  /// 霜化混合 0..1（默认 0.35；solid 面 0.6）。
  final double frost;

  /// 面 tint 强度倍率：1 为默认淡面，0 为只剩边框＋高光（像素证明
  /// 测试用 0，让采样只量折射）。
  final double tint;

  /// true = 弹窗／菜单实面（白面 .94/.90＋blur 48 级阴影，与
  /// [LiquidGlass.solid] 同款面；折射层仍在面下，透过 6% 的面
  /// 在边缘处看得见弯折）。false = 通用淡面。
  final bool solid;

  /// true = 加实顶栏面（0.1.66）：深 navy 高不透明度（.92/.88）＋
  /// 强霜化（frost 0.7），滑过去的内容糊到读不出来为止，仍保留
  /// 玻璃感与边缘折射。只给 [LiquidGlassSliverAppBar] 用（内容从栏
  /// 下滑过）；标准 AppBar（内容不从栏下过）不用。
  final bool dense;

  /// true = 平面玻璃面（0.1.95 前台峰值）：同款半透明面/边框/
  /// 高光/阴影，不挂 BackdropFilter、不走折射。数量多且底下
  /// 只有平滑渐变的面用（节点行、首页六卡，见
  /// [LiquidGlass.flat]）；悬浮 chrome 不传、仍是真玻璃。
  final bool flat;

  final EdgeInsetsGeometry? margin;

  final EdgeInsetsGeometry? padding;

  static ui.FragmentProgram? _program;
  static Future<void>? _loading;

  /// 首帧前预载 shader 程序（main 里调一次；测试里 await 它）。
  static Future<void> precache() {
    _loading ??=
        ui.FragmentProgram.fromAsset('assets/shaders/liquid_glass.frag')
            .then((program) {
              _program = program;
            });
    return _loading!;
  }

  /// 测试用：程序是否已载好。
  @visibleForTesting
  static bool get debugProgramLoaded => _program != null;

  /// 测试用：已载好的程序（折射数学实拍证明用 CustomPaint＋
  /// setImageSampler 跑同一份 .frag；生产路径不走这里）。
  @visibleForTesting
  static ui.FragmentProgram? get debugProgram => _program;

  /// 折射只在哪些主题上启用（0.1.65：只打磨夜晚主题；0.1.71：
  /// 十套配色主题全部启用，主题只改配色、玻璃质感一致；0.1.73：
  /// 亮色十套同样启用，共二十套）。
  ///
  /// 注册表外的 id 返回 false，build 里走 blur 玻璃。纯函数，
  /// 方便单测锁住范围（不要在 build 里散落 id 比较）。
  /// 注意：build 里实际用的是 token 同一性（identical）判断——与这里
  /// 是同一条规则的两种表达（id 层面／token 层面），不要只改一处。
  static bool refractiveEnabledFor(String themeId) =>
      AppThemes.all.any((t) => t.id == themeId);

  @override
  State<RefractiveGlass> createState() => _RefractiveGlassState();
}

class _RefractiveGlassState extends State<RefractiveGlass> {
  /// 当前在用的 shader（尺寸／参数变了才重建，不每帧新建；
  /// 旧的先 dispose，不漏 GPU 资源）。
  ui.FragmentShader? _shader;

  /// 已建 shader 对应的参数签名（尺寸＋圆角＋折射＋带宽＋霜化＋dpr）。
  String _signature = '';

  @override
  void initState() {
    super.initState();
    if (RefractiveGlass._program == null) {
      RefractiveGlass.precache().then((_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _shader?.dispose();
    _shader = null;
    super.dispose();
  }

  /// 无界约束时量到的已布局尺寸（0.1.69 第 2 项）：SliverList 孩子与
  /// OverflowBox 里的卡拿到的约束是无界的（maxHeight 无穷），LayoutBuilder
  /// 里量不到宽高、shader 没法传 uSize。量法与 _DialogGlass 同款：
  /// 每帧后读一次已布局好的 RenderBox 尺寸，变了（>0.5）才 setState；
  /// 量到的是布局的不动点（内容定尺寸），不会来回抖。
  /// 量到的是 Container 外框尺寸，shader 要的是 Clip 内的面尺寸——
  /// margin 在外面，减掉它（GlassCard 的 margin 本来就在外面、这里
  /// 是 null，减了也是 0，不影响）。
  Size? _measuredSize;
  bool _measured = false;

  /// 本次 build 的约束是否无界（需要量尺寸）。
  bool _needsMeasure = false;

  /// 是否已注册量尺寸的 post-frame 回调（防重复注册）。
  bool _measuring = false;

  void _scheduleMeasure() {
    if (_measuring) return;
    _measuring = true;
    WidgetsBinding.instance.addPostFrameCallback(_measure);
  }

  void _measure(Duration _) {
    _measuring = false;
    if (!mounted) return;
    if (!_needsMeasure) return;
    final renderObject = context.findRenderObject();
    final outer = renderObject is RenderBox && renderObject.hasSize
        ? renderObject.size
        : null;
    Size? size = outer;
    if (size != null) {
      final margin = widget.margin?.resolve(TextDirection.ltr);
      if (margin != null) {
        size = Size(
          (size.width - margin.horizontal).clamp(0.0, double.infinity),
          (size.height - margin.vertical).clamp(0.0, double.infinity),
        );
      }
    }
    final first = !_measured;
    _measured = true;
    if (size != null &&
        size.width > 0 &&
        size.height > 0 &&
        (_measuredSize == null ||
            (size.width - _measuredSize!.width).abs() > 0.5 ||
            (size.height - _measuredSize!.height).abs() > 0.5)) {
      setState(() => _measuredSize = size);
    } else if (first) {
      // 第一次量完：重建一次，离开“还没量到”的分支；之后没变化就
      // 不再 setState，不然每帧都重建、停不下来。
      setState(() {});
    }
    // 内容可能变（报错出现、展开分组），下一帧再量一次。
    _scheduleMeasure();
  }

  @override
  Widget build(BuildContext context) {
    // 平面面直接走 LiquidGlass.flat，不进折射/blur 分支。
    if (widget.flat) {
      return LiquidGlass.flat(
        borderRadius: widget.borderRadius,
        margin: widget.margin,
        padding: widget.padding,
        child: widget.child,
      );
    }
    final program = RefractiveGlass._program;
    final tokens = appThemeTokensOf(context);
    // 0.1.65 范围：折射只在夜晚主题上启用；0.1.71 十套配色主题
    // 全部启用（主题只改配色，玻璃质感一致；面色由 token
    // 派生跟主题走）；0.1.73 亮色十套同样启用。门控用 token
    // 同一性判断（identical）：
    // token 是注册表里的 const 对象，ThemeData 的 extension
    // 原样持有它。只读 Theme、不读 provider——裸 pump 的测试不用包
    // ProviderScope，也不会触发 ThemeNotifier 的异步读（provider 版门控
    // 当场踩过：裸 pump 的测试要么抛错、要么挂 pending timer）。
    // 未载好或后端不支持 shader filter 时同样退回 blur 玻璃。
    // solid 面必须退回 LiquidGlass.solid（白面 .94/.90），不能退回
    // bar（白面 .42）——0.1.65 全量初版这里漏了分支，弹窗／菜单在
    // 不支持折射的设备上会透成 .42，liquid_glass_test 当场红。
    // 0.1.94 性能：三端统一撤折射 shader，改静态 blur
    // 玻璃（保留半透明、高光、胶囊、主题色观感）。Intel
    // 核显真机实测折射＋呼吸动画持续重绘 GPU 90%、风扇
    // 拉满、操作卡顿；blur 玻璃静止画面不持续采样，
    // 挂后台近零占用优先于折射效果。
    if (_refractionDisabled ||
        !AppThemes.all.any((t) => identical(t.tokens, tokens)) ||
        program == null ||
        !ui.ImageFilter.isShaderFilterSupported) {
      _shader?.dispose();
      _shader = null;
      _signature = '';
      if (widget.solid) {
        return LiquidGlass.solid(
          borderRadius: widget.borderRadius,
          margin: widget.margin,
          padding: widget.padding,
          child: widget.child,
        );
      }
      // 0.1.66：加实顶栏（dense）在不支持折射的设备上同样走加实面，
      // 不能退回通用淡面（.42）——淡面盖不住滑过去的内容。
      if (widget.dense) {
        return LiquidGlass.barDense(
          borderRadius: widget.borderRadius,
          margin: widget.margin,
          padding: widget.padding,
          child: widget.child,
        );
      }
      return LiquidGlass.bar(
        borderRadius: widget.borderRadius,
        margin: widget.margin,
        padding: widget.padding,
        child: widget.child,
      );
    }
    final radius = widget.borderRadius ?? 22.0;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    // solid 面 frost 0.6；dense 面（加实顶栏）frost 0.7，采样背景
    // 更往面色靠，滑过去的字糊得更彻底。
    final frost = widget.solid ? 0.6 : (widget.dense ? 0.7 : widget.frost);
    // solid 面与 LiquidGlass.solid 同款（深色档用主题深 navy 两档，
    // 0.1.66：不再用亮蓝的 deepBlue 两档——在夜晚底上是亮蓝平板，
    // 跟主题不搭）；dense 面同款深 navy、档位略低（.92/.88）。
    // 通用淡面：暗色白 .10/.04/.02（深底上透亮）；亮色（0.1.73）
    // 白 .55/.40/.30——浅底上白 .10 等于没面，卡片与底分不开，
    // 抬到白玻璃档、靠深色细边＋柔影与底分开（样机口径）。
    final faceGradient = widget.solid
        ? (dark
              ? LiquidGlass.darkNavyFaceGradient(tokens, 0.94, 0.90)
              : LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.white.withValues(alpha: 0.94),
                    const Color(0xFFF6FAFE).withValues(alpha: 0.90),
                  ],
                ))
        : widget.dense
        ? LiquidGlass.denseFaceGradient(tokens, dark)
        : LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            stops: const [0.0, 0.42, 1.0],
            colors: dark
                ? [
                    Colors.white.withValues(alpha: 0.10 * widget.tint),
                    Colors.white.withValues(alpha: 0.04 * widget.tint),
                    Colors.white.withValues(alpha: 0.02 * widget.tint),
                  ]
                : [
                    Colors.white.withValues(alpha: 0.55 * widget.tint),
                    Colors.white.withValues(alpha: 0.40 * widget.tint),
                    Colors.white.withValues(alpha: 0.30 * widget.tint),
                  ],
          );
    // 边框：暗色白边（现行值不动）；亮色白边在浅底上看不见，
    // 改主文字色细边（solid .12、通用 .10，样机口径）。
    final borderColor = dark
        ? (widget.solid
              ? Colors.white.withValues(alpha: 0.78)
              : Colors.white.withValues(alpha: 0.45))
        : tokens.primaryText.withValues(alpha: widget.solid ? 0.12 : 0.10);
    return Container(
      margin: widget.margin,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: [
          BoxShadow(
            color: widget.solid
                ? const Color(0x4D081E3A)
                : const Color(0x290D2642),
            blurRadius: widget.solid ? 48 : 34,
            offset: widget.solid ? const Offset(0, 20) : const Offset(0, 10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final w = constraints.maxWidth;
            final h = constraints.maxHeight;
            // 0.1.69 第 2 项：尺寸无界（如 SliverList 孩子、OverflowBox
            // 里的卡，maxHeight 无穷）时不再直接退回 blur 玻璃——
            // blur 面白 .42/.15/.08，比首页折射面（白 .10/.04/.02）
            // 白得多，五处页面看着发白就是它。改用量到的已布局尺寸
            // （[_measuredSize]，_DialogGlass 同款量法）给 shader
            // 传 uSize；还没量到之前先画折射面（白 .10）＋内容、不带
            // 滤镜层，首帧就与首页一个白度，不闪一下 milky 的 blur。
            // 面仍走 Positioned.fill，不给显式宽高（0.1.66 教训）。
            double? rw = w.isInfinite ? null : w;
            double? rh = h.isInfinite ? null : h;
            if (rw == null || rh == null) {
              _needsMeasure = true;
              _scheduleMeasure();
              final measured = _measuredSize;
              if (measured != null &&
                  measured.width > 0 &&
                  measured.height > 0) {
                rw ??= measured.width;
                rh ??= measured.height;
              }
            } else {
              _needsMeasure = false;
            }
            if (rw == null || rh == null) {
              return _refractiveStack(
                faceGradient: faceGradient,
                borderColor: borderColor,
                radius: radius,
                shader: null,
              );
            }
            final signature =
                '$rw|$rh|$radius|${widget.refract}|${widget.band}|$frost|$dpr';
            if (_shader == null || _signature != signature) {
              // 0.1.68 兜底：shader 创建／uniform 下标任何异常都退回
              // blur 玻璃面，绝不空白（0.1.66 的空白是光栅器层面的，
              // Dart 侧没抛错；这里守的是 Dart 侧可捕捉的那一类失败——
              // shader 编译失败、uniform 下标错位、空 program——
              // 出错时退回 blur 面而不是让 build 抛错）。
              try {
                _shader?.dispose();
                final shader = program.fragmentShader();
                shader.setFloat(0, rw * dpr);
                shader.setFloat(1, rh * dpr);
                shader.setFloat(2, radius * dpr);
                shader.setFloat(3, widget.refract * dpr);
                shader.setFloat(4, widget.band * dpr);
                shader.setFloat(5, frost);
                _shader = shader;
                _signature = signature;
              } catch (_) {
                _shader?.dispose();
                _shader = null;
                _signature = '';
                if (widget.solid) {
                  return LiquidGlass.solid(
                    borderRadius: radius,
                    padding: widget.padding,
                    child: widget.child,
                  );
                }
                if (widget.dense) {
                  return LiquidGlass.barDense(
                    borderRadius: radius,
                    padding: widget.padding,
                    child: widget.child,
                  );
                }
                return LiquidGlass.bar(
                  borderRadius: radius,
                  padding: widget.padding,
                  child: widget.child,
                );
              }
            }
            return _refractiveStack(
              faceGradient: faceGradient,
              borderColor: borderColor,
              radius: radius,
              shader: _shader,
            );
          },
        ),
      ),
    );
  }

  /// 折射面 Stack：内容是唯一的非定位孩子、定 Stack 尺寸；滤镜层与
  /// 面都走 Positioned.fill 贴着 Stack（面一律不给显式宽高，
  /// 0.1.66 教训）。[shader] 为 null 时不画滤镜层——无界约束还没量到
  /// 尺寸的首帧，面（白 .10）与内容先出来，量到后下一帧补上折射层。
  Widget _refractiveStack({
    required Gradient faceGradient,
    required Color borderColor,
    required double radius,
    required ui.FragmentShader? shader,
  }) {
    return Stack(
      // 内容顶对齐＋水平居中（六格数值顶距卡顶 17、
      // 小字顶距卡顶 69 的钉死是顶对齐的槽位；Stack 比内容
      // 高时内容贴顶、不纵向居中）。
      alignment: Alignment.topCenter,
      children: [
        // 折射层：采样玻璃下的背景并弯折。
        if (shader != null)
          Positioned.fill(
            child: BackdropFilter(
              filter: ui.ImageFilter.shader(shader),
              child: const SizedBox.expand(),
            ),
          ),
        // 面：0.1.68——填满 Stack（Positioned.fill）。
        // 0.1.66 给面 Container 显式宽高的做法会让 Impeller
        // 整页空白（Linux 桌面 Impeller 窄屏已复现：回退显式
        // 宽高即恢复；见 031-invest/068-changes.md），改走与
        // LiquidGlass 0.1.66 同款的 Positioned.fill，不再给
        // 面显式尺寸。
        Positioned.fill(
          child: Container(
            decoration: BoxDecoration(
              gradient: faceGradient,
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: borderColor, width: 1),
            ),
            child: Stack(
              children: [
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: const [0.0, 0.3],
                        colors: [
                          Colors.white.withValues(alpha: 0.14),
                          Colors.white.withValues(alpha: 0.0),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        // 内容：唯一的非定位孩子，定 Stack 尺寸（约束松时面贴
        // 内容）；padding 把 1px 边框算进去（同 LiquidGlass
        // 的 1px 补法：旧代码面 Container 会把边框叠进内边
        // 距，内容顶距面顶是内边距＋1；不补这 1px 六格数值顶
        // 距卡顶会从 17 变成 16）。
        Padding(
          padding: (widget.padding ?? EdgeInsets.zero).add(
            const EdgeInsets.all(1),
          ),
          child: Material(
            type: MaterialType.transparency,
            borderRadius: BorderRadius.circular(radius),
            clipBehavior: Clip.antiAlias,
            child: widget.child,
          ),
        ),
      ],
    );
  }
}
