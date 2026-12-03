#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Builds Prism Orbs (prism-orbs.sms). Needs WLA-DX (brew install wla-dx) and Python 3.
set -euo pipefail
cd "$(dirname "$0")"
python3 -I gen_data.py
wla-z80 -o prism.o prism.asm
wlalink linkfile prism-orbs.sms
rm -f prism.o
ls -l prism-orbs.sms
