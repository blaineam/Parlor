#!/bin/bash
# Builds every shippable core for the given SDKs (default: all), one at a time.
# usage: build-all-cores.sh [sdk ...]
cd "$(dirname "$0")/.."
SDKS=("$@"); [ ${#SDKS[@]} -eq 0 ] && SDKS=(iphonesimulator iphoneos macosx appletvsimulator appletvos)
fail=0
for sdk in "${SDKS[@]}"; do
  for core in $(grep -v '^#' scripts/shippable-cores.txt); do
    echo "== $core $sdk"
    nice -n 10 ./scripts/build-core.sh "$core" "$sdk" 2>&1 | tail -3 || true
    [ -f "build/cores/$sdk/${core}_libretro.dylib" ] || { echo "FAILED $core $sdk"; fail=1; }
  done
done
exit $fail
