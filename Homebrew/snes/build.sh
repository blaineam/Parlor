#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Builds Aurora Veil (aurora-veil.sfc). Needs WLA-DX (brew install wla-dx) and Python 3.
set -euo pipefail
cd "$(dirname "$0")"
python3 -I gen_data.py
wla-spc700 -o sound.o sound.asm
wlalink sound.link sound.bin
wla-65816 -o aurora.o aurora.asm
wlalink linkfile aurora-veil.sfc
rm -f aurora.o sound.o
ls -l aurora-veil.sfc
