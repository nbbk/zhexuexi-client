// 0.1.63：大开关恢复 PNG 真实 Logo（[_PowerButtonLogo]，底图＋三道弧
// 分层图），0.1.62 的线稿版已撤。
// 0.1.64：关态恢复 0.1.61 的置灰——整个 Logo（脸＋三道弧）包
// Opacity(0.45)＋Rec.709 去色矩阵（ColorFiltered），只剩淡灰轮廓。
// 0.1.74 状态语言（用户拍板）：开态 Logo 全原金（资产原色不染色，
// 二十套主题统一，不再跟点缀/反白走），关态全置灰；此前按主题
// token srcIn 染色（暗色跟点缀、亮色反白、墨蓝冰白弧）已撤。
// 尺寸比例不动（size 48、logoScale 1.2、offArcAlpha 0.25）。
//
// 断言 Image 图层的 asset 与不染色（color 为 null），关态弧层压暗
// Opacity(0.25)、整层再包 Opacity(0.45)＋ColorFiltered 去色，
// 开态无压暗、无去色；golden 是 48px 的关／开 × 浅底／深底共 4 张
// （0.1.74 渲染变了须 --update-goldens 重拍后人工对照：开态全原金
// 哲人侧脸＋三道弧、关态全灰但认得出轮廓，不得自动通过——
// golden 只是防回归，不证明像 Logo）。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zhexuexi_client/widgets/power_button.dart';

/// 0.1.94 cacheWidth 后 Image.image 是 ResizeImage 包 AssetImage，
/// 取 asset 名先解包。
String? _assetNameOf(Image image) {
  final provider = image.image;
  final inner = provider is ResizeImage ? provider.imageProvider : provider;
  return inner is AssetImage ? inner.assetName : null;
}

bool _isAssetImage(Widget w) => w is Image && _assetNameOf(w) != null;

const _dayBg = Color(0xFFFAF7F0);
const _nightBg = Color(0xFF070F1C);

const _baseAsset = 'assets/logo/logo_no_arcs.png';
const _arcAssets = [
  'assets/logo/logo_arc_0.png',
  'assets/logo/logo_arc_1.png',
  'assets/logo/logo_arc_2.png',
];

Future<void> _pumpIcon(
  WidgetTester tester, {
  required bool isOn,
  double size = 48,
  Color background = _dayBg,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        backgroundColor: background,
        body: Center(
          child: PowerButtonIcon(size: size, isOn: isOn),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// 按 asset 路径取 4 张 Image 图层。
Map<String, Image> _imagesByAsset(WidgetTester tester) {
  final images = tester.widgetList<Image>(
    find.byWidgetPredicate(_isAssetImage),
  );
  return {
    for (final image in images) _assetNameOf(image)!: image,
  };
}

Finder _opacity025Finder() =>
    find.byWidgetPredicate((w) => w is Opacity && w.opacity == 0.25);

Finder _opacity045Finder() =>
    find.byWidgetPredicate((w) => w is Opacity && w.opacity == 0.45);

/// 关态整层去色：底图与弧层都在一个 ColorFiltered 祖先之下
///（去色矩阵本身没有公开读值口径，只断言 ColorFiltered 在、不在）。
Finder _colorFilteredFinder() => find.byType(ColorFiltered);

void main() {
  group('PNG Logo 原金/置灰（0.1.74 不染色）', () {
    testWidgets('浅底关态：全置灰，弧压暗 0.25', (tester) async {
      await _pumpIcon(tester, isOn: false);
      final images = _imagesByAsset(tester);
      expect(images.keys.toSet(), {_baseAsset, ..._arcAssets});
      for (final image in images.values) {
        expect(image.color, isNull);
      }
      // 弧层包在 Opacity(0.25) 里；整个 Logo（底图＋弧）再包一层
      // Opacity(0.45)＋ColorFiltered 去色（0.1.64 恢复 0.1.61 置灰）。
      final arcFinder = find.byWidgetPredicate(
        (w) =>
            w is Image && _assetNameOf(w) != null &&
            _arcAssets.contains(_assetNameOf(w)!),
      );
      expect(
        find.ancestor(of: arcFinder, matching: _opacity025Finder()),
        findsWidgets,
      );
      final baseFinder = find.byWidgetPredicate(
        (w) =>
            w is Image && _assetNameOf(w) != null &&
            _assetNameOf(w)! == _baseAsset,
      );
      expect(
        find.ancestor(of: baseFinder, matching: _opacity025Finder()),
        findsNothing,
      );
      expect(
        find.ancestor(of: baseFinder, matching: _opacity045Finder()),
        findsOneWidget,
      );
      expect(
        find.ancestor(of: arcFinder, matching: _opacity045Finder()),
        findsWidgets,
      );
      expect(
        find.ancestor(of: baseFinder, matching: _colorFilteredFinder()),
        findsOneWidget,
      );
      expect(
        find.ancestor(of: arcFinder, matching: _colorFilteredFinder()),
        findsWidgets,
      );
      // Logo 是图片层，没有任何手绘 CustomPaint（MaterialApp 的
      // DEBUG 横幅本身就是一个 CustomPaint，只查图标子树内）。
      expect(
        find.descendant(
          of: find.byType(PowerButtonIcon),
          matching: find.byType(CustomPaint),
        ),
        findsNothing,
      );
    });

    testWidgets('浅底开态：全原金不染色，无 0.25 压暗', (tester) async {
      await _pumpIcon(tester, isOn: true);
      final images = _imagesByAsset(tester);
      expect(images.keys.toSet(), {_baseAsset, ..._arcAssets});
      for (final image in images.values) {
        expect(image.color, isNull);
      }
      expect(
        find.ancestor(of: find.byType(Image), matching: _opacity025Finder()),
        findsNothing,
      );
      // 开态全彩：没有 0.45 变暗、没有去色。
      expect(
        find.ancestor(of: find.byType(Image), matching: _opacity045Finder()),
        findsNothing,
      );
      expect(
        find.ancestor(of: find.byType(Image), matching: _colorFilteredFinder()),
        findsNothing,
      );
      // Logo 是图片层，没有任何手绘 CustomPaint（MaterialApp 的
      // DEBUG 横幅本身就是一个 CustomPaint，只查图标子树内）。
      expect(
        find.descendant(
          of: find.byType(PowerButtonIcon),
          matching: find.byType(CustomPaint),
        ),
        findsNothing,
      );
    });

    testWidgets('深底关态：全置灰，弧压暗 0.25', (tester) async {
      await _pumpIcon(tester, isOn: false, background: _nightBg);
      final images = _imagesByAsset(tester);
      expect(images.keys.toSet(), {_baseAsset, ..._arcAssets});
      for (final image in images.values) {
        expect(image.color, isNull);
      }
      final arcFinder = find.byWidgetPredicate(
        (w) =>
            w is Image && _assetNameOf(w) != null &&
            _arcAssets.contains(_assetNameOf(w)!),
      );
      expect(
        find.ancestor(of: arcFinder, matching: _opacity025Finder()),
        findsWidgets,
      );
      // 整个 Logo 再包 Opacity(0.45)＋ColorFiltered 去色
      // （0.1.64 恢复 0.1.61 置灰）。
      final baseFinder = find.byWidgetPredicate(
        (w) =>
            w is Image && _assetNameOf(w) != null &&
            _assetNameOf(w)! == _baseAsset,
      );
      expect(
        find.ancestor(of: baseFinder, matching: _opacity045Finder()),
        findsOneWidget,
      );
      expect(
        find.ancestor(of: arcFinder, matching: _opacity045Finder()),
        findsWidgets,
      );
      expect(
        find.ancestor(of: baseFinder, matching: _colorFilteredFinder()),
        findsOneWidget,
      );
      // Logo 是图片层，没有任何手绘 CustomPaint（MaterialApp 的
      // DEBUG 横幅本身就是一个 CustomPaint，只查图标子树内）。
      expect(
        find.descendant(
          of: find.byType(PowerButtonIcon),
          matching: find.byType(CustomPaint),
        ),
        findsNothing,
      );
    });

    testWidgets('深底开态：全原金不染色，无 0.25 压暗', (tester) async {
      await _pumpIcon(tester, isOn: true, background: _nightBg);
      final images = _imagesByAsset(tester);
      expect(images.keys.toSet(), {_baseAsset, ..._arcAssets});
      for (final image in images.values) {
        expect(image.color, isNull);
      }
      expect(
        find.ancestor(of: find.byType(Image), matching: _opacity025Finder()),
        findsNothing,
      );
      // 开态全彩：没有 0.45 变暗、没有去色。
      expect(
        find.ancestor(of: find.byType(Image), matching: _opacity045Finder()),
        findsNothing,
      );
      expect(
        find.ancestor(of: find.byType(Image), matching: _colorFilteredFinder()),
        findsNothing,
      );
      // Logo 是图片层，没有任何手绘 CustomPaint（MaterialApp 的
      // DEBUG 横幅本身就是一个 CustomPaint，只查图标子树内）。
      expect(
        find.descendant(
          of: find.byType(PowerButtonIcon),
          matching: find.byType(CustomPaint),
        ),
        findsNothing,
      );
    });
  });

  group('PNG Logo golden（48px）', () {
    testWidgets('白天待机', (tester) async {
      await _pumpIcon(tester, isOn: false);
      await expectLater(
        find.byType(PowerButtonIcon),
        matchesGoldenFile('goldens/power_button_logo_image_48_day_off.png'),
      );
    });

    testWidgets('白天开态', (tester) async {
      await _pumpIcon(tester, isOn: true);
      await expectLater(
        find.byType(PowerButtonIcon),
        matchesGoldenFile('goldens/power_button_logo_image_48_day_on.png'),
      );
    });

    testWidgets('夜晚待机', (tester) async {
      await _pumpIcon(tester, isOn: false, background: _nightBg);
      await expectLater(
        find.byType(PowerButtonIcon),
        matchesGoldenFile('goldens/power_button_logo_image_48_night_off.png'),
      );
    });

    testWidgets('夜晚开态', (tester) async {
      await _pumpIcon(tester, isOn: true, background: _nightBg);
      await expectLater(
        find.byType(PowerButtonIcon),
        matchesGoldenFile('goldens/power_button_logo_image_48_night_on.png'),
      );
    });
  });
}
