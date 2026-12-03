#!/bin/bash
# Regenerates data/systems.json and data/system-looks.json (read by Android and the web) from the Swift SystemRegistry / SystemLooks.
# Foundation-only, so no Xcode project is needed. A Swift test fails if the file drifts.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"
cat > "$T/main.swift" <<'S'
import Foundation
@main struct Gen { static func main() throws { let which = CommandLine.arguments.dropFirst().first ?? "systems"; FileHandle.standardOutput.write(which == "looks" ? try SystemLooks.jsonData() : try SystemRegistry.jsonData()) } }
S
swiftc -O -parse-as-library -o "$T/gen" "$ROOT/Apple/Parlor/Sources/Core/SystemRegistry.swift" "$ROOT/Apple/Parlor/Sources/Core/SystemLooks.swift" "$T/main.swift" 2>&1 | grep -v warning || true
"$T/gen" > "$ROOT/data/systems.json"
"$T/gen" looks > "$ROOT/data/system-looks.json"
rm -rf "$T"
echo "wrote data/systems.json data/system-looks.json"
