#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Renders the desktop app's screens to PNGs for review against the Apple screenshots (docs/PARITY-DESKTOP.md). CI only (never the Mac).
# usage: desktop-screens.sh <parlor executable> <data dir> <suffix> <out dir>
# Every shot is a real window (Xvfb or Mesa software GL), seeded with the bundled starter pack only: no private library is read.
set -u
exe="$1"; data="$2"; sfx="$3"; out="$4"
mkdir -p "$out"
shot() {
  local name="$1"; shift
  timeout 120 "$exe" --data "${DATA:-$data}" "$@" --shot "$out/$name-$sfx.png" --shot-after 40 || echo "shot $name failed ($?)"
}
shot library-wide --seed --size 1280x800
shot library-wall --seed --layout wall --size 1280x800
shot library-grid --seed --layout grid --size 1280x800
shot library-list --seed --layout list --size 1280x800
shot library-nes --seed --scope nes --size 1280x800
shot library-era --seed --era bit8 --size 1280x800
shot library-narrow --seed --size 760x900
shot library-phone --seed --size 390x844
shot library-tablet --seed --size 820x1100
shot library-wall-phone --seed --layout wall --size 390x844
DATA="$data-empty" shot library-empty --size 1280x800
DATA="$data-empty" shot starter --open starter --size 1280x800
shot settings --seed --open settings --size 1280x800
shot controllers --seed --open controllers --size 1280x800
shot systems --seed --open systems --size 1280x800
shot about --seed --open about --size 1280x800
shot system-info --seed --open info --size 1280x800
shot edit --seed --open edit --size 1280x800
shot settings-phone --seed --open settings --size 390x844
