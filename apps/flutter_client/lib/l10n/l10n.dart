import 'package:flutter/foundation.dart';

import 'en_strings.dart';

/// 界面语言（0.1.76）：简体中文 / English。
///
/// 机制：中文原文作 key 查表。界面文案一律写 `tr('设置')`，
/// 英文界面查 [enStrings]，查不到回落中文原文——中文是源语言，
/// 默认中文界面与加语言前逐字一致。带参数的文案用模板：
/// `trf('已用 {0} GB', [used])`，模板里的 `{n}` 按参数顺序替换，
/// 中文模板本身就是 key。完整性由 test/l10n_test.dart 强制：
/// 每个 tr/trf 的 key 必须有英文译文，lib 内不许残留裸中文字符串
/// （白名单除外）。
///
/// 当前语言是全局状态：设置页切换时改 [appLocale] 并持久化，
/// 根组件监听 [appLocaleListenable] 整树重建，立即生效不重启。
/// 品牌名「哲学系」两种语言都保留原字（logo 标识一致），
/// 不进翻译表。
enum AppLocale {
  zh('zh', '简体中文'),
  en('en', 'English');

  const AppLocale(this.key, this.label);

  /// 持久化用的键（shared_preferences `app_locale`）。
  final String key;

  /// 语言选择里显示的名字（各语言用自己的名字，不翻译）。
  final String label;

  static AppLocale fromKey(String? key) => AppLocale.values.firstWhere(
        (l) => l.key == key,
        orElse: () => AppLocale.zh,
      );
}

final ValueNotifier<AppLocale> appLocaleListenable =
    ValueNotifier<AppLocale>(AppLocale.zh);

AppLocale get appLocale => appLocaleListenable.value;

void setAppLocale(AppLocale locale) {
  appLocaleListenable.value = locale;
}

/// 翻译一条界面文案。[zh] 是中文原文，也是查表 key。
String tr(String zh) {
  if (appLocale == AppLocale.zh) return zh;
  return enStrings[zh] ?? zh;
}

/// 翻译带参数的界面文案。模板用 `{0}`、`{1}`… 占位，
/// [args] 按顺序填入；英文模板占位顺序可以不同。
String trf(String template, List<Object?> args) {
  var text = tr(template);
  for (var i = 0; i < args.length; i++) {
    text = text.replaceAll('{$i}', '${args[i]}');
  }
  return text;
}
