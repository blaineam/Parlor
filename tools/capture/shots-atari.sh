#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Regenerates docs/assets/shots/<slug>-<n>.png for the original Parlor Atari test ROMs.
# Cores are local, screenshot-only builds in build/cores/macosx (never shipped).
# usage: tools/capture/shots-atari.sh   (run `make -C tools/capture` and build the ROMs first)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CAP="$ROOT/build/capture"; CORES="$ROOT/build/cores/macosx"; OUT="$ROOT/docs/assets/shots"; TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
shot() { # slug n core rom frame [capture args...]
  local slug=$1 n=$2 core=$3 rom=$4 frame=$5; shift 5
  "$CAP" --core "$CORES/$core" --rom "$ROOT/$rom" --out "$TMP/s" --frames $((frame + 1)) --shots "$frame" "$@" >/dev/null
  mv "$TMP/s-$frame.png" "$OUT/$slug-$n.png"; echo "$slug-$n"
}
# Ripple Duel (2600): fire is the B pad button
R1="200:b:4,300:right:70,400:up:25,520:b:4"; R2="300:left:60,420:down:30,500:b:4"
shot ripple-duel 1 stella_libretro.dylib Homebrew/atari2600/ripple.bin 100 --scale 4
shot ripple-duel 2 stella_libretro.dylib Homebrew/atari2600/ripple.bin 700 --scale 4 --p1 "$R1" --p2 "$R2"
# Prism Chase (7800): pad 2 fire starts the two-player co-op game, both pads then steer a prism
P1="250:right:40,300:up:30,350:down:25,390:left:20"; P2="100:b:4,250:left:30,300:down:30,350:up:20,400:right:15"
shot prism-chase 1 prosystem_libretro.dylib Homebrew/atari7800/prism.a78 150 --scale 3
shot prism-chase 2 prosystem_libretro.dylib Homebrew/atari7800/prism.a78 420 --scale 3 --p1 "$P1" --p2 "$P2"
# Lantern Drift (Lynx): button A is the B/A pad pair
L1="320:a:4,380:right:40,430:down:30,470:a:3,520:up:20,560:left:30,600:a:2,640:right:20"
shot lantern-drift 1 handy_libretro.dylib Homebrew/lynx/lantern.lnx 299 --scale 4
shot lantern-drift 2 handy_libretro.dylib Homebrew/lynx/lantern.lnx 680 --scale 4 --p1 "$L1"
