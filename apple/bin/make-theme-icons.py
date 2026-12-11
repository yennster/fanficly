#!/usr/bin/env python3
"""Recolours the app icon for each color theme (#271).

The purple icon (bin/make-icon.swift) is the artwork; every other theme's icon
is that same picture with only its colour changed, so the shape, the
anti-aliasing and the shadow stay pixel for pixel the same.

The light and dark icons are a white book (ink) over a vertical gradient whose
bottom colour is the top colour scaled by ~0.79, with the text lines cut in the
bottom colour and a black drop shadow. So every pixel is close to
    a * ink + b * gradient(y)
Each pixel's a and b are solved by least squares against the purple gradient,
then the pixel is redrawn with the theme's gradient. The tinted icon has no
colour (iOS tints it), so every theme shares the purple one.

Writes, for each theme but purple:
  Fanficly/Assets.xcassets/AppIcon-<Name>.appiconset/  (light, dark, tinted)
and, for every theme, a 256 px preview for Settings and the Mac's Dock:
  Fanficly/Assets.xcassets/AppIconPreview-<Name>.imageset/  (light, dark)

Run from apple/:  bin/.venv/bin/python bin/make-theme-icons.py
Keep THEMES in step with ColorTheme (Fanficly/DesignSystem/ColorTheme.swift) and
the Windows app's ColorTheme.
"""
import json
import os
import shutil
import sys

from PIL import Image

CATALOG = "Fanficly/Assets.xcassets"
SOURCE = f"{CATALOG}/AppIcon.appiconset"

# Purple's gradients as make-icon.swift draws them (top, bottom), 0-255.
PURPLE = {
    "light": ((71.4, 56.1, 170.9), (57.1, 44.9, 135.9)),
    "dark": ((45.9, 35.7, 108.9), (29.1, 21.9, 68.1)),
}
INK = {"light": 249.9, "dark": 242.25}

# name -> light accent (the light icon's bottom colour), as in ColorTheme.
# Purple is listed for its preview only; its icon is the primary AppIcon.
THEMES = {
    "Purple": "#3B2E8C",
    "AO3Red": "#990000",
    "Blue": "#1D5FC2",
    "Green": "#1E7A3C",
    "Teal": "#0B6E75",
    "Rose": "#B0275F",
    "Graphite": "#4A4A55",
}

PREVIEW_PX = 256


def hex_rgb(value):
    value = value.lstrip("#")
    return tuple(int(value[i:i + 2], 16) for i in (0, 2, 4))


def gradients(accent):
    """The theme's (top, bottom) gradient for the light and dark icons,
    in purple's proportions: bottom = accent, top = bottom / 0.79, and the
    dark icon is the light one at 0.635 (top) and 0.635 * 0.62 (bottom)."""
    bottom = tuple(float(c) for c in hex_rgb(accent))
    pl_top, pl_bottom = PURPLE["light"]
    pd_top, pd_bottom = PURPLE["dark"]
    top_scale = sum(t / b for t, b in zip(pl_top, pl_bottom)) / 3
    dark_top_scale = sum(d / t for d, t in zip(pd_top, pl_top)) / 3
    dark_bottom_scale = sum(d / t for d, t in zip(pd_bottom, pd_top)) / 3
    top = tuple(min(255.0, c * top_scale) for c in bottom)
    dark_top = tuple(c * dark_top_scale for c in top)
    dark_bottom = tuple(c * dark_bottom_scale for c in dark_top)
    return {"light": (top, bottom), "dark": (dark_top, dark_bottom)}


def lerp(a, b, t):
    return tuple(x + (y - x) * t for x, y in zip(a, b))


def recolor(src, variant, new_top, new_bottom):
    img = Image.open(src).convert("RGBA")
    width, height = img.size
    old_top, old_bottom = PURPLE[variant]
    ink = INK[variant]
    w = (ink, ink, ink)
    pixels = img.load()
    out = Image.new("RGBA", img.size)
    dst = out.load()
    for y in range(height):
        t = y / (height - 1)
        g = lerp(old_top, old_bottom, t)
        ng = lerp(new_top, new_bottom, t)
        # Normal equations for P = a*w + b*g.
        ww = sum(c * c for c in w)
        gg = sum(c * c for c in g)
        wg = sum(x * z for x, z in zip(w, g))
        det = ww * gg - wg * wg
        for x in range(width):
            r, gr, bl, alpha = pixels[x, y]
            p = (r, gr, bl)
            pw = sum(c * k for c, k in zip(p, w))
            pg = sum(c * k for c, k in zip(p, g))
            a = (pw * gg - pg * wg) / det
            b = (pg * ww - pw * wg) / det
            a = max(0.0, a)
            b = max(0.0, b)
            dst[x, y] = tuple(
                max(0, min(255, round(a * wc + b * nc))) for wc, nc in zip(w, ng)
            ) + (alpha,)
    return out


def write_json(path, data):
    with open(path, "w") as f:
        json.dump(data, f, indent=2)
        f.write("\n")


def appicon_contents():
    def entry(filename, appearance=None):
        item = {"filename": filename, "idiom": "universal", "platform": "ios", "size": "1024x1024"}
        if appearance:
            item = {"appearances": [{"appearance": "luminosity", "value": appearance}], **item}
        return item

    return {
        "images": [
            entry("icon-1024.png"),
            entry("icon-1024-dark.png", "dark"),
            entry("icon-1024-tinted.png", "tinted"),
        ],
        "info": {"author": "xcode", "version": 1},
    }


def preview_contents():
    return {
        "images": [
            {"filename": "preview.png", "idiom": "universal"},
            {
                "appearances": [{"appearance": "luminosity", "value": "dark"}],
                "filename": "preview-dark.png",
                "idiom": "universal",
            },
        ],
        "info": {"author": "xcode", "version": 1},
    }


def main():
    if not os.path.isdir(SOURCE):
        sys.exit("Run from apple/ (no Fanficly/Assets.xcassets/AppIcon.appiconset here)")
    for name, accent in THEMES.items():
        if name == "Purple":
            light = Image.open(f"{SOURCE}/icon-1024.png").convert("RGBA")
            dark = Image.open(f"{SOURCE}/icon-1024-dark.png").convert("RGBA")
        else:
            grads = gradients(accent)
            light = recolor(f"{SOURCE}/icon-1024.png", "light", *grads["light"])
            dark = recolor(f"{SOURCE}/icon-1024-dark.png", "dark", *grads["dark"])
            icon_dir = f"{CATALOG}/AppIcon-{name}.appiconset"
            os.makedirs(icon_dir, exist_ok=True)
            light.save(f"{icon_dir}/icon-1024.png", optimize=True)
            dark.save(f"{icon_dir}/icon-1024-dark.png", optimize=True)
            shutil.copyfile(f"{SOURCE}/icon-1024-tinted.png", f"{icon_dir}/icon-1024-tinted.png")
            write_json(f"{icon_dir}/Contents.json", appicon_contents())
            print(f"wrote {icon_dir}")
        preview_dir = f"{CATALOG}/AppIconPreview-{name}.imageset"
        os.makedirs(preview_dir, exist_ok=True)
        light.resize((PREVIEW_PX, PREVIEW_PX), Image.LANCZOS).save(f"{preview_dir}/preview.png", optimize=True)
        dark.resize((PREVIEW_PX, PREVIEW_PX), Image.LANCZOS).save(f"{preview_dir}/preview-dark.png", optimize=True)
        write_json(f"{preview_dir}/Contents.json", preview_contents())
        print(f"wrote {preview_dir}")


if __name__ == "__main__":
    main()
