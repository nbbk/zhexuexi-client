import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/app_motion.dart';
import '../core/app_theme.dart';
import '../core/app_tokens.dart';
import 'refractive_glass.dart';

/// 大开关的中心图标（可替换组件，图标由参数传入）。
///
/// 不要传统电源符号（⏻）：默认放真实 Logo（[_PowerButtonLogo]，
/// 去弧底图＋三道弧分层，哲人脸＋月桂＋三道信号弧都在，
/// 弧跟呼吸走、逐圈亮起），不再用手绘近似版；定稿图标以后由 [icon]
/// 传入替换即可，按钮实现不用改。
/// 开/关只换 Logo 的呈现：开是全彩高亮（弧与脸都描脸色），关是去色变暗
/// （整个 Logo 包 `Opacity(0.45)`＋Rec.709 去色矩阵，只剩淡灰轮廓，
/// 0.1.61 的做法，0.1.64 按用户指令恢复；0.1.63 曾撤掉去色改走主题
/// muted 色，用户 0.1.64 真机反馈要改回置灰）。
/// 颜色由调用方按主题配置传：[color] 是弧线色、[faceColor] 是侧脸色
/// （样图两档，见按钮里按 token 的解析）；已连接时两色都变脸色
/// （调用方传脸色，样图 `.orb.on` 同款）。
class PowerButtonIcon extends StatelessWidget {
  const PowerButtonIcon({
    super.key,
    this.icon,
    required this.color,
    this.faceColor,
    this.size = 48,
    this.isOn = true,
    this.animation,
  });

  /// 定稿图标（以后传）；null 时显示真实 Logo。
  final IconData? icon;

  /// 传 [icon] 时的图标颜色；Logo 本身是全彩图时是弧线色。
  final Color color;

  /// Logo 时的哲人脸色；不传时跟 [color]。
  final Color? faceColor;

  final double size;

  /// 是否已连接：开时 Logo 全彩、弧跟呼吸走；关时弧压暗。
  final bool isOn;

  /// 呼吸动画（按钮的呼吸控制器）：开时 Logo 整体透明度轻微起伏，
  /// 三道弧各跟呼吸走、错开 1/3 周期逐圈亮起（见 [arcAlpha]）；
  /// 不传时弧全亮、静态。
  final Animation<double>? animation;

  /// 某道弧在呼吸进度 [progress]（0–1）下的透明度。
  ///
  /// 与旧手绘 [SignalPhilosopherPainter] 同式：每道错开 1/3 周期，
  /// 逐圈亮起。最暗的那道按 0→1→2 轮换（progress 0、1/3、2/3 时
  /// 依次是第 0、1、2 道最暗）。
  static double arcAlpha(double progress, int index) {
    final pulse = 0.5 - 0.5 * math.cos(2 * math.pi * (progress - index / 3));
    return 0.45 + 0.55 * pulse;
  }

  @override
  Widget build(BuildContext context) {
    if (icon != null) {
      return Icon(icon, size: size, color: color);
    }
    return _PowerButtonLogo(
      size: size,
      isOn: isOn,
      animation: animation,
      arcColor: color,
      faceColor: faceColor ?? color,
    );
  }
}

/// 开关中心图标：真实 Logo（0.1.30 起，不再用手绘近似版；0.1.62 的
/// 细线稿 [PowerMarkPainter] 已撤——看着像通用 WiFi 标志、不是 Logo，
/// 用户 0.1.62 真机差评；0.1.63 恢复本做法）。
///
/// 底图是去弧版 Logo（logo_no_arcs.png，脸＋月桂，弧已抠掉）；三道弧
/// 是原图像素切出来的三层透明图（logo_arc_0/1/2.png，内→外），与底图
/// 同尺寸同位置叠加，全亮叠加后与原图逐像素一致（派生脚本见
/// 031-invest/derive-logo-arcs-031.py）。必须拆开成层：静态图上的弧
/// 本身没法变暗，叠一层只会更亮，只有拆开才能做明暗、恢复以前的
/// 逐圈亮起。
///
/// 颜色跟随主题配置：底图按 [faceColor]、三道弧按 [arcColor] 着色
/// （Image `color` 用 srcIn 混合，只换色、不改透明度，造型不变；
/// 样图两档：浅色纯色深蓝弧＋深金脸，其余冰白弧＋香槟金脸）。
///
/// - 放大：图在 clip 内放大 [logoScale] 倍（脸高占图 50%，1.2 倍后占
///   按钮约 60%）；实测全部金色像素离图心 ≤0.31，1.2 倍后离钮心
///   ≤0.37 < 0.5，三道弧不被圆 clip 切掉；
/// - 开：全彩高亮，弧透明度跟呼吸走（[PowerButtonIcon.arcAlpha]）、
///   每道错开 1/3 周期；减弱动态时弧全亮；
/// - 关：去色＋变暗，只剩淡轮廓（整个 Logo 包 `Opacity(0.45)`＋
///   [_grayscale]，弧另按 [offArcAlpha] 再压一档，与 0.1.61 同式；
///   0.1.64 按用户指令恢复——0.1.63 撤掉去色后关态 Logo 仍是彩色，
///   用户反馈开关没开时 Logo 该是置灰的）。
class _PowerButtonLogo extends StatelessWidget {
  const _PowerButtonLogo({
    required this.size,
    required this.isOn,
    this.animation,
    required this.arcColor,
    required this.faceColor,
  });

  static const String baseAsset = 'assets/logo/logo_no_arcs.png';

  static const List<String> arcAssets = [
    'assets/logo/logo_arc_0.png',
    'assets/logo/logo_arc_1.png',
    'assets/logo/logo_arc_2.png',
  ];

  static const double logoScale = 1.2;

  static const double offArcAlpha = 0.25;

  /// 去色矩阵（Rec.709 亮度）：关态把 Logo 的金/蓝都压成灰
  /// （0.1.61 的做法，0.1.64 恢复）。
  static const _grayscale = ColorFilter.matrix(<double>[
    0.2126,
    0.7152,
    0.0722,
    0,
    0,
    0.2126,
    0.7152,
    0.0722,
    0,
    0,
    0.2126,
    0.7152,
    0.0722,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
  ]);

  final double size;

  final bool isOn;

  final Animation<double>? animation;

  /// 三道信号弧色（主题配置）。
  final Color arcColor;

  /// 哲人脸＋月桂底图色（主题配置）。
  final Color faceColor;

  Widget _layerImage(String asset, Color color) => Image.asset(
    asset,
    width: size,
    height: size,
    fit: BoxFit.cover,
    color: color,
  );

  /// 三道弧层：开且有呼吸控制器时各跟呼吸走；开且无控制器时全亮；
  /// 关时统一压到 [offArcAlpha]（再由外层去色＋变暗）。
  List<Widget> _arcLayers() {
    if (!isOn) {
      return [
        for (final asset in arcAssets)
          Opacity(opacity: offArcAlpha, child: _layerImage(asset, arcColor)),
      ];
    }
    final anim = animation;
    if (anim == null) {
      return [for (final asset in arcAssets) _layerImage(asset, arcColor)];
    }
    return [
      for (var i = 0; i < arcAssets.length; i++)
        AnimatedBuilder(
          animation: anim,
          builder: (context, child) => Opacity(
            opacity: PowerButtonIcon.arcAlpha(anim.value, i),
            child: child,
          ),
          child: _layerImage(arcAssets[i], arcColor),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final logo = ClipOval(
      child: Transform.scale(
        scale: logoScale,
        child: Stack(
          children: [_layerImage(baseAsset, faceColor), ..._arcLayers()],
        ),
      ),
    );
    // 关：整个 Logo（脸＋三道弧）去色＋变暗，只剩淡灰轮廓
    // （0.1.61 同式，0.1.64 恢复；尺寸比例一字不动）。
    if (!isOn) {
      return Opacity(
        opacity: 0.45,
        child: ColorFiltered(colorFilter: _grayscale, child: logo),
      );
    }
    final anim = animation;
    if (anim == null) return logo;
    return AnimatedBuilder(
      animation: anim,
      builder: (context, child) => Opacity(
        opacity: 0.92 + 0.08 * (0.5 - 0.5 * math.cos(anim.value * 2 * math.pi)),
        child: child,
      ),
      child: logo,
    );
  }
}

/// 信号弧＋哲人侧脸实心版（终稿，按 Logo v1 重画，2026-11-26 0.1.2）：
/// v1 定稿是金色实心哲人脸（assets/logo/logo.png），“留白脸”是
/// v2 备选；这里按 v1 做——
/// - 侧脸朝右：实心填充剪影（额头—鼻—唇—下颌—颈），眉眼用
///   evenOdd 镂空进同一条脸路径；
/// - 下巴三股填充胡须（两股长须＋一滴小须）；
/// - 头顶一枝月桂（茎＋7 片填充椭圆叶）；
/// - 脸右侧三道信号弧向外扩散；
/// - 开时信号弧由内向外逐圈亮起（[progress] 是 0–1 的呼吸周期，
///   每道弧错开 1/3 周期）；关时只剩淡轮廓。
///
/// 0.1.30 起不再是开关默认图标（开关改用真实 Logo 图）；
/// 0.1.62 的线稿版已撤，0.1.63 开关仍用真实 Logo 图（见 [_PowerButtonLogo]），
/// 类本身保留：golden 回归测试仍直接画它，不要删、不要改形态。
class SignalPhilosopherPainter extends CustomPainter {
  SignalPhilosopherPainter(
    this.color, {
    this.isOn = true,
    this.progress = 0,
    this.animated = true,
  });

  final Color color;

  /// 是否已连接。
  final bool isOn;

  /// 呼吸周期进度 0–1（[animated] 为 false 时忽略）。
  final double progress;

  /// 是否逐圈点亮；false 时三道弧全亮（静态）。
  final bool animated;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    // 线宽按图标尺寸档走（md 24px 网格对应 2px 线，见 AppIconSize）。
    final stroke = AppIconSize.md.stroke * (w / 24);
    final fillPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    // 脸与月桂：开时全亮、关时淡轮廓。
    final faceAlpha = isOn ? 1.0 : 0.35;
    fillPaint.color = color.withValues(alpha: faceAlpha);

    // 侧脸剪影（朝右，金色实心填充，按 Logo v1 锚点）：
    // 顶左 → 额顶右 → 右缘 → 鼻梁 → 鼻尖 → 鼻底回折 → 唇折线 →
    // 下颌 → 左缘内凹腰 → 颈底 → 闭合（后脑左缘略内凹）。
    // 眉眼用 PathFillType.evenOdd 镂空进同一条脸路径。
    final face = Path()
      ..moveTo(w * 0.06, h * 0.33)
      ..lineTo(w * 0.56, h * 0.23)
      ..lineTo(w * 0.59, h * 0.32)
      ..lineTo(w * 0.62, h * 0.38)
      ..lineTo(w * 0.65, h * 0.43)
      ..lineTo(w * 0.59, h * 0.44)
      ..lineTo(w * 0.55, h * 0.45)
      ..lineTo(w * 0.53, h * 0.47)
      ..lineTo(w * 0.49, h * 0.51)
      ..quadraticBezierTo(w * 0.10, h * 0.52, w * 0.12, h * 0.55)
      ..lineTo(w * 0.26, h * 0.67)
      ..quadraticBezierTo(w * 0.08, h * 0.50, w * 0.06, h * 0.33)
      ..close()
      // 眉（圆角矩形）与眼（圆）镂空。
      // 2026-11-26 golden 肉眼验收：眉底与眼顶原先重叠（0.33/0.313），
      // 镂空连成一个团；眉收窄到 0.315、眼下移到 0.36，
      // 两者分开才像 Logo（眉是斜杠、眼是圆点）。
      ..addRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(w * 0.40, h * 0.28, w * 0.55, h * 0.315),
          Radius.circular(w * 0.015),
        ),
      )
      ..addOval(
        Rect.fromCircle(center: Offset(w * 0.49, h * 0.36), radius: w * 0.027),
      );
    face.fillType = PathFillType.evenOdd;
    canvas.drawPath(face, fillPaint);

    // 胡子：3 股填充须片（按 Logo v1：两股长须向下扫＋一滴小须）。
    // 左长须：根部 x 0.28–0.42、y 0.51，扫至尖 (0.45, 0.87)。
    final beardLeft = Path()
      ..moveTo(w * 0.28, h * 0.51)
      ..quadraticBezierTo(w * 0.26, h * 0.70, w * 0.45, h * 0.87)
      ..quadraticBezierTo(w * 0.44, h * 0.68, w * 0.42, h * 0.51)
      ..close();
    canvas.drawPath(beardLeft, fillPaint);
    // 右长须：根部 x 0.48–0.56、y 0.50，扫至尖 (0.61, 0.87)。
    final beardRight = Path()
      ..moveTo(w * 0.48, h * 0.50)
      ..quadraticBezierTo(w * 0.50, h * 0.68, w * 0.61, h * 0.87)
      ..quadraticBezierTo(w * 0.58, h * 0.66, w * 0.56, h * 0.50)
      ..close();
    canvas.drawPath(beardRight, fillPaint);
    // 泪滴小须：中心 (0.53, 0.62)，尺寸 0.07×0.15。
    final beardDrop = Path()
      ..moveTo(w * 0.53, h * 0.545)
      ..quadraticBezierTo(w * 0.565, h * 0.60, w * 0.53, h * 0.695)
      ..quadraticBezierTo(w * 0.495, h * 0.60, w * 0.53, h * 0.545)
      ..close();
    canvas.drawPath(beardDrop, fillPaint);

    // 月桂枝：茎＋7 片填充椭圆叶（按 Logo v1；小尺寸下叶糊成一团
    // 时退路是减为 5 片，见 PATCH_NOTES 0.1.2）。
    final stemPaint = Paint()
      ..color = color.withValues(alpha: faceAlpha)
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke * 0.5
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(w * 0.09, h * 0.19),
      Offset(w * 0.53, h * 0.14),
      stemPaint,
    );
    void drawLeaf(double cx, double cy, double tilt) {
      canvas.save();
      canvas.translate(w * cx, h * cy);
      canvas.rotate(tilt);
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset.zero,
          width: w * 0.075,
          height: w * 0.035,
        ),
        fillPaint,
      );
      canvas.restore();
    }

    // 上排三片（-35°）、下排三片（+35°）、顶叶一片。
    for (final leaf in const [
      (0.18, 0.15, -0.61),
      (0.29, 0.12, -0.61),
      (0.42, 0.09, -0.61),
      (0.21, 0.21, 0.61),
      (0.32, 0.18, 0.61),
      (0.46, 0.15, 0.61),
      (0.52, 0.14, -0.61),
    ]) {
      drawLeaf(leaf.$1, leaf.$2, leaf.$3);
    }

    // 三道信号弧：弧心在脸右侧（口鼻高度），向右张开。
    // 开时逐圈亮起（每道错开 1/3 周期），关时淡轮廓；
    // 静态（减弱动态）时三道全亮。
    // 弧比脸线细一档、间距拉开，开态满透明度也不会糊成一片扇形。
    final arcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke * 0.55
      ..strokeCap = StrokeCap.round;
    final arcCenter = Offset(w * 0.59, h * 0.48);
    for (var i = 0; i < 3; i++) {
      final radius = w * const [0.13, 0.24, 0.34][i];
      final double alpha;
      if (!isOn) {
        alpha = 0.25;
      } else if (!animated) {
        alpha = 1.0;
      } else {
        final pulse = 0.5 - 0.5 * math.cos(2 * math.pi * (progress - i / 3));
        alpha = 0.45 + 0.55 * pulse;
      }
      canvas.drawArc(
        Rect.fromCircle(center: arcCenter, radius: radius),
        -1.22,
        2.44,
        false,
        arcPaint..color = color.withValues(alpha: alpha),
      );
    }
  }

  @override
  bool shouldRepaint(SignalPhilosopherPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.isOn != isOn ||
      oldDelegate.animated != animated ||
      oldDelegate.progress != progress;
}

/// 液态玻璃大开关（全端共用）：圆形玻璃盘＋真实 Logo，开关状态一眼分清。
/// 0.1.63：中心恢复真实 Logo（[_PowerButtonLogo]，金色哲人侧脸＋人脸前
///   三道动态信号弧，造型保留、颜色跟随主题配置）——0.1.62 的细线稿
///   已撤（看着像通用 WiFi 标志、不是 Logo，用户 0.1.62 真机差评）。
/// 待机时弧线与侧脸按底色（浅色深蓝弧＋深金脸、深色冰白弧＋香槟金脸），
/// 已连接时两色都变脸色（浅色用深金、深色用香槟金，保证玻璃面上的
/// 可读性），两层 250ms 交叉淡入淡出；开时弧跟呼吸走、逐圈亮起，
/// 关时整个 Logo 去色变暗（`Opacity(0.45)`＋Rec.709 去色矩阵，
/// 0.1.64 恢复 0.1.61 的置灰，弧另压到 0.25）。
/// - 盘周围常驻两圈呼吸光圈（待机、连接中、已连接都在）：内圈
///   inset -15px、1.5px 边框，外圈 inset -26px、1px 边框；待机 2.8s
///   正弦（scale .93↔1.07、opacity .35↔.95，外圈反向），已连接转金色
///   2.4s，连接中 1s 脉冲（两圈同步 scale 1→1.045）；待机/连接中
///   深色用白圈、浅色用深蓝圈（白圈在浅色底上看不见），已连接用金圈；
/// - 按下整盘缩到 .94（.6s 主弹簧，见 [AppMotion.pressSpring]）。
///
/// 用 Flutter 跨端动画 API 实现，不写端专属样式。
/// 注意：呼吸控制器常驻循环（待机也在转）——测试里不要对含本按钮的
/// 画面用 `pumpAndSettle`（无限动画永远等不到 settle），改用
/// `pump(Duration)` 定步进；系统减弱动态时停住并归零，光圈静止在
/// 中间态（scale 1、opacity .65）。
class BreathingPowerButton extends StatefulWidget {
  const BreathingPowerButton({
    super.key,
    required this.isOn,
    required this.enabled,
    required this.onPressed,
    this.size = 120,
    this.icon,
  });

  /// 是否已连接（开）。
  final bool isOn;

  /// 是否可点（连接中/断开中时不可点）。
  final bool enabled;

  final VoidCallback onPressed;

  /// 按钮直径。
  final double size;

  /// 中心图标（见 [PowerButtonIcon]；不传时显示信号弧＋哲人侧脸）。
  final IconData? icon;

  @override
  State<BreathingPowerButton> createState() => _BreathingPowerButtonState();
}

class _BreathingPowerButtonState extends State<BreathingPowerButton>
    with SingleTickerProviderStateMixin {
  /// 呼吸周期按状态走：待机 2.8s、已连接 2.4s、连接中 1s；常驻循环。
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2800),
  );

  /// 按下态（按压缩放 .94 用）。
  bool _pressed = false;

  // initState 里不能读 MediaQuery（减弱动态），呼吸同步只走
  // didChangeDependencies（首次构建时也会调）与 didUpdateWidget。
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(BreathingPowerButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isOn != oldWidget.isOn || widget.enabled != oldWidget.enabled) {
      _syncAnimation();
    }
  }

  /// 呼吸常驻循环（减弱动态时停住并归零）；周期按状态切
  /// （待机 2.8s／已连接 2.4s／连接中 1s），切周期时重起。
  void _syncAnimation() {
    if (AppMotion.animationsDisabled(context)) {
      _controller.stop();
      _controller.reset();
      return;
    }
    final connecting = !widget.isOn && !widget.enabled;
    final target = connecting
        ? const Duration(milliseconds: 1000)
        : widget.isOn
        ? const Duration(milliseconds: 2400)
        : const Duration(milliseconds: 2800);
    final needsRestart =
        _controller.duration != target || !_controller.isAnimating;
    if (_controller.duration != target) {
      _controller.stop();
      _controller.duration = target;
    }
    if (needsRestart) _controller.repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = appThemeTokensOf(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = AppMotion.animationsDisabled(context);
    final connecting = !widget.isOn && !widget.enabled;
    // 图标两色（样图 orb 配色；待机弧用弧色、脸用脸色，已连接时
    // 弧与脸都用脸色，浅色用深金、深色用香槟金，保证玻璃面上的可读性）。
    // 主题给了 Logo 色就用主题的（0.1.71 九套新主题显式给点缀／
    // 点缀高光），旧主题为空时按亮度回落（墨蓝冰白弧＋香槟金脸）。
    final arcColor =
        tokens.logoArc ?? (dark ? const Color(0xFFF2F7FF) : tokens.deepBlue);
    final faceColor =
        tokens.logoFace ?? (dark ? tokens.gold : const Color(0xFF9C7C14));
    final standbyArc = arcColor;
    final standbyFace = faceColor;
    final onColor = faceColor;
    // 呼吸圈底色：待机/连接中深色用白、浅色用主色（白圈在浅色底上
    // 看不见）；已连接暗色转脸色（点缀色）、亮色转点缀色——亮色
    // 脸色是反白色，拿它画圈在浅底上看不见（0.1.73）。
    final ringBase = widget.isOn
        ? (dark ? onColor : tokens.gold)
        : dark
        ? Colors.white
        : tokens.deepBlue;
    final ringInnerAlpha = widget.isOn ? 0.90 : 0.75;
    final ringOuterAlpha = widget.isOn ? 0.90 : 0.38;
    // 圆盘面：暗色是折射玻璃盘（现行样子）；亮色（0.1.73 样机）
    // 是主色渐变实盘、Logo 反白——白玻璃盘在浅底上立不住，
    // 反白 Logo 也没处放。几何与玻璃盘一致（直径 size、1px 边、
    // 内容同尺寸），呼吸圈与按压缩放不动。
    final discContent = SizedBox(
      width: widget.size,
      height: widget.size,
      // 中心图标：待机色与脸色两层 250ms 交叉淡入淡出
      //（样图：待机弧按底色、已连接弧与脸都变脸色）。
      // Logo 占满盘（0.1.61 做法：size = 盘面直径，图内
      // 再放大 1.2 倍，脸高占盘面约 60%）；开的那层接呼吸
      // 控制器（弧逐圈亮起），减弱动态时不接、弧全亮。
      child: Stack(
        alignment: Alignment.center,
        children: [
          AnimatedOpacity(
            opacity: widget.isOn ? 1.0 : 0.0,
            duration: AppMotion.state,
            child: PowerButtonIcon(
              icon: widget.icon,
              color: onColor,
              faceColor: onColor,
              size: widget.size,
              isOn: true,
              animation: reduceMotion ? null : _controller,
            ),
          ),
          AnimatedOpacity(
            opacity: widget.isOn ? 0.0 : 1.0,
            duration: AppMotion.state,
            child: PowerButtonIcon(
              icon: widget.icon,
              color: standbyArc,
              faceColor: standbyFace,
              size: widget.size,
              isOn: false,
            ),
          ),
        ],
      ),
    );
    final disc = dark
        ? RefractiveGlass(borderRadius: 999, child: discContent)
        : Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: tokens.powerGradient,
              ),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.35),
              ),
              boxShadow: [
                BoxShadow(
                  color: tokens.deepBlue.withValues(alpha: 0.28),
                  blurRadius: 24,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: discContent,
          );
    return GestureDetector(
      onTapDown: widget.enabled ? (_) => setState(() => _pressed = true) : null,
      onTapUp: widget.enabled ? (_) => setState(() => _pressed = false) : null,
      onTapCancel: () => setState(() => _pressed = false),
      child: SizedBox(
        width: widget.size * 1.7,
        height: widget.size * 1.7,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, child) {
            // 呼吸值：待机/已连接正弦（内圈 scale .93↔1.07、
            // opacity .35↔.95，外圈反向）；连接中 1s 脉冲
            //（两圈同步 scale 1→1.045）。
            final t = _controller.value;
            double innerScale, innerOpacity, outerScale, outerOpacity;
            if (connecting) {
              final s = 0.5 - 0.5 * math.cos(t * 2 * math.pi);
              innerScale = outerScale = 1 + 0.045 * s;
              innerOpacity = outerOpacity = 0.35 + 0.60 * s;
            } else {
              final s = math.sin(t * 2 * math.pi);
              innerScale = 1 + 0.07 * s;
              outerScale = 1 - 0.07 * s;
              innerOpacity = 0.65 + 0.30 * s;
              outerOpacity = 0.65 - 0.30 * s;
            }
            return Stack(
              alignment: Alignment.center,
              children: [
                _BreathingRing(
                  size: widget.size,
                  inset: 15,
                  borderWidth: 1.5,
                  color: ringBase.withValues(alpha: ringInnerAlpha),
                  scale: innerScale,
                  opacity: innerOpacity,
                ),
                _BreathingRing(
                  size: widget.size,
                  inset: 26,
                  borderWidth: 1,
                  color: ringBase.withValues(alpha: ringOuterAlpha),
                  scale: outerScale,
                  opacity: outerOpacity,
                ),
                // 按压缩放只缩盘面，不缩光圈（样图 `.orb :active`）。
                AnimatedScale(
                  scale: _pressed && widget.enabled ? 0.94 : 1.0,
                  duration: reduceMotion
                      ? Duration.zero
                      : AppMotion.pressSpring,
                  curve: AppMotion.spring,
                  child: child,
                ),
              ],
            );
          },
          child: Material(
            color: Colors.transparent,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: widget.enabled ? widget.onPressed : null,
              customBorder: const CircleBorder(),
              child: disc,
            ),
          ),
        ),
      ),
    );
  }
}

/// 一圈呼吸光圈（0.1.62，样图 `.orb` 周围两圈）：常驻，待机/连接中/
/// 已连接都在；内圈 inset -15px、1.5px 边框，外圈 inset -26px、1px 边框。
/// scale 与 opacity 由按钮的呼吸控制器算好传进来（见
/// [_BreathingPowerButtonState]）。
class _BreathingRing extends StatelessWidget {
  const _BreathingRing({
    required this.size,
    required this.inset,
    required this.borderWidth,
    required this.color,
    required this.scale,
    required this.opacity,
  });

  final double size;

  /// 光圈相对盘面的外扩量（内圈 15、外圈 26）。
  final double inset;

  final double borderWidth;

  final Color color;

  final double scale;

  final double opacity;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: opacity,
      child: Transform.scale(
        scale: scale,
        child: Container(
          width: size + inset * 2,
          height: size + inset * 2,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: color, width: borderWidth),
          ),
        ),
      ),
    );
  }
}
