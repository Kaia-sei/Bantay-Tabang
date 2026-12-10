#!/usr/bin/env python3
"""Generates the Bantay Tabang launcher icon assets (needs: pip install pillow).

Run from the project root:   python3 tools/make_icons.py
Outputs into assets/icon/:
  icon.png             1024x1024  full icon (dark #0B0B0B bg + red shield + white cross)
  icon_foreground.png  1024x1024  transparent, shield only, inside adaptive safe zone
  icon_monochrome.png  1024x1024  transparent, white shield with cross cut out (Android 13 themed icons)
"""
from PIL import Image, ImageDraw
import os

S = 1024            # final size
SS = 4              # supersampling for smooth edges
BG = (11, 11, 11, 255)          # #0B0B0B
RED = (229, 57, 53, 255)        # #E53935
WHITE = (255, 255, 255, 255)


def shield_points(cx, cy, w, h, steps=40):
    """Polygon approximating a classic shield (flat top, curved sides, point at bottom)."""
    pts = []
    top, bottom = cy - h / 2, cy + h / 2
    left, right = cx - w / 2, cx + w / 2
    shoulder = top + h * 0.12
    # top edge with slightly raised centre
    pts += [(left, shoulder), (cx, top), (right, shoulder)]
    # right side straight, then curve down to the tip
    mid = cy + h * 0.10
    pts.append((right, mid))
    for i in range(1, steps + 1):
        t = i / steps
        # quadratic bezier: (right, mid) -> control (right, bottom - h*0.12) -> (cx, bottom)
        x = (1 - t) ** 2 * right + 2 * (1 - t) * t * right + t ** 2 * cx
        y = (1 - t) ** 2 * mid + 2 * (1 - t) * t * (bottom - h * 0.10) + t ** 2 * bottom
        pts.append((x, y))
    # left side back up (mirror)
    for i in range(1, steps + 1):
        t = i / steps
        x = (1 - t) ** 2 * cx + 2 * (1 - t) * t * left + t ** 2 * left
        y = (1 - t) ** 2 * bottom + 2 * (1 - t) * t * (bottom - h * 0.10) + t ** 2 * mid
        pts.append((x, y))
    return pts


def cross_rects(cx, cy, size, thick):
    a = size / 2
    t = thick / 2
    return [(cx - a, cy - t, cx + a, cy + t), (cx - t, cy - a, cx + t, cy + a)]


def draw_shield(d, scale, shield_w, shield_h, cy_off=0, outline=True, cross=True,
                fill=RED, cross_color=WHITE):
    cx, cy = S * scale / 2, S * scale / 2 + cy_off * scale
    pts = shield_points(cx, cy, shield_w * scale, shield_h * scale)
    if outline:  # thin white rim for contrast on dark backgrounds
        rim = shield_points(cx, cy, (shield_w + 34) * scale, (shield_h + 34) * scale)
        d.polygon(rim, fill=WHITE)
    d.polygon(pts, fill=fill)
    if cross:
        cy_cross = cy - shield_h * scale * 0.04
        for r in cross_rects(cx, cy_cross, shield_w * scale * 0.50, shield_w * scale * 0.17):
            d.rectangle(r, fill=cross_color)


def finish(img, path):
    img = img.resize((S, S), Image.LANCZOS)
    img.save(path)
    print("wrote", path)


os.makedirs("assets/icon", exist_ok=True)
big = S * SS

# 1) Full icon (legacy / iOS-style source): dark bg + shield
im = Image.new("RGBA", (big, big), BG)
draw_shield(ImageDraw.Draw(im), SS, 560, 640)
finish(im, "assets/icon/icon.png")

# 2) Adaptive foreground: transparent, everything inside the central ~66% safe zone
im = Image.new("RGBA", (big, big), (0, 0, 0, 0))
draw_shield(ImageDraw.Draw(im), SS, 400, 460)
finish(im, "assets/icon/icon_foreground.png")

# 3) Monochrome (themed icons): white shield, cross punched out
im = Image.new("RGBA", (big, big), (0, 0, 0, 0))
d = ImageDraw.Draw(im)
draw_shield(d, SS, 400, 460, outline=False, cross=False, fill=WHITE)
cx, cy = big / 2, big / 2 - 460 * SS * 0.04
for r in cross_rects(cx, cy, 400 * SS * 0.50, 400 * SS * 0.17):
    d.rectangle(r, fill=(0, 0, 0, 0))
finish(im, "assets/icon/icon_monochrome.png")
