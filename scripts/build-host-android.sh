#!/bin/bash
# Cross-compile crates/parlor-host (Rust libretro frontend + rcheevos + netplay) for Android as a static
# library; the NDK CMake build in Android/Parlor/app links it into libparlor_jni.so.
# usage: build-host-android.sh [arm64-v8a|x86_64]
set -euo pipefail
ABI="${1:-arm64-v8a}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/android-env.sh"
T="$(abi_target "$ABI")"; TU="$(echo "$T" | tr - _)"
export "CC_$TU=$NDK_BIN/${T}$API-clang" "AR_$TU=$NDK_BIN/llvm-ar" "CARGO_TARGET_$(echo "$TU" | tr a-z A-Z)_LINKER=$NDK_BIN/${T}$API-clang"
cd "$ROOT"
cargo rustc -p parlor-host --lib --release --target "$T" --crate-type staticlib -j "${JOBS:-4}"
OUT="$ROOT/build/android/host/$ABI"; mkdir -p "$OUT"
cp "target/$T/release/libparlor_host.a" "$OUT/"
echo "built $OUT/libparlor_host.a"
