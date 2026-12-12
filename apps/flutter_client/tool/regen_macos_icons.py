#!/usr/bin/env python3
"""macOS 图标重编（0.1.77）：logo_url 换了 Logo 时，把
macos/Runner/Assets.xcassets/AppIcon.appiconset 里各尺寸图标
按新 Logo 整个重编（底色也是 Logo 的一部分，不加底；非方形
cover 居中裁切，与 regen_launcher_icons.py 同口径）。

用法（在 apps/flutter_client 下跑）：
  python3 tool/regen_macos_icons.py assets/logo/logo.png
"""
import pathlib
import sys

from PIL import Image

ROOT = pathlib.Path(__file__).resolve().parent.parent
ICON_DIR = ROOT / "macos/Runner/Assets.xcassets/AppIcon.appiconset"


def cover_square(im):
    w, h = im.size
    side = min(w, h)
    left = (w - side) // 2
    top = (h - side) // 2
    return im.crop((left, top, left + side, top + side))


def main():
    src = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "assets/logo/logo.png"
    logo = cover_square(Image.open(src).convert("RGBA"))
    for f in sorted(ICON_DIR.glob("app_icon_*.png")):
        size = int(f.stem.split("_")[-1])
        logo.resize((size, size), Image.LANCZOS).save(f)
        print(f"{f.name} {size}x{size}")


if __name__ == "__main__":
    main()
