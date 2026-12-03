#!/bin/bash
# Fail if any native library packaged for Android has a PT_LOAD segment aligned below 16 KB
# (Play rejects such uploads for apps targeting Android 15+ on 16 KB devices).
# usage: check-android-16k.sh [dir-with-.so | file.apk | file.aab ...]   default: the app's jniLibs and CMake output
# An .apk/.aab argument is unzipped first, so the check also covers what is really packaged.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/android-env.sh"
READELF="$NDK_BIN/llvm-readelf"
DIRS=("$@"); [ ${#DIRS[@]} -gt 0 ] || DIRS=("$ROOT/Android/Parlor/app/src/main/jniLibs" "$ROOT/Android/Parlor/app/build/intermediates/cxx")
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
ARGS=()
for d in "${DIRS[@]}"; do
  case "$d" in
    *.apk|*.aab) x="$TMP/$(basename "$d")"; mkdir -p "$x"; unzip -q -o "$d" '*.so' -d "$x" 2>/dev/null || true; ARGS+=("$x") ;;
    *) ARGS+=("$d") ;;
  esac
done
DIRS=("${ARGS[@]}")
bad=0; n=0
while IFS= read -r so; do
  n=$((n+1))
  # The Align column of every LOAD program header must be >= 0x4000.
  if ! "$READELF" -lW "$so" | python3 -I -c '
import sys
for l in sys.stdin:
    f = l.split()
    if f and f[0] == "LOAD" and int(f[-1], 16) < 0x4000: sys.exit(1)'; then echo "NOT 16 KB aligned: $so"; bad=1; fi
done < <(find "${DIRS[@]}" -name '*.so' -not -path '*/stripped_native_libs/*' 2>/dev/null)
echo "checked $n libraries"; exit $bad
