#!/bin/bash
# Build the melonDS DS libretro core (JesseTG/melonds-ds, GPL-3.0) for an Apple SDK. CMake + FetchContent (no vcpkg).
# usage: build-core-melonds-ds.sh iphonesimulator|iphoneos|macosx|appletvsimulator|appletvos
# Output: build/cores/<sdk>/melonds_ds_libretro.dylib (upstream calls it melondsds_libretro).
#
# Pins: the core itself (PIN) and the melonDS fork it fetches (MELONDS_PIN; upstream names a branch, we pin its commit).
# Every other dependency is already pinned to a tag or commit in upstream's cmake/FetchDependencies.cmake.
# Store rules: JIT is OFF everywhere (no code generation, no MAP_JIT), OpenGL is OFF (software renderer only, no GL bridge).
# The DS "direct" Wi-Fi mode (libpcap, needs a wired interface and privileges) is compiled out by scripts/patches/melonds_ds.sh.
set -euo pipefail
SDK="${1:-iphonesimulator}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PIN=f394adbacb5722ee97c1b37c8064da9a25818310          # v1.4.0 (2026-09-27)
MELONDS_PIN=16f127dbb587a73371827ce79689c5d237c4b59b  # JesseTG/melonDS jtg/fix-uninitialized-opengl
SRC="$ROOT/build/core-src/melonds_ds"
OUT="$ROOT/build/cores/$SDK"; mkdir -p "$OUT"
if [ ! -d "$SRC/.git" ]; then
  mkdir -p "$ROOT/build/core-src"
  git clone -q https://github.com/JesseTG/melonds-ds.git "$SRC"
fi
git -C "$SRC" cat-file -e "$PIN" 2>/dev/null || git -C "$SRC" fetch -q --tags origin
git -C "$SRC" checkout -q "$PIN"
case "$SDK" in
  iphoneos)         TC=(--toolchain "$SRC/cmake/toolchain/ios.toolchain.cmake" -DPLATFORM=OS64 -DDEPLOYMENT_TARGET=17.0) ;;
  iphonesimulator)  TC=(--toolchain "$SRC/cmake/toolchain/ios.toolchain.cmake" -DPLATFORM=SIMULATORARM64 -DDEPLOYMENT_TARGET=17.0) ;;
  appletvos)        TC=(--toolchain "$SRC/cmake/toolchain/ios.toolchain.cmake" -DPLATFORM=TVOS -DDEPLOYMENT_TARGET=17.0) ;;
  appletvsimulator) TC=(--toolchain "$SRC/cmake/toolchain/ios.toolchain.cmake" -DPLATFORM=SIMULATORARM64_TVOS -DDEPLOYMENT_TARGET=17.0) ;;
  macosx)           TC=(-DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0) ;;
  *) echo "unknown sdk $SDK" >&2; exit 2 ;;
esac
# Out-of-tree copy so the pinned checkout stays pristine and scripts/patches/melonds_ds.sh applies. KEEP_BUILD=1 keeps the tree between runs.
BUILD="$ROOT/build/core-build/$SDK/melonds_ds"
[ -n "${KEEP_BUILD:-}" ] || rm -rf "$BUILD"
mkdir -p "$BUILD/src"
rsync -a --delete --exclude '.git' "$SRC/." "$BUILD/src/"
"$ROOT/scripts/patches/melonds_ds.sh" core "$BUILD/src"
# GitInfo.cmake wants a git checkout: give the copy a one-commit repo so the version string is stable and never stamps OUR repo state.
if [ ! -d "$BUILD/src/.git" ]; then
  (cd "$BUILD/src" && git init -q && git add -A >/dev/null 2>&1 && git -c user.name=parlor -c user.email=parlor@localhost commit -q -m "melonds-ds $PIN" >/dev/null)
fi
export GIT_CEILING_DIRECTORIES="$ROOT/build"
# shellcheck disable=SC2086
cmake -S "$BUILD/src" -B "$BUILD/b" -G Ninja ${TC[@]+"${TC[@]}"} -DCMAKE_BUILD_TYPE=Release \
  -DBUILD_AS_SHARED_LIBRARY=ON -DENABLE_JIT=OFF -DENABLE_OPENGL=OFF -DENABLE_THREADED_RENDERER=ON -DBUILD_TESTING=OFF \
  -DMELONDS_REPOSITORY_TAG="$MELONDS_PIN" -DFETCHCONTENT_BASE_DIR="$BUILD/deps" -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
  >"$BUILD/configure.log" 2>&1 || { tail -40 "$BUILD/configure.log"; exit 1; }
"$ROOT/scripts/patches/melonds_ds.sh" melonds "$BUILD/deps/melonds-src"
cmake --build "$BUILD/b" -j4 -- -k 0 >"$BUILD/build.log" 2>&1 || { tail -40 "$BUILD/build.log"; exit 1; }
LIB="$(find "$BUILD/b" -name 'melondsds_libretro*.dylib' -type f | head -1)"
[ -n "$LIB" ] || { echo "no library produced"; tail -20 "$BUILD/build.log"; exit 1; }
cp "$LIB" "$OUT/melonds_ds_libretro.dylib"
install_name_tool -id "@rpath/melonds_ds_libretro.dylib" "$OUT/melonds_ds_libretro.dylib" 2>/dev/null || true
echo "built $OUT/melonds_ds_libretro.dylib (melonds-ds ${PIN:0:7}, melonDS ${MELONDS_PIN:0:7})"
