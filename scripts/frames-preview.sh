#!/bin/bash
# Compiles the wall-piece drawing on its own and renders review sheets (handhelds, consoles, all at wall size) to PNG.
# No app, no simulator: just swiftc and SwiftUI's ImageRenderer. CI runs it (see .github/workflows/frames-preview.yml); not for the owner's Mac.
#   scripts/frames-preview.sh <outDir>
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:-build/frames-preview}"
S=Apple/Parlor/Sources
BIN="$(mktemp -d)/frames-preview"
swiftc -O -o "$BIN" -sdk "$(xcrun --show-sdk-path --sdk macosx)" -target arm64-apple-macos14.0 \
  -Xfrontend -disable-availability-checking \
  scripts/frames-preview/Stubs.swift \
  $S/Core/WallPiece.swift $S/Core/ConsoleArtData.swift $S/Core/SystemLooks.swift $S/Core/SystemRegistry.swift \
  $S/Design/Palette.swift $S/Design/Neon.swift $S/Design/Typography.swift \
  $S/Design/Handheld.swift $S/Design/Console.swift $S/Design/Cabinet.swift $S/Design/Systems/FramesGallery.swift \
  scripts/frames-preview/main.swift 2>&1 | tail -40
"$BIN" "$OUT"
