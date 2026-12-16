#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Generates the Prism Chase graphics ROM block ($8000-$BFFF), the MARIA display-list
# templates, the display-list-list (two RAM buffers), tables and palette pair tables.
# All lettering and sprite art are original work drawn here, in code.
#
# ROM picture memory: MARIA reads graphics for line i of a zone from (header page + 7 - i), so a
# picture row r lives at page TOP - r and the 256 columns of a page hold side-by-side images.
#   big title images (32 rows)   pages $91-$B0, TOP = $B0, columns $00-$3B
#   small images (16 rows)       pages $80-$8F, TOP = $8F, columns $00-$9F
#   sprites + HUD font (24 rows) pages $80-$97, TOP = $97, columns $A0-$EF (blank above to $9E)
#   solid colour bars            pages $B8-$BF, columns $00-$77
TOPB = 0xB0
TOPS = 0x8F
TOPF = 0x97
BARPG = 0xB8
ZONES = 31
LIST_A = 0x1900
STRIDE = 48
BUFSTEP = 0x0900          # buffer B = buffer A + $0900
EMPTY = 0x18C0
FIRST_Z, LAST_Z = 2, 28

FONT = {
 'P': ["####.", "#...#", "#...#", "####.", "#....", "#....", "#...."],
 'R': ["####.", "#...#", "#...#", "####.", "#.#..", "#..#.", "#...#"],
 'I': ["#####", "..#..", "..#..", "..#..", "..#..", "..#..", "#####"],
 'S': [".####", "#....", "#....", ".###.", "....#", "....#", "####."],
 'M': ["#...#", "##.##", "#.#.#", "#.#.#", "#...#", "#...#", "#...#"],
 'C': [".####", "#....", "#....", "#....", "#....", "#....", ".####"],
 'H': ["#...#", "#...#", "#...#", "#####", "#...#", "#...#", "#...#"],
 'A': [".###.", "#...#", "#...#", "#####", "#...#", "#...#", "#...#"],
 'E': ["#####", "#....", "#....", "####.", "#....", "#....", "#####"],
 'F': ["#####", "#....", "#....", "####.", "#....", "#....", "#...."],
 'O': [".###.", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."],
 'G': [".####", "#....", "#....", "#.###", "#...#", "#...#", ".###."],
 'T': ["#####", "..#..", "..#..", "..#..", "..#..", "..#..", "..#.."],
 'D': ["####.", "#...#", "#...#", "#...#", "#...#", "#...#", "####."],
 'Y': ["#...#", "#...#", ".#.#.", "..#..", "..#..", "..#..", "..#.."],
 'L': ["#....", "#....", "#....", "#....", "#....", "#....", "#####"],
 'V': ["#...#", "#...#", "#...#", "#...#", "#...#", ".#.#.", "..#.."],
 '0': [".###.", "#...#", "#..##", "#.#.#", "##..#", "#...#", ".###."],
 '1': ["..#..", ".##..", "..#..", "..#..", "..#..", "..#..", ".###."],
 '2': [".###.", "#...#", "....#", "...#.", "..#..", ".#...", "#####"],
 '3': ["####.", "....#", "....#", ".###.", "....#", "....#", "####."],
 '4': ["...#.", "..##.", ".#.#.", "#..#.", "#####", "...#.", "...#."],
 '5': ["#####", "#....", "####.", "....#", "....#", "#...#", ".###."],
 '6': [".###.", "#....", "#....", "####.", "#...#", "#...#", ".###."],
 '7': ["#####", "....#", "...#.", "..#..", ".#...", ".#...", ".#..."],
 '8': [".###.", "#...#", "#...#", ".###.", "#...#", "#...#", ".###."],
 '9': [".###.", "#...#", "#...#", ".####", "....#", "....#", ".###."],
 ' ': ["....."] * 7,
}

rom = bytearray(0x4000)


def put(page, low, data):
    off = (page - 0x80) * 256 + low
    assert 0 <= off and off + len(data) <= len(rom), (page, low)
    assert low + len(data) <= 256, (page, low, len(data))
    for i, b in enumerate(data):
        if b:
            assert rom[off + i] in (0, b), f"overlap at page {page:02X} col {low + i:02X}"
            rom[off + i] = b


def pack(row):
    assert len(row) % 4 == 0
    return [(row[i] << 6) | (row[i + 1] << 4) | (row[i + 2] << 2) | row[i + 3] for i in range(0, len(row), 4)]


def write_rows(rows, top, low):
    for r, px in enumerate(rows):
        put(top - r, low, pack(px))


def text_rows(word, scale, gap, shadow, height, nbytes):
    """Big lettering: colour 1 = lit top edge, 2 = face, 3 = drop shadow."""
    width = nbytes * 4
    tw = len(word) * 5 * scale + (len(word) - 1) * gap
    sx = shadow[0] if shadow else 0
    assert tw + sx <= width, (word, tw, width)
    x0 = (width - tw - sx) // 2
    mask = [[False] * width for _ in range(height)]
    cx = x0
    for ch in word:
        g = FONT[ch]
        for gy in range(7):
            for gx in range(5):
                if g[gy][gx] == '#':
                    for dy in range(scale):
                        for dx in range(scale):
                            y, x = 1 + gy * scale + dy, cx + gx * scale + dx
                            assert y < height
                            mask[y][x] = True
        cx += 5 * scale + gap
    img = [[0] * width for _ in range(height)]
    if shadow:
        sxx, syy = shadow
        for y in range(height):
            for x in range(width):
                if mask[y][x] and y + syy < height and x + sxx < width:
                    img[y + syy][x + sxx] = 3
    for y in range(height):
        for x in range(width):
            if mask[y][x]:
                img[y][x] = 1 if (y == 0 or not mask[y - 1][x]) else 2
    return img


def cells(word):
    """HUD text: 8-pixel cells, 5x7 glyph at pixel 1, colour 2, 8 rows (row 7 blank)."""
    rows = []
    for gy in range(8):
        row = []
        for ch in word:
            cell = [0] * 8
            if gy < 7:
                for gx in range(5):
                    if FONT[ch][gy][gx] == '#':
                        cell[1 + gx] = 2
            row += cell
        rows.append(row)
    return rows


# ---------------------------------------------------------------- big and small images
IMG = {}   # name -> (col, nbytes, zones, top)
write_rows(text_rows("PRISM", 4, 4, (3, 2), 32, 30), TOPB, 0x00); IMG["prism"] = (0x00, 30, 4, TOPB)
write_rows(text_rows("CHASE", 4, 4, (3, 2), 32, 30), TOPB, 0x1E); IMG["chase"] = (0x1E, 30, 4, TOPB)
small = [("pad1", "PAD 1 SOLO", 0x00, 30), ("pad2", "PAD 2 TEAM", 0x1E, 30), ("ready", "GET READY", 0x3C, 27),
         ("over", "GAME OVER", 0x5A, 27), ("fire", "PRESS FIRE", 0x76, 30)]
for name, word, col, nb in small:
    write_rows(text_rows(word, 2, 2, (1, 1), 16, nb), TOPS, col)
    IMG[name] = (col, nb, 2, TOPS)

# ---------------------------------------------------------------- bars
for c, v in ((1, 0x55), (2, 0xAA), (3, 0xFF)):
    for page in range(BARPG, BARPG + 8):
        put(page, 0x28 * (c - 1), [v] * 40)

# ---------------------------------------------------------------- font words and sprites (columns $A0+)
col = 0xA0
COL = {}
for d in range(10):
    write_rows(cells(str(d)), TOPF, col + 2 * d)
COL["DIG"] = col
col += 20
for name, word in (("SCORE", "SCORE"), ("HI", "HI"), ("LV", "LV")):
    write_rows(cells(word), TOPF, col)
    COL[name] = col
    col += 2 * len(word)


def shape(kind, w=8, h=16):
    """colour 1 body, 2 highlight, 3 outline."""
    rows = []
    for y in range(h):
        row = []
        for x in range(w):
            u, v = (x - (w - 1) / 2) / (w / 2), (y - (h - 1) / 2) / (h / 2)
            inside = edge = hi = False
            if kind == "prism":          # tall faceted kite, bright left facet
                d = abs(u) * 1.0 + abs(v) * 0.82
                inside, edge = d <= 1.0, d > 0.72
                hi = inside and not edge and u < 0
                if inside and not edge and abs(u) < 0.12:
                    edge = True
            elif kind == "mini":
                d = abs(u) + abs(v)
                inside, edge = d <= 1.0, d > 0.7
                hi = inside and not edge and u < 0 and v < 0.2
            elif kind in ("orba", "orbb"):
                r = 1.0 if kind == "orba" else 0.9
                d = (u * u + v * v) / (r * r)
                inside, edge = d <= 1.0, d > 0.62
                hi = inside and not edge and (u + 0.35) ** 2 + (v + 0.4) ** 2 < 0.16
                ey = -0.12 if kind == "orba" else 0.0
                for ex in (-0.42, 0.42):
                    if inside and abs(u - ex) < 0.2 and abs(v - ey) < 0.22:
                        edge, hi = True, False
            elif kind == "gem":          # cut gem: flat top, point below
                top = v < -0.25
                d = abs(u) if top else abs(u) + (v + 0.25) * 0.9
                inside = d <= 1.0 and v <= 1.0
                edge = inside and (d > 0.7 or v < -0.8)
                hi = inside and not edge and u < 0 and v < 0.25
            elif kind == "power":        # four-point sparkle
                d = abs(u) ** 0.6 + abs(v) ** 0.6
                inside, edge = d <= 1.0, d > 0.78
                hi = inside and not edge and abs(u) < 0.2 and abs(v) < 0.45
            elif kind == "burst":        # broken ring
                d = u * u + v * v
                inside = 0.3 <= d <= 1.0
                edge = inside and (d > 0.8 or d < 0.45)
                if inside and (abs(u) < 0.2 or abs(v) < 0.18):
                    inside = False
            row.append(0 if not inside else 3 if edge else 2 if hi else 1)
        rows.append(row)
    return rows


# lives images: n copies of the mini prism, n = 1..5
mini8 = shape("mini", 8, 8)
LIVE_COL = [0]
for n in range(1, 6):
    img = [sum((mini8[r] for _ in range(n)), []) for r in range(8)]
    write_rows(img, TOPF, col)
    LIVE_COL.append(col)
    col += 2 * n
for name in ("prism", "orba", "orbb", "gem", "power", "burst"):
    write_rows(shape(name), TOPF, col)
    COL[name.upper()] = col
    col += 2
assert col <= 0x100, hex(col)
open("gfx.bin", "wb").write(rom)

# ---------------------------------------------------------------- display lists
def hdr(low, pal, nbytes, page, x):
    return [low, (pal << 5) | ((32 - nbytes) & 31), page, x]


def zone_dl(items):
    out = []
    for it in items:
        out += it
    assert len(out) <= 8
    return out + [0] * (16 - len(out))


def bar_items(z):
    k = z % 6
    pal, c = 4 + k // 3, k % 3 + 1
    sc = 0x28 * (c - 1)
    return [hdr(sc, pal, 20, BARPG, 0), hdr(sc + 20, pal, 20, BARPG, 80)]


def img_items(name, k, pal, x=None):
    c, nb, zones, top = IMG[name]
    return [hdr(c, pal, nb, top - 8 * k - 7, (160 - 4 * nb) // 2 if x is None else x)]


HUDPG = TOPF - 7
title = [[] for _ in range(ZONES)]
game = [[] for _ in range(ZONES)]
for z in (2, 3):
    title[z] = bar_items(z)
for k in range(4):
    title[4 + k] = img_items("prism", k, k)
    title[9 + k] = img_items("chase", k, 3 - k)
for k in range(2):
    title[14 + k] = img_items("pad1", k, 7)
    title[17 + k] = img_items("pad2", k, 7)
title[20] = [hdr(COL["HI"], 7, 4, HUDPG, 48)]
for z in range(22, 29):
    title[z] = bar_items(z)
game[2] = bar_items(2)
game[3] = [hdr(COL["SCORE"], 7, 10, HUDPG, 4), hdr(COL["LV"], 7, 4, HUDPG, 112)]
game[4] = [hdr(COL["HI"], 7, 4, HUDPG, 4)]
for z in range(5, 29):
    game[z] = bar_items(z)
open("dl_title.bin", "wb").write(bytes(sum((zone_dl(t) for t in title), [])))
open("dl_game.bin", "wb").write(bytes(sum((zone_dl(t) for t in game), [])))
len_title = [4 * len(t) for t in title]
len_game = [4 * len(t) for t in game]


def zone_addr(z, buf):
    if not FIRST_Z <= z <= LAST_Z:
        return EMPTY
    return LIST_A + STRIDE * (z - FIRST_Z) + buf * BUFSTEP


dll = []
for buf in (0, 1):
    for z in range(ZONES):
        a = zone_addr(z, buf)
        dll += [0x07, a >> 8, a & 255]
assert len(dll) == 186
open("dll.bin", "wb").write(bytes(dll))

# overlay headers: zone, low, byte1, page, x
ov = []
for name, z0 in (("ready", 14), ("over", 12), ("fire", 17)):
    for k in range(2):
        h = img_items(name, k, 7)[0]
        ov += [z0 + k] + h
OV = {"ready": 0, "over": 10, "fire": 20}


def by(lst):
    return ",".join(f"${b:02X}" for b in lst)


with open("tables.inc", "w") as f:
    f.write("; SPDX-License-Identifier: AGPL-3.0-or-later\n; Generated by gen_gfx.py. Original art.\n")
    f.write("ZLo     .byte " + by([zone_addr(z, 0) & 255 for z in range(ZONES)]) + "\n")
    f.write("ZHi     .byte " + by([zone_addr(z, 0) >> 8 for z in range(ZONES)]) + "\n")
    f.write("LenTitle .byte " + by(len_title) + "\n")
    f.write("LenGame .byte " + by(len_game) + "\n")
    f.write("OvTab   .byte " + by(ov) + "\n")
    for k, v in OV.items():
        f.write(f"OV_{k.upper()} = {v}\n")
    for k, v in COL.items():
        f.write(f"COL_{k} = ${v:02X}\n")
    f.write("LiveCol .byte " + by(LIVE_COL) + "\n")
    f.write("LiveB1  .byte " + by([0] + [(7 << 5) | ((32 - 2 * n) & 31) for n in range(1, 6)]) + "\n")
    f.write(f"HUDPG   = ${HUDPG:02X}\n")

# ---------------------------------------------------------------- palettes (reg, value) pairs
# 7800 colour = hue<<4 | luminance. Hues 4-C only: no yellow, gold or amber.
def pairs(name, items):
    out = [name]
    for reg, val in items:
        out.append(f"        .byte ${reg:02X},${val:02X}")
    out.append("        .byte 0")
    return out


def pal(p, c1, c2, c3):
    return [(0x20 + 4 * p + 1, c1), (0x20 + 4 * p + 2, c2), (0x20 + 4 * p + 3, c3)]


title_p = [(0x20, 0x72)]
for p, (a, b) in enumerate(((0x4E, 0x44), (0x6E, 0x64), (0x8E, 0x84), (0xAE, 0xA4))):
    title_p += pal(p, 0x4A, a, b)
title_p += pal(4, 0x43, 0x53, 0x63) + pal(5, 0x73, 0x83, 0x93) + pal(7, 0xAA, 0x0F, 0x84)
game_p = [(0x20, 0x02)]
game_p += pal(0, 0xAC, 0xAF, 0xA4) + pal(1, 0x7C, 0x7F, 0x74) + pal(2, 0x4A, 0x4F, 0x42) + pal(3, 0x9A, 0x0F, 0x84)
game_p += pal(4, 0x43, 0x53, 0x63) + pal(5, 0x73, 0x83, 0x93) + pal(6, 0xCC, 0xCF, 0xC4) + pal(7, 0xAA, 0x0F, 0x84)
with open("palettes.inc", "w") as f:
    f.write("; SPDX-License-Identifier: AGPL-3.0-or-later\n; Generated by gen_gfx.py. Original colours (hues 4-C only).\n")
    f.write("\n".join(pairs("PalTitle", title_p) + pairs("PalGame", game_p)) + "\n")
    hues = [4, 5, 6, 7, 8, 9, 0xA, 0xB, 0xC, 0xB, 0xA, 9, 8, 7, 6, 5]
    f.write("RainDark   .byte " + by([(h << 4) | 3 for h in hues]) + "\n")
    f.write("RainBright .byte " + by([(h << 4) | 0xA for h in hues]) + "\n")
print("ok", {k: hex(v) for k, v in COL.items()})
