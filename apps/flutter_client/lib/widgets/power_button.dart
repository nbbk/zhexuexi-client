import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/app_motion.dart';
import '../core/app_theme.dart';
import '../core/app_tokens.dart';
import 'liquid_glass.dart';

/// 大开关的中心图标（可替换组件，图标由参数传入）。
///
/// 不要传统电源符号（⏻）：默认放样图 `.orb` 的线稿标记
/// （[PowerMarkPainter]：三道信号弧＋圆点＋两笔哲人侧脸，SVG 路径原样），
/// 0.1.62 起不再用真实 Logo 图（`_PowerButtonLogo` 与
/// `logo_no_arcs/logo_arc_*` 图层已撤）；定稿图标以后由 [icon]
/// 传入替换即可，按钮实现不用改。
/// 颜色由调用方按亮度与状态传：[color] 是弧线色、[faceColor] 是
/// 侧脸与圆点色；已连接时两色都变金色（调用方传金色）。
class PowerButtonIcon extends StatelessWidget {
  const PowerButtonIcon({
    super.key,
    this.icon,
    required this.color,
    this.faceColor,
    this.size = 48,
  });

  /// 定稿图标（以后传）；null 时显示线稿标记。
  final IconData? icon;

  /// 传 [icon] 时的图标颜色；线稿标记时是弧线色。
  final Color color;

  /// 线稿标记时的侧脸与圆点色；不传时跟 [color]。
  final Color? faceColor;

  final double size;

  @override
  Widget build(BuildContext context) {
    if (icon != null) {
      return Icon(icon, size: size, color: color);
    }
    return CustomPaint(
      size: Size.square(size),
      painter: PowerMarkPainter(
        arcColor: color,
        faceColor: faceColor ?? color,
      ),
    );
  }
}

/// 大开关中心线稿标记（0.1.62）：样图 `.orb` 里的 SVG 原样转绘
/// （viewBox 92×92），形态一笔不改，只按底色换两色。
/// - 三道信号弧（stroke-width 3，透明度 .45 / .7 / 1，由外向内）；
/// - 圆点（cx50 cy76 r3.5）；
/// - 哲人侧脸两笔（stroke-width 2.5）。
/// 弧用 [arcColor]、侧脸与圆点用 [faceColor]；已连接时两色都变金色
///（由调用方传金色）。不要拿它当 Logo v1 的实心版——那是
/// [SignalPhilosopherPainter]，只留作 golden 回归。
class PowerMarkPainter extends CustomPainter {
  PowerMarkPainter({required this.arcColor, required this.faceColor});

  final Color arcColor;

  final Color faceColor;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / 92;
    canvas.save();
    canvas.scale(scale, scale);
    final arcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    // 三道弧：M18 62 a36 36 0 0 1 54-22（外，.45）／
    // M26 68 a27 27 0 0 1 38-14（中，.7）／M35 73 a18 18 0 0 1 20-8（内，1）。
    const arcs = [
      (Offset(18, 62), Offset(72, 40), 36.0, 0.45),
      (Offset(26, 68), Offset(64, 54), 27.0, 0.70),
      (Offset(35, 73), Offset(55, 65), 18.0, 1.0),
    ];
    for (final (start, end, radius, alpha) in arcs) {
      final path = Path()
        ..moveTo(start.dx, start.dy)
        ..arcToPoint(end, radius: Radius.circular(radius), clockwise: true);
      canvas.drawPath(
        path,
        arcPaint..color = arcColor.withValues(alpha: alpha),
      );
    }
    // 圆点。
    canvas.drawCircle(
      const Offset(50, 76),
      3.5,
      Paint()..color = faceColor,
    );
    // 侧脸两笔：M62 30 c6 8 6 18 0 26 ／ M62 30 c-5 3 -8 8 -8 13。
    final face = Path()
      ..moveTo(62, 30)
      ..cubicTo(68, 38, 68, 48, 62, 56)
      ..moveTo(62, 30)
      ..cubicTo(57, 33, 54, 38, 54, 43);
    canvas.drawPath(
      face,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round
        ..color = faceColor,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(PowerMarkPainter oldDelegate) =>
      oldDelegate.arcColor != arcColor || oldDelegate.faceColor != faceColor;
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
/// 0.1.62 起开关改用线稿版 [PowerMarkPainter]（样图 `.orb` 的 SVG 原样），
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
        Rect.fromCircle(
          center: Offset(w * 0.49, h * 0.36),
          radius: w * 0.027,
        ),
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

/// 液态玻璃大开关（全端共用）：圆形玻璃盘＋线稿标记，开关状态一眼分清。
///
/// 0.1.62（样图 `.orb` 同款）：
/// - 盘面是液态玻璃（[LiquidGlass.bar] 圆形），不再是深蓝渐变／灰色实底；
/// - 中心是线稿标记（[PowerMarkPainter]）：待机时弧线与侧脸按底色
///   （浅色深蓝弧＋深金脸、深色冰白弧＋香槟金脸），已连接时两色都变金色
///   （浅色用深金、深色用香槟金，保证玻璃面上的可读性），
///   两层 250ms 交叉淡入淡出；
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
    if (widget.isOn != oldWidget.isOn ||
        widget.enabled != oldWidget.enabled) {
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
    // 图标两色（样图 orb 配色；已连接时两色都变金色，浅色用深金、
    // 深色用香槟金，保证玻璃面上的可读性）。
    final standbyArc = dark ? const Color(0xFFF2F7FF) : tokens.deepBlue;
    final standbyFace = dark ? tokens.gold : const Color(0xFF9C7C14);
    final onColor = dark ? tokens.gold : const Color(0xFF9C7C14);
    // 呼吸圈底色：待机/连接中深色用白、浅色用深蓝（白圈在浅色底上
    // 看不见）；已连接转金色。
    final ringBase = widget.isOn
        ? onColor
        : dark
            ? Colors.white
            : tokens.deepBlue;
    final ringInnerAlpha = widget.isOn ? 0.90 : 0.75;
    final ringOuterAlpha = widget.isOn ? 0.90 : 0.38;
    // 线稿标记只占盘面 52%（样图 92/178）；定稿图标（[icon] 传入时）
    // 仍占满盘。
    final markSize = widget.icon != null ? widget.size : widget.size * 0.52;
    return GestureDetector(
      onTapDown: widget.enabled
          ? (_) => setState(() => _pressed = true)
          : null,
      onTapUp: widget.enabled
          ? (_) => setState(() => _pressed = false)
          : null,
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
              child: LiquidGlass.bar(
                borderRadius: 999,
                child: SizedBox(
                  width: widget.size,
                  height: widget.size,
                  // 中心图标：待机色与金色两层 250ms 交叉淡入淡出
                  //（样图：待机按底色、已连接两色都变金色）。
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
                          size: markSize,
                        ),
                      ),
                      AnimatedOpacity(
                        opacity: widget.isOn ? 0.0 : 1.0,
                        duration: AppMotion.state,
                        child: PowerButtonIcon(
                          icon: widget.icon,
                          color: standbyArc,
                          faceColor: standbyFace,
                          size: markSize,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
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
