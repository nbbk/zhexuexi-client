// 0.1.63 模糊实拍证明：玻璃栏/菜单是真模糊，不是只改了参数。
//
// 场景与探针 H6 同款（见 031-invest/063-changes.md）：800×600 视口，
// 红/蓝 200px 条纹列表，pinned 玻璃 SliverAppBar（栏底 136 高的搜索行），
// 滚 228 使红/蓝边界落在栏底区（y≈164）。像素采样断言：
// - 栏内（工具栏区与栏底区）条纹被玻璃染过色——不是原色条纹；
// - 栏底区边界上下翻色——滚动内容确实从栏底玻璃下经过；
// - 栏下（无玻璃区）是原色条纹——对照组，证明染色来自玻璃。
// 注意：探针里裸 flutter MaterialApp＋BackdropFilter 会在测试光栅器里
// 画出一片黄块（测试环境 artifact，真机与 material_ui MaterialApp
// 下没有），所以这里必须用 AppThemes.day 主题＋material_ui MaterialApp
//（与产品一致），不要换回裸 MaterialApp。
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zhexuexi_client/core/app_theme.dart';
import 'package:zhexuexi_client/widgets/liquid_glass.dart';

const _goldenPath = 'test/goldens/blur_proof_sliver_bottom.png';

/// 读 golden PNG，返回按 (x, y) 取色的函数（rawRgba）。
Future<Color Function(int x, int y)> _loadGoldenPixels() async {
  final bytes = await File(_goldenPath).readAsBytes();
  final codec = await ui.instantiateImageCodec(bytes);
  final frame = await codec.getNextFrame();
  final image = frame.image;
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  final rgba = data!.buffer.asUint8List();
  final width = image.width;
  return (int x, int y) {
    final i = (y * width + x) * 4;
    return Color.fromARGB(0xFF, rgba[i], rgba[i + 1], rgba[i + 2]);
  };
}

void main() {
  testWidgets('模糊实拍：滚动条纹经过玻璃 SliverAppBar 栏底（golden）', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = ScrollController();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemes.day.themeData,
        home: Scaffold(
          backgroundColor: Colors.white,
          body: CustomScrollView(
            controller: controller,
            slivers: [
              LiquidGlassSliverAppBar(
                title: const Text('节点'),
                bottom: PreferredSize(
                  preferredSize: const Size.fromHeight(136),
                  child: Container(
                    height: 136,
                    alignment: Alignment.center,
                    child: const Text('搜索行'),
                  ),
                ),
              ),
              SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) => Container(
                    height: 200,
                    color: index.isEven ? Colors.red : Colors.blue,
                  ),
                  childCount: 6,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    controller.jumpTo(228);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    await expectLater(
      find.byType(CustomScrollView),
      matchesGoldenFile('goldens/blur_proof_sliver_bottom.png'),
    );
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('模糊实拍：像素采样——栏内条纹被玻璃染色，栏下是原色', () async {
    // 0.1.64：通用玻璃白面由 [.62, .22, .12] 收到 [.42, .15, .08]、
    // 白边 .65→.45，栏内染色比 0.1.63 淡一档——采样区间相应放宽
    // （g/b 下限 60→50、上限 150→170，下方蓝条 r/g 区间同步放宽），
    // 断言仍是“栏内不是原色、栏下是原色”，不是放水：栏内像素仍须
    // 明显偏离原色红 (244,67,54)／原色蓝，且栏下对照组区间一字不动。
    // golden 本身 0.1.64 也须 --update-goldens 重拍（玻璃改了）。
    // 0.1.66：顶栏改走 dense 档（白面 .92/.88＋blur 32，bug ②顶栏加实），
    // 条纹在栏内几乎被盖住、只剩一层淡淡的色晕（红晕／蓝晕），不再是
    // 0.1.63–0.1.64 的粉红。断言改成“栏内是淡淡的色晕、栏下是原色”：
    // 栏内像素须是近白（各档都高、饱和度低），且晕的颜色跟着底下条纹
    // 走（红区偏粉红、蓝区偏淡蓝），证明玻璃仍是半透明的磨砂（不是
    // 一块实色白板）、内容确实从栏底玻璃下经过；栏下对照组一字不动。
    // 实测值（新 golden）：工具栏 (249,238,239)、栏底上方 (243,230,232)、
    // 边界上 (242,229,231)、边界下 (221,236,249)、栏下对照 (244,67,54)。
    final pixel = await _loadGoldenPixels();
    // 工具栏区（y=30）：红条纹透过 dense 玻璃只剩淡淡的粉红晕，
    // 不是原色红 (244,67,54)，也不是实色白板（r 略大于 g/b）。
    final toolbar = pixel(700, 30);
    expect((toolbar.r * 255).round(), inInclusiveRange(230, 255));
    expect((toolbar.g * 255).round(), inInclusiveRange(220, 250));
    expect((toolbar.b * 255).round(), inInclusiveRange(220, 250));
    expect((toolbar.r * 255).round(), greaterThan((toolbar.g * 255).round()));
    // 栏底区边界上方（y=150）：同样是淡淡的粉红晕——栏底玻璃盖住了搜索行区。
    final above = pixel(700, 150);
    expect((above.r * 255).round(), inInclusiveRange(225, 255));
    expect((above.g * 255).round(), inInclusiveRange(215, 250));
    expect((above.b * 255).round(), inInclusiveRange(215, 250));
    expect((above.r * 255).round(), greaterThan((above.g * 255).round()));
    // 栏底区边界下方（y=170）：已翻成淡淡的蓝晕——内容从栏底玻璃下经过了。
    final below = pixel(700, 170);
    expect((below.r * 255).round(), inInclusiveRange(200, 240));
    expect((below.g * 255).round(), inInclusiveRange(220, 250));
    expect((below.b * 255).round(), inInclusiveRange(235, 255));
    expect((below.b * 255).round(), greaterThan((below.r * 255).round()));
    // 边界两侧晕色翻转（y=160 偏粉红、y=166 偏淡蓝）。
    expect(
      (pixel(700, 160).r * 255).round(),
      greaterThan((pixel(700, 160).g * 255).round()),
    );
    expect(
      (pixel(700, 166).b * 255).round(),
      greaterThan((pixel(700, 166).r * 255).round()),
    );
    // 对照组：栏下无玻璃区（y=400）是原色红条纹，未被染色。
    final raw = pixel(700, 400);
    expect((raw.r * 255).round(), inInclusiveRange(234, 254));
    expect((raw.g * 255).round(), inInclusiveRange(57, 77));
    expect((raw.b * 255).round(), inInclusiveRange(44, 64));
  });
}
