#!/bin/bash
# Fails when the bundled Ruffle web build differs from scripts/ruffle-web-pin.txt (docs/FLASH-ANDROID.md). Run by android.yml.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIR="$ROOT/Apple/Parlor/Resources/Flash/ruffle"
bad=0
while read -r kind name sum; do
  [ "$kind" = file ] || continue
  got="$( (sha256sum "$DIR/$name" 2>/dev/null || shasum -a 256 "$DIR/$name") | cut -d' ' -f1)"
  if [ "$got" != "$sum" ]; then echo "::error::$name does not match scripts/ruffle-web-pin.txt ($got)"; bad=1; fi
done < "$ROOT/scripts/ruffle-web-pin.txt"
[ "$bad" = 0 ] && echo "Ruffle web build matches the pin"
exit "$bad"
