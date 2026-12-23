#!/usr/bin/env python3
"""Stdlib-only fallback icon (no Pillow needed) in case pip install fails on CI."""
import struct, zlib

S = 1024
top, bottom = (154, 70, 207), (108, 14, 163)
CX, CY = 512, 492

def bubble_mask(x, y):
    # ellipse body + triangular tail, same geometry spirit as icon_gen.py
    dx, dy = (x - CX) / 236.0, (y - CY) / 182.0
    if dx * dx + dy * dy <= 1.0:
        return True
    ax, ay = CX + 140, CY + 140
    bx, by = CX + 222, CY + 214
    cx, cy = CX + 96, CY + 172
    def sign(x1, y1, x2, y2, x3, y3):
        return (x1 - x3) * (y2 - y3) - (x2 - x3) * (y1 - y3)
    d1 = sign(x, y, ax, ay, bx, by)
    d2 = sign(x, y, bx, by, cx, cy)
    d3 = sign(x, y, cx, cy, ax, ay)
    neg = d1 < 0 or d2 < 0 or d3 < 0
    pos = d1 > 0 or d2 > 0 or d3 > 0
    return not (neg and pos)

rows = []
for y in range(S):
    t = y / (S - 1)
    r = int(top[0] + (bottom[0] - top[0]) * t)
    g = int(top[1] + (bottom[1] - top[1]) * t)
    b = int(top[2] + (bottom[2] - top[2]) * t)
    row = bytearray()
    row.append(0)  # PNG filter type 0
    for x in range(S):
        if bubble_mask(x, y):
            row += b"\xff\xff\xff"
        else:
            row += bytes((r, g, b))
    rows.append(bytes(row))

raw = b"".join(rows)

def chunk(tag, data):
    c = struct.pack(">I", len(data)) + tag + data
    return c + struct.pack(">I", zlib.crc32(tag + data) & 0xffffffff)

ihdr = struct.pack(">IIBBBBB", S, S, 8, 2, 0, 0, 0)
png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw, 6)) + chunk(b"IEND", b"")
import os
out_dir = "PocketChat/Assets.xcassets/AppIcon.appiconset"
os.makedirs(out_dir, exist_ok=True)
with open(os.path.join(out_dir, "icon1024.png"), "wb") as f:
    f.write(png)
print("fallback icon written to", out_dir)
