# SPDX-License-Identifier: AGPL-3.0-or-later
# Generates data/*.bin for the Meteor Parade PC Engine test cartridge.
# All art is original to the Parlor project (procedurally generated, see ../art/orbart.py).
# usage: python3 -I gen_data.py
import importlib.util, os, struct
here = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("orbart", os.path.join(here, "..", "art", "orbart.py"))
A = importlib.util.module_from_spec(spec); spec.loader.exec_module(A)
T = A.theme("parade")

def plane(t, y, p):
    b = 0
    for x in range(8):
        b = (b << 1) | ((t[y * 8 + x] >> p) & 1)
    return b

def tile_bg(t):  # 16 words: (p0,p1) per row, then (p2,p3) per row; word = lo byte first
    out = bytearray()
    for pair in (0, 2):
        for y in range(8):
            out += bytes((plane(t, y, pair), plane(t, y, pair + 1)))
    return bytes(out)

def sprite16(im):  # 64 words: 4 planes x 16 rows; word bit 15 = leftmost pixel; stored lo byte first
    out = bytearray()
    for p in range(4):
        for y in range(16):
            row = im.px[y]
            word = 0
            for x in range(16):
                word = (word << 1) | ((row[x] >> p) & 1)
            out += struct.pack("<H", word)
    return bytes(out)

def grb9(c):  # 9-bit: GGGRRRBBB
    r, g, b = (v >> 5 for v in c)
    return (g << 6) | (r << 3) | b

def w(name, data):
    open(os.path.join(here, "data", name), "wb").write(data)

BASE = 0x100  # first BG tile number: VRAM $1000, above the 32x32 BAT
banner = A.title_image("METEOR PARADE", "ORIGINAL PARLOR HOMEBREW FOR PC ENGINE", "TWO COMETS  I COLOR  II ZAP")
tiles, rows = A.to_tiles(banner)
first_star = len(tiles)
tiles += A.star_tiles()
w("bgtiles.bin", b"".join(tile_bg(t) for t in tiles))
m = A.star_map(32, 32, first_star, 7)
for r in range(len(rows)):
    m[r] = rows[r]
for r in range(30, 32):
    m[r] = [0] * 32
w("map.bin", b"".join(struct.pack("<H", BASE + v) for r in m for v in r))
w("sprites.bin", sprite16(T.sprite(0)) + sprite16(T.sprite(1)))
pal = [T.BG_PAL[i] if i < len(T.BG_PAL) else (0, 0, 0) for i in range(16)]
obj = [(0, 0, 0)] + T.RAMPS[0] + T.RAMPS[1] + [(0, 0, 0)] * 7
w("pal.bin", b"".join(struct.pack("<H", grb9(c)) for c in pal + obj))
w("ramps.bin", b"".join(struct.pack("<H", grb9(c)) for r in T.RAMPS for c in r))
print("bg tiles", len(tiles), "bytes", sum(len(open(os.path.join(here, 'data', f), 'rb').read()) for f in os.listdir(os.path.join(here, 'data'))))
