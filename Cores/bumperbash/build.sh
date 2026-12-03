#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Build the Bumper Bash libretro core (original work) for an Apple SDK.
# usage: Cores/bumperbash/build.sh [macosx|iphonesimulator|iphoneos|all]
# Output: build/cores/<sdk>/bumperbash_libretro.dylib (same layout as build-core-mgba.sh)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
case "${1:-macosx}" in
  macosx) T=mac ;;
  iphonesimulator) T=ios-sim ;;
  iphoneos) T=ios ;;
  all) T=all ;;
  *) echo "usage: $0 macosx|iphonesimulator|iphoneos|all" >&2; exit 2 ;;
esac
make -C "$HERE" "$T"
