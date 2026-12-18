import 'package:material_ui/material_ui.dart';

import '../core/app_theme.dart';
import '../core/app_tokens.dart';
import 'refractive_glass.dart';

/// 苹果毛玻璃效果卡片（全端共用）：半透明＋背景模糊＋细边框＋柔和阴影。
///
/// 用 Flutter 跨端 API 实现（[BackdropFilter]＋半透明＋圆角），
/// 不写端专属样式；浅色/深色两套透明度与边框色按当前
/// [ThemeData.brightness] 走，不按平台分支。
/// 0.1.14 做强：模糊 16→24、夜晚填充白 8%→12%、边框 15%→20%，
/// 白天填充 60%→65%、边框 65%→70%，玻璃感更明显，底色透出来
/// 的层次还在（不是实色卡片）。
/// 0.1.18 玻璃拟物主题：圆角与填充改走主题 token 覆盖值
/// （[AppThemeTokens.cardRadius]／[AppThemeTokens.surfaceGlass]）：
/// 没传 borderRadius 时，玻璃主题圆角 22、填充磨砂白 70%，
/// 其他主题仍是圆角 16、填充底色 65%；显式传了 borderRadius 的
/// 调用方不受影响。
/// 0.1.19 玻璃拟物主题：填充改带蓝调磨砂白 60%（token），边框
/// 2px 半透明白（token [AppThemeTokens.cardBorderWidth]），
/// 卡片顶部加一处高光渐变（像玻璃反光）；其他主题不动。
/// 0.1.62 液态玻璃：整面改走玻璃面（样图实测值），0.1.65 起真折射 [RefractiveGlass]——
/// 白面渐变 `.62 / .22 / .12`（深色 `.20 / .07 / .04`）＋
/// blur 22＋saturate 1.85、1px 白边、顶部高光、外阴影
/// `0 10px 34px`；圆角仍走主题覆盖值（玻璃主题 22、其他 16）。
/// 旧的 token 填充（[AppThemeTokens.surfaceGlass]／
/// [AppThemeTokens.cardBorderWidth]）不再由卡片使用，只留作
/// 主题注册表的兼容字段，不要删（别处与旧测试还引用）。
class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.padding,
    this.margin,
    this.borderRadius,
    this.height,
    this.flat = false,
  });

  final Widget child;

  /// 卡片内边距（不传时由 child 自己留白，与普通 Card 用法一致）。
  final EdgeInsetsGeometry? padding;

  /// 卡片外边距。
  final EdgeInsetsGeometry? margin;

  /// 圆角（不传时走主题覆盖值，玻璃主题 22、其他主题 16，
  /// 见 [AppTokens.radiusLarge]）。
  final double? borderRadius;

  /// 固定高度（不传时由 child 内容定高）。首页状态卡与流量格用它
  /// 统一高度：内容超长时内部省略，不把卡片撑高。
  final double? height;

  /// true = 平面玻璃面（0.1.95 前台峰值）：同款半透明面/边框/
  /// 高光/阴影，不挂 BackdropFilter。数量多、底下只有平滑
  /// 渐变的卡用（节点行、首页六卡，0.1.101 扩到我的/设置/
  /// 订阅列表等非首页卡，省 Mac 视网膜屏 backdrop 纹理）；
  /// 首页大卡与顶栏/底栏/弹窗仍是真玻璃。
  final bool flat;

  @override
  Widget build(BuildContext context) {
    final tokens = appThemeTokensOf(context);
    // 高度与外边距的几何关系（0.1.62 修过一次）：height 定的是卡片
    // 本身的高度，margin 必须在它外面——SizedBox 在内、玻璃面
    // 的 margin 也在内时，margin 会吃掉卡片高度（72 的卡＋8 的底边距
    // 量出来只有 64，home_page_test 的卡片尺寸测试就是这么红的）。
    // 所以 margin 不传给玻璃面，改在 SizedBox 外再包一层 Padding。
    final card = RefractiveGlass(
      borderRadius: borderRadius ?? tokens.cardRadius,
      padding: padding,
      flat: flat,
      child: child,
    );
    Widget result = card;
    if (height != null) result = SizedBox(height: height, child: result);
    final outerMargin = margin;
    if (outerMargin != null) {
      result = Padding(padding: outerMargin, child: result);
    }
    return result;
  }
}

/// 毛玻璃页面的背景渐变（全端同一套，见当前主题的
/// [AppThemeTokens.backgroundGradient]）：
/// 包在页面最外层，给 [GlassCard] 留出“透”的层次。
class GlassBackground extends StatelessWidget {
  const GlassBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = appThemeTokensOf(context);
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: tokens.backgroundGradient,
        ),
      ),
      child: child,
    );
  }
}
