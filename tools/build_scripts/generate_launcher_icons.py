#!/usr/bin/env python3
"""Generate legacy mipmap launcher PNGs for the Aperio Ap icon.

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
# Ap monogram: teal arch A + peach p with sound-wave tail on warm cream.
BG = (253, 231, 198)
TEAL = (7, 134, 137)
PEACH = (250, 154, 126)

# A outer polygon (arch top approximated) and inner counter triangle.
A_OUTER = [(21,77),(27.5,39),(31,30),(38,28),(45,30),(48.5,39),(55,77),(45.5,77),(43.5,64),(32.5,64),(30.5,77)]
A_HOLE = [(38,40.5),(41.8,56),(34.2,56)]
# Sound-wave arcs: annular sectors centred under the p bowl.
ARCS = [(15.5,2.2),(21.5,2.2),(27.5,2.2)]
ARC_CENTER = (63, 58)


def inside_poly(x, y, poly):
    inside = False
    n = len(poly)
    for i in range(n):
        x1, y1 = poly[i]
        x2, y2 = poly[(i + 1) % n]
        if (y1 > y) != (y2 > y):
            if x < (x2 - x1) * (y - y1) / (y2 - y1) + x1:
                inside = not inside
    return inside


def color_at(x, y):
    # p stem (rounded bottom) + bowl ring
    if 58 <= x <= 66 and 38 <= y <= 82:
        return PEACH
    if (x - 62) ** 2 + (y - 82) ** 2 <= 16 and y > 82:
        return PEACH
    d_bowl = math.hypot(x - 77, y - 53)
    if 7.5 <= d_bowl <= 15:
        return PEACH
    # sound-wave arcs, lower-right quadrant only
    dx, dy = x - ARC_CENTER[0], y - ARC_CENTER[1]
    if dx > 2 and dy > 2:
        d = math.hypot(dx, dy)
        ang = math.degrees(math.atan2(dy, dx))
        if 18 <= ang <= 82:
            for r, half in ARCS:
                if abs(d - r) <= half:
                    return PEACH
    # A with counter hole
    if inside_poly(x, y, A_OUTER) and not inside_poly(x, y, A_HOLE):
        return TEAL
    return BG


DENSITIES = {
    "mipmap-mdpi": 48,
    "mipmap-hdpi": 72,
    "mipmap-xhdpi": 96,
    "mipmap-xxhdpi": 144,
    "mipmap-xxxhdpi": 192,
}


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
