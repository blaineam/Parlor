# SPDX-License-Identifier: AGPL-3.0-or-later
"""Generates the data tables for Dewdrop (SG-1000): pattern table, colour table, sprite patterns, play-field name table.
All art is original to the Parlor project. Uses the shared 5x7 font from Homebrew/art/orbart.py. No yellow or gold."""
import os, random, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "art"))
from orbart import FONT

# TMS9918 colours: 1 black, 4 dark blue, 5 light blue, 7 cyan, 3 light green, 12 dark green, 9 light red, 13 magenta, 14 grey, 15 white
pat = bytearray(2048)
col = bytearray(32)
for g in range(32): col[g] = 0xF4          # white on dark blue: text and sky
# tile 1: star (group 0)
pat[8:16] = bytes([0, 0, 0, 0x10, 0x38, 0x10, 0, 0])
col[0] = 0xE4                                # grey stars
# tile 8: grass top, tile 9: soil (group 1)
pat[64:72] = bytes([0x00, 0x24, 0x7E, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]); pat[72:80] = bytes([0xFF, 0xFF, 0xDF, 0xFF, 0xFD, 0xFF, 0xFF, 0xFF])
col[1] = 0x3C
for ch, rows in FONT.items():
    t = ord(ch)
    for r in range(7):
        v = 0
        for c in range(5): v |= rows[r][c] << (7 - c - 1)
        pat[t * 8 + r] = v
# sprites (16x16, four quadrants each: top-left, bottom-left, top-right, bottom-right)
def spr(rows16):
    q = bytearray(32)
    for y in range(16):
        r = rows16[y]
        left = int(r[:8].replace('.', '0').replace('#', '1'), 2); right = int(r[8:].replace('.', '0').replace('#', '1'), 2)
        (q.__setitem__(0 + y, left) if y < 8 else q.__setitem__(8 + (y - 8), left))
        (q.__setitem__(16 + y, right) if y < 8 else q.__setitem__(24 + (y - 8), right))
    return q
basket = ["................", "................", "................", ".##############.", ".##############.", "..############..", "..############..", "...##########...",
          "...##########...", "....########....", ".....######.....", "................", "................", "................", "................", "................"]
drop = ["................", ".......##.......", ".......##.......", "......####......", "......####......", ".....######.....", "....########....", "....########....", "....########....",
        "....########....", ".....######.....", "......####......", "................", "................", "................", "................"]
spark = ["................", "........#.......", ".......###......", "..#...#####...#.", "...#.#######.#..", "....#########...", ".#############..", "...###########..",
         "....#########...", "...#.#######.#..", "..#...#####...#.", ".......###......", "........#.......", "................", "................", "................"]
sp = spr(basket) + spr(drop) + spr(spark)
# play-field name table
random.seed(1983)
nt = bytearray(768)
for i in range(60):
    x, y = random.randrange(32), random.randrange(2, 20)
    nt[y * 32 + x] = 1
for x in range(32): nt[22 * 32 + x] = 8; nt[23 * 32 + x] = 9
out = os.path.dirname(os.path.abspath(__file__))
for name, data in [("patterns.bin", pat), ("colors.bin", col), ("sprites.bin", sp), ("bg.bin", nt)]:
    open(os.path.join(out, name), "wb").write(bytes(data))
print("data written")
