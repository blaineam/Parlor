# SPDX-License-Identifier: AGPL-3.0-or-later
# Generates data/* for Meteor Parade (PC Engine / TurboGrafx-16): tiles, sprite patterns, palettes, screen maps, note and
# music tables. Everything is original to the Parlor project and procedurally generated. No yellow, gold or amber.
# usage: python3 -I gen_data.py
import importlib.util, math, os, struct

here = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("orbart", os.path.join(here, "..", "art", "orbart.py"))
A = importlib.util.module_from_spec(spec); spec.loader.exec_module(A)
DATA = os.path.join(here, "data")
os.makedirs(DATA, exist_ok=True)

def w(name, data):
    mode = "w" if isinstance(data, str) else "wb"
    with open(os.path.join(DATA, name), mode) as f:
        f.write(data)

# ------------------------------------------------------------------------------------------------ palettes
def grb9(c):
    r, g, b = (v >> 5 for v in c)
    return (g << 6) | (r << 3) | b

def pal_words(cols):
    cols = list(cols) + [(0, 0, 0)] * (16 - len(cols))
    return b"".join(struct.pack("<H", grb9(c)) for c in cols[:16])

BG0 = A.PARADE_BG                                   # title gradient 1-4, pale 5, stars 6-8, shadow/bar 9-12
def text_pal(g):                                    # four gradient shades top to bottom, then a dark shadow at index 5
    return [(0, 0, 0)] + g + [(14, 6, 36)]
BGPALS = [
    BG0,
    text_pal([(240, 252, 255), (170, 235, 255), (90, 205, 255), (50, 150, 230)]),     # 1 ice cyan
    text_pal([(255, 235, 250), (255, 170, 225), (235, 110, 215), (170, 60, 190)]),    # 2 pink
    text_pal([(245, 240, 255), (205, 190, 255), (160, 140, 250), (110, 90, 220)]),    # 3 lavender
    text_pal([(255, 235, 235), (255, 160, 170), (240, 90, 120), (190, 40, 80)]),      # 4 warning red-pink
    text_pal([(245, 240, 255), (205, 190, 255), (160, 140, 250), (110, 90, 220)]),    # 5 blink text (rewritten at run time)
]
BLINK_ON = [(255, 255, 255), (200, 245, 255), (120, 225, 255), (70, 180, 240)]
BLINK_OFF = [(120, 100, 190), (95, 80, 160), (75, 60, 130), (55, 45, 105)]

def ramp5(r4, accent=(255, 255, 255)):
    return [(0, 0, 0)] + r4 + [accent]
SPPALS = [
    ramp5([(10, 40, 90), (20, 120, 200), (80, 210, 255), (235, 250, 255)]),            # 0 player 1 cyan
    ramp5([(100, 10, 80), (210, 40, 160), (255, 110, 210), (255, 230, 245)]),          # 1 player 2 magenta
    ramp5([(30, 20, 70), (70, 50, 130), (120, 100, 190), (190, 175, 235)], (255, 245, 255)),   # 2 large rock, violet
    ramp5([(10, 50, 70), (20, 100, 125), (60, 170, 185), (150, 230, 230)], (240, 255, 255)),   # 3 medium rock, teal
    ramp5([(60, 20, 90), (130, 50, 160), (200, 100, 220), (250, 190, 250)], (255, 245, 255)),  # 4 small rock, orchid
    ramp5([(50, 10, 60), (120, 25, 90), (190, 60, 150), (250, 150, 220)], (255, 120, 190)),    # 5 boss rock, hot cracks
    ramp5([(150, 150, 210), (190, 190, 235), (225, 225, 250), (255, 255, 255)], (255, 255, 255)),  # 6 boss hit flash
    ramp5([(90, 30, 130), (200, 50, 170), (255, 120, 225), (205, 235, 255)], (255, 255, 255)),     # 7 explosion
    ramp5([(10, 70, 40), (30, 170, 90), (110, 240, 150), (230, 255, 240)]),            # 8 power-up P (green)
    ramp5([(10, 50, 100), (30, 100, 200), (110, 170, 255), (230, 245, 255)]),          # 9 power-up S and the ring (blue)
    ramp5([(80, 20, 120), (150, 60, 220), (200, 130, 255), (245, 225, 255)]),          # 10 power-up B (violet)
]

# ------------------------------------------------------------------------------------------------ tiles
FONT = dict(A.FONT)
EXTRA = {
    '!': "..#../..#../..#../..#../..#../...../..#..", ':': "...../..#../..#../...../..#../..#../.....",
    '?': ".###./#...#/....#/...#./..#../...../..#..", '/': "....#/....#/...#./..#../.#.../#..../#....",
    ',': "...../...../...../...../.##../..#../.#...", '+': "...../..#../..#../#####/..#../..#../.....",
    '*': "...../#.#.#/.###./#####/.###./#.#.#/.....", "'": "..#../..#../.#.../...../...../...../.....",
    '=': "...../...../#####/...../#####/...../.....",
}
for k, v in EXTRA.items():
    FONT[k] = [[1 if c == '#' else 0 for c in row] for row in v.split('/')]

def glyph_tile(ch):
    t = [0] * 64
    g = FONT.get(ch)
    if g:
        for r in range(7):
            for c in range(5):
                if g[r][c] and t[(r + 1) * 8 + c + 2] == 0:
                    t[(r + 1) * 8 + c + 2] = 5                       # drop shadow
        for r in range(7):
            for c in range(5):
                if g[r][c]:
                    t[r * 8 + c + 1] = 1 + min(3, r * 4 // 7)
    return tuple(t)

tiles = [glyph_tile(chr(a)) for a in range(32, 96)]        # tile n = ascii - 32
assert len(tiles) == 64
stars = []
for (x, y, c) in [(1, 2, 6), (5, 6, 6), (2, 5, 7), (6, 1, 7), (3, 3, 8), (4, 6, 8)]:
    t = [0] * 64; t[y * 8 + x] = c; stars.append(tuple(t))
for arm, mid in ((7, 8), (6, 7)):
    t = [0] * 64
    for dx, dy in ((0, 0), (1, 0), (-1, 0), (0, 1), (0, -1)):
        t[(3 + dy) * 8 + 3 + dx] = mid if (dx, dy) == (0, 0) else arm
    stars.append(tuple(t))
# order: 0,1 dim | 2,3 mid | 4,5 bright | 6 plus bright | 7 plus mid
STAR_BASE = len(tiles)
tiles += stars

def icon(rows):
    t = [0] * 64
    for y, row in enumerate(rows):
        for x, ch in enumerate(row):
            if ch != '.':
                t[y * 8 + x] = int(ch)
    return tuple(t)
T_LIFE = len(tiles)
tiles.append(icon(["........", "..1.....", ".212....", "13332...", "13332...", ".212....", "..1.....", "........"]))
T_NOVA = len(tiles)
tiles.append(icon(["...1....", ".1.2.1..", "..323...", "12343421", "..323...", ".1.2.1..", "...1....", "........"]))
T_SHIELD = len(tiles)
tiles.append(icon([".33333..", "3.....3.", "3.....3.", "3.....3.", "3.....3.", ".3...3..", "..333...", "........"]))
T_BARF = len(tiles)
tiles.append(icon(["........", "11111111", "33333333", "33333333", "33333333", "33333333", "44444444", "........"]))
T_BARE = len(tiles)
tiles.append(icon(["........", "55555555", "55555555", "55555555", "55555555", "55555555", "55555555", "........"]))
T_DIV = len(tiles)
tiles.append(tuple([10] * 8 + [11] * 8 + [9] * 8 + [0] * 40))
while len(tiles) < 80:
    tiles.append(tuple([0] * 64))
assert len(tiles) == 80

def tile_bytes(t):
    out = bytearray()
    for pair in (0, 2):
        for y in range(8):
            for p in (pair, pair + 1):
                b = 0
                for x in range(8):
                    b = (b << 1) | ((t[y * 8 + x] >> p) & 1)
                out.append(b)
    return bytes(out)

# ------------------------------------------------------------------------------------------------ banners
def banner(lines, scale, w=256, gap=6, shadow=3):
    h = sum(7 * scale + shadow for _ in lines) + gap * (len(lines) - 1)
    h = (h + 7) // 8 * 8
    im = A.Image(w, h)
    y = 0
    for s in lines:
        tx = (w - A.text_width(s, scale)) // 2
        im.text(tx + shadow, y + shadow, s, scale, lambda r: 9)
        im.text(tx, y, s, scale, lambda r: 1 + min(3, r * 4 // 7))
        y += 7 * scale + shadow + gap
    return im

def add_banner(im, tiles, index):
    out = []
    for ty in range(im.h // 8):
        row = []
        for tx in range(im.w // 8):
            t = tuple(im.px[ty * 8 + y][tx * 8 + x] for y in range(8) for x in range(8))
            if not any(t):
                row.append(0)
                continue
            if t not in index:
                index[t] = len(tiles); tiles.append(t)
            row.append(index[t])
        out.append(row)
    return out

index = {}
title_rows = add_banner(banner(["METEOR", "PARADE"], 6, gap=8, shadow=4), tiles, index)
over_rows = add_banner(banner(["GAME OVER"], 4, gap=0, shadow=3), tiles, index)

# ------------------------------------------------------------------------------------------------ screen maps
class Lcg:
    def __init__(self, s): self.s = s
    def next(self):
        self.s = (self.s * 1103515245 + 12345) & 0x7FFFFFFF
        return self.s >> 8

def star_cell(rng, band):
    v = rng.next() % 100
    pick = rng.next()
    if band == 0:
        return STAR_BASE + (pick % 2) if v < 7 else None
    if band == 1:
        if v < 11: return STAR_BASE + 2 + (pick % 2)
        return STAR_BASE + 7 if v < 12 else None
    if v < 15: return STAR_BASE + 4 + (pick % 2)
    return STAR_BASE + 6 if v < 17 else None

def new_map():
    return [[0] * 32 for _ in range(32)]

def scatter(m, rows, band, seed, skip=lambda r, c: False):
    rng = Lcg(seed)
    for r in rows:
        for c in range(32):
            s = star_cell(rng, band)
            if s is not None and m[r][c] == 0 and not skip(r, c):
                m[r][c] = s

def map_bytes(m):
    return b"".join(struct.pack("<H", 0x100 + v) for row in m for v in row)

play = new_map()
for c in range(32):
    play[4][c] = T_DIV
scatter(play, range(5, 13), 0, 11)
scatter(play, range(13, 21), 1, 22)
scatter(play, range(21, 30), 2, 33)

title = new_map()
for i, row in enumerate(title_rows):
    for c, v in enumerate(row):
        title[1 + i][c] = v
ban_rows = len(title_rows)
scatter(title, range(0, 24), 0, 44, skip=lambda r, c: r < 3 + ban_rows)
scatter(title, range(24, 28), 1, 55)
scatter(title, range(28, 30), 2, 66)

over = new_map()
for i, row in enumerate(over_rows):
    for c, v in enumerate(row):
        over[4 + i][c] = v
scatter(over, range(0, 24), 0, 77, skip=lambda r, c: 3 <= r < 4 + len(over_rows) + 1)
scatter(over, range(24, 28), 1, 88)
scatter(over, range(28, 30), 2, 99)

maps = map_bytes(play) + map_bytes(title) + map_bytes(over)
assert len(maps) == 3 * 2048
w("maps.bin", maps)

# ------------------------------------------------------------------------------------------------ sprites
class Canvas:
    def __init__(self, w, h):
        self.w, self.h = w, h
        self.px = [[0] * w for _ in range(h)]
    def put(self, x, y, c):
        if 0 <= x < self.w and 0 <= y < self.h:
            self.px[y][x] = c

def pattern16(cv, x0=0, y0=0):                      # 64 words: 4 planes x 16 rows, bit 15 = left pixel
    out = bytearray()
    for p in range(4):
        for y in range(16):
            word = 0
            for x in range(16):
                v = cv.px[y0 + y][x0 + x] if (y0 + y) < cv.h and (x0 + x) < cv.w else 0
                word = (word << 1) | ((v >> p) & 1)
            out += struct.pack("<H", word)
    return bytes(out)

def outline(cv, edge=1):
    src = [row[:] for row in cv.px]
    for y in range(cv.h):
        for x in range(cv.w):
            if src[y][x]:
                for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                    nx, ny = x + dx, y + dy
                    if not (0 <= nx < cv.w and 0 <= ny < cv.h) or not src[ny][nx]:
                        cv.px[y][x] = edge
                        break

def inpoly(px, py, poly):
    inside = False
    n = len(poly)
    for i in range(n):
        x1, y1 = poly[i]; x2, y2 = poly[(i + 1) % n]
        if (y1 > py) != (y2 > py) and px < (x2 - x1) * (py - y1) / (y2 - y1) + x1:
            inside = not inside
    return inside

def ship(flame):
    cv = Canvas(16, 16)
    body = [(15.6, 8.0), (12, 6.0), (6, 5.2), (3.2, 5.8), (2.6, 8.0), (3.2, 10.2), (6, 10.8), (12, 10.0)]
    wing_u = [(10, 6.2), (5.5, 0.6), (3.4, 0.6), (4.6, 6.4)]
    wing_d = [(x, 16 - y) for x, y in wing_u]
    for y in range(16):
        for x in range(16):
            fx, fy = x + 0.5, y + 0.5
            if inpoly(fx, fy, body) or inpoly(fx, fy, wing_u) or inpoly(fx, fy, wing_d):
                lit = 4 if fy < 5.0 else 3 if fy < 8.0 else 2
                if fx > 12.5:
                    lit = max(lit, 3)
                cv.put(x, y, lit)
    for x in range(8, 13):                                  # cockpit glass
        for y in range(6, 10):
            if ((x - 10.0) / 2.6) ** 2 + ((y - 7.5) / 1.5) ** 2 <= 1.0:
                cv.put(x, y, 5 if y < 8 else 4)
    outline(cv)
    for x in range(1, 3):                                   # engine glow, two frames
        cv.put(x, 7, 5 if x == 2 else 4); cv.put(x, 8, 5 if x == 2 else 4)
    if flame:
        cv.put(0, 7, 4); cv.put(0, 8, 4); cv.put(1, 6, 3); cv.put(1, 9, 3)
    return cv

def bullet():
    cv = Canvas(16, 16)
    for x in range(3, 14):
        for y in range(6, 10):
            if y in (7, 8):
                cv.put(x, y, 5 if 4 <= x <= 12 else 4)
            elif 4 <= x <= 12:
                cv.put(x, y, 3)
    cv.put(2, 7, 2); cv.put(2, 8, 2); cv.put(14, 7, 4); cv.put(14, 8, 4)
    return cv

def explosion(f):
    cv = Canvas(16, 16)
    rng = Lcg(100 + f)
    for y in range(16):
        for x in range(16):
            d = math.hypot(x - 7.5, y - 7.5)
            if f == 0:
                if d <= 3.2: cv.put(x, y, 5 if d < 2 else 4)
            elif f == 1:
                if d <= 5.6: cv.put(x, y, 5 if d < 2.5 else 4 if d < 4 else 3)
            elif f == 2:
                if 3.0 <= d <= 7.2: cv.put(x, y, 4 if d < 5 else 3 if d < 6.3 else 2)
            else:
                if 5.2 <= d <= 7.8 and rng.next() % 3 == 0: cv.put(x, y, 2 if d < 6.8 else 1)
    n = [0, 4, 8, 10][f]
    for i in range(n):
        a = i * 2 * math.pi / n + f
        rr = 4 + f * 1.6
        cv.put(int(7.5 + math.cos(a) * rr), int(7.5 + math.sin(a) * rr), 4 if f < 3 else 2)
    return cv

def capsule(letter):
    cv = Canvas(16, 16)
    for y in range(16):
        for x in range(16):
            dx, dy = (x - 7.5) / 7.4, (y - 7.5) / 7.4
            d2 = dx * dx + dy * dy
            if d2 <= 1.0:
                b = -dx * 0.5 - dy * 0.6 + math.sqrt(1 - d2) * 0.6
                cv.put(x, y, 1 if d2 > 0.8 else 4 if b > 0.85 else 3 if b > 0.5 else 2)
    g = FONT[letter]
    for r in range(7):
        for c in range(5):
            if g[r][c]:
                cv.put(5 + c, 4 + r, 5)
    return cv

def ring():
    cv = Canvas(16, 16)
    for y in range(16):
        for x in range(16):
            d = math.hypot(x - 7.5, y - 7.5)
            if 6.4 <= d <= 7.9:
                cv.put(x, y, 4 if (x + y) % 5 == 0 else 3 if d > 7.0 else 2)
    return cv

def hashn(a, b, s):
    v = (a * 73856093) ^ (b * 19349663) ^ (s * 83492791)
    v = ((v ^ (v >> 13)) * 1274126177) & 0xFFFFFFFF
    return ((v ^ (v >> 16)) & 0xFFFF) / 65535.0

def rock(size, seed, phi_deg, craters, big_noise=1.0):
    """size x size rock. Silhouette, craters and speckle live in the rock's own (rotating) frame; the light is fixed."""
    cv = Canvas(size, size)
    rng = Lcg(seed)
    harm = [(k, (rng.next() % 1000) / 1000.0 * 6.283, 0.10 / (k - 1) ** 0.8 * big_noise) for k in (2, 3, 4, 5, 7)]
    cr = [((rng.next() % 1000) / 1000.0 * 6.0 - 3.0, (rng.next() % 1000) / 1000.0 * 6.0 - 3.0, 0.16 + (rng.next() % 100) / 700.0)
          for _ in range(craters)]
    phi = math.radians(phi_deg)
    R = size / 2.0 - 1.0
    cx = size / 2.0
    cph, sph = math.cos(phi), math.sin(phi)
    L = (-0.5, -0.6, 0.62)
    for y in range(size):
        for x in range(size):
            u, v = x + 0.5 - cx, y + 0.5 - cx
            ur, vr = u * cph + v * sph, -u * sph + v * cph       # into the rock frame
            th = math.atan2(vr, ur)
            rr = R * (1 + sum(a * math.sin(k * th + p) for k, p, a in harm)) * 0.93
            d = math.hypot(u, v)
            if d > rr:
                continue
            q = d / rr
            nz = math.sqrt(max(0.0, 1 - q * q))
            b = (u / rr) * L[0] + (v / rr) * L[1] + nz * L[2]
            for (kx, ky, kr) in cr:
                ex, ey = (ur / R - kx * 0.28), (vr / R - ky * 0.28)
                dd = math.hypot(ex, ey)
                if dd < kr:
                    b -= 0.42 * (1 - dd / kr) if (ex * L[0] + ey * L[1]) < 0 else -0.28 * (1 - dd / kr)
                elif dd < kr * 1.22:
                    b += 0.16 if (ex * L[0] + ey * L[1]) > 0 else -0.12
            b += (hashn(int(ur * 1.7 + 50), int(vr * 1.7 + 50), seed) - 0.5) * 0.22
            c = 1 if b < 0.16 else 2 if b < 0.45 else 3 if b < 0.75 else 4
            if q > 0.86:
                c = 1
            cv.put(x, y, c)
    return cv

def boss_rock():
    size = 64
    cv = rock(size, 777, 0, 9, 0.9)
    cx = 32.0
    rng = Lcg(4242)
    for k in range(7):                                       # glowing cracks, random walks out of the core
        a = k * 0.9 + 0.3
        x, y = cx + math.cos(a) * 9, cx + math.sin(a) * 9
        for s in range(14):
            a += ((rng.next() % 100) - 50) / 160.0
            x += math.cos(a) * 1.8; y += math.sin(a) * 1.8
            if 0 <= int(y) < size and 0 <= int(x) < size and cv.px[int(y)][int(x)]:
                cv.put(int(x), int(y), 5)
    for y in range(size):                                    # core eye
        for x in range(size):
            d = math.hypot(x + 0.5 - cx, y + 0.5 - cx)
            if d <= 7.2:
                cv.put(x, y, 1 if d > 6.2 else 5 if d > 4.6 else 3 if d > 2.6 else 4)
    return cv

def sprite_bank():
    pats = {}                                                # pattern number -> 128 bytes
    def put(p, cv, x0=0, y0=0): pats[p] = pattern16(cv, x0, y0)
    put(0, ship(0)); put(1, ship(1)); put(2, bullet())
    for f in range(4): put(4 + f, explosion(f))
    for i, ch in enumerate("PSB"): put(8 + i, capsule(ch))
    put(11, ring())
    for f in range(8):
        put(20 + f, rock(16, 52, f * 45 + 17, 2, 0.8))       # medium, fills the 16x16 pattern
        sm = rock(11, 31, f * 45, 1, 0.6)                    # small, 11 px inside its pattern
        cv = Canvas(16, 16)
        for y in range(11):
            for x in range(11):
                cv.put(x + 2, y + 3, sm.px[y][x])
        put(12 + f, cv)
    for f in range(8):                                       # large: 32x32 = four patterns in row-major order
        lg = rock(32, 90, f * 45, 4, 1.0)
        base = 32 + f * 4
        put(base, lg, 0, 0); put(base + 1, lg, 16, 0); put(base + 2, lg, 0, 16); put(base + 3, lg, 16, 16)
    bs = boss_rock()
    for q, (bx, by) in enumerate(((0, 0), (32, 0), (0, 32), (32, 32))):
        base = 64 + q * 4
        put(base, bs, bx, by); put(base + 1, bs, bx + 16, by); put(base + 2, bs, bx, by + 16); put(base + 3, bs, bx + 16, by + 16)
    n = max(pats) + 1
    return b"".join(pats.get(p, bytes(128)) for p in range(n))

sprites = sprite_bank()

# ------------------------------------------------------------------------------------------------ bank layout
BANK = 8192
bg = b"".join(tile_bytes(t) for t in tiles)
assert len(tiles) <= 760, len(tiles)
palette = b"".join(pal_words(p) for p in BGPALS) + bytes(32 * (16 - len(BGPALS))) \
    + b"".join(pal_words(p) for p in SPPALS) + bytes(32 * (16 - len(SPPALS)))
blink = pal_words([(0, 0, 0)] + BLINK_ON)[2:10] + pal_words([(0, 0, 0)] + BLINK_OFF)[2:10]
assert len(palette) == 1024
def chunk_files(prefix, blob):
    names = []
    for i in range(0, len(blob), BANK):
        part = blob[i:i + BANK]
        part += bytes(BANK - len(part))
        name = "%s%d.bin" % (prefix, i // BANK)
        w(name, part); names.append(name)
    return names
bgc = chunk_files("bgtiles", bg)
spc = chunk_files("sprites", sprites)
w("palette.bin", palette)
w("blink.bin", blink)
first_gfx_bank = 5
lines = []
bank = first_gfx_bank
for name in bgc + spc:
    lines.append('.bank %d slot 6\n.org 0\nChunk%d:\n.incbin "data/%s"\n' % (bank, bank - first_gfx_bank, name))
    bank += 1
lines.append('.bank %d slot 6\n.org 0\nPaletteData:\n.incbin "data/palette.bin"\n' % bank)
pal_bank = bank
inc = "; generated by gen_data.py. Do not edit.\n" + "\n".join(lines)
w("gfx.inc", inc)
inc = "; generated by gen_data.py. Do not edit.\n"
inc += ".define GFX_FIRST_BANK %d\n.define BG_CHUNKS %d\n.define SPR_CHUNKS %d\n.define PAL_BANK %d\n" % (first_gfx_bank, len(bgc), len(spc), pal_bank)
inc += ".define T_LIFE %d\n.define T_NOVA %d\n.define T_SHIELD %d\n.define T_BARF %d\n.define T_BARE %d\n" % (T_LIFE, T_NOVA, T_SHIELD, T_BARF, T_BARE)
w("layout.inc", inc)

# ------------------------------------------------------------------------------------------------ audio tables
def midi(name):
    names = {'C': 0, 'D': 2, 'E': 4, 'F': 5, 'G': 7, 'A': 9, 'B': 11}
    n = names[name[0]]; i = 1
    if name[i] == '#': n += 1; i += 1
    return 12 * (int(name[i:]) + 1) + n

LOW = 28                                                      # E1 is note index 1
def nidx(name):
    return midi(name) - LOW + 1

freqs = []
for i in range(1, 64):
    f = 440.0 * 2 ** ((LOW + i - 1 - 69) / 12.0)
    freqs.append(min(4095, round(3579545 / (32 * f))))
note_lo = [0] + [f & 0xFF for f in freqs]
note_hi = [0] + [f >> 8 for f in freqs]

def seq(text):
    out = []
    for tok in text.split():
        n, d = tok.split(':')
        out.append((0 if n == '-' else nidx(n), int(d)))
    return out

mel_a = seq("E5:2 G5:2 B5:4 A5:2 G5:2 E5:4  B4:2 E5:2 G5:4 F#5:2 E5:2 D5:4  C5:2 E5:2 G5:4 E5:2 C5:2 E5:4  D5:2 F#5:2 A5:4 F#5:2 D5:2 A4:4")
mel_b = seq("E5:2 G5:2 B5:2 E6:2 D6:4 B5:4  C6:2 B5:2 A5:2 G5:2 B5:4 G5:4  E5:2 G5:2 C6:4 B5:2 G5:2 E5:4  B4:2 D#5:2 F#5:4 A5:2 F#5:2 D#5:4")
def bass(roots):
    out = []
    for r in roots:
        o = nidx(r)
        for k in range(8):
            out.append((o + (12 if k in (2, 6) else 0), 2))
    return out
bass_a = bass(["E2", "E2", "C2", "D2", "E2", "E2", "C2", "B1"])
drums = []
for bar in range(8):
    for k in range(8):
        drums.append(([1, 3, 2, 3, 1, 3, 2, 3][k] if not (bar == 7 and k == 7) else 2, 2))

def arp(chord):
    n = [nidx(c) for c in chord]
    return [(n[i], 2) for i in (0, 1, 2, 3, 2, 1, 2, 3)]
t_mel = arp(["E4", "G4", "B4", "E5"]) + arp(["C4", "E4", "G4", "C5"]) + arp(["D4", "F#4", "A4", "D5"]) + arp(["B3", "D#4", "F#4", "B4"])
t_bass = [(nidx("E2"), 16), (nidx("C2"), 16), (nidx("D2"), 16), (nidx("B1"), 16)]
over_mel = seq("E5:4 D5:4 B4:4 G4:6 E4:6 -:8")
over_bass = seq("E3:8 B2:8 E2:16 -:8")

def emit(label, ev, end):
    flat = []
    for n, d in ev:
        flat += [n, d]
    flat += [end]
    return "%s:\n .db %s\n" % (label, ",".join(str(b) for b in flat))

music = "; generated by gen_data.py. Do not edit.\n"
music += "NoteLo:\n .db %s\nNoteHi:\n .db %s\n" % (",".join(map(str, note_lo)), ",".join(map(str, note_hi)))
music += emit("TitleMel", t_mel, 0xFF) + emit("TitleBass", t_bass, 0xFF) + emit("TitleDrum", [(0, 64)], 0xFF)
music += emit("BattleMel", mel_a + mel_b, 0xFF) + emit("BattleBass", bass_a, 0xFF) + emit("BattleDrum", drums, 0xFF)
music += emit("OverMel", over_mel, 0xFE) + emit("OverBass", over_bass, 0xFE) + emit("OverDrum", [(0, 8)], 0xFE)
music += "SongTab:\n"                                          # per song: tick length in frames, then three voice pointers
for nm, tk in (("Title", 8), ("Battle", 6), ("Over", 9)):
    music += " .db %d\n .dw %sMel, %sBass, %sDrum\n" % (tk, nm, nm, nm)
w("music.inc", music)
print("bg tiles %d (%d bytes), sprite patterns %d, gfx banks %d..%d, battle tune %d ticks" % (
    len(tiles), len(bg), len(sprites) // 128, first_gfx_bank, pal_bank, sum(d for _, d in mel_a + mel_b)))
