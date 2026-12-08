#!/usr/bin/env python3 -I
"""Draws original 256x256 covers for the store-screenshot rows of systems the starter pack does not ship (see DebugSeedExtra).
   python3 -I tools/capture/make_seed_covers.py <outdir> [system,system]  writes <outdir>/index.json and the PNGs. Artwork is abstract and
   uses no system names, logos, yellow or gold."""
import json, math, os, random, sys
from PIL import Image, ImageDraw, ImageFont

OUT = sys.argv[1]
ONLY = set(sys.argv[2].split(',')) if len(sys.argv) > 2 else None   # optional: only these system ids
os.makedirs(OUT, exist_ok=True)
FONT = "/System/Library/Fonts/Supplemental/Arial Rounded Bold.ttf"
if not os.path.exists(FONT): FONT = "/System/Library/Fonts/Helvetica.ttc"
# title, system, author, top colour, bottom colour, accent, motif
ROWS = [
    ("Dewdrop", "sg1000", "Parlor", "#0b3d5c", "#1fa5a0", "#bff6ff", "drops"),
    ("Lane Run", "atari800", "Parlor", "#3b1a6e", "#d1456f", "#ffd7e6", "lanes"),
    ("Comet Lanes", "atari5200", "Parlor", "#0a2a52", "#2f7fe0", "#cfe6ff", "comet"),
    ("Pengu", "ngpc", "Steven MacDonald", "#103a4a", "#37b6c9", "#ffffff", "penguin"),
    ("Parallax", "wswan", "Joe Kennedy", "#2c1b5e", "#e0508f", "#ffe0f0", "hills"),
    ("Platformer Demo", "vb", "VUEngine", "#4a0a0a", "#d32b2b", "#ffd0d0", "steps"),
    ("Mapview", "pokemini", "PokeMini project", "#0e4d3a", "#53c28b", "#d8ffe9", "grid"),
    ("Snake128", "jaguar", "42Bastian", "#1a1a3a", "#6a3de0", "#e3d6ff", "snake"),
    ("Twin Layers", "supergrafx", "Parlor", "#10265e", "#27a9e1", "#d6f1ff", "layers"),
    ("Drop Catch", "chip8", "Parlor", "#14301c", "#46b45a", "#e0ffe4", "bead"),
    ("Zombienator", "uzebox", "Peter Hedman", "#26361a", "#78a63a", "#eaffc9", "moon"),
]
def hexrgb(h): return tuple(int(h[i:i+2], 16) for i in (1, 3, 5))
def fit(d, text, w, size):
    while size > 12:
        f = ImageFont.truetype(FONT, size)
        if d.textlength(text, font=f) <= w: return f
        size -= 2
    return ImageFont.truetype(FONT, 12)
index = []
for title, system, author, top, bot, acc, motif in ROWS:
    if ONLY and system not in ONLY: continue
    S = 256
    im = Image.new("RGB", (S, S)); px = im.load()
    a, b = hexrgb(top), hexrgb(bot)
    for y in range(S):
        t = y / (S - 1)
        for x in range(S): px[x, y] = tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))
    d = ImageDraw.Draw(im, "RGBA"); c = hexrgb(acc)
    rnd = random.Random(title)
    if motif == "drops":
        for i in range(9):
            x = 24 + i * 26; y = 20 + rnd.randint(0, 90); r = 7 + (i % 3) * 2
            d.ellipse((x - r, y, x + r, y + 2 * r), fill=c + (200,)); d.polygon([(x, y - 12), (x - r + 1, y + r), (x + r - 1, y + r)], fill=c + (200,))
        d.pieslice((70, 120, 186, 190), 0, 180, fill=(255, 255, 255, 60))
    elif motif == "lanes":
        for i in range(5): d.rectangle((26 + i * 44, 0, 28 + i * 44, S), fill=c + (70,))
        for i in range(4):
            x = 34 + rnd.randint(0, 3) * 44; d.rounded_rectangle((x, 20 + i * 38, x + 22, 40 + i * 38), 4, fill=c + (230,))
    elif motif == "comet":
        d.ellipse((150, 40, 210, 100), fill=c + (255,))
        for k in range(5): d.line((165 - k * 24, 85 + k * 22, 20, 190), fill=c + (80,), width=18 - k * 3)
    elif motif == "penguin":
        d.ellipse((88, 50, 168, 160), fill=(15, 25, 40, 255)); d.ellipse((104, 80, 152, 160), fill=(255, 255, 255, 255))
        d.polygon([(118, 76), (138, 76), (128, 92)], fill=(255, 140, 60, 255)); d.ellipse((112, 64, 122, 74), fill=(255, 255, 255, 255)); d.ellipse((134, 64, 144, 74), fill=(255, 255, 255, 255))
    elif motif == "hills":
        for k, col in enumerate([(255, 255, 255, 50), (255, 255, 255, 80), (255, 255, 255, 120)]):
            pts = [(0, S)] + [(x, 150 - k * 22 + int(26 * math.sin(x / (30 + k * 12) + k))) for x in range(0, S + 8, 8)] + [(S, S)]
            d.polygon(pts, fill=col)
    elif motif == "steps":
        for i in range(6): d.rectangle((i * 42, 190 - i * 24, i * 42 + 40, S), fill=c + (150 + i * 14,))
    elif motif == "grid":
        for i in range(0, S, 32): d.line((i, 0, i, S), fill=c + (70,), width=2); d.line((0, i, S, i), fill=c + (70,), width=2)
        d.ellipse((108, 88, 148, 128), fill=c + (230,))
    elif motif == "snake":
        pts = [(30 + i * 14, 150 + int(34 * math.sin(i / 1.6))) for i in range(16)]
        d.line(pts, fill=c + (240,), width=14, joint="curve"); d.ellipse((pts[-1][0] - 10, pts[-1][1] - 10, pts[-1][0] + 10, pts[-1][1] + 10), fill=c + (255,))
    elif motif == "layers":
        for k in range(3):
            d.rounded_rectangle((40 + k * 18, 36 + k * 22, 190 + k * 18, 120 + k * 22), 10, fill=c + (60 + k * 50,), outline=c + (200,), width=2)
    elif motif == "bead":
        for i in range(3): d.ellipse((60 + i * 56, 30 + i * 24, 84 + i * 56, 54 + i * 24), fill=c + (230,))
        d.rounded_rectangle((70, 150, 186, 166), 6, fill=c + (255,))
    elif motif == "moon":
        d.ellipse((140, 30, 214, 104), fill=c + (255,)); d.ellipse((160, 24, 230, 94), fill=hexrgb(top) + (255,))
        for i in range(7): d.rectangle((i * 38 + 6, 140 + (i % 2) * 14, i * 38 + 26, S), fill=(0, 0, 0, 110))
    # title band
    d.rectangle((0, 188, S, S), fill=(0, 0, 0, 120))
    f = fit(d, title, S - 24, 36)
    d.text((S / 2, 222), title, font=f, fill=(255, 255, 255, 255), anchor="mm")
    fn = f"{system}-{title.lower().replace(' ', '-')}.png"
    im.save(os.path.join(OUT, fn))
    index.append({"title": title, "system": system, "cover": fn, "author": author})
json.dump(index, open(os.path.join(OUT, "index.json"), "w"), indent=1)
print("wrote", len(index), "covers to", OUT)
