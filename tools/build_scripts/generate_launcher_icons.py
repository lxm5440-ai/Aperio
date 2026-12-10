#!/usr/bin/env python3
"""Generate legacy mipmap launcher PNGs for the Aperio arch icon.

The adaptive icon (API 26+) is vector drawables; pre-26 devices and the
in-app asset use mipmap-*/ic_launcher.png. Binary PNGs are generated at
build time (preBuild) from the same geometry so the repo stays text-only.
Stdlib only: pixel rendering with supersampling + a minimal PNG writer.
"""
import math
import struct
import sys
import zlib
from pathlib import Path

# Design space matches the 108x108 adaptive-icon viewport.
BG = (246, 222, 178)       # warm sand
CREAM = (255, 243, 220)
PEACH = (249, 169, 120)
TEAL = (14, 124, 134)
# (x1, x2, y_top, color) concentric arches, bottom at y=108 (full bleed).
ARCHES = [
    (22, 86, 22, CREAM),
    (30, 78, 32, PEACH),
    (38, 70, 42, TEAL),
    (45, 63, 51, BG),
]
DOTS = []
for y, r in zip([52, 59, 66, 73, 80, 87, 94], [1.2, 1.9, 2.4, 2.2, 1.7, 1.3, 0.9]):
    DOTS.append((26, y, r))
    DOTS.append((82, y, r))
for ang, r in [(150, 1.5), (125, 2.0), (100, 1.3), (75, 1.0), (50, 1.4), (28, 0.9)]:
    a = math.radians(ang)
    DOTS.append((54 + 28 * math.cos(a), 54 - 28 * math.sin(a), r))

DENSITIES = {
    "mipmap-mdpi": 48,
    "mipmap-hdpi": 72,
    "mipmap-xhdpi": 96,
    "mipmap-xxhdpi": 144,
    "mipmap-xxxhdpi": 192,
}


def inside_arch(x, y, x1, x2, y_top):
    r = (x2 - x1) / 2
    cx, cy = (x1 + x2) / 2, y_top + r
    if y >= cy:
        return x1 <= x <= x2
    return (x - cx) ** 2 + (y - cy) ** 2 <= r * r


def color_at(x, y):
    for cx, cy, r in DOTS:
        if (x - cx) ** 2 + (y - cy) ** 2 <= r * r:
            return TEAL
    for x1, x2, y_top, color in reversed(ARCHES):
        if inside_arch(x, y, x1, x2, y_top):
            return color
    return BG


def render(size, ss=4):
    rows = []
    for py in range(size):
        row = bytearray()
        for px in range(size):
            acc = [0, 0, 0]
            for sy in range(ss):
                for sx in range(ss):
                    x = (px + (sx + 0.5) / ss) / size * 108
                    y = (py + (sy + 0.5) / ss) / size * 108
                    c = color_at(x, y)
                    for i in range(3):
                        acc[i] += c[i]
            row += bytes(v // (ss * ss) for v in acc)
        rows.append(b"\x00" + bytes(row))
    return b"".join(rows)


def write_png(path, size):
    def chunk(tag, data):
        return (struct.pack(">I", len(data)) + tag + data
                + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF))
    png = (b"\x89PNG\r\n\x1a\n"
           + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0))
           + chunk(b"IDAT", zlib.compress(render(size), 9))
           + chunk(b"IEND", b""))
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(png)


def main():
    repo = Path(__file__).resolve().parents[2]
    res = repo / "apps/flutter/app/android/app/src/main/res"
    if len(sys.argv) > 1:
        res = Path(sys.argv[1])
    for folder, size in DENSITIES.items():
        write_png(res / folder / "ic_launcher.png", size)
    print(f"launcher icons generated in {res}")


if __name__ == "__main__":
    main()
