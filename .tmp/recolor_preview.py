#!/usr/bin/env python3
"""Prototype the GTA-style tile recolor (non-linear, per pixel).

Goals, from the official Leonida map:
  * water  -> saturated teal
  * land   -> pale mint
  * roads  -> white / near-white
  * labels -> dark slate, not pure black
  * parks  -> slightly deeper mint
"""
import os
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))

WATER = (2, 170, 202)
WATER_DEEP = (1, 106, 128)   # darker teal for the deeper/edge water
LAND = (213, 234, 225)
LAND_DARK = (176, 214, 201)  # urban fill
PARK = (168, 214, 182)
ROAD = (255, 253, 246)
LABEL = (14, 40, 46)


def lerp(a, b, t):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))


def recolor_px(r, g, b):
    mx, mn = max(r, g, b), min(r, g, b)
    lum = 0.299 * r + 0.587 * g + 0.114 * b
    sat = (mx - mn) / mx if mx else 0.0

    # Very dark pixels are labels / outlines.
    if lum < 70:
        return lerp(LABEL, (0, 0, 0), 1 - lum / 70)

    # Bright and nearly neutral: roads, labels' halos, buildings.
    if lum > 235 and sat < 0.08:
        return ROAD

    # Blue-dominant: water.
    if b > r + 8 and b >= g:
        t = ((b - min(r, g)) / 255.0) * 2.2  # deeper blue -> deeper teal
        t = max(0.0, min(1.0, t))
        # lighten toward the shallow teal as the source gets lighter
        shallow = max(0.0, min(1.0, (lum - 170) / 70.0))
        base = lerp(WATER_DEEP, WATER, 0.55 + 0.45 * shallow)
        return lerp(base, WATER, 0.25 * t)

    # Green-ish: parks / vegetation.
    if g > r + 6 and g > b + 6:
        return lerp(PARK, LAND_DARK, 1 - min(1.0, lum / 240))

    # Everything else is land, shaded by luminance.
    t = max(0.0, min(1.0, (lum - 120) / 135.0))
    return lerp(LAND_DARK, LAND, t)


def recolor(img):
    src = img.load()
    w, h = img.size
    out = Image.new("RGB", (w, h))
    dst = out.load()
    for y in range(h):
        for x in range(w):
            dst[x, y] = recolor_px(*src[x, y])
    return out


if __name__ == "__main__":
    base = Image.open(os.path.join(HERE, "osm_base.png")).convert("RGB")
    recolor(base).save(os.path.join(HERE, "preview_lut.png"))
    print("done")
