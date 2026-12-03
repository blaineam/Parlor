#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Regenerates docs/assets/shots/{nebula-orbs,prism-orbs,comet-orbs}-{1,2}.png from the original
# Parlor SNES / SMS / PCE test cartridges in Homebrew/. Cores are local builds copied to build/cores/qa.
# usage: tools/capture/shots-homebrew.sh   (run `make -C tools/capture` first)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CAP="$ROOT/build/capture"; C="$ROOT/build/cores/qa"; H="$ROOT/Homebrew"; OUT="$ROOT/docs/assets/shots"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
shot() { # slug n core rom frame args...
  local slug=$1 n=$2 core=$3 rom=$4 frame=$5; shift 5
  "$CAP" --core "$C/$core" --rom "$rom" --out "$TMP/s" --frames $((frame + 1)) --shots "$frame" --scale 3 "$@" >/dev/null
  mv "$TMP/s-$frame.png" "$OUT/$slug-$n.png"; echo "$slug-$n"
}
# button names: the colour button is b on SNES/SMS and a on PCE (button I); player 2 goes elsewhere
SNES="$H/snes/nebula-orbs.sfc"; SMS="$H/sms/prism-orbs.sms"; PCE="$H/pce/comet-orbs.pce"
P1="30:down:25,60:b:3,70:right:25,110:b:3,125:b:3,150:right:10"; P2="30:up:20,50:left:20,90:b:3,120:b:3,130:b:3"
shot nebula-orbs 1 bsnes_libretro.dylib "$SNES" 90
shot nebula-orbs 2 bsnes_libretro.dylib "$SNES" 220 --p1 "$P1" --p2 "$P2"
shot prism-orbs 1 gearsystem_libretro.dylib "$SMS" 90
shot prism-orbs 2 gearsystem_libretro.dylib "$SMS" 220 --p1 "$P1" --p2 "$P2"
PA1="${P1//:b:/:a:}"; PA2="${P2//:b:/:a:}"
shot comet-orbs 1 mednafen_pce_fast_libretro.dylib "$PCE" 90
shot comet-orbs 2 mednafen_pce_fast_libretro.dylib "$PCE" 220 --p1 "$PA1" --p2 "$PA2"
