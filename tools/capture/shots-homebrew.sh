#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Regenerates docs/assets/shots/{aurora-veil,gem-grotto,meteor-parade}-{1,2}.png from the original
# Parlor SNES / SMS / PCE test cartridges in Homebrew/. Cores are local builds copied to build/cores/qa.
# usage: tools/capture/shots-homebrew.sh   (run `make -C tools/capture` first)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CAP="$ROOT/build/capture"; C="${PARLOR_CORE_DIR:-$ROOT/build/cores/macosx}"; H="$ROOT/Homebrew"; OUT="$ROOT/docs/assets/shots"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
shot() { # slug n core rom frame args...
  local slug=$1 n=$2 core=$3 rom=$4 frame=$5; shift 5
  "$CAP" --core "$C/$core" --rom "$rom" --out "$TMP/s" --frames $((frame + 1)) --shots "$frame" --scale 3 "$@" >/dev/null
  mv "$TMP/s-$frame.png" "$OUT/$slug-$n.png"; echo "$slug-$n"
}
# button names: the colour button is b on SNES/SMS and a on PCE (button I); player 2 goes elsewhere
SNES="$H/snes/aurora-veil.sfc"; SMS="$H/sms/gem-grotto.sms"; PCE="$H/pce/meteor-parade.pce"
P1="30:down:25,60:b:3,70:right:25,110:b:3,125:b:3,150:right:10"; P2="30:up:20,50:left:20,90:b:3,120:b:3,130:b:3"
shot aurora-veil 1 bsnes_libretro.dylib "$SNES" 90
# Aurora Veil is a game now: pick 2 players on the title, start, then sweep and pulse
shot aurora-veil 2 bsnes_libretro.dylib "$SNES" 220 --p1 "20:down:3,30:start:3,60:right:25,110:left:20,150:b:3" --p2 "60:left:25,110:right:20"
shot gem-grotto 1 gearsystem_libretro.dylib "$SMS" 90
shot gem-grotto 2 gearsystem_libretro.dylib "$SMS" 220 --p1 "$P1" --p2 "$P2"
PA1="${P1//:b:/:a:}"; PA2="${P2//:b:/:a:}"
shot meteor-parade 1 pce_fast_libretro.dylib "$PCE" 90
shot meteor-parade 2 pce_fast_libretro.dylib "$PCE" 220 --p1 "$PA1" --p2 "$PA2"
