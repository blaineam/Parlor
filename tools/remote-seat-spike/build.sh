#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Builds the headless remote-seat spike host (macOS arm64) into .build/remote-seat-spike.
# Needs build/host/macosx/libparlor_host.a (scripts/build-host.sh macosx) and the Bumper Bash core (Cores/bumperbash/build.sh macosx).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
mkdir -p .build
cat > .build/spike-bridge.h <<EOF
#include "$ROOT/crates/parlor-host/include/parlor_host.h"
EOF
swiftc -O -target arm64-apple-macos14.0 -import-objc-header .build/spike-bridge.h \
  -I crates/parlor-host/csrc \
  Apple/Parlor/Sources/Capture/Core/*.swift \
  Apple/Parlor/Sources/RemoteSeat/RemoteSeatHost.swift Apple/Parlor/Sources/RemoteSeat/RemoteSeatMedia.swift Apple/Parlor/Sources/RemoteSeat/RemoteSeatPolicy.swift Apple/Parlor/Sources/RemoteSeat/RemoteSeatLibrary.swift \
  tools/remote-seat-spike/SeatPadStub.swift tools/remote-seat-spike/main.swift \
  -L build/host/macosx -lparlor_host -lc++ -framework Security -framework CoreFoundation -framework SystemConfiguration -framework AVFoundation -framework VideoToolbox -framework CoreMedia -framework Network -framework Metal -liconv \
  -o .build/remote-seat-spike
echo "built .build/remote-seat-spike"
