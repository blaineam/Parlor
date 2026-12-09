#!/bin/bash
# Regenerates data/seat-skins.json from the Apple app's Classic skins (the same data the iOS and Android touch controls draw), so the
# browser seat page's pad stays in step with them. Needs Swift (macOS). Commit the output, and copy it to the Tether repo's
# web/public/seat/skins.json (the page fetches it from beside itself). `--check` fails when the committed file is stale.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
S="$ROOT/Apple/Parlor/Sources"
OUT="$ROOT/data/seat-skins.json"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
cp "$ROOT/scripts/export-seat-skins.swift" "$T/main.swift"
swiftc -o "$T/dump" "$S"/Skins/Core/SkinModel.swift "$S"/Skins/Core/BuiltInSkins.swift "$S"/Skins/Core/BuiltInLayouts.swift "$S"/Skins/Core/ClassicSkins.swift "$S/Input/Core/PadButtons.swift" "$T/main.swift"
if [ "${1:-}" = "--check" ]; then
  "$T/dump" "$T/new.json"; cmp -s "$T/new.json" "$OUT" || { echo "data/seat-skins.json is stale: run scripts/export-seat-skins.sh"; exit 1; }
  echo "seat skins up to date"; exit 0
fi
"$T/dump" "$OUT"
echo "wrote $OUT ($(du -k "$OUT" | cut -f1) KB)"
