#!/bin/bash
# Build a libretro core as an Android .so (CMake + NDK toolchain). Spike: mGBA (MPL-2.0).
# usage: build-core-android.sh [mgba] [arm64-v8a|x86_64]
# Output: Android/Parlor/app/src/main/jniLibs/<abi>/lib<id>_libretro.so (cores ship as JNI libs; never downloaded)
set -euo pipefail
ID="${1:-mgba}"; ABI="${2:-arm64-v8a}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/android-env.sh"
[ "$ID" = mgba ] || { echo "only mgba is wired for Android so far (see docs/ANDROID.md)"; exit 2; }
PIN=1cf9aba08f86ce07e855cb255bfc254c56e24cd8
SRC="$ROOT/build/src/mgba"
if [ ! -d "$SRC/.git" ]; then mkdir -p "$ROOT/build/src"; git clone -q https://github.com/libretro/mgba.git "$SRC"; fi
git -C "$SRC" checkout -q "$PIN"
B="$ROOT/build/android/core-$ID-$ABI"
JOBS="${JOBS:-4}"
cmake -S "$SRC" -B "$B" -G "Unix Makefiles" \
  -DCMAKE_TOOLCHAIN_FILE="$ANDROID_NDK_HOME/build/cmake/android.toolchain.cmake" -DANDROID_ABI="$ABI" -DANDROID_PLATFORM=android-$API \
  -DCMAKE_BUILD_TYPE=Release -DANDROID_SUPPORT_FLEXIBLE_PAGE_SIZES=ON -DBUILD_LIBRETRO=ON -DSKIP_LIBRARY=ON -DBUILD_QT=OFF -DBUILD_SDL=OFF -DBUILD_GL=OFF -DBUILD_GLES2=OFF \
  -DBUILD_GLES3=OFF -DBUILD_SHARED=ON -DBUILD_STATIC=OFF -DUSE_LIBZIP=OFF -DUSE_MINIZIP=OFF -DUSE_PNG=OFF \
  -DUSE_ZLIB=OFF -DUSE_SQLITE3=OFF -DUSE_LZMA=OFF -DUSE_FFMPEG=OFF -DUSE_EPOXY=OFF -DUSE_DISCORD_RPC=OFF \
  -DUSE_EDITLINE=OFF -DM_CORE_GBA=ON -DM_CORE_GB=ON -DENABLE_SCRIPTING=OFF >/dev/null
cmake --build "$B" -j"$JOBS" >/dev/null
OUT="$ROOT/Android/Parlor/app/src/main/jniLibs/$ABI"; mkdir -p "$OUT"
LIB="$(ls "$B"/mgba_libretro*.so | head -1)"
cp "$LIB" "$OUT/libmgba_libretro.so"
"$NDK_BIN/llvm-strip" --strip-unneeded "$OUT/libmgba_libretro.so"
echo "built $OUT/libmgba_libretro.so"
