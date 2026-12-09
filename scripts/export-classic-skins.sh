#!/bin/bash
# Regenerates Android/Parlor/app/src/main/assets/skins/classic/*.json from the Apple app's Classic skins, so the
# Android touch controls are the same skins as iOS (docs/SKINS.md "Classic skins"). Needs Swift (macOS). Commit the output.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
S="$ROOT/Apple/Parlor/Sources"
OUT="$ROOT/Android/Parlor/app/src/main/assets/skins/classic"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir -p "$OUT"; rm -f "$OUT"/*.json
cp "$ROOT/scripts/export-classic-skins.swift" "$T/main.swift"
swiftc -o "$T/dump" "$S"/Skins/Core/*.swift "$S/Input/Core/PadButtons.swift" "$S/Player/Core/PictureGeometry.swift" "$T/main.swift"
"$T/dump" "$OUT"
echo "wrote $(ls "$OUT" | wc -l | tr -d ' ') skins ($(du -sk "$OUT" | cut -f1) KB) to $OUT"
