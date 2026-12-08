# SPDX-License-Identifier: AGPL-3.0-or-later
"""Generates chars.bin, the 64-glyph character set for Lane Run (Atari 8-bit) and Comet Lanes (Atari 5200).
Screen codes 0..63 are ASCII 32..95; codes 59..63 (the punctuation text never uses) hold the ship, rock and star.
Original art; the 5x7 font is the shared one in Homebrew/art/orbart.py."""
import os, sys
here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(here, "..", "art"))
from orbart import FONT
out = bytearray(512)
for code in range(64):
    ch = chr(code + 32)
    if ch in FONT:
        for r in range(7):
            v = 0
            for c in range(5): v |= FONT[ch][r][c] << (6 - c)
            out[code * 8 + r] = v
def put(code, rows):
    for i, r in enumerate(rows): out[code * 8 + i] = int(r.replace('.', '0').replace('#', '1'), 2)
put(59, ["...##...", "...##...", "..####..", "..####..", ".######.", ".##..##.", "##....##", "........"])   # ship
put(60, ["..####..", ".######.", "########", "########", "########", ".######.", "..####..", "........"])   # rock
put(61, ["........", "........", "...#....", "..###...", "...#....", "........", "........", "........"])   # star
put(62, ["........", "..####..", ".#....#.", ".#.##.#.", ".#.##.#.", ".#....#.", "..####..", "........"])   # ring (unused spare)
open(os.path.join(here, "chars.bin"), "wb").write(bytes(out))
print("chars.bin written")
