#!/usr/bin/env python3
"""Recolours the app icon for each color theme (#271).

The purple icon (Assets/Fanficly.ico, the same artwork as the Apple app's) is
the source; every other theme's icon is that same picture with only its colour
changed, so the shape, anti-aliasing and shadow stay the same.

The icon is a white book (ink) over a purple gradient whose colours are all one
hue at different brightness, with the text lines cut in that purple and a black
drop shadow. So every pixel is close to
    a * ink + b * purple
Each pixel's a and b are solved by least squares, then the pixel is redrawn as
a * ink + b * the theme's colour. Transparency (the rounded corners) is kept.

Writes Assets/Themes/AppIcon-<Name>.ico for each theme but purple (whose icon is
Assets/Fanficly.ico) and Assets/Themes/AppIcon-<Name>.png (128 px, every theme)
for the Settings picker and the title bar.

Run from windows/:  python3 scripts/make_theme_icons.py   (needs Pillow)
Keep THEMES in step with Fanficly.Core's ColorTheme and the Apple app's
(apple/Fanficly/DesignSystem/ColorTheme.swift, apple/bin/make-theme-icons.py).
"""
import os
import sys

from PIL import Image

ASSETS = "src/Fanficly.App/Assets"
SOURCE = f"{ASSETS}/Fanficly.ico"
OUT = f"{ASSETS}/Themes"

PURPLE = "#3B2E8C"
INK = 249.9
# name -> light accent, as in ColorTheme.LightHex.
THEMES = {
    "Purple": "#3B2E8C",
    "AO3Red": "#990000",
    "Blue": "#1D5FC2",
    "Green": "#1E7A3C",
    "Teal": "#0B6E75",
    "Rose": "#B0275F",
    "Graphite": "#4A4A55",
}
ICO_SIZES = [(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)]
PREVIEW_PX = 128


def hex_rgb(value):
    value = value.lstrip("#")
    return tuple(float(int(value[i:i + 2], 16)) for i in (0, 2, 4))


def source_image():
    ico = Image.open(SOURCE)
    ico.size = max(ico.ico.sizes())
    return ico.convert("RGBA")


def recolor(img, accent):
    w = (INK, INK, INK)
    g = hex_rgb(PURPLE)
    new = hex_rgb(accent)
    ww = sum(c * c for c in w)
    gg = sum(c * c for c in g)
    wg = sum(x * z for x, z in zip(w, g))
    det = ww * gg - wg * wg
    out = Image.new("RGBA", img.size)
    src = img.load()
    dst = out.load()
    for y in range(img.size[1]):
        for x in range(img.size[0]):
            r, gr, bl, alpha = src[x, y]
            if alpha == 0:
                dst[x, y] = (0, 0, 0, 0)
                continue
            p = (r, gr, bl)
            pw = sum(c * k for c, k in zip(p, w))
            pg = sum(c * k for c, k in zip(p, g))
            a = max(0.0, (pw * gg - pg * wg) / det)
            b = max(0.0, (pg * ww - pw * wg) / det)
            dst[x, y] = tuple(max(0, min(255, round(a * wc + b * nc))) for wc, nc in zip(w, new)) + (alpha,)
    return out


def main():
    if not os.path.isfile(SOURCE):
        sys.exit("Run from windows/ (no src/Fanficly.App/Assets/Fanficly.ico here)")
    os.makedirs(OUT, exist_ok=True)
    base = source_image()
    for name, accent in THEMES.items():
        img = base if name == "Purple" else recolor(base, accent)
        if name != "Purple":
            img.save(f"{OUT}/AppIcon-{name}.ico", sizes=ICO_SIZES)
            print(f"wrote {OUT}/AppIcon-{name}.ico")
        img.resize((PREVIEW_PX, PREVIEW_PX), Image.LANCZOS).save(f"{OUT}/AppIcon-{name}.png", optimize=True)
        print(f"wrote {OUT}/AppIcon-{name}.png")


if __name__ == "__main__":
    main()
