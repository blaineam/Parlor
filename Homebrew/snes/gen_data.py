# SPDX-License-Identifier: AGPL-3.0-or-later
# Generates data/*.bin for the Aurora Veil SNES test cartridge.
# All art is original to the Parlor project (procedurally generated, see ../art/orbart.py).
# usage: python3 -I gen_data.py
import importlib.util, os, struct
here = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("orbart", os.path.join(here, "..", "art", "orbart.py"))
A = importlib.util.module_from_spec(spec); spec.loader.exec_module(A)
T = A.theme("aurora")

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

def bgr15(c):
    r, g, b = (v >> 3 for v in c)
    return r | (g << 5) | (b << 10)

def w(name, data):
    open(os.path.join(here, "data", name), "wb").write(data)

banner = A.title_image("AURORA VEIL", "ORIGINAL PARLOR HOMEBREW FOR SUPER NES", "TWO WISPS  B COLOR  A CHIME")
tiles, rows = A.to_tiles(banner)
first_star = len(tiles)
tiles += A.star_tiles()
w("bgtiles.bin", b"".join(tile4(t) for t in tiles))

map1 = [[0] * 32 for _ in range(32)]
for r, row in enumerate(rows):
    map1[r][:len(row)] = row
w("map1.bin", b"".join(struct.pack("<H", v) for r in map1 for v in r))
w("map2.bin", b"".join(struct.pack("<H", v) for r in A.star_map(32, 32, first_star, 0) for v in r))

# 16x16 sprites: tile n uses n, n+1 (row 0) and n+16, n+17 (row 1) of a 16-tile-wide sheet
sheet = bytearray(640)
for p in (0, 1):
    o = T.sprite(p)
    for ty in (0, 1):
        for tx in (0, 1):
            t = tuple(o.px[ty * 8 + y][tx * 8 + x] for y in range(8) for x in range(8))
            off = ty * 512 + (p * 2 + tx) * 32
            sheet[off:off + 32] = tile4(t)
w("sprites.bin", bytes(sheet))

pal = [T.BG_PAL[i] if i < len(T.BG_PAL) else (0, 0, 0) for i in range(16)]
obj = [(0, 0, 0)] + T.RAMPS[0] + T.RAMPS[1] + [(0, 0, 0)] * 7
w("pal.bin", b"".join(struct.pack("<H", bgr15(c)) for c in pal + obj))
w("ramps.bin", b"".join(struct.pack("<H", bgr15(c)) for r in T.RAMPS for c in r))
print("bg tiles", len(tiles))
