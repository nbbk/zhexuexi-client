#version 320 es

// 液态玻璃折射 shader（0.1.65）：真正的折射，不是模糊＋透明度。
//
// 用法：`ui.ImageFilter.shader` 包进 BackdropFilter——shader 的第 0 个
// sampler 由引擎自动绑到玻璃下的背景图（backdrop），`FlutterFragCoord()`
// 是背景图物理像素坐标系里的片元位置。不用 RepaintBoundary 抓背景，
// 滚动内容也能实时折射（引擎每帧重滤变化的背景）。
//
// 折射模型（苹果那味）：
// - 圆角矩形的 SDF：边缘处折射最强，向内 uBand 像素衰减到 0；
// - 采样点沿外法线方向外推 uRefract 像素——边缘像透镜一样把外面的
//   内容拉进来一条，条纹在玻璃边缘处弯折；
// - 霜化：5 抽头小半径模糊按 uFrost 混合（不是 22px 大模糊，
//   大模糊会把折射糊掉）；
// - 圆角外（SDF > 0）不折射，直通原样（Dart 侧 ClipRRect 会裁掉）。
precision highp float;

#include <flutter/runtime_effect.glsl>

// 背景图尺寸（物理像素）＝玻璃逻辑尺寸 × devicePixelRatio。
uniform vec2 uSize;
// 圆角半径（物理像素）。
uniform float uRadius;
// 边缘最大折射偏移（物理像素）。
uniform float uRefract;
// 折射带宽度：从边缘向内多少像素衰减到 0（物理像素）。
uniform float uBand;
// 霜化混合 0..1。
uniform float uFrost;
// 背景图：ImageFilter.shader 时由引擎自动绑到第 0 个 sampler。
uniform sampler2D uTexture;

layout(location = 0) out vec4 fragColor;

float sdRoundBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + r;
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  vec2 halfSize = uSize * 0.5;
  vec2 p = frag - halfSize;
  float sd = sdRoundBox(p, halfSize, uRadius);
  // 圆角外法线（中部区域为 0，不折射；length 守卫防 normalize(0) 出 NaN）。
  vec2 m = max(abs(p) - (halfSize - uRadius), vec2(0.0));
  float len = length(m);
  vec2 n = len > 0.0001 ? sign(p) * (m / len) : vec2(0.0);
  // 折射带：边缘处 1，向内 uBand 像素衰减到 0；圆角外为 0。
  float band = sd < 0.0 ? 1.0 - smoothstep(0.0, uBand, -sd) : 0.0;
  vec2 uv = (frag + n * uRefract * band) / uSize;
  // 霜化：中心抽头＋上下左右各 2 物理像素的 4 个抽头，5 抽头平均。
  vec2 texel = 2.0 / uSize;
  vec4 c = texture(uTexture, uv);
  vec4 blur =
      texture(uTexture, uv + vec2(texel.x, 0.0)) +
      texture(uTexture, uv - vec2(texel.x, 0.0)) +
      texture(uTexture, uv + vec2(0.0, texel.y)) +
      texture(uTexture, uv - vec2(0.0, texel.y));
  blur *= 0.25;
  fragColor = mix(c, blur, uFrost);
}
