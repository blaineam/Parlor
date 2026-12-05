#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Build a libretro core for Linux or Windows (run on a GitHub runner; MSYS2/Git Bash on Windows).
# usage: build-core-desktop.sh <core-id> <linux|windows> [outdir]
# Our own original cores (Cores/<id>/<id>.c) build straight with gcc; upstream cores come from the recipes in
# core-recipes.sh (repo + pin) and their own libretro makefile. Only ids in shippable-cores.txt may be packaged;
# CI also builds non-shippable test cores, which are never uploaded as release assets.
set -euo pipefail
ID="$1"; OS="${2:-linux}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${3:-$ROOT/build/cores/$OS}"; mkdir -p "$OUT"
# shellcheck disable=SC1091
source "$ROOT/scripts/core-recipes.sh"
case "$OS" in linux) EXT=so ;; windows) EXT=dll ;; *) echo "os: linux|windows" >&2; exit 2 ;; esac
case "$ID" in
  bumperbash|sliceshowdown|pizzapuck|toppingpanic)
    if [ "$OS" = windows ]; then
      ${CC:-gcc} -std=c99 -O2 -Wall -Wextra -shared -static-libgcc -DRETRO_API='__declspec(dllexport)' "$ROOT/Cores/$ID/$ID.c" -o "$OUT/${ID}_libretro.$EXT" -lm
    else
      gcc -std=c99 -O2 -Wall -Wextra -Werror -fPIC -shared -fvisibility=hidden -fno-strict-aliasing "$ROOT/Cores/$ID/$ID.c" -o "$OUT/${ID}_libretro.$EXT" -lm
    fi ;;
  *)
    recipe "$ID"   # REPO PIN SUBDIR MAKEFILE MAKEARGS LIBNAME
    SRC="$ROOT/build/core-src/$ID"
    [ -d "$SRC/.git" ] || { mkdir -p "$ROOT/build/core-src"; git clone -q --recurse-submodules --shallow-submodules --depth 1 "$REPO" "$SRC"; }
    [ "$PIN" = HEAD ] || { git -C "$SRC" fetch -q --depth 1 origin "$PIN"; git -C "$SRC" checkout -q FETCH_HEAD; }
    PLAT=unix; [ "$OS" = windows ] && PLAT=win
    # shellcheck disable=SC2086
    make -C "$SRC/$SUBDIR" -f "$MAKEFILE" platform=$PLAT -j"$(nproc 2>/dev/null || echo 4)" $MAKEARGS
    cp "$(find "$SRC/$SUBDIR" -maxdepth 2 -name "${ID}_libretro.$EXT" | head -1)" "$OUT/"
    ;;
esac
echo "built $OUT/${ID}_libretro.$EXT"
