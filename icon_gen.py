#!/usr/bin/env python3
"""Generates the Pocket Chat app icon (1024x1024) deterministically.
Run on CI before xcodegen: python3 icon_gen.py"""
import math
import os
from PIL import Image, ImageDraw, ImageFilter

S = 1024
img = Image.new("RGB", (S, S))
d = ImageDraw.Draw(img)

# Vertical purple gradient matching the app's tint
top, bottom = (154, 70, 207), (108, 14, 163)
for y in range(S):
    t = y / (S - 1)
    c = tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3))
    d.line([(0, y), (S - 1, y)], fill=c)

CX, CY = 512, 492  # bubble centre

# Soft brightening halo behind the bubble
halo = Image.new("L", (S, S), 0)
ImageDraw.Draw(halo).ellipse([CX - 320, CY - 280, CX + 320, CY + 280], fill=105)
halo = halo.filter(ImageFilter.GaussianBlur(130))
img = Image.composite(Image.new("RGB", (S, S), (255, 255, 255)), img, halo)

# Speech bubble: soft outer glow, then solid core
glow = Image.new("L", (S, S), 0)
gd = ImageDraw.Draw(glow)
gd.ellipse([CX - 252, CY - 196, CX + 252, CY + 196], fill=255)
gd.polygon([(CX + 150, CY + 150), (CX + 240, CY + 235), (CX + 100, CY + 185)], fill=255)
glow = glow.filter(ImageFilter.GaussianBlur(30))
soft = glow.point(lambda v: int(v * 0.50))
img = Image.composite(Image.new("RGB", (S, S), (255, 255, 255)), img, soft)

core = Image.new("L", (S, S), 0)
cd = ImageDraw.Draw(core)
cd.ellipse([CX - 236, CY - 182, CX + 236, CY + 182], fill=255)
cd.polygon([(CX + 140, CY + 140), (CX + 222, CY + 214), (CX + 96, CY + 172)], fill=255)
img.paste(Image.new("RGB", (S, S), (255, 255, 255)), (0, 0), core)

# Sparkle: four-point star with small ray dashes, light lavender
star = Image.new("L", (S, S), 0)
sd = ImageDraw.Draw(star)
R, r = 96, 27
pts = []
for ang in (0, 90, 180, 270):
    a = math.radians(ang)
    pts.append((CX + R * math.sin(a), CY - R * math.cos(a)))
    a2 = math.radians(ang + 45)
    pts.append((CX + r * math.sin(a2), CY - r * math.cos(a2)))
sd.polygon(pts, fill=255)
for ang in (45, 135, 225, 315):
    a = math.radians(ang)
    sd.line([(CX + 122 * math.sin(a), CY - 122 * math.cos(a)),
             (CX + 152 * math.sin(a), CY - 152 * math.cos(a))], fill=255, width=11)
star = star.filter(ImageFilter.GaussianBlur(2))
img.paste(Image.new("RGB", (S, S), (206, 184, 236)), (0, 0), star)

out_dir = "PocketChat/Assets.xcassets/AppIcon.appiconset"
os.makedirs(out_dir, exist_ok=True)
img.save(os.path.join(out_dir, "icon1024.png"), optimize=True)
print("icon written to", out_dir)
