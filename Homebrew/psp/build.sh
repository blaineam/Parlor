#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Builds glimmer-dash.pbp with the PSPDEV toolchain (pspdev.github.io). PSPDEV defaults to ~/pspdev.
set -euo pipefail
cd "$(dirname "$0")"
export PSPDEV=${PSPDEV:-$HOME/pspdev}
export PATH=$PSPDEV/bin:$PATH
make clean >/dev/null 2>&1 || true
make
cp EBOOT.PBP glimmer-dash.pbp
make clean >/dev/null
ls -l glimmer-dash.pbp
