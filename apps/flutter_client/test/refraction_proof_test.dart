import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zhexuexi_client/core/app_theme.dart';
import 'package:zhexuexi_client/widgets/refractive_glass.dart';

/// 折射证明（0.1.65）：生产 `.frag` 是不是真折射，不只是变模糊。
///
/// 测试光栅器不支持 `ImageFilter.shader`（实测
/// `isShaderFilterSupported=false`），BackdropFilter 证明在测试里跑不
/// 起来；真机（Impeller：安卓默认、Windows 3.27 起默认）走
/// BackdropFilter＋shader，逻辑与框架自带 `stretch_effect` 同款
/// （`FragmentProgram.fromAsset`，float 索引 0、1 留给 `uSize`，自定
/// 义 uniform 从 2 起；见 `~/workspace/toolchains/flutter/packages/
/// flutter/lib/src/widgets/stretch_effect.dart`）。
///
/// 所以证明分两层：
/// 1. GLSL 数学：纯 `PictureRecorder`＋`Canvas` 跑同一份生产 shader
///    （不用 widget、不 pump——实测 CustomPaint＋RepaintBoundary.toImage
///    那条路体跑完了、断言全过，但测试在体后收尾时挂住不返回，tester
///    空闲；见 065-changes.md），条纹底色在玻璃左边缘翻色（折射把边
///    界弯了 ≥5px），玻璃中部不变色；
/// 2. widget 回退：测试环境里 `RefractiveGlass` 退回 blur 玻璃，不闪退、
///    子内容正常显示（真机折射由真机验清单覆盖）。
void main() {
  test('折射数学：生产 shader 在离屏画布上弯折条纹', () async {
    debugPrint(
      'isShaderFilterSupported=${ui.ImageFilter.isShaderFilterSupported}',
    );
    await RefractiveGlass.precache();
    debugPrint('programLoaded=${RefractiveGlass.debugProgramLoaded}');
    expect(RefractiveGlass.debugProgramLoaded, isTrue);

    // 800×600 竖条纹图：40px 一条，边界在 x = 8＋40k。
    final full = await _stripesImage(800, 600);
    // 裁出玻璃后那一块（240,200,320,200）当 shader 的背景纹理。
    final crop = await _cropImage(
      full,
      const Rect.fromLTWH(240, 200, 320, 200),
    );
    // 离屏画整幅：先画条纹背景，再在玻璃矩形上画 shader（采样裁好的背景）。
    final shot = await _paintGlass(full, crop);
    final data = await shot.toByteData(format: ui.ImageByteFormat.rawRgba);
    final px = data!.buffer.asUint8List();
    ui.Color at(int x, int y) {
      final i = (y * 800 + x) * 4;
      return ui.Color.fromARGB(0xFF, px[i], px[i + 1], px[i + 2]);
    }

    bool isRed(ui.Color c) =>
        (c.r * 255).round() > 180 && (c.b * 255).round() < 120;
    bool isBlue(ui.Color c) =>
        (c.b * 255).round() > 180 && (c.r * 255).round() < 120;
    // 玻璃外 y=100：x=252 是边界 248 右侧 → 红。
    expect(isRed(at(252, 100)), isTrue);
    // 玻璃内 y=300、x=252：离左边缘 12px，折射带 0.5，采样点被外推 5px
    // 到 247 → 蓝（翻过来了）。只变模糊不会翻色。
    expect(isBlue(at(252, 300)), isTrue);
    // 玻璃中部：带内 0，采样点不动，与外面同色。
    expect(isBlue(at(400, 300)), isTrue);
  });

  testWidgets('widget 回退：测试环境不支持 shader filter 时退回 blur 玻璃', (
    tester,
  ) async {
    // 实测：测试光栅器 isShaderFilterSupported=false。
    expect(ui.ImageFilter.isShaderFilterSupported, isFalse);
    // 裸 MaterialApp 没有主题 token，appThemeTokensOf 回落默认夜晚
    // token、门控放行，回退只因后端不支持 shader filter。
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 200,
              height: 100,
              child: RefractiveGlass(
                borderRadius: 24,
                child: const Text('玻璃下的字'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    // 回退路径：BackdropFilter 在树里，子内容正常显示，不抛错、不黑块。
    expect(find.byType(BackdropFilter), findsOneWidget);
    expect(find.text('玻璃下的字'), findsOneWidget);
  });

  test('0.1.73 范围：折射在二十套配色主题全部启用，注册表外 id 不启用', () {
    for (final theme in AppThemes.all) {
      expect(
        RefractiveGlass.refractiveEnabledFor(theme.id),
        isTrue,
        reason: '${theme.id} 启用折射',
      );
    }
    // 已删的旧主题 id 与未知 id 仍不启用折射（门控只认注册表；
    // cloud-white/mist-blue 是 0.1.73 亮色主题 id，不在此列）。
    for (final id in [
      'day',
      'lake',
      'sunset',
      'deep-night',
      'navy',
      'obsidian-night',
      'glass-day',
      'no-such-theme',
    ]) {
      expect(
        RefractiveGlass.refractiveEnabledFor(id),
        isFalse,
        reason: '$id 不启用折射',
      );
    }
  });
}

Future<ui.Image> _stripesImage(int w, int h) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, 8, h.toDouble()),
    Paint()..color = Colors.blue,
  );
  var red = true;
  for (var x = 8.0; x < w; x += 40) {
    canvas.drawRect(
      Rect.fromLTWH(x, 0, 40, h.toDouble()),
      Paint()..color = red ? Colors.red : Colors.blue,
    );
    red = !red;
  }
  return recorder.endRecording().toImage(w, h);
}

Future<ui.Image> _cropImage(ui.Image src, Rect rect) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawImageRect(
    src,
    rect,
    Rect.fromLTWH(0, 0, rect.width, rect.height),
    Paint(),
  );
  return recorder.endRecording().toImage(
    rect.width.toInt(),
    rect.height.toInt(),
  );
}

/// 离屏画整幅：条纹背景＋玻璃矩形上的生产 shader（采样裁好的背景）。
Future<ui.Image> _paintGlass(ui.Image full, ui.Image crop) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawImage(full, Offset.zero, Paint());
  final program = RefractiveGlass.debugProgram!;
  final shader = program.fragmentShader();
  // uSize=玻璃物理尺寸 320×200（dpr 1.0）；uRadius=24；uRefract=10；
  // uBand=24；uFrost=0。
  shader.setFloat(0, 320);
  shader.setFloat(1, 200);
  shader.setFloat(2, 24);
  shader.setFloat(3, 10);
  shader.setFloat(4, 24);
  shader.setFloat(5, 0);
  shader.setImageSampler(0, crop);
  canvas.save();
  canvas.translate(240, 200);
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, 320, 200),
    Paint()..shader = shader,
  );
  canvas.restore();
  return recorder.endRecording().toImage(800, 600);
}
