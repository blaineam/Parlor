#!/bin/bash
# Build the mGBA libretro core (MPL-2.0) as a dylib for an Apple SDK.
# usage: build-core-mgba.sh iphonesimulator|iphoneos|macosx
set -euo pipefail
SDK="${1:-iphonesimulator}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PIN=1cf9aba08f86ce07e855cb255bfc254c56e24cd8
SRC="$ROOT/build/src/mgba"
OUT="$ROOT/build/cores/$SDK"
if [ ! -d "$SRC/.git" ]; then
  mkdir -p "$ROOT/build/src"
  git clone -q https://github.com/libretro/mgba.git "$SRC"
fi
git -C "$SRC" checkout -q "$PIN"
case "$SDK" in
  macosx) SYS=() ;;
  appletv*) SYS=(-DCMAKE_SYSTEM_NAME=tvOS) ;;
  *) SYS=(-DCMAKE_SYSTEM_NAME=iOS) ;;
esac
# Out-of-tree copy so the pinned checkout stays pristine and scripts/patches/mgba.sh (deterministic remote-play mode) applies.
BUILD="$ROOT/build/core-build/$SDK/mgba"
export GIT_CEILING_DIRECTORIES="$ROOT/build"   # the copy lives inside this repo: keep mGBA from stamping OUR git state into its version string
rm -rf "$BUILD"; mkdir -p "$BUILD"
rsync -a --exclude '.git' --exclude 'b-*' "$SRC/." "$BUILD/"
"$ROOT/scripts/patches/mgba.sh" "$BUILD"
cmake -S "$BUILD" -B "$BUILD/b" -G "Unix Makefiles" ${SYS[@]+"${SYS[@]}"} \
  -DCMAKE_OSX_SYSROOT="$SDK" -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=$([ "$SDK" = macosx ] && echo 14.0 || echo 17.0) \
  -DBUILD_LIBRETRO=ON -DSKIP_LIBRARY=ON -DBUILD_QT=OFF -DBUILD_SDL=OFF -DBUILD_GL=OFF -DBUILD_GLES2=OFF \
  -DBUILD_GLES3=OFF -DBUILD_SHARED=ON -DBUILD_STATIC=OFF -DUSE_LIBZIP=OFF -DUSE_MINIZIP=OFF -DUSE_PNG=OFF \
  -DUSE_ZLIB=OFF -DUSE_SQLITE3=OFF -DUSE_LZMA=OFF -DUSE_FFMPEG=OFF -DUSE_EPOXY=OFF -DUSE_DISCORD_RPC=OFF \
  -DUSE_EDITLINE=OFF -DM_CORE_GBA=ON -DM_CORE_GB=ON -DENABLE_SCRIPTING=OFF >/dev/null
cmake --build "$BUILD/b" -j8 >/dev/null
mkdir -p "$OUT"
cp "$BUILD/b/mgba_libretro.dylib" "$OUT/mgba_libretro.dylib"
echo "built $OUT/mgba_libretro.dylib"
