#!/bin/bash
# Regenerates data/systems.json (read by Android and the web) from the Swift SystemRegistry.
# Foundation-only, so no Xcode project is needed. A Swift test fails if the file drifts.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"
cat > "$T/main.swift" <<'S'
import Foundation
@main struct Gen { static func main() throws { FileHandle.standardOutput.write(try SystemRegistry.jsonData()) } }
S
swiftc -O -parse-as-library -o "$T/gen" "$ROOT/Apple/Parlor/Sources/Core/SystemRegistry.swift" "$T/main.swift" 2>&1 | grep -v warning || true
"$T/gen" > "$ROOT/data/systems.json"
rm -rf "$T"
echo "wrote data/systems.json"
