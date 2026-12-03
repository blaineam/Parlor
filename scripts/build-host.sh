#!/bin/bash
# Build libparlor_host.a for an Apple SDK into build/host/<sdk>/. usage: build-host.sh iphonesimulator|iphoneos|macosx|appletvsimulator|appletvos
set -euo pipefail
export PATH="$HOME/.cargo/bin:$PATH"
SDK="${1:-iphonesimulator}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
case "$SDK" in
  iphonesimulator) T=aarch64-apple-ios-sim; export IPHONEOS_DEPLOYMENT_TARGET=17.0 ;;
  iphoneos) T=aarch64-apple-ios; export IPHONEOS_DEPLOYMENT_TARGET=17.0 ;;
  macosx) T=aarch64-apple-darwin; export MACOSX_DEPLOYMENT_TARGET=14.0 ;;
  appletvsimulator) T=aarch64-apple-tvos-sim; export TVOS_DEPLOYMENT_TARGET=17.0 ;;
  appletvos) T=aarch64-apple-tvos; export TVOS_DEPLOYMENT_TARGET=17.0 ;;
  *) echo "unknown sdk $SDK"; exit 2 ;;
esac
cd "$ROOT"
cargo build -p parlor-host --release --target "$T" >&2
mkdir -p "build/host/$SDK"
cp "target/$T/release/libparlor_host.a" "build/host/$SDK/libparlor_host.a"
echo "built build/host/$SDK/libparlor_host.a"
