#!/usr/bin/env bash
# Gets a clean CI Mac ready for tools/capture_screenshots.sh: what apple-build.yml sets up before it builds, for all three systems.
set -euo pipefail
cd "$(dirname "$0")/../.."
# project.yml links ../../../Tether/swift/TetherKit, beside the checkout.
dest="$(cd .. && pwd)/Tether/swift"; mkdir -p "$dest"; rm -rf "$dest/TetherKit"; cp -R packaging/macos/TetherKit "$dest/TetherKit"
rustup target add aarch64-apple-ios-sim aarch64-apple-tvos-sim aarch64-apple-darwin
for sdk in iphonesimulator appletvsimulator macosx; do scripts/build-host.sh "$sdk"; done
# Not in this repository; the project only needs the file to exist.
[ -f Apple/Parlor/Resources/miller-suite-registry.json ] || echo '{}' > Apple/Parlor/Resources/miller-suite-registry.json
xcrun simctl list runtimes | grep -q '^tvOS' || xcodebuild -downloadPlatform tvOS
