#!/bin/bash
# Reports the size budget of a built Parlor.app: total, Rust/Swift binary, and every embedded core.
# usage: measure-bundle.sh /path/to/Parlor.app     (add --ipa-estimate to also zip it)
set -euo pipefail
APP="${1:?path to .app}"
FW="$APP/Frameworks"; [ -d "$FW" ] || FW="$APP/Contents/Frameworks"
echo "app total: $(du -sk "$APP" | cut -f1) KB on disk"
BIN="$(ls "$APP/Parlor" "$APP/Contents/MacOS/Parlor" 2>/dev/null | head -1 || true)"
[ -n "$BIN" ] && echo "main binary: $(( $(stat -f%z "$BIN") / 1024 )) KB"
echo "--- cores (KB, stripped, uncompressed)"
tot=0
for f in "$FW"/*_libretro.framework; do
  [ -d "$f" ] || continue
  n="$(basename "$f" .framework)"; b="$(find "$f" -name "$n" -type f | head -1)"; k=$(( $(stat -f%z "$b") / 1024 )); tot=$((tot+k))
  printf "%-28s %6d\n" "$n" "$k"
done
echo "cores total: $tot KB"
if [ "${2:-}" = "--ipa-estimate" ]; then
  T="$(mktemp -d)"; (cd "$(dirname "$APP")" && zip -qry "$T/a.zip" "$(basename "$APP")"); echo "zipped (IPA-like): $(( $(stat -f%z "$T/a.zip") / 1024 )) KB"; rm -rf "$T"
fi
