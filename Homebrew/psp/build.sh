#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Builds dimmer.pbp with the PSPDEV toolchain (pspdev.github.io). Uses a local PSPDEV (default ~/pspdev) when present,
# otherwise the pspdev/pspdev Docker image (linux/amd64).
set -euo pipefail
cd "$(dirname "$0")"
if [ -x "${PSPDEV:-$HOME/pspdev}/bin/psp-gcc" ]; then
  export PSPDEV=${PSPDEV:-$HOME/pspdev}
  export PATH=$PSPDEV/bin:$PATH
  make clean >/dev/null 2>&1 || true
  make
else
  docker run --rm --platform linux/amd64 -v "$PWD/..":/work -w /work/psp pspdev/pspdev:latest bash -c 'make clean >/dev/null 2>&1 || true; make'
fi
cp EBOOT.PBP dimmer.pbp
rm -f EBOOT.PBP *.o *.elf *.prx PARAM.SFO
ls -l dimmer.pbp
