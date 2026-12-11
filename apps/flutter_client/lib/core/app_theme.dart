import 'package:material_ui/material_ui.dart';

/// 全端共用的主题注册表：主题 = 一个主题对象（全部颜色 token），
/// 新增主题就是加一个主题定义，不用改页面代码。
///
/// 配色从品牌自己的 Logo（v1/v2：深蓝底＋金色信号弧＋金色实心哲人侧脸）
/// 里取，不用 AI 默认的通用渐变；默认主题里不用紫色、粉色渐变。
/// 皮肤主题（曜石黑金、青瓷月白、落樱粉、星野紫）是用户点的风格，
/// 各自按自己的点缀色走，同样不铺大面积。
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

  /// 默认主题（墨蓝＋香槟金＋象牙白；色值取自 Logo 实测：
  /// 主墨蓝 #082E63、次深蓝 #0B3D84、金 #EEC362、淡金 #F4D89A）。
  static const AppThemeDefinition day = AppThemeDefinition(
    id: 'day',
    name: '白天',
    brightness: Brightness.light,
    tokens: AppThemeTokens(
      deepBlue: Color(0xFF082E63),
      deepBlueLight: Color(0xFF0B3D84),
      gold: Color(0xFFEEC362),
      goldHighlight: Color(0xFFF4D89A),
      background: Color(0xFFF3ECDB),
      backgroundGradient: [Color(0xFFF3ECDB), Color(0xFFF9F5EC)],
      secondaryText: Color(0xFF5C6B7A),
      powerGradient: [Color(0xFF082E63), Color(0xFF0B3D84)],
      powerOffGradient: [Color(0xFF9CA3AF), Color(0xFF6B7280)],
      segmentedSelectedBackground: Color(0xFF082E63),
      segmentedSelectedForeground: Colors.white,
    ),
  );

  /// 夜晚主题：深墨蓝底＋香槟金点缀（深蓝作背景，
  /// 高亮与选中走金色，保证深色底上看得清）。
  /// 注意：墨蓝 #082E63 在夜晚底 #061B3D 上的对比度只有 1.28:1，
  /// 仅用于渐变底色等装饰，不放文字；夜晚文字走金色（10.24:1）
  /// 与浅色次要文字。夜晚底不用中性黑（0.1.14）：用主色更深更纯
  /// 的同色相过渡，干净、不发灰。
  static const AppThemeDefinition night = AppThemeDefinition(
    id: 'night',
    name: '夜晚',
    brightness: Brightness.dark,
    tokens: AppThemeTokens(
      deepBlue: Color(0xFF082E63),
      deepBlueLight: Color(0xFF0B3D84),
      gold: Color(0xFFEEC362),
      goldHighlight: Color(0xFFF4D89A),
      background: Color(0xFF061B3D),
      // 0.1.65 夜晚打磨（只动夜晚主题，其它主题不动）：渐变再压平一档，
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

  /// 曜石黑金 · 白天：曜石黑＋沉金，黑卡感。
  /// 白字在主色上 19.63:1、主色在底色上 17.71:1、次要文字 4.93:1。
  static const AppThemeDefinition obsidianDay = AppThemeDefinition(
    id: 'obsidian-day',
    name: '曜石黑金 · 白天',
    brightness: Brightness.light,
    tokens: AppThemeTokens(
      deepBlue: Color(0xFF0B0B10),
      deepBlueLight: Color(0xFF1C1C26),
      gold: Color(0xFFD4AF37),
      goldHighlight: Color(0xFFF0D98C),
      background: Color(0xFFEFECE4),
      backgroundGradient: [Color(0xFFEFECE4), Color(0xFFF6F4EF)],
      secondaryText: Color(0xFF5C6B7A),
      powerGradient: [Color(0xFF0B0B10), Color(0xFF2A2A35)],
      powerOffGradient: [Color(0xFF9CA3AF), Color(0xFF6B7280)],
      segmentedSelectedBackground: Color(0xFF0B0B10),
      segmentedSelectedForeground: Colors.white,
    ),
  );

  /// 曜石黑金 · 夜晚：主色只作渐变底色装饰（在夜晚底上 1.01:1，
  /// 不放文字）；夜晚文字走金色（9.20:1）与浅色次要文字（7.61:1）；
  /// 三段选中：金底＋曜石字 9.34:1。夜晚底是带冷调的深墨色
  /// #0C0C1C，不是纯黑。
  static const AppThemeDefinition obsidianNight = AppThemeDefinition(
    id: 'obsidian-night',
    name: '曜石黑金 · 夜晚',
    brightness: Brightness.dark,
    tokens: AppThemeTokens(
      deepBlue: Color(0xFF0B0B10),
      deepBlueLight: Color(0xFF1C1C26),
      gold: Color(0xFFD4AF37),
      goldHighlight: Color(0xFFF0D98C),
      background: Color(0xFF0C0C1C),
      backgroundGradient: [
        Color(0xFF0C0C1C),
        Color(0xFF151524),
        Color(0xFF1C1C26),
      ],
      secondaryText: Color(0xFF9AA3B2),
      powerGradient: [Color(0xFF0B0B10), Color(0xFF2A2A35)],
      powerOffGradient: [Color(0xFF9CA3AF), Color(0xFF6B7280)],
      segmentedSelectedBackground: Color(0xFFD4AF37),
      segmentedSelectedForeground: Color(0xFF0B0B10),
    ),
  );

  /// 青瓷月白 · 白天：青瓷深绿＋釉金，清新雅致。
  /// 白字在主色上 7.79:1、主色在底色上 7.20:1、次要文字 5.45:1。
  static const AppThemeDefinition celadonDay = AppThemeDefinition(
    id: 'celadon-day',
    name: '青瓷月白 · 白天',
    brightness: Brightness.light,
    tokens: AppThemeTokens(
      deepBlue: Color(0xFF1F5C4D),
      deepBlueLight: Color(0xFF3E8A76),
      gold: Color(0xFFC9A86A),
      goldHighlight: Color(0xFFF2E3C0),
      background: Color(0xFFE7E4D5),
      backgroundGradient: [Color(0xFFE7E4D5), Color(0xFFEFEDE4)],
      secondaryText: Color(0xFF4E6A61),
      powerGradient: [Color(0xFF1F5C4D), Color(0xFF3E8A76)],
      powerOffGradient: [Color(0xFF9CA3AF), Color(0xFF6B7280)],
      segmentedSelectedBackground: Color(0xFF1F5C4D),
      segmentedSelectedForeground: Colors.white,
    ),
  );

  /// 青瓷月白 · 夜晚：主色只作渐变底色装饰（在夜晚底上 2.13:1，
  /// 不放文字）；夜晚文字走釉金（7.34:1）与浅色次要文字（6.61:1）；
  /// 三段选中不用主色作字（3.45:1 不够），改用夜晚底色作字 7.34:1。
  /// 夜晚底是更深更纯的青瓷绿 #07231C，渐变中段加深过渡。
  static const AppThemeDefinition celadonNight = AppThemeDefinition(
    id: 'celadon-night',
    name: '青瓷月白 · 夜晚',
    brightness: Brightness.dark,
    tokens: AppThemeTokens(
      deepBlue: Color(0xFF1F5C4D),
      deepBlueLight: Color(0xFF3E8A76),
      gold: Color(0xFFC9A86A),
      goldHighlight: Color(0xFFF2E3C0),
      background: Color(0xFF07231C),
      backgroundGradient: [
        Color(0xFF07231C),
        Color(0xFF0F3A2E),
        Color(0xFF1F5C4D),
      ],
      secondaryText: Color(0xFF93A8A2),
      powerGradient: [Color(0xFF1F5C4D), Color(0xFF3E8A76)],
      powerOffGradient: [Color(0xFF9CA3AF), Color(0xFF6B7280)],
      segmentedSelectedBackground: Color(0xFFC9A86A),
      segmentedSelectedForeground: Color(0xFF07231C),
    ),
  );

  /// 落樱粉 · 白天：豆沙粉＋浅樱，温柔浪漫。
  /// 白字在主色上 6.40:1、主色在底色上 6.11:1、次要文字 5.37:1。
  static const AppThemeDefinition sakuraDay = AppThemeDefinition(
    id: 'sakura-day',
    name: '落樱粉 · 白天',
    brightness: Brightness.light,
    tokens: AppThemeTokens(
      deepBlue: Color(0xFF9E3D5E),
      deepBlueLight: Color(0xFFC96A8C),
      gold: Color(0xFFF0B8C8),
      goldHighlight: Color(0xFFFBE3EA),
      background: Color(0xFFFFE4E8),
      backgroundGradient: [Color(0xFFFFE4E8), Color(0xFFFFE5E9)],
      secondaryText: Color(0xFF7E5F6B),
      powerGradient: [Color(0xFF9E3D5E), Color(0xFFC96A8C)],
      powerOffGradient: [Color(0xFF9CA3AF), Color(0xFF6B7280)],
      segmentedSelectedBackground: Color(0xFF9E3D5E),
      segmentedSelectedForeground: Colors.white,
    ),
  );

  /// 落樱粉 · 夜晚：主色只作渐变底色装饰（在夜晚底上 2.83:1，
  /// 不放文字）；夜晚文字走浅樱（10.69:1）与浅色次要文字（7.08:1）；
  /// 三段选中不用主色作字（3.78:1 不够），改用夜晚底色作字 10.69:1。
  /// 夜晚底是更深更纯的豆沙玫 #240F1B，渐变中段加深过渡。
  static const AppThemeDefinition sakuraNight = AppThemeDefinition(
    id: 'sakura-night',
    name: '落樱粉 · 夜晚',
    brightness: Brightness.dark,
    tokens: AppThemeTokens(
      deepBlue: Color(0xFF9E3D5E),
      deepBlueLight: Color(0xFFC96A8C),
      gold: Color(0xFFF0B8C8),
      goldHighlight: Color(0xFFFBE3EA),
      background: Color(0xFF240F1B),
      backgroundGradient: [
        Color(0xFF240F1B),
        Color(0xFF571E33),
        Color(0xFF9E3D5E),
      ],
      secondaryText: Color(0xFFB89AA6),
      powerGradient: [Color(0xFF9E3D5E), Color(0xFFC96A8C)],
      powerOffGradient: [Color(0xFF9CA3AF), Color(0xFF6B7280)],
      segmentedSelectedBackground: Color(0xFFF0B8C8),
      segmentedSelectedForeground: Color(0xFF240F1B),
    ),
  );

  /// 星野紫 · 白天：深紫＋香槟金，神秘贵气。
  /// 白字在主色上 10.62:1、主色在底色上 9.82:1、次要文字 5.04:1。
  static const AppThemeDefinition violetDay = AppThemeDefinition(
    id: 'violet-day',
    name: '星野紫 · 白天',
    brightness: Brightness.light,
    tokens: AppThemeTokens(
      deepBlue: Color(0xFF4C2A85),
      deepBlueLight: Color(0xFF7B5EA7),
      gold: Color(0xFFEEC362),
      goldHighlight: Color(0xFFF4D89A),
      background: Color(0xFFEEEAF7),
      backgroundGradient: [Color(0xFFEEEAF7), Color(0xFFF0EDF8)],
      secondaryText: Color(0xFF6E6390),
      powerGradient: [Color(0xFF4C2A85), Color(0xFF7B5EA7)],
      powerOffGradient: [Color(0xFF9CA3AF), Color(0xFF6B7280)],
      segmentedSelectedBackground: Color(0xFF4C2A85),
      segmentedSelectedForeground: Colors.white,
    ),
  );

  /// 星野紫 · 夜晚：主色只作渐变底色装饰（在夜晚底上 1.76:1，
  /// 不放文字）；夜晚文字走金色（11.20:1）与浅色次要文字（7.36:1）；
  /// 三段选中：金底＋深紫字 6.38:1。夜晚底是更深更纯的紫 #160B31，
  /// 渐变中段加深过渡。
  static const AppThemeDefinition violetNight = AppThemeDefinition(
    id: 'violet-night',
    name: '星野紫 · 夜晚',
    brightness: Brightness.dark,
    tokens: AppThemeTokens(
      deepBlue: Color(0xFF4C2A85),
      deepBlueLight: Color(0xFF7B5EA7),
      gold: Color(0xFFEEC362),
      goldHighlight: Color(0xFFF4D89A),
      background: Color(0xFF160B31),
      backgroundGradient: [
        Color(0xFF160B31),
        Color(0xFF2A1650),
        Color(0xFF4C2A85),
      ],
      secondaryText: Color(0xFFA99CC9),
      powerGradient: [Color(0xFF4C2A85), Color(0xFF7B5EA7)],
      powerOffGradient: [Color(0xFF9CA3AF), Color(0xFF6B7280)],
      segmentedSelectedBackground: Color(0xFFEEC362),
      segmentedSelectedForeground: Color(0xFF4C2A85),
    ),
  );

  /// 海盐蓝 · 白天：清爽海蓝＋浅蓝点缀。
  /// 白字在主色上 5.78:1、主色在底色上 5.40:1、次要文字 8.20:1。
  static const AppThemeDefinition seasaltDay = AppThemeDefinition(
    id: 'seasalt-day',
    name: '海盐蓝 · 白天',
    brightness: Brightness.light,
    tokens: AppThemeTokens(
      deepBlue: Color(0xFF256A9E),
      deepBlueLight: Color(0xFF3A90D1),
      gold: Color(0xFF8EC8EA),
      goldHighlight: Color(0xFFC1E1F3),
      background: Color(0xFFD5E9F9),
      backgroundGradient: [Color(0xFFD5E9F9), Color(0xFFE9F3FC)],
      secondaryText: Color(0xFF1B4E75),
      powerGradient: [Color(0xFF256A9E), Color(0xFF3A90D1)],
      powerOffGradient: [Color(0xFF9CA3AF), Color(0xFF6B7280)],
      segmentedSelectedBackground: Color(0xFF256A9E),
      segmentedSelectedForeground: Colors.white,
    ),
  );

  /// 海盐蓝 · 夜晚：主色只作渐变底色装饰（在夜晚底上 2.82:1，
  /// 不放文字）；夜晚文字走点缀（8.63:1）与浅色次要文字（9.18:1）；
  /// 三段选中不用主色作字（3.07:1 不够），改用夜晚底色作字 8.63:1。
  /// 夜晚底是更深更纯的海蓝 #0B2233，渐变中段加深过渡。
  static const AppThemeDefinition seasaltNight = AppThemeDefinition(
    id: 'seasalt-night',
    name: '海盐蓝 · 夜晚',
    brightness: Brightness.dark,
    tokens: AppThemeTokens(
      deepBlue: Color(0xFF256A9E),
      deepBlueLight: Color(0xFF3A90D1),
      gold: Color(0xFF8FC3E8),
      goldHighlight: Color(0xFFC1E1F3),
      background: Color(0xFF0B2233),
      backgroundGradient: [
        Color(0xFF0B2233),
        Color(0xFF153F5E),
        Color(0xFF256A9E),
      ],
      secondaryText: Color(0xFFACC6DA),
      powerGradient: [Color(0xFF256A9E), Color(0xFF3A90D1)],
      powerOffGradient: [Color(0xFF9CA3AF), Color(0xFF6B7280)],
      segmentedSelectedBackground: Color(0xFF8FC3E8),
      segmentedSelectedForeground: Color(0xFF0B2233),
    ),
  );

  /// 青柠绿 · 白天：青柠深绿＋浅绿点缀。
  /// 白字在主色上 5.32:1、主色在底色上 5.01:1、次要文字 8.76:1。
  static const AppThemeDefinition limeDay = AppThemeDefinition(
    id: 'lime-day',
    name: '青柠绿 · 白天',
    brightness: Brightness.light,
    tokens: AppThemeTokens(
      deepBlue: Color(0xFF1E7A4E),
      deepBlueLight: Color(0xFF259760),
      gold: Color(0xFF8FD8B4),
      goldHighlight: Color(0xFFC1EAD6),
      background: Color(0xFFE1F4E8),
      backgroundGradient: [Color(0xFFE1F4E8), Color(0xFFECF8F1)],
      secondaryText: Color(0xFF145134),
      powerGradient: [Color(0xFF1E7A4E), Color(0xFF259760)],
      powerOffGradient: [Color(0xFF9CA3AF), Color(0xFF6B7280)],
      segmentedSelectedBackground: Color(0xFF1E7A4E),
      segmentedSelectedForeground: Colors.white,
    ),
  );

  /// 青柠绿 · 夜晚：主色只作渐变底色装饰（在夜晚底上 3.08:1，
  /// 不放文字）；夜晚文字走点缀（9.26:1）与浅色次要文字（9.42:1）；
  /// 三段选中不用主色作字（3.00:1 不够），改用夜晚底色作字 9.26:1。
  /// 夜晚底是更深更纯的青柠绿 #0B241A，渐变中段加深过渡。
  static const AppThemeDefinition limeNight = AppThemeDefinition(
    id: 'lime-night',
    name: '青柠绿 · 夜晚',
    brightness: Brightness.dark,
    tokens: AppThemeTokens(
      deepBlue: Color(0xFF1E7A4E),
      deepBlueLight: Color(0xFF259760),
      gold: Color(0xFF7ED3B4),
      goldHighlight: Color(0xFFC1EAD6),
      background: Color(0xFF0B241A),
      backgroundGradient: [
        Color(0xFF0B241A),
        Color(0xFF13462F),
        Color(0xFF1E7A4E),
      ],
      secondaryText: Color(0xFFAACCBC),
      powerGradient: [Color(0xFF1E7A4E), Color(0xFF259760)],
      powerOffGradient: [Color(0xFF9CA3AF), Color(0xFF6B7280)],
      segmentedSelectedBackground: Color(0xFF7ED3B4),
      segmentedSelectedForeground: Color(0xFF0B241A),
    ),
  );

  /// 蜜桃珊瑚 · 白天：蜜桃珊瑚＋浅桃点缀。
  /// 白字在主色上 5.30:1、主色在底色上 4.96:1、次要文字 7.20:1。
  static const AppThemeDefinition peachDay = AppThemeDefinition(
    id: 'peach-day',
    name: '蜜桃珊瑚 · 白天',
    brightness: Brightness.light,
    tokens: AppThemeTokens(
      deepBlue: Color(0xFFB44A30),
      deepBlueLight: Color(0xFFD37159),
      gold: Color(0xFFF6B89A),
      goldHighlight: Color(0xFFFAD8C7),
      background: Color(0xFFFBEDE5),
      backgroundGradient: [Color(0xFFFBEDE5), Color(0xFFFCF0E9)],
      secondaryText: Color(0xFF8C3925),
      powerGradient: [Color(0xFFB44A30), Color(0xFFD37159)],
      powerOffGradient: [Color(0xFF9CA3AF), Color(0xFF6B7280)],
      segmentedSelectedBackground: Color(0xFFB44A30),
      segmentedSelectedForeground: Colors.white,
    ),
  );

  /// 蜜桃珊瑚 · 夜晚：主色只作渐变底色装饰（在夜晚底上 3.29:1，
  /// 不放文字）；夜晚文字走点缀（10.16:1）与浅色次要文字（9.86:1）；
  /// 三段选中不用主色作字（3.09:1 不够），改用夜晚底色作字 10.16:1。
  /// 夜晚底是更深更纯的珊瑚棕 #2A140E，渐变中段加深过渡。
  static const AppThemeDefinition peachNight = AppThemeDefinition(
    id: 'peach-night',
    name: '蜜桃珊瑚 · 夜晚',
    brightness: Brightness.dark,
    tokens: AppThemeTokens(
      deepBlue: Color(0xFFB44A30),
      deepBlueLight: Color(0xFFD37159),
      gold: Color(0xFFF6B89A),
      goldHighlight: Color(0xFFFAD8C7),
      background: Color(0xFF2A140E),
      backgroundGradient: [
        Color(0xFF2A140E),
        Color(0xFF612A1C),
        Color(0xFFB44A30),
      ],
      secondaryText: Color(0xFFE2BAB0),
      powerGradient: [Color(0xFFB44A30), Color(0xFFD37159)],
      powerOffGradient: [Color(0xFF9CA3AF), Color(0xFF6B7280)],
      segmentedSelectedBackground: Color(0xFFF6B89A),
      segmentedSelectedForeground: Color(0xFF2A140E),
    ),
  );

  /// 柠檬金 · 白天：柠檬深金＋浅金点缀。
  /// 白字在主色上 4.90:1、主色在底色上 4.65:1、次要文字 7.95:1。
  static const AppThemeDefinition lemonDay = AppThemeDefinition(
    id: 'lemon-day',
    name: '柠檬金 · 白天',
    brightness: Brightness.light,
    tokens: AppThemeTokens(
      deepBlue: Color(0xFF8A6D1B),
      deepBlueLight: Color(0xFFA88521),
      gold: Color(0xFFEFD27A),
      goldHighlight: Color(0xFFF6E6B6),
      background: Color(0xFFFDF8E7),
      backgroundGradient: [Color(0xFFFDF8E7), Color(0xFFFDF8E7)],
      secondaryText: Color(0xFF5F4B13),
      powerGradient: [Color(0xFF8A6D1B), Color(0xFFA88521)],
      powerOffGradient: [Color(0xFF9CA3AF), Color(0xFF6B7280)],
      segmentedSelectedBackground: Color(0xFF8A6D1B),
      segmentedSelectedForeground: Colors.white,
    ),
  );

  /// 柠檬金 · 夜晚：主色只作渐变底色装饰（在夜晚底上 3.44:1，
  /// 不放文字）；夜晚文字走点缀（11.39:1）与浅色次要文字（10.12:1）；
  /// 三段选中不用主色作字（3.31:1 不够），改用夜晚底色作字 11.39:1。
  /// 夜晚底是更深更纯的柠檬金棕 #241C07，渐变中段加深过渡。
  static const AppThemeDefinition lemonNight = AppThemeDefinition(
    id: 'lemon-night',
    name: '柠檬金 · 夜晚',
    brightness: Brightness.dark,
    tokens: AppThemeTokens(
      deepBlue: Color(0xFF8A6D1B),
      deepBlueLight: Color(0xFFA88521),
      gold: Color(0xFFEFD27A),
      goldHighlight: Color(0xFFF6E6B6),
      background: Color(0xFF241C07),
      backgroundGradient: [
        Color(0xFF241C07),
        Color(0xFF4D3C0F),
        Color(0xFF8A6D1B),
      ],
      secondaryText: Color(0xFFD3C8A8),
      powerGradient: [Color(0xFF8A6D1B), Color(0xFFA88521)],
      powerOffGradient: [Color(0xFF9CA3AF), Color(0xFF6B7280)],
      segmentedSelectedBackground: Color(0xFFEFD27A),
      segmentedSelectedForeground: Color(0xFF241C07),
    ),
  );

  /// 月昼银 · 白天：冷灰蓝＋银蓝点缀（0.1.14 新增，深夜星空系列）。
  /// 白字在主色上 7.09:1、主色在底色上 6.61:1、次要文字 9.84:1。
  static const AppThemeDefinition moonlightDay = AppThemeDefinition(
    id: 'moonlight-day',
    name: '月昼银 · 白天',
    brightness: Brightness.light,
    tokens: AppThemeTokens(
      deepBlue: Color(0xFF4A5A6A),
      deepBlueLight: Color(0xFF677E94),
      gold: Color(0xFFC8D6E8),
      goldHighlight: Color(0xFFA6B3C1),
      background: Color(0xFFD3DCE9),
      backgroundGradient: [Color(0xFFD3DCE9), Color(0xFFE2E8F1)],
      secondaryText: Color(0xFF35404C),
      powerGradient: [Color(0xFF4A5A6A), Color(0xFF677E94)],
      powerOffGradient: [Color(0xFF9CA3AF), Color(0xFF6B7280)],
      segmentedSelectedBackground: Color(0xFF4A5A6A),
      segmentedSelectedForeground: Colors.white,
    ),
  );

  /// 月昼银 · 夜晚：主色只作渐变底色装饰（在夜晚底上 2.60:1，
  /// 不放文字）；夜晚文字走点缀（12.51:1）与浅色次要文字（7.42:1）；
  /// 三段选中用夜晚底色作字 12.51:1。
  /// 夜晚底是更深更纯的冷灰蓝 #0D1420，渐变中段加深过渡。
  static const AppThemeDefinition moonlightNight = AppThemeDefinition(
    id: 'moonlight-night',
    name: '月昼银 · 夜晚',
    brightness: Brightness.dark,
    tokens: AppThemeTokens(
      deepBlue: Color(0xFF4A5A6A),
      deepBlueLight: Color(0xFF677E94),
      gold: Color(0xFFC8D6E8),
      goldHighlight: Color(0xFFA6B3C1),
      background: Color(0xFF0D1420),
      backgroundGradient: [
        Color(0xFF0D1420),
        Color(0xFF162236),
        Color(0xFF4A5A6A),
      ],
      secondaryText: Color(0xFF97A6B6),
      powerGradient: [Color(0xFF4A5A6A), Color(0xFF677E94)],
      powerOffGradient: [Color(0xFF9CA3AF), Color(0xFF6B7280)],
      segmentedSelectedBackground: Color(0xFFC8D6E8),
      segmentedSelectedForeground: Color(0xFF0D1420),
    ),
  );

  /// 彗星青 · 白天：深青＋亮青点缀（0.1.14 新增，深夜星空系列）。
  /// 白字在主色上 6.15:1、主色在底色上 5.79:1、次要文字 9.99:1。
  static const AppThemeDefinition cometDay = AppThemeDefinition(
    id: 'comet-day',
    name: '彗星青 · 白天',
    brightness: Brightness.light,
    tokens: AppThemeTokens(
      deepBlue: Color(0xFF146B7A),
      deepBlueLight: Color(0xFF1EA1B7),
      gold: Color(0xFF7ED8E0),
      goldHighlight: Color(0xFF5CD0E4),
      background: Color(0xFFC8EDF0),
      backgroundGradient: [Color(0xFFC8EDF0), Color(0xFFDAF3F5)],
      secondaryText: Color(0xFF0D454E),
      powerGradient: [Color(0xFF146B7A), Color(0xFF1EA1B7)],
      powerOffGradient: [Color(0xFF9CA3AF), Color(0xFF6B7280)],
      segmentedSelectedBackground: Color(0xFF146B7A),
      segmentedSelectedForeground: Colors.white,
    ),
  );

  /// 彗星青 · 夜晚：主色只作渐变底色装饰（在夜晚底上 2.93:1，
  /// 不放文字）；夜晚文字走点缀（10.97:1）与浅色次要文字（9.26:1）；
  /// 三段选中用夜晚底色作字 10.97:1。
  /// 夜晚底是更深更纯的深青 #07191D，渐变中段加深过渡。
  static const AppThemeDefinition cometNight = AppThemeDefinition(
    id: 'comet-night',
    name: '彗星青 · 夜晚',
    brightness: Brightness.dark,
    tokens: AppThemeTokens(
      deepBlue: Color(0xFF146B7A),
      deepBlueLight: Color(0xFF1EA1B7),
      gold: Color(0xFF7ED8E0),
      goldHighlight: Color(0xFF5CD0E4),
      background: Color(0xFF07191D),
      backgroundGradient: [
        Color(0xFF07191D),
        Color(0xFF0D2E36),
        Color(0xFF146B7A),
      ],
      secondaryText: Color(0xFF46CAE1),
      powerGradient: [Color(0xFF146B7A), Color(0xFF1EA1B7)],
      powerOffGradient: [Color(0xFF9CA3AF), Color(0xFF6B7280)],
      segmentedSelectedBackground: Color(0xFF7ED8E0),
      segmentedSelectedForeground: Color(0xFF07191D),
    ),
  );

  /// 玻璃拟物 · 白天（0.1.18 新增，用户 2026-11-28 拍板，客户端与面板
  /// 统一主题，参照 PANDA Studio 博客；共享 token 见
  /// ~/workspace/031-invest/glass-theme-tokens.md，只按观察值自己
  /// 实现，不碰对方源码）。
  /// 0.1.19（用户 10:17/10:18 两次反馈）：底色偏蓝 #DCE8F3、
  /// 近白横带 #EAF1F8、磨砂面带蓝调 rgba(230,238,248,0.60)；
  /// 卡片 2px 半透明白描边＋顶部高光、底色带轻微渐变（见
  /// [GlassCard]）。亮蓝强调 #2B7FFF、主文字 #33475B、
  /// 深藏青 #0F2A4A 不动。
  /// 对比度机查（新磨砂面复合色 #E2ECF6–#E8EFF8 上）：主文字
  /// 8.01–8.27:1、次要文字 4.87–5.03:1，均达标，不用加深文字。
  /// 次要文字没用观察值 #6B7C8D（在底色上只有 3.68:1），加深到
  /// #55677A（4.99:1）才达标；三段选中不用亮蓝作底（白字 3.76:1
  /// 不够），改用主色深蓝灰作底。两处对比度处理 0.1.19 保持不动。
  /// 0.1.20：弹窗表面改不透明（dialogSurface 实色 #EAF1F8），
  /// 卡片仍用半透明 surfaceGlass；弹窗不透、卡片透。
  static const AppThemeDefinition glassDay = AppThemeDefinition(
    id: 'glass-day',
    name: '玻璃拟物',
    brightness: Brightness.light,
    tokens: AppThemeTokens(
      deepBlue: Color(0xFF33475B),
      deepBlueLight: Color(0xFF0F2A4A),
      gold: Color(0xFF2B7FFF),
      goldHighlight: Color(0xFF7FB8FF),
      background: Color(0xFFDAE7F2),
      backgroundGradient: [Color(0xFFDAE7F2), Color(0xFFEBF2F8)],
      secondaryText: Color(0xFF55677A),
      powerGradient: [Color(0xFF2B7FFF), Color(0xFF0F2A4A)],
      powerOffGradient: [Color(0xFF9CA3AF), Color(0xFF6B7280)],
      segmentedSelectedBackground: Color(0xFF33475B),
      segmentedSelectedForeground: Colors.white,
      surfaceGlass: Color(0x99E6EEF8),
      // 0.1.20：弹窗不透明，用近白横带实色（主文字 8.27:1、
      // 次要文字约 4.9:1，与磨砂面复合色上算出来的一致）。
      dialogSurface: Color(0xFFEAF1F8),
      cardRadius: 22,
      cardBorderWidth: 2,
    ),
  );

  /// 液态玻璃七套（0.1.63）：样图「液态玻璃 UI 样图」原值。
  /// 底色取样图手机屏简化渐变（湖光/落日/深夜三色标，纯色四套单色），
  /// 0.1.64 把三套渐变调柔和（饱和 ×0.55、亮度向底色压缩，见各主题
  /// 注释，色相不变；纯色四套是纯色底，不动）；
  /// 玻璃面七套共用值（通用面 0.1.64 [.42,.15,.08]、弹窗面 [.94,.90]，
  /// 见 [AppThemeTokens.glassBarStops]/[glassSolidStops]）；
  /// Logo 颜色按样图两档（浅色纯色深蓝弧＋深金脸，其余冰白弧＋香槟金脸）。
  /// 卡片圆角 22（样图卡片 20–24，同玻璃拟物主题）。
  /// 默认主题不动（仍是 `night`），七套是新增、不删现有主题。

  /// 湖光·渐变：浅蓝渐变底（手机屏 `#8fd0ff → #4a9fe0 → #2b6cb0`），
  /// 亮度浅色；Logo 按样图走“其余五套”档（冰白弧＋香槟金脸）。
  static const AppThemeDefinition lake = AppThemeDefinition(
    id: 'lake',
    name: '湖光·渐变',
    brightness: Brightness.light,
    tokens: AppThemeTokens(
      deepBlue: Color(0xFF082E63),
      deepBlueLight: Color(0xFF0B3D84),
      gold: Color(0xFFEEC362),
      goldHighlight: Color(0xFFF4D89A),
      background: Color(0xFF8FD0FF),
      // 0.1.64：渐变调柔和（样图原值 #8fd0ff/#4a9fe0/#2b6cb0，色相仍是蓝；
      // 每档饱和 ×0.55、亮度向底色 #8FD0FF 压缩，往纯色底靠）。
      // 底色 background 不动（仍是 #8FD0FF）。
      backgroundGradient: [
        Color(0xFFA8CCE6),
        Color(0xFF8BB0CC),
        Color(0xFF7395B9),
      ],
      secondaryText: Color(0xFF5C6B7A),
      powerGradient: [Color(0xFF082E63), Color(0xFF0B3D84)],
      powerOffGradient: [Color(0xFF9CA3AF), Color(0xFF6B7280)],
      segmentedSelectedBackground: Color(0xFF082E63),
      segmentedSelectedForeground: Colors.white,
      cardRadius: 22,
      logoArc: Color(0xFFF2F7FF),
      logoFace: Color(0xFFEEC362),
      glassBarStops: [0.42, 0.15, 0.08],
      glassSolidStops: [0.94, 0.90],
    ),
  );

  /// 落日·渐变：紫→玫红→橙渐变底（手机屏 `#3a2a5e → #c65a7a → #e8873a`），
  /// 亮度深色（样图图标档按深色走）；Logo 冰白弧＋香槟金脸。
  static const AppThemeDefinition sunset = AppThemeDefinition(
    id: 'sunset',
    name: '落日·渐变',
    brightness: Brightness.dark,
    tokens: AppThemeTokens(
      deepBlue: Color(0xFF2B2350),
      deepBlueLight: Color(0xFF7A3B7A),
      gold: Color(0xFFEEC362),
      goldHighlight: Color(0xFFF4D89A),
      background: Color(0xFF3A2A5E),
      // 0.1.64：渐变调柔和（样图原值 #3a2a5e/#c65a7a/#e8873a，色相仍是暖暮；
      // 每档饱和 ×0.55、亮度向底色 #3A2A5E 压缩，往纯色底靠）。
      // 底色 background 不动（仍是 #3A2A5E）。
      backgroundGradient: [
        Color(0xFF3F3652),
        Color(0xFF8B5062),
        Color(0xFF9E693E),
      ],
      secondaryText: Color(0xFF8A9BAE),
      powerGradient: [Color(0xFF2B2350), Color(0xFF7A3B7A)],
      powerOffGradient: [Color(0xFF9CA3AF), Color(0xFF6B7280)],
      segmentedSelectedBackground: Color(0xFFEEC362),
      segmentedSelectedForeground: Color(0xFF2B2350),
      cardRadius: 22,
      logoArc: Color(0xFFF2F7FF),
      logoFace: Color(0xFFEEC362),
      glassBarStops: [0.42, 0.15, 0.08],
      glassSolidStops: [0.94, 0.90],
    ),
  );

  /// 深夜·渐变：深蓝渐变底（手机屏 `#050d1e → #082e63 → #0a1f3d`），
  /// 亮度深色；Logo 冰白弧＋香槟金脸。
  static const AppThemeDefinition deepNight = AppThemeDefinition(
    id: 'deep-night',
    name: '深夜·渐变',
    brightness: Brightness.dark,
    tokens: AppThemeTokens(
      deepBlue: Color(0xFF082E63),
      deepBlueLight: Color(0xFF0B3D84),
      gold: Color(0xFFEEC362),
      goldHighlight: Color(0xFFF4D89A),
      background: Color(0xFF050D1E),
      // 0.1.64：渐变调柔和（样图原值 #050d1e/#082e63/#0a1f3d，色相仍是深蓝；
      // 每档饱和 ×0.55、亮度向底色 #050D1E 压缩，往纯色底靠）。
      // 底色 background 不动（仍是 #050D1E）。
      backgroundGradient: [
        Color(0xFF0B0F18),
        Color(0xFF142237),
        Color(0xFF111926),
      ],
      secondaryText: Color(0xFF8A9BAE),
      powerGradient: [Color(0xFF082E63), Color(0xFF0B3D84)],
      powerOffGradient: [Color(0xFF9CA3AF), Color(0xFF6B7280)],
      segmentedSelectedBackground: Color(0xFFEEC362),
      segmentedSelectedForeground: Color(0xFF082E63),
      cardRadius: 22,
      logoArc: Color(0xFFF2F7FF),
      logoFace: Color(0xFFEEC362),
      glassBarStops: [0.42, 0.15, 0.08],
      glassSolidStops: [0.94, 0.90],
    ),
  );

  /// 纯色·云白：近白单色底 `#eef1f4`，亮度浅色；
  /// Logo 按样图浅色纯色档（深蓝弧＋深金脸），金色走深金保证浅色底可读。
  static const AppThemeDefinition cloudWhite = AppThemeDefinition(
    id: 'cloud-white',
    name: '纯色·云白',
    brightness: Brightness.light,
    tokens: AppThemeTokens(
      deepBlue: Color(0xFF082E63),
      deepBlueLight: Color(0xFF0B3D84),
      gold: Color(0xFF9C7C14),
      goldHighlight: Color(0xFFEEC362),
      background: Color(0xFFEEF1F4),
      backgroundGradient: [Color(0xFFEEF1F4)],
      secondaryText: Color(0xFF5C6B7A),
      powerGradient: [Color(0xFF082E63), Color(0xFF0B3D84)],
      powerOffGradient: [Color(0xFF9CA3AF), Color(0xFF6B7280)],
      segmentedSelectedBackground: Color(0xFF082E63),
      segmentedSelectedForeground: Colors.white,
      cardRadius: 22,
      logoArc: Color(0xFF0B3D84),
      logoFace: Color(0xFF9C7C14),
      glassBarStops: [0.42, 0.15, 0.08],
      glassSolidStops: [0.94, 0.90],
    ),
  );

  /// 纯色·雾蓝：浅蓝单色底 `#aec6db`，亮度浅色；
  /// Logo 按样图浅色纯色档（深蓝弧＋深金脸）。
  static const AppThemeDefinition mistBlue = AppThemeDefinition(
    id: 'mist-blue',
    name: '纯色·雾蓝',
    brightness: Brightness.light,
    tokens: AppThemeTokens(
      deepBlue: Color(0xFF082E63),
      deepBlueLight: Color(0xFF0B3D84),
      gold: Color(0xFF9C7C14),
      goldHighlight: Color(0xFFEEC362),
      background: Color(0xFFAEC6DB),
      backgroundGradient: [Color(0xFFAEC6DB)],
      secondaryText: Color(0xFF5C6B7A),
      powerGradient: [Color(0xFF082E63), Color(0xFF0B3D84)],
      powerOffGradient: [Color(0xFF9CA3AF), Color(0xFF6B7280)],
      segmentedSelectedBackground: Color(0xFF082E63),
      segmentedSelectedForeground: Colors.white,
      cardRadius: 22,
      logoArc: Color(0xFF0B3D84),
      logoFace: Color(0xFF9C7C14),
      glassBarStops: [0.42, 0.15, 0.08],
      glassSolidStops: [0.94, 0.90],
    ),
  );

  /// 纯色·深蓝：墨蓝单色底 `#082e63`，亮度深色；Logo 冰白弧＋香槟金脸。
  static const AppThemeDefinition navy = AppThemeDefinition(
    id: 'navy',
    name: '纯色·深蓝',
    brightness: Brightness.dark,
    tokens: AppThemeTokens(
      deepBlue: Color(0xFF082E63),
      deepBlueLight: Color(0xFF0B3D84),
      gold: Color(0xFFEEC362),
      goldHighlight: Color(0xFFF4D89A),
      background: Color(0xFF082E63),
      backgroundGradient: [Color(0xFF082E63)],
      secondaryText: Color(0xFF8A9BAE),
      powerGradient: [Color(0xFF082E63), Color(0xFF0B3D84)],
      powerOffGradient: [Color(0xFF9CA3AF), Color(0xFF6B7280)],
      segmentedSelectedBackground: Color(0xFFEEC362),
      segmentedSelectedForeground: Color(0xFF082E63),
      cardRadius: 22,
      logoArc: Color(0xFFF2F7FF),
      logoFace: Color(0xFFEEC362),
      glassBarStops: [0.42, 0.15, 0.08],
      glassSolidStops: [0.94, 0.90],
    ),
  );

  /// 纯色·石墨：深灰单色底 `#232a32`，亮度深色；Logo 冰白弧＋香槟金脸。
  static const AppThemeDefinition graphite = AppThemeDefinition(
    id: 'graphite',
    name: '纯色·石墨',
    brightness: Brightness.dark,
    tokens: AppThemeTokens(
      deepBlue: Color(0xFF232A32),
      deepBlueLight: Color(0xFF34404D),
      gold: Color(0xFFEEC362),
      goldHighlight: Color(0xFFF4D89A),
      background: Color(0xFF232A32),
      backgroundGradient: [Color(0xFF232A32)],
      secondaryText: Color(0xFF8A9BAE),
      powerGradient: [Color(0xFF232A32), Color(0xFF34404D)],
      powerOffGradient: [Color(0xFF9CA3AF), Color(0xFF6B7280)],
      segmentedSelectedBackground: Color(0xFFEEC362),
      segmentedSelectedForeground: Color(0xFF232A32),
      cardRadius: 22,
      logoArc: Color(0xFFF2F7FF),
      logoFace: Color(0xFFEEC362),
      glassBarStops: [0.42, 0.15, 0.08],
      glassSolidStops: [0.94, 0.90],
    ),
  );

  /// 全部已注册主题（设置页切换列表从这里出）。
  static const List<AppThemeDefinition> all = [
    day,
    night,
    obsidianDay,
    obsidianNight,
    celadonDay,
    celadonNight,
    sakuraDay,
    sakuraNight,
    violetDay,
    violetNight,
    seasaltDay,
    seasaltNight,
    limeDay,
    limeNight,
    peachDay,
    peachNight,
    lemonDay,
    lemonNight,
    moonlightDay,
    moonlightNight,
    cometDay,
    cometNight,
    glassDay,
    lake,
    sunset,
    deepNight,
    cloudWhite,
    mistBlue,
    navy,
    graphite,
  ];

  /// 默认主题 id（0.1.21：改回原先的夜晚模式）。
  static const String defaultId = 'night';

  /// 按 id 取主题；id 不存在时回落默认主题（不让坏偏好拖垮界面）。
  static AppThemeDefinition byId(String? id) {
    for (final theme in all) {
      if (theme.id == id) return theme;
    }
    return all.firstWhere((t) => t.id == defaultId, orElse: () => day);
  }
}

/// 取当前主题的 token（页面代码只读它，不直接写死色值）。
/// 只能在有 [Theme] 的子树里调；没有时回落默认主题的 token。
AppThemeTokens appThemeTokensOf(BuildContext context) {
  return Theme.of(context).extension<AppThemeTokens>() ??
      AppThemes.night.tokens;
}
