#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Runs the candidate-core QA matrix (docs/CORE-QA.md) with build/qacore, one run at a time.
# Cores are local builds copied to build/cores/qa (never shipped). Logs go to build/qa-out/.
# usage: tools/capture/qacore.sh   (run `make -C tools/capture` first)
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
Q="$ROOT/build/qacore"; C="$ROOT/build/cores/qa"; H="$ROOT/Homebrew"; O="$ROOT/build/qa-out"
mkdir -p "$O"
run() { # <name> <core> <rom> [qacore args...]
  local name=$1 core=$2 rom=$3; shift 3
  [ -f "$C/$core" ] || { echo "skip $name (no $core)"; return; }
  echo "== $name"; "$Q" --core "$C/$core" --rom "$rom" "$@" > "$O/$name.txt" 2>&1; echo "rc=$?" >> "$O/$name.txt"
  tail -9 "$O/$name.txt" | head -8
}
SNES="$H/snes/aurora-veil.sfc"; SMS="$H/sms/gem-grotto.sms"; PCE="$H/pce/meteor-parade.pce"; MD="$ROOT/Showcase/roms/genesis/FIREBRAWL.bin"
run bsnes-snes        bsnes_libretro.dylib  "$SNES" --dump-state-diff 5
run bsnes-snes-entropy-none bsnes_libretro.dylib "$SNES" --option bsnes_entropy=None --dump-state-diff 5
run mesens-snes       mesens_libretro.dylib "$SNES"
run mesens-snes-ram0  mesens_libretro.dylib "$SNES" --option "mesen-s_ramstate=All 0s"
run gearsystem-sms    gearsystem_libretro.dylib "$SMS"
run smsplus-sms       smsplus_libretro.dylib "$SMS"
run blastem-sms       blastem_libretro.dylib "$SMS"
run blastem-md        blastem_libretro.dylib "$MD" --press-start
run clownmdemu-md     clownmdemu_libretro.dylib "$MD" --press-start
run pcefast-pce       mednafen_pce_fast_libretro.dylib "$PCE"
run pce-pce           mednafen_pce_libretro.dylib "$PCE"
