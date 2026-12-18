#!/usr/bin/env python3
"""Fit an affine color matrix from OSM colors to the Leonida palette."""
import os
import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))

# (source OSM color) -> (target Leonida color)
PAIRS = [
    # water -> saturated teal
    ((170, 211, 223), (2, 170, 202)),
    # plain land -> pale mint
    ((242, 239, 233), (213, 234, 225)),
    # white roads/labels stay white
    ((255, 255, 255), (255, 255, 255)),
    # parks/green -> slightly deeper mint
    ((205, 235, 176), (178, 219, 196)),
    # residential grey -> muted mint grey
    ((224, 223, 223), (214, 232, 226)),
    # industrial grey -> cool grey
    ((196, 196, 195), (186, 208, 208)),
    # dark text stays dark
    ((0, 0, 0), (10, 30, 36)),
]


def fit(lam=6.0):
    src = np.array([[p[0][0], p[0][1], p[0][2], 1.0] for p in PAIRS])
    dst = np.array([[p[1][0], p[1][1], p[1][2]] for p in PAIRS], dtype=float)
    # Weight: water and roads matter most, text least.
    w = np.array([3.0, 2.5, 3.0, 1.0, 1.0, 1.0, 0.8])
    sw = np.sqrt(w)[:, None]
    reg = np.eye(4) * lam
    coef = np.linalg.solve((src * sw) .T @ (src * sw) + reg, (src * sw).T @ (dst * sw))
    m = [
        coef[0, 0], coef[1, 0], coef[2, 0], 0, coef[3, 0] / 255,
        coef[0, 1], coef[1, 1], coef[2, 1], 0, coef[3, 1] / 255,
        coef[0, 2], coef[1, 2], coef[2, 2], 0, coef[3, 2] / 255,
        0, 0, 0, 1, 0,
    ]
    return [round(float(v), 4) for v in m]


def apply(img, m):
    a = np.asarray(img, dtype=float)
    r, g, b = a[..., 0], a[..., 1], a[..., 2]
    nr = m[0] * r + m[1] * g + m[2] * b + m[4] * 255
    ng = m[5] * r + m[6] * g + m[7] * b + m[9] * 255
    nb = m[10] * r + m[11] * g + m[12] * b + m[14] * 255
    out = np.stack([nr, ng, nb], axis=-1).clip(0, 255)
    return Image.fromarray(out.astype(np.uint8))


if __name__ == "__main__":
    m = fit()
    print("matrix:")
    for row in range(4):
        print("  ", m[row * 5:(row + 1) * 5])
    base = Image.open(os.path.join(HERE, "osm_base.png")).convert("RGB")
    apply(base, m).save(os.path.join(HERE, "preview_fit.png"))
    # check the mappings
    for (s, t) in PAIRS:
        px = Image.new("RGB", (1, 1), s)
        got = apply(px, m).getpixel((0, 0))
        print(f"{s} -> got {got} want {t}")
