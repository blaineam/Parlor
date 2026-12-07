#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Builds Lane Run (lane-run.xex, Atari 8-bit) and Comet Lanes (comet-lanes.a52, Atari 5200). Needs cc65 (brew install cc65) and Python 3.
set -euo pipefail
cd "$(dirname "$0")"
PYTHONDONTWRITEBYTECODE=1 python3 -I gen_chars.py
ca65 -t none -o lane8.o lane.s
ld65 -C lane-xex.cfg -o lane-run.xex lane8.o
ca65 -t none -D A5200 -o lane52.o lane.s
ld65 -C lane-5200.cfg -o comet-lanes.a52 lane52.o
rm -f lane8.o lane52.o
ls -l lane-run.xex comet-lanes.a52
