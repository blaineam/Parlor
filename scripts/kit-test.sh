#!/bin/bash
# Build and test one Parlor Arcade kit core: scripts/kit-test.sh <dir-name> [--shots dir f1,f2,..] [--nstates N]
# Outputs build/<id>_libretro.dylib (native macOS) and runs Cores/kit/test/harness.c on it.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT"
ID="$1"; shift
mkdir -p build
clang -std=c99 -O2 -Wall -Wextra -Werror -Wpedantic -Wshadow -fvisibility=hidden -fno-strict-aliasing -dynamiclib \
  -o "build/${ID}_libretro.dylib" "Cores/${ID}/${ID}.c"
clang -std=c99 -O2 -Wall -Wextra -Werror -o build/kit-harness Cores/kit/test/harness.c -ldl
build/kit-harness "build/${ID}_libretro.dylib" "$@"
