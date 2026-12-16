# SPDX-License-Identifier: AGPL-3.0-or-later
# Generates data/*.bin and data/defs.inc for the Aurora Veil SNES game, and songdata.inc / sampdata.inc for the SPC700 program.
# All art and music is original to the Parlor project (procedural; see ../art/orbart.py for the font and planet sprite).
# usage: python3 -I gen_data.py
import importlib.util, math, os, struct, sys
sys.dont_write_bytecode = True
here = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("orbart", os.path.join(here, "..", "art", "orbart.py"))
A = importlib.util.module_from_spec(spec); spec.loader.exec_module(A)
T = A.theme("aurora")
os.makedirs(os.path.join(here, "data"), exist_ok=True)

# a few extra glyphs for the HUD and menu
for k, v in {'>': "#..../.#.../..#../...#./..#../.#.../#....", ':': "...../.##../.##../...../.##../.##../.....",
             '!': "..#../..#../..#../..#../..#../...../..#..", '/': "....#/....#/...#./..#../.#.../#..../#....",
             '+': "...../..#../..#../#####/..#../..#../.....", '<': "...#./..#../.#.../#..../.#.../..#../...#."}.items():
    A.FONT[k] = [[1 if c == '#' else 0 for c in row] for row in v.split('/')]

def tile4(t):  # SNES 4bpp: rows (bp0,bp1) x8 then rows (bp2,bp3) x8
    out = bytearray()
    for pair in (0, 2):
        for y in range(8):
            for p in (pair, pair + 1):
                b = 0
                for x in range(8):
                    b = (b << 1) | ((t[y * 8 + x] >> p) & 1)
                out.append(b)
    return bytes(out)

def tile2(t):  # SNES 2bpp: per row (bp0, bp1)
    out = bytearray()
    for y in range(8):
        for p in (0, 1):
            b = 0
            for x in range(8):
                b = (b << 1) | ((t[y * 8 + x] >> p) & 1)
            out.append(b)
    return bytes(out)

def bgr15(c):
    r, g, b = (v >> 3 for v in c)
    return r | (g << 5) | (b << 10)

def w(name, data):
    open(os.path.join(here, "data", name), "wb").write(data)

# ---- BG1/BG2 tiles: banner, stars, font (ASCII $20..$5F), shield bar segments
banner = A.title_image("AURORA VEIL", "A CO-OP SKY DEFENCE FOR 1-2 PLAYERS", "ORIGINAL PARLOR HOMEBREW FOR SUPER NES")
tiles, rows = A.to_tiles(banner)
first_star = len(tiles)
tiles += A.star_tiles()
fontbase = len(tiles)
for code in range(0x20, 0x60):
    g = A.FONT.get(chr(code))
    t = [0] * 64
    if g:
        for r in range(7):
            for c in range(5):
                if g[r][c]:
                    t[r * 8 + c + 1] = 5
    tiles.append(tuple(t))
barfull = len(tiles)
t = [0] * 64
for y in range(2, 6):
    for x in range(0, 8):
        t[y * 8 + x] = 8 if y == 2 else 10 if x < 7 else 0
tiles.append(tuple(t))
baremp = len(tiles)
t = [0] * 64
for y in range(3, 5):
    for x in range(0, 7):
        t[y * 8 + x] = 6
tiles.append(tuple(t))
veil = len(tiles)
t = [0] * 64
for x in range(8):
    t[1 * 8 + x] = 11 if x % 4 else 12
    t[2 * 8 + x] = 10
    t[3 * 8 + x] = 8
    t[4 * 8 + x] = 10
    t[5 * 8 + x] = 11 if x % 4 < 2 else 12
    t[6 * 8 + x] = 9
tiles.append(tuple(t))
assert len(tiles) < 256, len(tiles)
w("bgtiles.bin", b"".join(tile4(t) for t in tiles))
w("titlemap.bin", b"".join(struct.pack("<H", v) for row in rows for v in (row + [0] * (32 - len(row)))))
w("map2.bin", b"".join(struct.pack("<H", v) for r in A.star_map(32, 32, first_star, 0) for v in r))
open(os.path.join(here, "data", "defs.inc"), "w").write(
    ".define FONTBASE %d\n.define BARFULL %d\n.define BAREMPTY %d\n.define VEIL %d\n.define TITLEBYTES %d\n" % (fontbase, barfull, baremp, veil, len(rows) * 64))

# ---- BG3: 2bpp aurora curtain (tile 0 blank, 1 sparse dots, 2 checker, 3 vertical strokes)
c0 = [0] * 64
c1 = [0] * 64
for (x, y) in ((1, 1), (5, 4), (2, 6), (6, 0)):
    c1[y * 8 + x] = 3
c2 = [0] * 64
for y in range(0, 8, 2):
    for x in range(0, 8, 2):
        c2[y * 8 + x + (y // 2) % 2] = 2
c3 = [0] * 64
for y in range(8):
    for x in range(8):
        if x in (1, 5):
            c3[y * 8 + x] = 1 if y % 4 != 3 else 2
        elif x in (3, 7) and y % 2 == 0:
            c3[y * 8 + x] = 2
w("bg3tiles.bin", b"".join(tile2(t) for t in (c0, c1, c2, c3)))
m3 = []
for r in range(32):
    for c in range(32):
        centre = 8.0 + 2.6 * math.sin(c * 2 * math.pi / 16.0) + 1.2 * math.sin(c * 2 * math.pi / 8.0 + 1.0)
        d = abs(r - centre)
        v = 3 if d < 0.9 else 2 if d < 2.0 else 1 if d < 3.2 else 0
        if r < 3 or r > 15:
            v = 0
        m3.append(v | (7 << 10) if v else 0)   # palette 7 of BG3 = CGRAM 28-31: the dim curtain colours
w("map3.bin", b"".join(struct.pack("<H", v) for v in m3))

# ---- sprites: 16x16, name n uses tiles n, n+1 (row 0) and n+16, n+17 (row 1) of a 16-tile-wide sheet
class Img:
    def __init__(s):
        s.px = [[0] * 16 for _ in range(16)]
    def put(s, x, y, c):
        if 0 <= x < 16 and 0 <= y < 16:
            s.px[y][x] = c

def shard():
    im = Img()
    for y in range(16):
        for x in range(16):
            u, v = (x - 7.5) / 7.2, (y - 7.5) / 7.6
            if abs(u) + abs(v) * 0.92 <= 1.0:
                if abs(u) + abs(v) * 0.92 > 0.82:
                    c = 1
                elif u < 0 and v < 0:
                    c = 4 if abs(u) + abs(v) < 0.5 else 3
                elif u < 0:
                    c = 2
                elif v < 0:
                    c = 3
                else:
                    c = 2
                im.put(x, y, c)
    for y in range(3, 13):  # bright centre facet line
        im.put(8, y, 4)
    return im

def debris():
    im = Img()
    for y in range(16):
        for x in range(16):
            u, v = x - 7.5, y - 7.5
            ang = math.atan2(v, u)
            r = math.hypot(u, v)
            lim = 5.2 + 2.6 * max(0.0, math.cos(ang * 4 + 0.6)) ** 2  # four jagged spikes
            if r <= lim:
                if r > lim - 1.3:
                    c = 1
                elif u + v < -2.5:
                    c = 3
                elif u + v > 3:
                    c = 1
                else:
                    c = 2
                im.put(x, y, 4 + c)
    for (x, y) in ((7, 7), (8, 7), (7, 8), (8, 8)):
        im.put(x, y, 8)
    return im

def wing(b):  # left half of the pulse ring: a "(" arc, drawn with the two light colours of a player's ramp (palette 0)
    im = Img()
    for y in range(16):
        x = int(round(6 + ((y - 7.5) ** 2) / 8.5))
        im.put(x, y, b + 4)
        im.put(x + 1, y, b + 3)
        if 3 <= y <= 12:
            im.put(x - 1, y, b + 3)
    return im

sprites = [T.sprite(0), T.sprite(1), shard(), debris(), wing(0), wing(4)]   # names 0,2,4,6,8,10
class Wrap:
    def __init__(s, im): s.px = im.px
sheet = bytearray(896)
for n, o in enumerate(sprites):
    px = o.px
    for ty in (0, 1):
        for tx in (0, 1):
            t = tuple(px[ty * 8 + y][tx * 8 + x] for y in range(8) for x in range(8))
            off = ty * 512 + (n * 2 + tx) * 32
            sheet[off:off + 32] = tile4(t)
w("sprites.bin", bytes(sheet))

# ---- palettes: BG 0 (white-ish text) 1 (green) 2 (magenta, danger) 3 (ice); OBJ 0 (green + violet planets) 1 (shard ice, debris magenta)
base = [T.BG_PAL[i] if i < len(T.BG_PAL) else (0, 0, 0) for i in range(16)]
def bgpal(c5, c10=None):
    p = list(base)
    p[5] = c5
    if c10:
        p[10] = c10
    p[13], p[14], p[15] = (22, 110, 84), (22, 84, 120), (70, 56, 130)   # BG3 curtain colours (only palette 1 is read by BG3)
    return p
R = T.RAMPS
bg = bgpal(base[5]) + bgpal((90, 255, 170)) + bgpal((255, 110, 210), (255, 90, 200)) + bgpal((110, 230, 255))
obj0 = [(0, 0, 0)] + R[0] + R[2] + [(0, 0, 0)] * 7
obj1 = [(0, 0, 0)] + R[3] + R[4] + [(0, 0, 0)] * 7
w("pal.bin", b"".join(struct.pack("<H", bgr15(c)) for c in bg + obj0 + obj1))

# ---- SPC700 sound data ------------------------------------------------------------------------------------------
def hz(m):
    return 440.0 * 2 ** ((m - 69) / 12.0)

def pitch(f):
    return int(round(f * 4.096))      # 32-sample loop at 32 kHz: pitch = f * 32 * 4096 / 32000

def brr_block(samples, flags):
    """16 samples (range 10, filter 0): nibble = sample/ (2^(10-1))."""
    out = bytearray([(10 << 4) | flags])
    nib = [max(-8, min(7, int(round(s / 512.0)))) & 15 for s in samples]
    for i in range(0, 16, 2):
        out.append((nib[i] << 4) | nib[i + 1])
    return bytes(out)

sine = [int(round(3300 * math.sin(2 * math.pi * i / 32))) for i in range(32)]
# a soft triangle-ish blend for the arpeggio so it is less harsh than a raw square
tri = [int(round(3500 * (2 * abs(2 * (i / 32.0 - math.floor(i / 32.0 + 0.5))) - 1))) for i in range(32)]
square = [3500] * 16 + [-3500] * 16
def sample(vals):
    return brr_block(vals[:16], 0) + brr_block(vals[16:], 3)
S_SQ, S_SINE, S_TRI = sample(square), sample(sine), sample(tri)

# song: 8 bars x 8 steps (one step = an eighth note), three voices
chords = [(45, (57, 60, 64)), (41, (53, 57, 60)), (48, (60, 64, 67)), (43, (55, 59, 62)),
          (45, (57, 60, 64)), (41, (53, 57, 60)), (50, (62, 65, 69)), (52, (64, 68, 71))]
mel = [[76, 0, 0, 0, 72, 0, 74, 0], [77, 0, 0, 0, 72, 0, 69, 0], [72, 0, 76, 0, 79, 0, 0, 0], [74, 0, 0, 0, 71, 0, 74, 0],
       [76, 0, 0, 0, 81, 0, 0, 0], [77, 0, 76, 0, 72, 0, 0, 0], [74, 0, 77, 0, 81, 0, 77, 0], [80, 0, 0, 0, 76, 0, 71, 0]]
bass, arp, melody = [], [], []
for (root, tones), m in zip(chords, mel):
    bass += [root, 0, 0, 0, root, 0, 0, 0]
    for k in (0, 1, 2, 1, 0, 1, 2, 1):
        arp.append(tones[k] + 12)
    melody += m
used = sorted(set(n for n in bass + arp + melody if n))
ids = {n: i + 1 for i, n in enumerate(used)}
def ids_of(seq):
    return [ids[n] if n else 0 for n in seq]

# sound effects: (start Hz, end Hz, ticks of 10 ms, flags: 1 noise burst, 2 music off, 4 music on, volume)
SFX = {
    1: (220, 880, 10, 0, 0x30),      # pulse
    2: (988, 1319, 8, 0, 0x40),      # catch
    3: (1568, 2093, 10, 0, 0x40),    # bounce
    4: (330, 110, 22, 0, 0x38),      # miss
    5: (160, 70, 24, 1, 0x48),       # hurt
    6: (523, 1047, 25, 0, 0x40),     # wave
    7: (392, 82, 90, 2, 0x48),       # game over
    8: (262, 1047, 40, 4, 0x40),     # start
    9: (784, 784, 4, 0, 0x30),       # menu blip
}
sfx = bytearray(8)  # entry 0 is unused
for i in range(1, 10):
    f0, f1, dur, flags, vol = SFX[i]
    p0, p1 = pitch(f0), pitch(f1)
    d = int(round((p1 - p0) / float(dur))) & 0xFFFF
    sfx += bytes([p0 & 255, p0 >> 8, d & 255, d >> 8, dur, flags, vol, 0])

def db(name, data):
    lines = [name + ":"]
    for i in range(0, len(data), 16):
        lines.append("  .db " + ",".join("$%02x" % b for b in data[i:i + 16]))
    return "\n".join(lines) + "\n"

with open(os.path.join(here, "songdata.inc"), "w") as f:
    f.write("; generated by gen_data.py\n")
    f.write(db("PitchLo", bytes([0] + [pitch(hz(n)) & 255 for n in used])))
    f.write(db("PitchHi", bytes([0] + [pitch(hz(n)) >> 8 for n in used])))
    f.write(db("SongMel", bytes(ids_of(melody))))
    f.write(db("SongBass", bytes(ids_of(bass))))
    f.write(db("SongArp", bytes(ids_of(arp))))
    f.write(db("SfxTab", bytes(sfx)))
with open(os.path.join(here, "sampdata.inc"), "w") as f:
    f.write("; generated by gen_data.py (BRR samples, each 2 blocks = 32 samples, looping)\n")
    f.write(db("SampSq", S_SQ))
    f.write(db("SampSine", S_SINE))
    f.write(db("SampTri", S_TRI))
print("bg tiles", len(tiles), "notes", len(used))
