#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Builds Twin Layers (twinlayers.sgx), an original SuperGrafx program. Needs cc65 (ca65 supports the HuC6280) and Python 3.
set -euo pipefail
cd "$(dirname "$0")"
ca65 --cpu huc6280 -o twinlayers.o twinlayers.s
ld65 -C twinlayers.cfg -o twinlayers.bank twinlayers.o
PYTHONDONTWRITEBYTECODE=1 python3 -I - <<'PY'
b = open("twinlayers.bank", "rb").read()
assert len(b) == 0x2000, len(b)
open("twinlayers.sgx", "wb").write(b + b"\xff" * (0x20000 - len(b)))
PY
rm -f twinlayers.o twinlayers.bank
ls -l twinlayers.sgx
