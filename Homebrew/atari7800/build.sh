#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Builds prism.a78 (32K NTSC Atari 7800 ROM with a 128-byte A78 header) with dasm.
# No 7800 BIOS is needed or included.
set -e
cd "$(dirname "$0")"
python3 gen_gfx.py
dasm prism.asm -f3 -oprism.rom -lprism.lst
test "$(wc -c < prism.rom)" -eq 32768
python3 - <<'PY'
h = bytearray(128)
h[0] = 1
h[1:10] = b"ATARI7800"
title = b"PRISM CHASE"
h[17:17 + len(title)] = title
h[49:53] = (32768).to_bytes(4, "big")     # cart size
h[53] = 0; h[54] = 0                       # standard (no bank switching, no POKEY)
h[55] = 1; h[56] = 1                       # both ports: joystick
h[57] = 0                                  # NTSC
h[100:128] = b"ACTUAL CART DATA STARTS HERE"
open("prism.a78", "wb").write(bytes(h) + open("prism.rom", "rb").read())
PY
rm -f prism.rom
echo "prism.a78 $(wc -c < prism.a78) bytes"
