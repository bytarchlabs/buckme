#!/usr/bin/env python3
"""Preview GTA-style color transforms on real OSM tiles (dev helper)."""
import os
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
TILES = os.path.join(HERE, "tiles")


def stitch():
    img = Image.new("RGB", (256 * 3, 256 * 3))
    for i, x in enumerate([4177, 4178, 4179]):
        for j, y in enumerate([7381, 7382, 7383]):
            t = Image.open(os.path.join(TILES, f"{x}-{y}.png")).convert("RGB")
            img.paste(t, (i * 256, j * 256))
    return img


def apply_matrix(img, m):
    # m: 4x5 row-major, rows R,G,B,A -> same layout as Flutter's ColorFilter.matrix
    px = img.load()
    w, h = img.size
    out = Image.new("RGB", (w, h))
    op = out.load()
    for y in range(h):
        for x in range(w):
            r, g, b = px[x, y]
            nr = m[0] * r + m[1] * g + m[2] * b + m[3] * 255 + m[4] * 255
            ng = m[5] * r + m[6] * g + m[7] * b + m[8] * 255 + m[9] * 255
            nb = m[10] * r + m[11] * g + m[12] * b + m[13] * 255 + m[14] * 255
            op[x, y] = (
                max(0, min(255, int(nr))),
                max(0, min(255, int(ng))),
                max(0, min(255, int(nb))),
            )
    return out


# Candidate 1: current app matrix
M1 = [
    0.449, 0.428, 0.043, 0, 0.031,
    0.127, 0.750, 0.043, 0, 0.039,
    0.127, 0.428, 0.365, 0, 0.055,
    0, 0, 0, 1, 0,
]

# Candidate 2: teal-water / mint-land, tuned to the Leonida poster.
# Water in OSM is blue-dominant; land is warm. Raise blue on blue pixels and
# green on warm pixels by cross-mixing.
M2 = [
    0.55, 0.30, 0.00, 0, 0.05,
    0.25, 0.55, 0.10, 0, 0.06,
    0.10, 0.35, 0.55, 0, 0.04,
    0, 0, 0, 1, 0,
]

# Candidate 3: stronger mint/teal, higher contrast
M3 = [
    0.35, 0.55, -0.10, 0, 0.04,
    0.20, 0.70, 0.05, 0, 0.07,
    0.00, 0.45, 0.55, 0, 0.05,
    0, 0, 0, 1, 0,
]

if __name__ == "__main__":
    base = stitch()
    base.save(os.path.join(HERE, "osm_base.png"))
    for name, m in [("m1", M1), ("m2", M2), ("m3", M3)]:
        apply_matrix(base, m).save(os.path.join(HERE, f"preview_{name}.png"))
    print("done")
