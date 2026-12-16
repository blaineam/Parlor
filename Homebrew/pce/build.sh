#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Builds Meteor Parade (meteor-parade.pce). Needs WLA-DX (brew install wla-dx) and Python 3.
# Test builds only (never shipped): DBG="-D DBG_WAVE=3 -D DBG_GOD=1 -D DBG_POWER=1 -D DBG_LATE=1" ./build.sh /tmp/test.pce
#   DBG_WAVE=n starts at wave n+1, DBG_GOD never loses a ship, DBG_POWER starts fully powered, DBG_LATE counts late frames at $2FF0.
set -euo pipefail
cd "$(dirname "$0")"
OUT="${1:-meteor-parade.pce}"
python3 -B -I gen_data.py
# shellcheck disable=SC2086
wla-huc6280 ${DBG:-} -o parade.o parade.asm
wlalink linkfile "$OUT"
rm -f parade.o
ls -l "$OUT"
