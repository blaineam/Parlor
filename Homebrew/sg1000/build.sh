#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Builds Dewdrop (dewdrop.sg). Needs WLA-DX (brew install wla-dx) and Python 3.
set -euo pipefail
cd "$(dirname "$0")"
PYTHONDONTWRITEBYTECODE=1 python3 -I gen_data.py
wla-z80 -o dewdrop.o dewdrop.asm
wlalink linkfile dewdrop.sg
rm -f dewdrop.o
ls -l dewdrop.sg
