#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Builds Comet Orbs (comet-orbs.pce). Needs WLA-DX (brew install wla-dx) and Python 3.
set -euo pipefail
cd "$(dirname "$0")"
python3 -I gen_data.py
wla-huc6280 -o comet.o comet.asm
wlalink linkfile comet-orbs.pce
rm -f comet.o
ls -l comet-orbs.pce
