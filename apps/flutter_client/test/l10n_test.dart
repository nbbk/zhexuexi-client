// 界面语言防漏测试（0.1.76）：
// 1. lib 里每个 tr/trf 的 key 必须有英文译文，占位 {n} 一一对应；
// 2. 英文表不许多出无主 key（主题名经 tr(theme.name) 动态查表，
//    单独核二十套都在表里）；
// 3. lib 内不许残留裸中文字符串（白名单逐项说明），以后新增
//    文案忘了走 tr() 这里会红；
// 4. 英文界面能渲染、底栏与状态文案是英文。
import 'dart:io';
import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:zhexuexi_client/core/app_theme.dart';
import 'package:zhexuexi_client/core/egress_preference.dart';
import 'package:zhexuexi_client/features/settings/core_log_page.dart';
import 'package:zhexuexi_client/l10n/en_strings.dart';
import 'package:zhexuexi_client/l10n/l10n.dart';
import 'package:zhexuexi_client/main.dart';
import 'package:zhexuexi_client/services/settings_notifier.dart';

/// 裸中文白名单文件（整文件不扫）：
/// - diagnostics_service：诊断包导出文本，保持中文（发给排障方看）；
/// - brand_config：品牌名「哲学系」；
/// - app_theme：二十套主题中文名是数据源，显示处 tr(name) 查表；
/// - l10n 本身：中文 key 就住在这里。
const _whitelistFiles = {
  'lib/services/diagnostics_service.dart',
  'lib/brand/brand_config.dart',
  'lib/core/app_theme.dart',
};

/// 裸中文白名单字符串（数据/文件名/语言名，不是界面文案）：
/// 品牌名、默认订阅名、手动节点分组名、节点名后缀、exe 文件名、
/// 语言自己的名字。
const _whitelistStrings = {
  '哲学系',
  '主订阅',
  '自家面板',
  '手动添加',
  '-中转',
  '-直连',
  '哲学系.exe',
  '哲学系.exe.sha256',
  '简体中文',
};

/// 动态查表的中文数据源（显示处经 tr(_label) 等变量查表，字面量
/// 扫描抓不到）：枚举 label（更新通道/出口优先/日志过滤）＋系统
/// 默认订阅名。0.1.79 前这组只在裸中文白名单里放行、没要求英文
/// 表有译文，结果「自动」等 8 条漏译。现在单独成组：必须在
/// enStrings 里有译文，且不算无主 key。
const _dynamicLabelStrings = {
  '主订阅',
  '手动添加',
  '自动',
  '阿里云 OSS',
  '自家服务器',
  '全部',
  '警告',
  '错误',
  '关闭（仅 IPv4）',
  '跟随节点',
  'IPv4 优先',
  'IPv6 优先',
};

final _cjk = RegExp(r'[一-鿿]');

List<File> _libFiles() {
  return Directory('lib')
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .where((f) => !f.path.contains('lib/l10n/'))
      .toList();
}

/// 去掉注释（行注释与块注释），保留字符串内容。
String _stripComments(String src) {
  final out = StringBuffer();
  var i = 0;
  while (i < src.length) {
    if (src.startsWith('//', i)) {
      final j = src.indexOf('\n', i);
      i = j < 0 ? src.length : j;
    } else if (src.startsWith('/*', i)) {
      final j = src.indexOf('*/', i);
      i = j < 0 ? src.length : j + 2;
    } else if (src[i] == "'" || src[i] == '"') {
      final q = src[i];
      var j = i + 1;
      while (j < src.length && src[j] != q) {
        if (src[j] == r'\') j++;
        j++;
      }
      out.write(src.substring(i, j + 1 > src.length ? src.length : j + 1));
      i = j + 1;
    } else {
      out.write(src[i]);
      i++;
    }
  }
  return out.toString();
}

void main() {
  test('每个 tr/trf key 都有英文译文且占位对应', () {
    final keyPattern = RegExp(r"\btrf?\('((?:[^'\\]|\\.)*)'");
    final keys = <String>{};
    for (final file in _libFiles()) {
      final src = _stripComments(file.readAsStringSync());
      for (final m in keyPattern.allMatches(src)) {
        keys.add(m
            .group(1)!
            .replaceAll(r'\n', '\n')
            .replaceAll(r"\'", "'")
            .replaceAll(r'\$', r'$'));
      }
    }
    expect(keys.length, greaterThan(600), reason: 'key 提取疑似失效');
    final missing = keys.where((k) => !enStrings.containsKey(k)).toList();
    expect(missing, isEmpty, reason: '缺英文译文: $missing');
    for (final key in keys) {
      final zhSlots =
          RegExp(r'\{\d+\}').allMatches(key).map((m) => m.group(0)).toSet();
      final enSlots = RegExp(r'\{\d+\}')
          .allMatches(enStrings[key]!)
          .map((m) => m.group(0))
          .toSet();
      expect(enSlots, zhSlots, reason: '占位不一致: $key');
    }
    // 英文表不许多出无主 key；主题名是动态查表，单独放行并核全。
    final themeNames = AppThemes.all.map((t) => t.name).toSet();
    expect(themeNames.length, 20);
    for (final name in themeNames) {
      expect(enStrings.containsKey(name), isTrue, reason: '主题名缺英文: $name');
    }
    // 动态查表的数据源（枚举 label 等）字面量扫描抓不到，单独核
    // 英文表里必须有译文（0.1.79：「自动」等 8 条就是这么漏的）。
    for (final name in _dynamicLabelStrings) {
      expect(enStrings.containsKey(name), isTrue,
          reason: '动态 label 缺英文: $name');
    }
    final extra = enStrings.keys
        .where((k) =>
            !keys.contains(k) &&
            !themeNames.contains(k) &&
            !_dynamicLabelStrings.contains(k))
        .toList();
    expect(extra, isEmpty, reason: '英文表多出无主 key: $extra');
  });

  test('lib 内无裸中文字符串残留（白名单除外）', () {
    final literalPattern = RegExp(
      r"""'(?:[^'\\\n]|\\.)*'""" r'''|"(?:[^"\\\n]|\\.)*"''',
    );
    final offenders = <String>[];
    for (final file in _libFiles()) {
      final rel = file.path.replaceAll(r'\', '/');
      if (_whitelistFiles.contains(rel)) continue;
      final lines = file.readAsStringSync().split('\n');
      var inTriple = false;
      var debugDepth = 0;
      for (var i = 0; i < lines.length; i++) {
        final raw = lines[i];
        // 三引号字符串（PowerShell 自更新脚本）整段跳过：脚本内容
        // 不是界面文案。
        if (raw.contains("'''") || raw.contains('"""')) {
          inTriple = !inTriple;
          continue;
        }
        if (inTriple) continue;
        final line = _stripComments(raw);
        // debugPrint 语句（含跨行续行）是调试日志，不翻译。
        if (debugDepth > 0 || line.contains('debugPrint')) {
          debugDepth += '('.allMatches(line).length -
              ')'.allMatches(line).length;
          if (debugDepth < 0) debugDepth = 0;
          continue;
        }
        for (final m in literalPattern.allMatches(line)) {
          final literal = m.group(0)!;
          final inner = literal.substring(1, literal.length - 1);
          if (!_cjk.hasMatch(inner)) continue;
          if (_whitelistStrings.contains(inner)) continue;
          if (_dynamicLabelStrings.contains(inner)) continue;
          // tr('...') / trf('...') 的 key 本身是中文，合法。
          final before = line.substring(0, m.start).trimRight();
          if (before.endsWith('tr(') || before.endsWith('trf(')) continue;
          offenders.add('$rel:${i + 1} $literal');
        }
      }
    }
    expect(offenders, isEmpty,
        reason: '裸中文字符串（应走 tr() 或加白名单说明）:\n${offenders.join('\n')}');
  });

  test('英文下枚举 label 无中文残留（更新通道/出口优先/日志过滤）', () {
    setAppLocale(AppLocale.en);
    addTearDown(() => setAppLocale(AppLocale.zh));
    final labels = [
      for (final c in UpdateChannel.values) c.label,
      for (final e in EgressPreference.values) e.label,
      for (final f in CoreLogFilter.values) f.label,
    ];
    for (final label in labels) {
      expect(_cjk.hasMatch(label), isFalse, reason: 'label 未译: $label');
    }
  });

  testWidgets('英文界面渲染：底栏与状态文案是英文', (tester) async {
    tester.view.physicalSize = const Size(390, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    setAppLocale(AppLocale.en);
    addTearDown(() => setAppLocale(AppLocale.zh));
    await tester.pumpWidget(const ProviderScope(child: ZhexuexiApp()));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text(enStrings['首页']!), findsOneWidget);
    expect(find.text(enStrings['节点']!), findsOneWidget);
    expect(find.text(enStrings['设置']!), findsOneWidget);
    expect(find.text(enStrings['静候连接']!), findsOneWidget);
    expect(find.text('首页'), findsNothing);
  });
}
