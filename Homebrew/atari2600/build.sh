#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Builds ripple.bin (4K NTSC Atari 2600 ROM) with dasm (brew install dasm).
set -e
cd "$(dirname "$0")"
python3 gen_title.py
dasm ripple.asm -f3 -oripple.bin -lripple.lst -sripple.sym
test "$(wc -c < ripple.bin)" -eq 4096
echo "ripple.bin 4096 bytes"
