// 0.1.63：大开关恢复 PNG 真实 Logo（[_PowerButtonLogo]，底图＋三道弧
// 分层图，颜色跟随主题配置），0.1.62 的线稿版已撤。
// 0.1.64：关态恢复 0.1.61 的置灰——整个 Logo（脸＋三道弧）包
// Opacity(0.45)＋Rec.709 去色矩阵（ColorFiltered），只剩淡灰轮廓；
// 开态全彩亮金不动。尺寸比例不动（size 48、logoScale 1.2、
// offArcAlpha 0.25）。
//
// 断言 Image 图层的 asset 与着色（弧 color＝arcColor、底图 color＝
// faceColor），关态弧层压暗 Opacity(0.25)、整层再包 Opacity(0.45)＋
// ColorFiltered 去色，开态无压暗、无去色；
// golden 是 48px 的待机／开态 × 白天／夜晚共 4 张。
// 注意：0.1.64 改了关态渲染，关态两张 golden 须 --update-goldens 重拍
// 后再人工对照验收（灰的、但认得出哲人侧脸＋三道弧），不得自动通过——
// golden 只是防回归，不证明像 Logo。
//
// 注意：golden 首次生成（--update-goldens）后必须人工对照
// assets/logo/logo.png 肉眼验收（金色哲人侧脸＋三道信号弧、
// 弧与脸的颜色与着色档位对不对），不得自动通过——
// golden 只是防回归，不证明像 Logo。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zhexuexi_client/widgets/power_button.dart';

const _dayArc = Color(0xFF082E63);
const _dayFace = Color(0xFF9C7C14);
const _nightArc = Color(0xFFF2F7FF);
const _nightFace = Color(0xFFEEC362);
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
  required Color arcColor,
  required Color faceColor,
  required bool isOn,
  double size = 48,
  Color background = _dayBg,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        backgroundColor: background,
        body: Center(
          child: PowerButtonIcon(
            color: arcColor,
            faceColor: faceColor,
            size: size,
            isOn: isOn,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// 按 asset 路径取 4 张 Image 图层。
Map<String, Image> _imagesByAsset(WidgetTester tester) {
  final images = tester.widgetList<Image>(
    find.byWidgetPredicate((w) => w is Image && w.image is AssetImage),
  );
  return {
    for (final image in images) (image.image as AssetImage).assetName: image,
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
  group('PNG Logo 图层着色', () {
    testWidgets('白天待机：深蓝弧＋深金脸，弧压暗 0.25', (tester) async {
      await _pumpIcon(
        tester,
        arcColor: _dayArc,
        faceColor: _dayFace,
        isOn: false,
      );
      final images = _imagesByAsset(tester);
      expect(images.keys.toSet(), {_baseAsset, ..._arcAssets});
      expect(images[_baseAsset]!.color, _dayFace);
      for (final asset in _arcAssets) {
        expect(images[asset]!.color, _dayArc);
      }
      // 弧层包在 Opacity(0.25) 里；整个 Logo（底图＋弧）再包一层
      // Opacity(0.45)＋ColorFiltered 去色（0.1.64 恢复 0.1.61 置灰）。
      final arcFinder = find.byWidgetPredicate(
        (w) =>
            w is Image &&
            w.image is AssetImage &&
            _arcAssets.contains((w.image as AssetImage).assetName),
      );
      expect(
        find.ancestor(of: arcFinder, matching: _opacity025Finder()),
        findsWidgets,
      );
      final baseFinder = find.byWidgetPredicate(
        (w) =>
            w is Image &&
            w.image is AssetImage &&
            (w.image as AssetImage).assetName == _baseAsset,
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

    testWidgets('白天开态：弧与脸都变深金，无 0.25 压暗', (tester) async {
      await _pumpIcon(
        tester,
        arcColor: _dayFace,
        faceColor: _dayFace,
        isOn: true,
      );
      final images = _imagesByAsset(tester);
      expect(images.keys.toSet(), {_baseAsset, ..._arcAssets});
      for (final image in images.values) {
        expect(image.color, _dayFace);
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

    testWidgets('夜晚待机：冰白弧＋香槟金脸，弧压暗 0.25', (tester) async {
      await _pumpIcon(
        tester,
        arcColor: _nightArc,
        faceColor: _nightFace,
        isOn: false,
        background: _nightBg,
      );
      final images = _imagesByAsset(tester);
      expect(images.keys.toSet(), {_baseAsset, ..._arcAssets});
      expect(images[_baseAsset]!.color, _nightFace);
      for (final asset in _arcAssets) {
        expect(images[asset]!.color, _nightArc);
      }
      final arcFinder = find.byWidgetPredicate(
        (w) =>
            w is Image &&
            w.image is AssetImage &&
            _arcAssets.contains((w.image as AssetImage).assetName),
      );
      expect(
        find.ancestor(of: arcFinder, matching: _opacity025Finder()),
        findsWidgets,
      );
      // 整个 Logo 再包 Opacity(0.45)＋ColorFiltered 去色
      // （0.1.64 恢复 0.1.61 置灰）。
      final baseFinder = find.byWidgetPredicate(
        (w) =>
            w is Image &&
            w.image is AssetImage &&
            (w.image as AssetImage).assetName == _baseAsset,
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

    testWidgets('夜晚开态：弧与脸都变香槟金，无 0.25 压暗', (tester) async {
      await _pumpIcon(
        tester,
        arcColor: _nightFace,
        faceColor: _nightFace,
        isOn: true,
        background: _nightBg,
      );
      final images = _imagesByAsset(tester);
      expect(images.keys.toSet(), {_baseAsset, ..._arcAssets});
      for (final image in images.values) {
        expect(image.color, _nightFace);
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
      await _pumpIcon(
        tester,
        arcColor: _dayArc,
        faceColor: _dayFace,
        isOn: false,
      );
      await expectLater(
        find.byType(PowerButtonIcon),
        matchesGoldenFile('goldens/power_button_logo_image_48_day_off.png'),
      );
    });

    testWidgets('白天开态', (tester) async {
      await _pumpIcon(
        tester,
        arcColor: _dayFace,
        faceColor: _dayFace,
        isOn: true,
      );
      await expectLater(
        find.byType(PowerButtonIcon),
        matchesGoldenFile('goldens/power_button_logo_image_48_day_on.png'),
      );
    });

    testWidgets('夜晚待机', (tester) async {
      await _pumpIcon(
        tester,
        arcColor: _nightArc,
        faceColor: _nightFace,
        isOn: false,
        background: _nightBg,
      );
      await expectLater(
        find.byType(PowerButtonIcon),
        matchesGoldenFile('goldens/power_button_logo_image_48_night_off.png'),
      );
    });

    testWidgets('夜晚开态', (tester) async {
      await _pumpIcon(
        tester,
        arcColor: _nightFace,
        faceColor: _nightFace,
        isOn: true,
        background: _nightBg,
      );
      await expectLater(
        find.byType(PowerButtonIcon),
        matchesGoldenFile('goldens/power_button_logo_image_48_night_on.png'),
      );
    });
  });
}
