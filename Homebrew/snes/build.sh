#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Builds Nebula Orbs (nebula-orbs.sfc). Needs WLA-DX (brew install wla-dx) and Python 3.
set -euo pipefail
cd "$(dirname "$0")"
python3 -I gen_data.py
wla-spc700 -o sound.o sound.asm
wlalink sound.link sound.bin
wla-65816 -o nebula.o nebula.asm
wlalink linkfile nebula-orbs.sfc
rm -f nebula.o sound.o
ls -l nebula-orbs.sfc
