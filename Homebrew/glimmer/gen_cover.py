#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Draws the 256x256 Glimmer Dash cover art (original, procedural; no console marks, no yellow/gold).
Usage: gen_cover.py <out.png> [variant 0-3]"""
import math, re, sys, os
from PIL import Image, ImageDraw
HERE = os.path.dirname(os.path.abspath(__file__))
rows = re.findall(r"\{'(.)', \{([^}]*)\}\}", open(os.path.join(HERE, "font5x7.h")).read().replace("'\\''", "'x'"))
FONT = {c: [int(x, 16) for x in r.split(",")] for c, r in rows}
S = 256
VAR = [((255, 60, 190), (60, 225, 245), (140, 90, 255)), ((190, 80, 255), (90, 240, 220), (255, 90, 170)),
       ((255, 90, 160), (110, 190, 255), (160, 100, 255)), ((230, 70, 220), (70, 230, 200), (120, 110, 255))]

def lerp(a, b, t): return tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(3))

def text(d, s, x, y, sc, col, shadow=None):
    for ch in s:
        g = FONT.get(ch)
        if g:
            for r in range(7):
                for b in range(5):
                    if g[r] & (16 >> b):
                        if shadow: d.rectangle([x + b * sc + sc // 2 + 1, y + r * sc + sc // 2 + 1, x + b * sc + sc // 2 + sc, y + r * sc + sc // 2 + sc], fill=shadow)
        x += 6 * sc
    return x

def draw_text(d, s, x, y, sc, col, shadow):
    text(d, s, x, y, sc, col, shadow)
    for i, ch in enumerate(s):
        g = FONT.get(ch)
        if not g: continue
        for r in range(7):
            for b in range(5):
                if g[r] & (16 >> b): d.rectangle([x + i * 6 * sc + b * sc, y + r * sc, x + i * 6 * sc + b * sc + sc - 1, y + r * sc + sc - 1], fill=col)

def main():
    out = sys.argv[1]; v = int(sys.argv[2]) if len(sys.argv) > 2 else 0
    moon, cyan, vio = VAR[v % 4]
    im = Image.new("RGB", (S, S)); d = ImageDraw.Draw(im)
    hy = 112
    for y in range(S):
        c = lerp((8, 4, 30), (64, 16, 100), y / hy) if y < hy else lerp((30, 8, 56), (6, 4, 30), (y - hy) / (S - hy))
        d.line([(0, y), (S, y)], fill=c)
    import random; r = random.Random(7 + v)
    for _ in range(90):
        x, y, b = r.randrange(S), r.randrange(hy - 4), r.randrange(110, 250); d.point((x, y), fill=(b, b, 255))
    mx, my, mr = 150 + v * 6, 70, 40
    for dy in range(-mr, mr + 1):
        if dy > mr // 5 and ((dy // 5) & 1): continue
        dx = int(math.sqrt(mr * mr - dy * dy)); k = (dy + mr) / (2 * mr)
        d.line([(mx - dx, my + dy), (mx + dx, my + dy)], fill=lerp(moon, (255, 120, 210), 1 - k))
    d.line([(0, hy), (S, hy)], fill=cyan); d.line([(0, hy + 1), (S, hy + 1)], fill=vio)
    cx = S // 2
    for k in range(6):
        x1 = cx + (2 * k - 5) * 70
        d.line([(cx, hy), (x1 * 1.0, S + 20)], fill=cyan if k in (0, 5) else vio)
    for i in range(1, 7):
        s = (i / 7) ** 2; y = hy + (S - hy) * s; half = 175 * s
        d.line([(cx - half, y), (cx + half, y)], fill=vio)
    # orbs, shard, ship
    def orb(x, y, rad):
        d.ellipse([x - rad * 4 // 3, y - rad * 4 // 3, x + rad * 4 // 3, y + rad * 4 // 3], fill=(30, 120, 160))
        d.ellipse([x - rad, y - rad, x + rad, y + rad], fill=cyan)
        d.ellipse([x - rad // 2 - rad // 4, y - rad // 2 - rad // 4, x + rad // 4, y + rad // 4], fill=(245, 245, 255))
    orb(cx - 22, 150, 7); orb(cx + 56, 190, 12); orb(cx - 70, 214, 14)
    def shard(x, y, rx):
        ry = rx * 3 // 2
        for sc, col in ((1, vio), (2 / 3, moon), (1 / 3, (255, 140, 230))):
            d.polygon([(x, y - ry * sc), (x + rx * sc, y), (x, y + ry * sc), (x - rx * sc, y)], fill=col)
    shard(cx + 18, 160, 9); shard(cx - 30, 205, 14)
    px, py = cx + 4, 236
    d.polygon([(px, py - 30), (px + 20, py), (px - 20, py)], fill=vio)
    d.polygon([(px, py - 26), (px + 17, py), (px - 17, py)], fill=(150, 255, 225))
    d.polygon([(px, py - 16), (px + 9, py), (px - 9, py)], fill=(245, 245, 255))
    d.rectangle([px - 22, py + 1, px + 22, py + 5], fill=(30, 120, 160)); d.rectangle([px - 18, py + 1, px + 18, py + 3], fill=cyan)
    draw_text(d, "GLIMMER", 16, 14, 5, (255, 140, 230), vio)
    draw_text(d, "DASH", 76, 56, 5, cyan, vio)
    im.save(out, optimize=True)
main()
