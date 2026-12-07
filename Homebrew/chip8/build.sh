#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Builds Drop Catch (dropcatch.ch8) with the small assembler next to it. Needs Python 3 only.
set -euo pipefail
cd "$(dirname "$0")"
PYTHONDONTWRITEBYTECODE=1 python3 -I asm.py dropcatch.c8s dropcatch.ch8
ls -l dropcatch.ch8
