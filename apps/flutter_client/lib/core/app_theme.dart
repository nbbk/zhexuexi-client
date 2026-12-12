import 'package:material_ui/material_ui.dart';

/// 全端共用的主题注册表：主题 = 一个主题对象（全部颜色 token），
/// 新增主题就是加一个主题定义，不用改页面代码。
///
/// 配色从品牌自己的 Logo（v1/v2：深蓝底＋金色信号弧＋金色实心哲人侧脸）
/// 里取，不用 AI 默认的通用渐变；默认主题里不用紫色、粉色渐变。
/// 0.1.69：只留一个主题（墨蓝，原“夜晚”改名，id 不动仍是 'night'，
/// 已存偏好与远程配置零迁移）；其它主题定义全部删除。主题可注册可扩展
/// 的架子保留（[AppThemes.all]／[AppThemes.byId]），以后加主题只加
/// 一个主题定义，不用改页面代码。
/// 气质：学术奢华感（深墨蓝＋香槟金＋象牙白），像烫金书封，
/// 不要 corporate、不要亮金。金色要克制，只作细线点缀
///（选中态细边框、信号弧、细环），不要大面积铺金色。
/// 页面代码只读当前主题的 token（经 [ThemeData.extensions]），
/// 不直接写死色值；颜色、圆角、卡片、动效全部走共用组件
///（[GlassCard]、[BreathingPowerButton]），不按 `Platform.isIOS` /
/// `isAndroid` / `isWindows` 分支写样式。
class AppThemeTokens extends ThemeExtension<AppThemeTokens> {
  const AppThemeTokens({
    required this.deepBlue,
    required this.deepBlueLight,
    required this.gold,
    required this.goldHighlight,
    required this.background,
    required this.backgroundGradient,
    required this.secondaryText,
    required this.powerGradient,
    required this.powerOffGradient,
    required this.segmentedSelectedBackground,
    required this.segmentedSelectedForeground,
    this.surfaceGlass,
    this.dialogSurface,
    this.cardRadius,
    this.cardBorderWidth,
    this.logoArc,
    this.logoFace,
    this.glassBarStops,
    this.glassSolidStops,
  });

  /// 主深蓝：墨蓝（Logo 底色）。白天作文字与主按钮、夜晚作背景。
  final Color deepBlue;

  /// 次深蓝：渐变的另一端。
  final Color deepBlueLight;

  /// 香槟金（点缀，比亮金更 muted、更少黄色）。
  final Color gold;

  /// 淡金高光：信号弧与呼吸光晕用这个，更柔。
  final Color goldHighlight;

  /// 页面底色（白天象牙白 / 夜晚墨蓝黑）。
  final Color background;

  /// 页面背景渐变（毛玻璃卡片后面的底色）。
  final List<Color> backgroundGradient;

  /// 次要文字：蓝灰（跟蓝色系走，不要纯灰）。
  final Color secondaryText;

  /// 电源开关渐变：深蓝渐变（墨蓝 → 次深蓝），不要紫色。
  final List<Color> powerGradient;

  /// 电源开关关掉时的渐变（灰）。
  final List<Color> powerOffGradient;

  /// 三段切换（规则/全局/直连）的选中态背景。
  final Color segmentedSelectedBackground;

  /// 三段切换的选中态文字。
  final Color segmentedSelectedForeground;

  /// 磨砂白表面色（仅玻璃拟物主题用）：卡片的半透明填充
  /// （token：带蓝调的磨砂白 rgba(230,238,248,0.55–0.65)，0.1.19
  /// 起 0.60）。为空时按原规则：白天底色 60%/65%、夜晚白 12%，
  /// 其他主题不受影响。弹窗不用它（见 [dialogSurface]）。
  final Color? surfaceGlass;

  /// 弹窗表面色（仅玻璃拟物主题用）：弹窗必须不透明
  /// （0.1.20：用户反馈选择节点弹窗半透明、透出下面首页；
  /// 玻璃感只留给页面卡片，弹窗用实色底）。
  /// 为空时按原规则：夜晚深蓝、白天磨砂白或底色。
  final Color? dialogSurface;

  /// 卡片圆角覆盖（仅玻璃拟物主题用，token 20–24px）。
  /// 为空时用 [AppTokens.radiusLarge]（16），其他主题不受影响。
  final double? cardRadius;

  /// 卡片边框宽度覆盖（仅玻璃拟物主题用，token 2px 半透明白描边）。
  /// 为空时用 1，其他主题不受影响。
  final double? cardBorderWidth;

  /// 大开关 Logo 的信号弧色（0.1.63：样图两档——浅色纯色用深蓝
  /// #0B3D84，其余用冰白 #F2F7FF；七套新主题显式给值）。
  /// 为空时按亮度回落：深色冰白、浅色主题深蓝（见按钮里的解析）。
  final Color? logoArc;

  /// 大开关 Logo 的哲人脸色（0.1.63：样图两档——浅色纯色用深金
  /// #9C7C14，其余用香槟金 #EEC362；七套新主题显式给值）。
  /// 为空时按亮度回落：深色主题金色、浅色深金。
  final Color? logoFace;

  /// 通用玻璃面白面三档（0.1.63：样图共享值 [.62, .22, .12]，
  /// 0.1.64 往回收到 [.42, .15, .08]——0.1.63 的奶白太冲、不像苹果
  /// 液态玻璃；七套主题不分档；七套新主题显式给值）。
  /// 为空时用样图共享值（见 [LiquidGlass.sharedBarStops]）。
  final List<double>? glassBarStops;

  /// 弹窗玻璃面白面两档（0.1.63：样图共享值 [.94, .90]，
  /// 七套新主题显式给值）。为空时用样图共享值。
  final List<double>? glassSolidStops;

  @override
  AppThemeTokens copyWith({
    Color? deepBlue,
    Color? deepBlueLight,
    Color? gold,
    Color? goldHighlight,
    Color? background,
    List<Color>? backgroundGradient,
    Color? secondaryText,
    List<Color>? powerGradient,
    List<Color>? powerOffGradient,
    Color? segmentedSelectedBackground,
    Color? segmentedSelectedForeground,
    Color? surfaceGlass,
    Color? dialogSurface,
    double? cardRadius,
    double? cardBorderWidth,
    Color? logoArc,
    Color? logoFace,
    List<double>? glassBarStops,
    List<double>? glassSolidStops,
  }) {
    return AppThemeTokens(
      deepBlue: deepBlue ?? this.deepBlue,
      deepBlueLight: deepBlueLight ?? this.deepBlueLight,
      gold: gold ?? this.gold,
      goldHighlight: goldHighlight ?? this.goldHighlight,
      background: background ?? this.background,
      backgroundGradient: backgroundGradient ?? this.backgroundGradient,
      secondaryText: secondaryText ?? this.secondaryText,
      powerGradient: powerGradient ?? this.powerGradient,
      powerOffGradient: powerOffGradient ?? this.powerOffGradient,
      segmentedSelectedBackground:
          segmentedSelectedBackground ?? this.segmentedSelectedBackground,
      segmentedSelectedForeground:
          segmentedSelectedForeground ?? this.segmentedSelectedForeground,
      surfaceGlass: surfaceGlass ?? this.surfaceGlass,
      dialogSurface: dialogSurface ?? this.dialogSurface,
      cardRadius: cardRadius ?? this.cardRadius,
      cardBorderWidth: cardBorderWidth ?? this.cardBorderWidth,
      logoArc: logoArc ?? this.logoArc,
      logoFace: logoFace ?? this.logoFace,
      glassBarStops: glassBarStops ?? this.glassBarStops,
      glassSolidStops: glassSolidStops ?? this.glassSolidStops,
    );
  }

  @override
  AppThemeTokens lerp(ThemeExtension<AppThemeTokens>? other, double t) {
    if (other is! AppThemeTokens) return this;
    Color lerpColor(Color a, Color b) => Color.lerp(a, b, t) ?? a;
    return AppThemeTokens(
      deepBlue: lerpColor(deepBlue, other.deepBlue),
      deepBlueLight: lerpColor(deepBlueLight, other.deepBlueLight),
      gold: lerpColor(gold, other.gold),
      goldHighlight: lerpColor(goldHighlight, other.goldHighlight),
      background: lerpColor(background, other.background),
      backgroundGradient: [
        for (var i = 0; i < backgroundGradient.length; i++)
          lerpColor(backgroundGradient[i], other.backgroundGradient[i]),
      ],
      secondaryText: lerpColor(secondaryText, other.secondaryText),
      powerGradient: [
        for (var i = 0; i < powerGradient.length; i++)
          lerpColor(powerGradient[i], other.powerGradient[i]),
      ],
      powerOffGradient: [
        for (var i = 0; i < powerOffGradient.length; i++)
          lerpColor(powerOffGradient[i], other.powerOffGradient[i]),
      ],
      segmentedSelectedBackground: lerpColor(
        segmentedSelectedBackground,
        other.segmentedSelectedBackground,
      ),
      segmentedSelectedForeground: lerpColor(
        segmentedSelectedForeground,
        other.segmentedSelectedForeground,
      ),
      surfaceGlass: (surfaceGlass == null || other.surfaceGlass == null)
          ? (other.surfaceGlass ?? surfaceGlass)
          : lerpColor(surfaceGlass!, other.surfaceGlass!),
      dialogSurface: (dialogSurface == null || other.dialogSurface == null)
          ? (other.dialogSurface ?? dialogSurface)
          : lerpColor(dialogSurface!, other.dialogSurface!),
      cardRadius: (cardRadius == null || other.cardRadius == null)
          ? (other.cardRadius ?? cardRadius)
          : cardRadius! + (other.cardRadius! - cardRadius!) * t,
      cardBorderWidth:
          (cardBorderWidth == null || other.cardBorderWidth == null)
          ? (other.cardBorderWidth ?? cardBorderWidth)
          : cardBorderWidth! + (other.cardBorderWidth! - cardBorderWidth!) * t,
      logoArc: (logoArc == null || other.logoArc == null)
          ? (other.logoArc ?? logoArc)
          : lerpColor(logoArc!, other.logoArc!),
      logoFace: (logoFace == null || other.logoFace == null)
          ? (other.logoFace ?? logoFace)
          : lerpColor(logoFace!, other.logoFace!),
      glassBarStops: _lerpStops(glassBarStops, other.glassBarStops, t),
      glassSolidStops: _lerpStops(glassSolidStops, other.glassSolidStops, t),
    );
  }

  /// 两组玻璃白面档位做插值：都给了且长度一致时逐项插值，
  /// 否则取对方的（没有时取自己的）。
  static List<double>? _lerpStops(List<double>? a, List<double>? b, double t) {
    if (a == null || b == null) return b ?? a;
    if (a.length != b.length) return b;
    return [for (var i = 0; i < a.length; i++) a[i] + (b[i] - a[i]) * t];
  }
}

/// 一个主题定义：id＋名字＋亮度＋全部颜色 token。
class AppThemeDefinition {
  const AppThemeDefinition({
    required this.id,
    required this.name,
    required this.brightness,
    required this.tokens,
  });

  /// 主题 id（持久化存这个，如 `day` / `night`）。
  final String id;

  /// 显示名（设置页切换用，如“白天”/“夜晚”）。
  final String name;

  final Brightness brightness;

  /// 全部颜色 token。
  final AppThemeTokens tokens;

  /// 由 token 派生的 [ThemeData]（颜色方案、底色、次要文字色、
  /// token 扩展都从这里出，页面只读它）。
  ThemeData get themeData {
    return ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: tokens.deepBlue,
        primary: brightness == Brightness.dark ? tokens.gold : tokens.deepBlue,
        secondary: tokens.gold,
        brightness: brightness,
      ),
      scaffoldBackgroundColor: tokens.background,
      // 原生 Card / 弹窗的兜底色（2026-11-26 0.1.2 夜晚黑底）：
      // 没换成 GlassCard 的地方也别露 M3 默认深色 surface；
      // 夜晚白 12%、白天底色 60%（与 GlassCard 同款），
      // surfaceTintColor 透明（不要 M3 的色调 tint）。
      // 玻璃拟物主题（0.1.18）用磨砂白 surfaceGlass 作兜底，
      // 其他主题仍走底色 60%。底色从当前主题的 token 派生
      //（墨蓝两档算出来跟原来写死的 #FAF7F0 / #082E63 一模一样，
      // 见 app_style_test）。
      cardTheme: CardThemeData(
        color: brightness == Brightness.dark
            ? Colors.white.withValues(alpha: 0.12)
            : tokens.surfaceGlass ?? tokens.background.withValues(alpha: 0.6),
        surfaceTintColor: Colors.transparent,
      ),
      dialogTheme: DialogThemeData(
        // 弹窗表面必须不透明（0.1.20）：玻璃主题用实色 dialogSurface，
        // 其他主题仍走原规则（夜晚深蓝、白天磨砂白或底色）。
        backgroundColor:
            tokens.dialogSurface ??
            (brightness == Brightness.dark
                ? tokens.deepBlue
                : tokens.surfaceGlass ?? tokens.background),
      ),
      // 顶栏刷成墨蓝（不要 M3 默认的浅灰蓝 surface），标题与图标走白色。
      // 白字在墨蓝上的对比度 13.28:1，夜晚同理。
      appBarTheme: AppBarTheme(
        backgroundColor: tokens.deepBlue,
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
      ),
      textTheme: TextTheme(bodySmall: TextStyle(color: tokens.secondaryText)),
      extensions: [tokens],
      useMaterial3: true,
    );
  }
}

/// 主题注册表：三十套（十一套 × 白天/夜晚两档＋玻璃拟物浅色＋
/// 液态玻璃七套），默认墨蓝白天。
/// 后面加更多风格主题时，只在这里加一个主题定义，不用改页面代码。
///
/// 0.1.29：各白天档背景统一调柔和、调暗一点（原来大面积接近纯白、
/// 渐变末端就是纯白，看着刺眼）。只动 background 与 backgroundGradient
/// 两端（末端不再是纯白），保持各主题色相（象牙白系往暖灰米色走、
/// 青瓷往深一点的青瓷色走，以此类推），文字与强调色不动。暗的幅度
/// 以对比度为准绳：正文（deepBlue）与次要文字（secondaryText）在
/// 新背景与渐变末端上都不低于 4.5:1（实测最低 4.61，见 029-changes.md），
/// 干净系四套（海盐/青柠/蜜桃/柠檬金正文色本身偏浅）只能小幅调暗，
/// 玻璃浅色本来就最暗、只动一点；卡片是半透明白，背景暗了以后卡片
/// 与背景的层次反而更清楚。
class AppThemes {
  AppThemes._();

  /// 墨蓝主题（0.1.69：原“夜晚”改名，id 仍是 'night'）：深墨蓝底＋
  /// 香槟金点缀（深蓝作背景，
  /// 高亮与选中走金色，保证深色底上看得清）。
  /// 注意：墨蓝 #082E63 在夜晚底 #061B3D 上的对比度只有 1.28:1，
  /// 仅用于渐变底色等装饰，不放文字；夜晚文字走金色（10.24:1）
  /// 与浅色次要文字。夜晚底不用中性黑（0.1.14）：用主色更深更纯
  /// 的同色相过渡，干净、不发灰。
  static const AppThemeDefinition night = AppThemeDefinition(
    id: 'night',
    name: '墨蓝',
    brightness: Brightness.dark,
    tokens: AppThemeTokens(
      deepBlue: Color(0xFF082E63),
      deepBlueLight: Color(0xFF0B3D84),
      gold: Color(0xFFEEC362),
      goldHighlight: Color(0xFFF4D89A),
      background: Color(0xFF061B3D),
      // 0.1.65 夜晚打磨（当时只动夜晚主题）：渐变再压平一档，
      // 与底色 #061B3D 之间按 25%/50%/75% 取值，亮度跨度 2.44×→1.6×，
      // 色相不变，往苹果式近乎纯色的深底靠；底色 #061B3D 不动。
      backgroundGradient: [
        Color(0xFF0C2142),
        Color(0xFF122646),
        Color(0xFF172C4B),
      ],
      // 0.1.65 夜晚打磨：次要文字提亮一档。旧值 #8A9BAE 在玻璃面（白 .10）
      // 上最差只有 3.36:1（六格小字就贴在这层玻璃上）；新值在玻璃面最差
      // 5.08:1、裸底 8.38:1，仍明显弱于白字（17:1），主次层次不变。
      secondaryText: Color(0xFFA6B8C9),
      powerGradient: [Color(0xFF082E63), Color(0xFF0B3D84)],
      powerOffGradient: [Color(0xFF9CA3AF), Color(0xFF6B7280)],
      segmentedSelectedBackground: Color(0xFFEEC362),
      segmentedSelectedForeground: Color(0xFF082E63),
    ),
  );

  /// 全部已注册主题（设置页切换列表从这里出）。
  static const List<AppThemeDefinition> all = [
    night,
  ];

  /// 默认主题 id（0.1.21：改回原先的夜晚模式）。
  static const String defaultId = 'night';

  /// 按 id 取主题；id 不存在时回落默认主题（不让坏偏好拖垮界面）。
  static AppThemeDefinition byId(String? id) {
    for (final theme in all) {
      if (theme.id == id) return theme;
    }
    return all.firstWhere((t) => t.id == defaultId, orElse: () => night);
  }
}

/// 取当前主题的 token（页面代码只读它，不直接写死色值）。
/// 只能在有 [Theme] 的子树里调；没有时回落默认主题的 token。
AppThemeTokens appThemeTokensOf(BuildContext context) {
  return Theme.of(context).extension<AppThemeTokens>() ??
      AppThemes.night.tokens;
}
