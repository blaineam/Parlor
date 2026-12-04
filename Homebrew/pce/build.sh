#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Builds Meteor Parade (meteor-parade.pce). Needs WLA-DX (brew install wla-dx) and Python 3.
set -euo pipefail
cd "$(dirname "$0")"
python3 -I gen_data.py
wla-huc6280 -o parade.o parade.asm
wlalink linkfile meteor-parade.pce
rm -f parade.o
ls -l meteor-parade.pce
