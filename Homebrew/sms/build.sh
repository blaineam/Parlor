#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Builds Gem Grotto (gem-grotto.sms). Needs WLA-DX (brew install wla-dx) and Python 3.
set -euo pipefail
cd "$(dirname "$0")"
python3 -I gen_data.py
wla-z80 -o grotto.o grotto.asm
wlalink linkfile gem-grotto.sms
rm -f grotto.o
ls -l gem-grotto.sms
