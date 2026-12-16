# SPDX-License-Identifier: AGPL-3.0-or-later
# Generates data/*.bin and data/layout.inc for Gem Grotto (Sega Master System).
# Everything is original to the Parlor project and procedurally generated: font (the 5x7 face from ../art/orbart.py),
# six cut-gem shapes, bricks, burst, big title letters, palette and the minor-key music loop.
# usage: python3 -I gen_data.py
import importlib.util, math, os
here = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("orbart", os.path.join(here, "..", "art", "orbart.py"))
A = importlib.util.module_from_spec(spec); spec.loader.exec_module(A)
FONT = A.FONT
EXTRA = {
 '>': "#..../.#.../..#../...#./..#../.#.../#....",
 '!': "..#../..#../..#../..#../..#../...../..#..",
 '/': "....#/....#/...#./..#../.#.../#..../#....",
 ':': "...../..#../...../...../...../..#../.....",
 '+': "...../..#../..#../#####/..#../..#../.....",
}
for k, v in EXTRA.items():
    FONT[k] = [[1 if c == '#' else 0 for c in row] for row in v.split('/')]

def tile4(t):  # SMS 4bpp: per row 4 bytes, bitplane 0..3, bit 7 = leftmost pixel
    out = bytearray()
    for y in range(8):
        for p in range(4):
            b = 0
            for x in range(8):
                b = (b << 1) | ((t[y * 8 + x] >> p) & 1)
            out.append(b)
    return bytes(out)

def sms(r, g, b):  # 00BBGGRR, 2 bits per channel
    return r | (g << 2) | (b << 4)

# ---- palette (both background palettes share indices 0-4, 14, 15; gem slots differ) ----
IDX_BG, IDX_WHITE, IDX_TEXT, IDX_WALL, IDX_OUT, IDX_MORTAR, IDX_CELL = 0, 1, 2, 3, 4, 14, 15
COMMON = {0: (0, 0, 1), 1: (3, 3, 3), 2: (1, 3, 3), 3: (1, 1, 2), 4: (0, 0, 0), 14: (0, 1, 2), 15: (0, 0, 0)}
GEMCOL = [  # (dark, mid, light) per slot; palette 0 holds types 1-3, palette 1 holds types 4-6. Cool and jewel colours only.
    ((2, 0, 0), (3, 0, 1), (3, 2, 2)),   # ruby
    ((0, 1, 0), (0, 2, 1), (1, 3, 2)),   # emerald
    ((0, 0, 2), (0, 1, 3), (1, 2, 3)),   # sapphire
    ((1, 0, 2), (2, 1, 3), (2, 2, 3)),   # amethyst
    ((0, 1, 1), (0, 2, 2), (1, 3, 3)),   # aqua
    ((2, 0, 2), (3, 1, 3), (3, 2, 3)),   # rose
]
def palette(half):
    p = [(0, 0, 0)] * 16
    for i, c in COMMON.items():
        p[i] = c
    for s in range(3):
        for sh in range(3):
            p[5 + 3 * s + sh] = GEMCOL[half * 3 + s][sh]
    return p
pal = palette(0) + palette(1)
open(os.path.join(here, "data/pal.bin"), "wb").write(bytes(sms(*c) for c in pal))

# ---- tiles ----
tiles = [tuple([0] * 64)]  # tile 0 blank

def blank(): return [0] * 64
def cut16(img):  # 16x16 rows -> 4 tiles TL, TR, BL, BR
    out = []
    for oy in (0, 8):
        for ox in (0, 8):
            out.append(tuple(img[oy + y][ox + x] for y in range(8) for x in range(8)))
    return out

# wall: staggered bricks
wall = blank()
for y in range(8):
    for x in range(8):
        off = 0 if y < 4 else 4
        c = IDX_WALL
        if y % 4 == 3: c = IDX_MORTAR
        elif (x + off) % 8 == 7: c = IDX_MORTAR
        elif y % 4 == 0: c = IDX_TEXT
        wall[y * 8 + x] = c
tiles.append(tuple(wall))  # 1

# empty cell (tiles 2..5): black with a faint dotted grid line on the top and left edges of each 16x16 cell
cell = [[IDX_CELL] * 16 for _ in range(16)]
for i in range(16):
    cell[0][i] = IDX_MORTAR if i % 2 == 0 else IDX_CELL
    cell[i][0] = IDX_MORTAR if i % 2 == 0 else IDX_CELL
tiles += cut16(cell)

# burst (tiles 6..9): white four-point star for clearing gems
def star_mask(th):
    m = [[0] * 16 for _ in range(16)]
    for y in range(16):
        for x in range(16):
            if math.sqrt(abs(x - 7.5)) + math.sqrt(abs(y - 7.5)) <= th:
                m[y][x] = 1
    return m
def edge_of(m, x, y):
    return any(not (0 <= x + dx < 16 and 0 <= y + dy < 16 and m[y + dy][x + dx])
               for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)))
bm = star_mask(3.9)
burst = [[IDX_CELL] * 16 for _ in range(16)]
for y in range(16):
    for x in range(16):
        if bm[y][x]:
            burst[y][x] = IDX_TEXT if edge_of(bm, x, y) else IDX_WHITE
tiles += cut16(burst)
while len(tiles) < 16: tiles.append(tuple([0] * 64))

# font: ASCII 32..90 -> tile 16 + (ascii - 32) = ascii - 16; white glyph with a black drop shadow
for code in range(32, 91):
    t = blank()
    g = FONT.get(chr(code))
    if g:
        for y in range(7):
            for x in range(5):
                if g[y][x]:
                    t[(y + 1) * 8 + (x + 2)] = IDX_OUT
        for y in range(7):
            for x in range(5):
                if g[y][x]:
                    t[y * 8 + (x + 1)] = IDX_WHITE
    tiles.append(tuple(t))
assert len(tiles) == 16 + 59
T_GEM = len(tiles)

# gems: six sets of 4 tiles (type 1..6), each its own cut; types 4-6 use palette 1 (set by the cell table)
def gmask(shape):
    m = [[0] * 16 for _ in range(16)]
    for y in range(16):
        for x in range(16):
            dx, dy = x - 7.5, y - 7.5
            adx, ady = abs(dx), abs(dy)
            if shape == 0: v = adx + ady <= 8.0                                     # diamond
            elif shape == 1: v = dx * dx + dy * dy <= 7.7 ** 2                        # round
            elif shape == 2: v = max(adx, ady) <= 7.6 and adx + ady <= 11.0          # cut square
            elif shape == 3: v = 1 <= y <= 14 and adx <= 7.9 * (1 - (y - 1) / 15.0) + 0.5  # pointing down
            elif shape == 4: v = ady <= 6.6 and adx + ady * 0.55 <= 7.9              # hexagon
            else: v = math.sqrt(adx) + math.sqrt(ady) <= 3.4                          # star
            m[y][x] = 1 if v else 0
    return m
SHAPES = [0, 3, 2, 4, 1, 5]  # type 1..6: ruby diamond, emerald triangle, sapphire square, amethyst hexagon, aqua round, rose star
def gem_img(shape, slot):
    m = gmask(shape)
    dark, mid, light = 5 + 3 * slot, 6 + 3 * slot, 7 + 3 * slot
    im = [[IDX_CELL] * 16 for _ in range(16)]
    inner = []
    for y in range(16):
        for x in range(16):
            if not m[y][x]: continue
            if edge_of(m, x, y):
                im[y][x] = IDX_OUT
                continue
            t = ((x - 7.5) + (y - 7.5)) / 15.0
            c = light if t < -0.22 else (mid if t < 0.12 else dark)
            if (x + y) % 8 == 0 and c != light: c = dark if c == mid else mid  # facet line
            im[y][x] = c
            inner.append((x, y))
    inner.sort(key=lambda p: (p[0] + p[1], p[1]))
    hx, hy = inner[2]
    for dx, dy in ((0, 0), (1, 0), (0, 1)):
        if m[hy + dy][hx + dx] and im[hy + dy][hx + dx] != IDX_OUT:
            im[hy + dy][hx + dx] = IDX_WHITE
    return im
for t in range(6):
    tiles += cut16(gem_img(SHAPES[t], t % 3))
T_BIG = len(tiles)

# big title letters 16x16 (G E M R O T)
for ch in "GEMROT":
    im = [[0] * 16 for _ in range(16)]
    g = FONT[ch]
    for y in range(7):
        for x in range(5):
            if g[y][x]:
                for dy in range(2):
                    for dx in range(2):
                        im[1 + y * 2 + dy + 1][2 + x * 2 + dx + 1] = IDX_OUT
    for y in range(7):
        for x in range(5):
            if g[y][x]:
                for dy in range(2):
                    for dx in range(2):
                        im[1 + y * 2 + dy][2 + x * 2 + dx] = IDX_WHITE if y < 4 else IDX_TEXT
    tiles += cut16(im)
assert len(tiles) < 256
open(os.path.join(here, "data/tiles.bin"), "wb").write(b"".join(tile4(t) for t in tiles))

open(os.path.join(here, "data/layout.inc"), "w").write(
f"""; generated by gen_data.py
.define T_WALL 1
.define T_EMPTY 2
.define T_BURST 6
.define T_GEM {T_GEM}
.define T_BIG {T_BIG}
""")

# ---- music: A natural minor chimes over an eight-chord turn, 128 steps of 8 frames (about 17 s) ----
def period(m):
    f = 440.0 * 2 ** ((m - 69) / 12.0)
    p = int(round(3579545 / (32 * f)))
    assert 1 <= p <= 1023, (m, p)
    return p
CH = [  # (bass root, chord tones for the chime)
    (45, [57, 60, 64, 69]),   # Am
    (53, [65, 69, 72, 77]),   # F
    (48, [60, 64, 67, 72]),   # C
    (55, [62, 67, 71, 74]),   # G
    (45, [57, 60, 64, 69]),   # Am
    (50, [62, 65, 69, 74]),   # Dm
    (52, [64, 68, 71, 76]),   # E (raised third: the cave's one bright note)
    (45, [57, 60, 64, 69]),   # Am
]
PAT_A = {0: 3, 2: 2, 4: 1, 6: 0, 8: 1, 10: 2, 12: 3, 14: 2}
PAT_B = {0: 3, 3: 2, 6: 3, 8: 1, 11: 2, 14: 3}
blob = bytearray()
for bar, (root, tones) in enumerate(CH):
    pat = PAT_A if bar < 4 else PAT_B
    for s in range(16):
        mel = period(tones[pat[s]]) if s in pat else 0
        bas = period(root + (7 if s == 8 else 0)) if s in (0, 4, 8, 12) else 0
        blob += bytes((mel & 255, mel >> 8, bas & 255, bas >> 8))
assert len(blob) == 512
open(os.path.join(here, "data/music.bin"), "wb").write(bytes(blob))
print("tiles", len(tiles), "music bytes", len(blob))

if os.environ.get("GG_PREVIEW"):
    for t in range(6):
        for row in gem_img(SHAPES[t], t % 3):
            print("".join(" .,;:#@%&*+=-_~^"[c] for c in row))
        print()
