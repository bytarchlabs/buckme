#!/usr/bin/env python3
"""Render ATM map icons as PNGs using PIL only (no hand).

Two motifs:
  * card   -- a bank card with chip and magnetic stripe
  * machine -- an ATM front: screen, keypad, cash slot
Each is drawn inside the map pin. Supersampled 4x, downsampled with LANCZOS.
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


CARD_CENTER = (u(50), u(46))

VARIANTS = {
    "gta_atm_default": dict(
        pin="#2e2e2e", pin_border="#0d0d0d", pin_head="#383838",
        card="#1a6b8a", card_border="#08303e", chip="#c9a75c",
        accent="#8fd3e8", screen="#0b2b36",
    ),
    "gta_atm_light": dict(
        pin="#d6d6d6", pin_border="#7a7a7a", pin_head="#e6e6e6",
        card="#1a6b8a", card_border="#08303e", chip="#c9a75c",
        accent="#8fd3e8", screen="#0b2b36",
    ),
    "gta_atm_dark": dict(
        pin="#0a0a0a", pin_border="#000000", pin_head="#161616",
        card="#2a8aaa", card_border="#0d4a5e", chip="#d4b36a",
        accent="#a8e0f2", screen="#123844",
    ),
}


def rr(d, box, r, fill, outline=None, width=1):
    x0, y0, x1, y1 = [u(v) for v in box]
    d.rounded_rectangle([x0, y0, x1, y1], radius=u(r), fill=fill,
                        outline=outline, width=max(1, int(u(width))))


def layer():
    return Image.new("RGBA", (SIZE * SS, SIZE * SS), (0, 0, 0, 0))


def draw_card(c):
    lay = layer()
    d = ImageDraw.Draw(lay)
    rr(d, (28, 30, 72, 60), 3.6, c["card"], c["card_border"], 1.8)
    # chip
    rr(d, (33.5, 35.5, 42, 42.5), 1.3, c["chip"], c["card_border"], 0.5)
    # contact lines beside the chip
    d.line([u(43.5), u(37), u(48), u(37)], fill=c["chip"], width=int(u(1.0)))
    d.line([u(43.5), u(41), u(48), u(41)], fill=c["chip"], width=int(u(1.0)))
    # magnetic stripe / number lines
    d.rectangle([u(33.5), u(46.5), u(66.5), u(49.2)],
                fill=(255, 255, 255, 170))
    d.rectangle([u(33.5), u(52), u(55), u(54.4)],
                fill=(255, 255, 255, 115))
    # embossed digits hint on the right
    d.rectangle([u(58), u(52), u(66.5), u(54.4)],
                fill=(255, 255, 255, 115))
    return lay.rotate(-8, resample=Image.BICUBIC, center=CARD_CENTER)


def draw_machine(c):
    lay = layer()
    d = ImageDraw.Draw(lay)
    # body
    rr(d, (32, 26, 68, 68), 4, c["pin_head"], c["card_border"], 1.7)
    # screen
    rr(d, (37, 31, 63, 43), 2, c["screen"], c["card_border"], 1.0)
    # screen content: card glyph and a balance line
    rr(d, (40, 33.5, 51, 40.5), 1, c["accent"])
    d.rectangle([u(53), u(34.5), u(60), u(36)], fill=c["accent"])
    d.rectangle([u(53), u(38), u(58), u(39.5)], fill=c["accent"])
    # keypad
    for row in range(2):
        for col in range(3):
            x = 38 + col * 6.4
            y = 47 + row * 5.4
            rr(d, (x, y, x + 4.6, y + 3.6), 0.9, c["accent"])
    # card slot on the right of the keypad
    rr(d, (58, 47, 64, 58), 1, c["card"], c["card_border"], 0.7)
    # cash slot
    rr(d, (37, 60.5, 55, 63.5), 0.8, c["screen"], c["card_border"], 0.7)
    return lay


def render(name, c, motif):
    img = layer()
    d = ImageDraw.Draw(img)

    # pin: tail + head
    d.polygon([(u(22), u(60)), (u(78), u(60)), (u(50), u(97))],
              fill=c["pin"], outline=c["pin_border"])
    d.ellipse([u(8), u(4), u(92), u(88)], fill=c["pin"], outline=c["pin_border"],
              width=int(u(2.4)))
    d.ellipse([u(13), u(9), u(87), u(83)], fill=c["pin_head"])

    img = Image.alpha_composite(img, draw_card(c) if motif == "card"
                                else draw_machine(c))

    out = img.resize((SIZE, SIZE), Image.LANCZOS)
    path = os.path.join(OUT_DIR, f"{name}.png")
    out.save(path)
    print("wrote", path)


if __name__ == "__main__":
    for name, colors in VARIANTS.items():
        render(name, colors, "card")
    for name, colors in VARIANTS.items():
        render(name + "_machine", colors, "machine")
