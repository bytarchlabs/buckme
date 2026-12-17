#!/usr/bin/env python3
"""Generate multiple GTA 6 ATM icon variants from SVG."""
import subprocess
import os

SVG_TEMPLATE = '''<?xml version="1.0" encoding="UTF-8"?>
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100" width="512" height="512">
  <defs>
    <linearGradient id="pinGrad" x1="0%" y1="0%" x2="0%" y2="100%">
      <stop offset="0%" style="stop-color:{pin_top};stop-opacity:1" />
      <stop offset="100%" style="stop-color:{pin_bot};stop-opacity:1" />
    </linearGradient>
    <linearGradient id="cardGrad" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" style="stop-color:{card_top};stop-opacity:1" />
      <stop offset="100%" style="stop-color:{card_bot};stop-opacity:1" />
    </linearGradient>
  </defs>
  
  <path d="M50 5 C25 5 5 25 5 50 C5 75 50 95 50 95 C50 95 95 75 95 50 C95 25 75 5 50 5 Z" fill="url(#pinGrad)" stroke="{pin_border}" stroke-width="2"/>
  
  <circle cx="50" cy="42" r="28" fill="{circle_fill}" opacity="0.3"/>
  
  <rect x="28" y="28" width="44" height="28" rx="3" fill="url(#cardGrad)" stroke="{card_border}" stroke-width="1.5"/>
  
  <rect x="33" y="33" width="8" height="6" rx="1" fill="{chip_color}"/>
  
  <line x1="45" y1="36" x2="67" y2="36" stroke="#ffffff" stroke-width="1.5" opacity="0.6"/>
  <line x1="45" y1="40" x2="60" y2="40" stroke="#ffffff" stroke-width="1.5" opacity="0.4"/>
  
  <path d="M30 55 Q30 50 35 48 L65 48 Q70 50 70 55 L70 65 Q70 72 62 73 L38 73 Q30 72 30 65 Z" fill="{hand_color}" stroke="{hand_border}" stroke-width="1"/>
  
  <path d="M30 50 Q28 46 30 42" fill="none" stroke="{fingers}" stroke-width="3" stroke-linecap="round"/>
  <path d="M34 50 Q32 45 34 40" fill="none" stroke="{fingers}" stroke-width="3" stroke-linecap="round"/>
  <path d="M38 50 Q36 45 38 40" fill="none" stroke="{fingers}" stroke-width="3" stroke-linecap="round"/>
  
  <path d="M65 48 Q68 44 72 42 Q74 41 72 39 Q70 37 67 39" fill="{hand_color}" stroke="{hand_border}" stroke-width="1"/>
  
  <text x="50" y="60" font-family="Arial, sans-serif" font-size="7" font-weight="bold" fill="#ffffff" text-anchor="middle" opacity="0.9">ATM</text>
  
  <circle cx="50" cy="90" r="4" fill="{pin_border}"/>
</svg>'''

variants = [
    {
        "name": "gta_atm_default",
        "pin_top": "#4a4a4a",
        "pin_bot": "#2a2a2a",
        "pin_border": "#1a1a1a",
        "card_top": "#1a6b8a",
        "card_bot": "#0d4a5e",
        "card_border": "#0a3a4a",
        "circle_fill": "#1a1a1a",
        "chip_color": "#c4a35a",
        "hand_color": "#d4a574",
        "hand_border": "#b8895a",
        "fingers": "#c49464",
    },
    {
        "name": "gta_atm_white",
        "pin_top": "#e0e0e0",
        "pin_bot": "#b0b0b0",
        "pin_border": "#888888",
        "card_top": "#1a6b8a",
        "card_bot": "#0d4a5e",
        "card_border": "#0a3a4a",
        "circle_fill": "#ffffff",
        "chip_color": "#c4a35a",
        "hand_color": "#d4a574",
        "hand_border": "#b8895a",
        "fingers": "#c49464",
    },
    {
        "name": "gta_atm_dark",
        "pin_top": "#1a1a1a",
        "pin_bot": "#0a0a0a",
        "pin_border": "#000000",
        "card_top": "#2a8aaa",
        "card_bot": "#1a6b8a",
        "card_border": "#0d4a5e",
        "circle_fill": "#000000",
        "chip_color": "#d4b36a",
        "hand_color": "#e0b080",
        "hand_border": "#c49464",
        "fingers": "#d4a574",
    },
]

out_dir = "Z:/projects/buckme/assets"
os.makedirs(out_dir, exist_ok=True)

for v in variants:
    svg = SVG_TEMPLATE.format(**v)
    svg_path = os.path.join(out_dir, f"{v['name']}.svg")
    png_path = os.path.join(out_dir, f"{v['name']}.png")
    
    with open(svg_path, 'w') as f:
        f.write(svg)
    
    print(f"Generated: {svg_path}")

print("\nDone! SVGs created. Now converting to PNG...")
