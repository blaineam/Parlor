# SPDX-License-Identifier: AGPL-3.0-or-later
# Generates the data/*.bin files for the Gem Grotto SMS test cartridge.
# All art is original to the Parlor project (procedurally generated, see ../art/orbart.py).
# usage: python3 -I gen_data.py
import importlib.util, os, struct
here = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("orbart", os.path.join(here, "..", "art", "orbart.py"))
A = importlib.util.module_from_spec(spec); spec.loader.exec_module(A)
T = A.theme("grotto")

def tile4(t):  # SMS: per row 4 bytes, bitplane 0..3
    out = bytearray()
    for y in range(8):
        for p in range(4):
            b = 0
            for x in range(8):
                b = (b << 1) | ((t[y * 8 + x] >> p) & 1)
            out.append(b)
    return bytes(out)

def sms(c):  # 00BBGGRR
    r, g, b = (v >> 6 for v in c)
    return r | (g << 2) | (b << 4)

banner = A.title_image("GEM GROTTO", "ORIGINAL PARLOR HOMEBREW FOR MASTER SYSTEM", "TWO GEMS  1 COLOR  2 PING")
tiles, rows = A.to_tiles(banner)
first_star = len(tiles)
tiles += A.star_tiles()
assert len(tiles) < 256
smap = A.star_map(32, 24, first_star, 7)
for r in range(len(rows)):
    smap[r] = rows[r]
open(os.path.join(here, "data/bgtiles.bin"), "wb").write(b"".join(tile4(t) for t in tiles))
open(os.path.join(here, "data/map.bin"), "wb").write(b"".join(struct.pack("<H", v) for r in smap for v in r))

# sprite tiles for 8x16 mode: per orb [left-top, left-bottom, right-top, right-bottom]
spr = b""
for p in (0, 1):
    o = T.sprite(p)
    for half in (0, 8):
        for top in (0, 8):
            t = tuple(o.px[top + y][half + x] for y in range(8) for x in range(8))
            spr += tile4(t)
open(os.path.join(here, "data/sprites.bin"), "wb").write(spr)

pal = [T.BG_PAL[i] if i < len(T.BG_PAL) else (0, 0, 0) for i in range(16)]
objpal = [T.BG_PAL[0]] + T.RAMPS[0] + T.RAMPS[1] + [(0, 0, 0)] * 7
open(os.path.join(here, "data/pal_sms.bin"), "wb").write(bytes(sms(c) for c in pal + objpal))
open(os.path.join(here, "data/ramps_sms.bin"), "wb").write(bytes(sms(c) for r in T.RAMPS for c in r))
print("bg tiles", len(tiles), "sprite tiles", len(spr) // 32)
