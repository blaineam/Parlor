#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Generates the Prism Chase graphics ROM block, MARIA display-list images, tables and the
# palette code. All lettering and sprite art are original work drawn here, in code.
import struct

T = 0xB0                 # page of image row 0; row r lives at page T - r (MARIA counts offsets down)
BASE = 0x8000
ZONES = 31
DL_BASE = 0x1900         # zone z display list at DL_BASE + 16*z (RAM)
DLL_BASE = 0x1800
FONT = {
 'P': ["####.","#...#","#...#","####.","#....","#....","#...."],
 'R': ["####.","#...#","#...#","####.","#.#..","#..#.","#...#"],
 'I': ["#####","..#..","..#..","..#..","..#..","..#..","#####"],
 'S': [".####","#....","#....",".###.","....#","....#","####."],
 'M': ["#...#","##.##","#.#.#","#.#.#","#...#","#...#","#...#"],
 'C': [".####","#....","#....","#....","#....","#....",".####"],
 'H': ["#...#","#...#","#...#","#####","#...#","#...#","#...#"],
 'A': [".###.","#...#","#...#","#####","#...#","#...#","#...#"],
 'E': ["#####","#....","#....","####.","#....","#....","#####"],
 'F': ["#####","#....","#....","####.","#....","#....","#...."],
 ' ': ["....."] * 7,
}
rom = bytearray(0x4000)   # $8000-$BFFF

def put(page, low, data):
    off = (page - 0x80) * 256 + low
    rom[off:off + len(data)] = bytes(data)

def pack(row):            # 160 pixels of 0-3 -> 40 bytes, 4 px per byte, leftmost pixel in the top bits
    return [(row[i] << 6) | (row[i+1] << 4) | (row[i+2] << 2) | row[i+3] for i in range(0, 160, 4)]

def write_image(rows, low):  # rows: list of 160-px rows; strip A at low, strip B at low+20
    for r, px in enumerate(rows):
        b = pack(px)
        put(T - r, low, b[:20])
        put(T - r, low + 20, b[20:])

def text_image(word, scale, height, shadow, x0=None, gap=None):
    gap = scale if gap is None else gap
    w = len(word) * 5 * scale + (len(word) - 1) * gap
    if x0 is None:
        x0 = (160 - w) // 2
    face = [[0] * 160 for _ in range(height)]
    mask = [[False] * 160 for _ in range(height)]
    cx = x0
    for ch in word:
        g = FONT[ch]
        for gy in range(7):
            for gx in range(5):
                if g[gy][gx] == '#':
                    for dy in range(scale):
                        for dx in range(scale):
                            y = 1 + gy * scale + dy
                            x = cx + gx * scale + dx
                            mask[y][x] = True
        cx += 5 * scale + gap
    img = [[0] * 160 for _ in range(height)]
    if shadow:
        sx, sy = shadow
        for y in range(height):
            for x in range(160):
                if mask[y][x] and y + sy < height and x + sx < 160:
                    img[y + sy][x + sx] = 3
    for y in range(height):
        for x in range(160):
            if mask[y][x]:
                img[y][x] = 1 if (y == 0 or not mask[y - 1][x]) else 2   # shimmering top edge, solid face
    return img

# --- title images
write_image(text_image("PRISM", 4, 32, (3, 2)), 0x00)
write_image(text_image("CHASE", 4, 32, (3, 2)), 0x28)
pf = text_image("PRESS FIRE", 2, 16, None, x0=20, gap=2)
for y in range(16):
    for x in range(160):
        if pf[y][x]:
            pf[y][x] = 2
write_image(pf, 0x50)

# --- solid bar rows (all pixels colour 1) across the whole block at low $78-$9F
for page in range(T - 40, T + 9):
    put(page, 0x78, [0x55] * 40)

# --- 12x24 sprites (a 160A pixel is twice as wide as a line is tall, so 12x24 reads as square-ish)
# colour 1 body, 2 highlight, 3 outline
def sprite(kind):
    rows = []
    for y in range(24):
        row = []
        for x in range(12):
            u, v = (x - 5.5) / 6.0, (y - 11.5) / 12.0
            if kind == 0:   # gem: diamond
                d = abs(u) + abs(v)
                inside, edge = d <= 1.0, d > 0.72
                hi = inside and not edge and u < 0 and v < 0
            else:           # orb: disc
                d = u * u + v * v
                inside, edge = d <= 1.0, d > 0.6
                hi = inside and not edge and (u + 0.35) ** 2 + (v + 0.35) ** 2 < 0.18
            row.append(0 if not inside else 3 if edge else 2 if hi else 1)
        rows.append(row)
    return rows
for kind, low in ((0, 0xA0), (1, 0xA4)):
    for s, row in enumerate(sprite(kind)):
        put(T - s, low, pack(row + [0] * 148)[:3])
open("gfx.bin", "wb").write(rom)

# --- display lists
def hdr(low, pal, nbytes, page, x):
    return [low, (pal << 5) | ((32 - nbytes) & 31), page, x]
def zone_dl(items):
    out = []
    for it in items:
        out += it
    out.append(0)
    return out + [0] * (16 - len(out))
def strip_zone(low, k, pal):
    h = T - 8 * k - 7
    return zone_dl([hdr(low, pal, 20, h, 0), hdr(low + 20, pal, 20, h, 80)])
def bar_zone(pal):
    h = T - 8
    return zone_dl([hdr(0x78, pal, 20, h, 0), hdr(0x8C, pal, 20, h, 80)])
EMPTY = zone_dl([])
DUMMY = hdr(0xF8, 0, 1, 0x90, 0)

title = [EMPTY] * ZONES
title[2], title[3] = bar_zone(4), bar_zone(5)
for k in range(4):
    title[4 + k] = strip_zone(0x00, k, k)
    title[9 + k] = strip_zone(0x28, k, 3 - k)
for k in range(2):
    title[14 + k] = strip_zone(0x50, k, 5)
for z in range(17, 29):
    title[z] = bar_zone(4 + (z % 4))
game = [EMPTY] * ZONES
game[2], game[28] = bar_zone(4), bar_zone(6)
for z in range(3, 28):
    game[z] = zone_dl([DUMMY, DUMMY])
open("dl_title.bin", "wb").write(bytes(sum(title, [])))
open("dl_game.bin", "wb").write(bytes(sum(game, [])))
dll = []
for z in range(ZONES):
    a = DL_BASE + 16 * z
    dll += [0x07, a >> 8, a & 255]
open("dll.bin", "wb").write(bytes(dll))
blink_on = [strip_zone(0x50, k, 5)[1] for k in range(2)]

with open("tables.inc", "w") as f:
    f.write("; SPDX-License-Identifier: AGPL-3.0-or-later\n; Generated by gen_gfx.py. Original art.\n")
    f.write("ZL      .byte " + ",".join(f"${(DL_BASE + 16 * z) & 255:02X}" for z in range(ZONES)) + "\n")
    f.write("ZH      .byte " + ",".join(f"${(DL_BASE + 16 * z) >> 8:02X}" for z in range(ZONES)) + "\n")
    f.write("DummyHdr .byte " + ",".join(f"${b:02X}" for b in DUMMY) + "\n")
    f.write(f"BlinkOn .byte ${blink_on[0]:02X},${blink_on[1]:02X}\n")
    f.write(f"T_PAGE  = ${T:02X}\n")

# --- palettes (7800 colour = hue<<4 | luminance; hues 4-C only: no yellow, gold or amber)
def pal_code(name, bg, pals):
    out = [f"{name}"]
    out += [f"        lda #${bg:02X}", "        sta $20"]
    for p, cols in enumerate(pals):
        for i, c in enumerate(cols):
            out += [f"        lda #${c:02X}", f"        sta ${0x21 + 4 * p + i:02X}"]
    out += ["        rts", ""]
    return out
title_pals = [(0x4A, 0x4C, 0x42), (0x5A, 0x5C, 0x52), (0x7A, 0x7C, 0x72), (0x9A, 0x9C, 0x92),
              (0x8A, 0x8C, 0x82), (0xAA, 0x0E, 0xA2), (0x6A, 0x6C, 0x62), (0xBA, 0xBC, 0xB2)]
game_pals = [(0x4A, 0x4F, 0x43), (0xAA, 0xAF, 0xA3), (0x0E, 0x0F, 0x04), (0x0E, 0x0F, 0x04),
             (0x8A, 0x8C, 0x82), (0xAA, 0xAC, 0xA2), (0x6A, 0x6C, 0x62), (0xBA, 0xBC, 0xB2)]
with open("palettes.inc", "w") as f:
    f.write("; SPDX-License-Identifier: AGPL-3.0-or-later\n; Generated by gen_gfx.py. Original colours.\n")
    f.write("\n".join(pal_code("SetTitlePal", 0x72, title_pals) + pal_code("SetGamePal", 0x70, game_pals)))
print("ok")
