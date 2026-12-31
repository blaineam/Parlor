#!/usr/bin/env bash
# What an App Store archive of Parlor needs before Xcode: the relay client, the private suite list, the cores and the project.
# Called on GitHub's Macs by the apple-release workflow (.release.json, "prepare") with PLATFORM and MILLER_SUITE_REGISTRY set.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${PLATFORM:?}" in
  IOS) sdk=iphoneos target=aarch64-apple-ios ;;
  MAC_OS) sdk=macosx target=aarch64-apple-darwin ;;
  TV_OS) sdk=appletvos target=aarch64-apple-tvos ;;
esac
brew install --quiet cmake ninja xcodegen
# project.yml links ../../../Tether/swift/TetherKit; this repository carries a library-only copy.
if [ ! -d ../Tether/swift/TetherKit ]; then mkdir -p ../Tether/swift; cp -R packaging/macos/TetherKit ../Tether/swift/TetherKit; fi
scripts/provide-suite-registry.sh "${MILLER_SUITE_REGISTRY:?}"
rustup target add "$target"
want=$(grep -v '^#' scripts/shippable-cores.txt | grep -c .)
[ "$(find "build/cores/$sdk" -name '*_libretro.dylib' 2>/dev/null | wc -l)" -ge "$want" ] || scripts/build-all-cores.sh "$sdk"
(cd Apple/Parlor && xcodegen generate)
