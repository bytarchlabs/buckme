#!/usr/bin/env python3
"""Render a bus-terminal map icon in the same style as the ATM pin.

A bus front (windshield, destination sign, headlights, bumper) inside the
rounded map pin. Supersampled 4x, downsampled with LANCZOS.
"""
import os
from PIL import Image, ImageDraw

OUT_DIR = os.path.dirname(os.path.abspath(__file__))
DESIGN = 100
SIZE = 512
SS = 4
S = SIZE * SS / DESIGN


def u(v):
    return v * S


VARIANTS = {
    "bus_terminal_default": dict(
        pin="#2e2e2e", pin_border="#0d0d0d", pin_head="#383838",
        body="#1a6b8a", body_border="#08303e", glass="#8fd3e8",
        glass_dark="#0b2b36", light="#f2d06b",
    ),
    "bus_terminal_light": dict(
        pin="#d6d6d6", pin_border="#7a7a7a", pin_head="#e6e6e6",
        body="#1a6b8a", body_border="#08303e", glass="#8fd3e8",
        glass_dark="#0b2b36", light="#f2d06b",
    ),
    "bus_terminal_dark": dict(
        pin="#0a0a0a", pin_border="#000000", pin_head="#161616",
        body="#2a8aaa", body_border="#0d4a5e", glass="#a8e0f2",
        glass_dark="#123844", light="#ffd97a",
    ),
}


def rr(d, box, r, fill, outline=None, width=1):
    x0, y0, x1, y1 = [u(v) for v in box]
    d.rounded_rectangle([x0, y0, x1, y1], radius=u(r), fill=fill,
                        outline=outline, width=max(1, int(u(width))))


def layer():
    return Image.new("RGBA", (SIZE * SS, SIZE * SS), (0, 0, 0, 0))


def draw_bus(c):
    lay = layer()
    d = ImageDraw.Draw(lay)

    # bus body
    rr(d, (30, 26, 70, 68), 5.5, c["body"], c["body_border"], 1.8)

    # destination sign
    rr(d, (35, 31, 65, 36.5), 1.2, c["glass_dark"], c["body_border"], 0.6)
    d.rectangle([u(37.5), u(33), u(47), u(34.5)], fill=c["light"])
    d.rectangle([u(50), u(33), u(62.5), u(34.5)], fill=c["light"])

    # windshield
    rr(d, (35, 39, 65, 52), 2.5, c["glass"], c["body_border"], 1.0)
    # windshield reflection
    d.polygon([(u(38), u(50)), (u(44), u(40)), (u(48), u(40)), (u(41), u(50))],
              fill=(255, 255, 255, 70))

    # headlights
    d.ellipse([u(36.5), u(56), u(43.5), u(61)], fill=c["light"],
              outline=c["body_border"], width=int(u(0.7)))
    d.ellipse([u(56.5), u(56), u(63.5), u(61)], fill=c["light"],
              outline=c["body_border"], width=int(u(0.7)))

    # bumper
    rr(d, (33, 63, 67, 66.5), 1.4, c["glass_dark"], c["body_border"], 0.6)

    # wheels peeking out
    rr(d, (32, 66, 42, 71), 2.0, c["pin_border"])
    rr(d, (58, 66, 68, 71), 2.0, c["pin_border"])

    return lay


def render(name, c):
    img = layer()
    d = ImageDraw.Draw(img)

    # pin: tail + head
    d.polygon([(u(22), u(60)), (u(78), u(60)), (u(50), u(97))],
              fill=c["pin"], outline=c["pin_border"])
    d.ellipse([u(8), u(4), u(92), u(88)], fill=c["pin"], outline=c["pin_border"],
              width=int(u(2.4)))
    d.ellipse([u(13), u(9), u(87), u(83)], fill=c["pin_head"])

    img = Image.alpha_composite(img, draw_bus(c))

    out = img.resize((SIZE, SIZE), Image.LANCZOS)
    path = os.path.join(OUT_DIR, f"{name}.png")
    out.save(path)
    print("wrote", path)


if __name__ == "__main__":
    for name, colors in VARIANTS.items():
        render(name, colors)
