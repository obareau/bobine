#!/usr/bin/env python3
"""Icône Bobine, la même que sur macOS : 128×128 en trame, agrandie au plus proche.  make_icon.py taille sortie.png"""
import math
import sys

import cairo

N = 128
BAYER = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]
BG, INK, ORANGE = 0xFF0A0A0A, 0xFFF2F2F2, 0xFFF97316


def threshold(x, y):
    h = (x * 374761393 + y * 668265263) & 0xFFFFFFFF; h = ((h ^ h >> 13) * 1274126177) & 0xFFFFFFFF
    return 0.55 * (BAYER[y % 4][x % 4] + 0.5) / 16 + 0.45 * ((h ^ h >> 16) & 0xFFFF) / 65535


def pixel(x, y):
    c = N / 2; px, py = (x + 0.5 - c) / (c * 0.80), (y + 0.5 - c) / (c * 0.80)
    if abs(px) ** 5 + abs(py) ** 5 > 1: return 0
    r, t = math.hypot(px, py), threshold(x, y); a = (math.degrees(math.atan2(py, px)) + 30 + 360) % 120 - 60
    if r < 0.80:
        if 0.30 < r < 0.68 and abs(a) < 26 + 16 * r: return ORANGE if r < 0.58 and 0.98 - (r - 0.30) * 0.9 > t else BG
        if r > 0.24: return INK if 1.05 - 0.45 * (px + py + 0.9) / 1.8 > t else BG
        return ORANGE if r < 0.09 else BG
    return ORANGE if r < 0.98 and 0.35 * (1 - (r - 0.80) / 0.18) > t else BG


size, out = int(sys.argv[1]), sys.argv[2]
low = cairo.ImageSurface(cairo.FORMAT_ARGB32, N, N); d = memoryview(low.get_data()).cast("I"); w = low.get_stride() // 4
for y in range(N):
    for x in range(N): d[y * w + x] = pixel(x, y)
low.mark_dirty(); big = cairo.ImageSurface(cairo.FORMAT_ARGB32, size, size); c = cairo.Context(big); c.scale(size / N, size / N); c.set_source_surface(low)
c.get_source().set_filter(cairo.FILTER_NEAREST if size >= N else cairo.FILTER_BEST); c.paint(); big.write_to_png(out)
