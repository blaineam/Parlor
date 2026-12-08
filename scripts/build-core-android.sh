#!/bin/bash
# Build a libretro core as an Android .so with the NDK (stripped, 16 KB page aligned).
# usage: build-core-android.sh <core-id> [arm64-v8a|x86_64]
#   Makefile cores: recipe from scripts/core-recipes.sh, driven through an NDK clang shim (platform=unix).
#   mgba: CMake + NDK toolchain. Parlor Arcade cores: Cores/<id>/<id>.c compiled directly.
# Output: Android/Parlor/app/src/main/jniLibs/<abi>/lib<id>_libretro.so (cores ship as JNI libs; never downloaded)
# Pins: scripts/android-core-pins.txt ("<id> <sha>"); a core without a pin builds the default branch tip
# and prints the SHA so it can be recorded. Only cores listed in scripts/shippable-cores.txt may be built.
set -euo pipefail
ID="${1:?usage: build-core-android.sh <core-id> [abi]}"; ABI="${2:-arm64-v8a}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/android-env.sh"
source "$ROOT/scripts/core-recipes.sh"
grep -qx "$ID" <(grep -v '^#' "$ROOT/scripts/shippable-cores.txt") || { echo "$ID is not in scripts/shippable-cores.txt" >&2; exit 2; }
recipe "$ID"
JOBS="${JOBS:-4}"
TRIPLE="$(abi_target "$ABI")"
CCBIN="$NDK_BIN/${TRIPLE}$API-clang"; CXXBIN="$NDK_BIN/${TRIPLE}$API-clang++"
OUTDIR="$ROOT/Android/Parlor/app/src/main/jniLibs/$ABI"; mkdir -p "$OUTDIR"
OUT="$OUTDIR/lib${ID}_libretro.so"
PAGE="-Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384"
finish() {
  "$NDK_BIN/llvm-strip" --strip-unneeded "$OUT"
  python3 -I - "$OUT" "$NDK_BIN/llvm-readelf" <<'PY' || { echo "FAIL: $OUT is not 16 KB aligned" >&2; rm -f "$OUT"; exit 1; }
import subprocess, sys
for l in subprocess.run([sys.argv[2], "-lW", sys.argv[1]], capture_output=True, text=True).stdout.splitlines():
    f = l.split()
    if f and f[0] == "LOAD" and int(f[-1], 16) < 0x4000: sys.exit(1)
PY
  echo "built $OUT ($(wc -c <"$OUT" | tr -d ' ') bytes, 16 KB aligned${SHA:+, $SHA})"
}

case "$ID" in
  bumperbash|sliceshowdown|pizzapuck|toppingpanic)
    SHA=local
    "$CCBIN" -std=c99 -O2 -Wall -Wextra -Werror -fPIC -fvisibility=hidden -fno-strict-aliasing -shared $PAGE \
      "$ROOT/Cores/$ID/$ID.c" -o "$OUT" -lm
    finish; exit 0 ;;
esac

# Android-only make args per core (the Apple recipe stays untouched).
ANDROID_MAKEARGS=""
ANDROID_LIBS=""   # extra libraries for the final shared-library link only
case "$ID" in
  pcsx_rearmed) ANDROID_MAKEARGS="HAVE_CHD=1" ;;
  atari800) ANDROID_LIBS="-llog" ;;   # the core logs through __android_log_write (it picks the Android log backend itself)
  virtualjaguar) ANDROID_MAKEARGS="BLITTER_SIMD=neon" ;;   # the Makefile guesses SSE2 from the Linux host; the target is arm64
esac
PIN_FILE="$ROOT/scripts/android-core-pins.txt"
pin="$(grep -E "^$ID " "$PIN_FILE" 2>/dev/null | awk '{print $2}' || true)"
SRC="$ROOT/build/src/$ID"
if [ ! -d "$SRC/.git" ]; then mkdir -p "$ROOT/build/src"; git clone -q "$REPO" "$SRC"; fi
if [ -n "$pin" ]; then
  git -C "$SRC" cat-file -e "$pin^{commit}" 2>/dev/null || git -C "$SRC" fetch -q origin "$pin" 2>/dev/null || git -C "$SRC" fetch -q --unshallow origin 2>/dev/null || git -C "$SRC" fetch -q origin
  git -C "$SRC" checkout -q -f "$pin"
else
  git -C "$SRC" fetch -q origin && git -C "$SRC" checkout -q -f FETCH_HEAD
fi
git -C "$SRC" submodule update -q --init --recursive 2>/dev/null || true
SHA="$(git -C "$SRC" rev-parse HEAD)"
[ -n "$pin" ] || echo "UNPINNED: add '$ID $SHA' to scripts/android-core-pins.txt"

if [ "$ID" = mgba ]; then
  B="$ROOT/build/android/core-$ID-$ABI"
  cmake -S "$SRC" -B "$B" -G "Unix Makefiles" \
    -DCMAKE_TOOLCHAIN_FILE="$ANDROID_NDK_HOME/build/cmake/android.toolchain.cmake" -DANDROID_ABI="$ABI" -DANDROID_PLATFORM=android-$API \
    -DCMAKE_BUILD_TYPE=Release -DANDROID_SUPPORT_FLEXIBLE_PAGE_SIZES=ON -DBUILD_LIBRETRO=ON -DSKIP_LIBRARY=ON -DBUILD_QT=OFF -DBUILD_SDL=OFF -DBUILD_GL=OFF -DBUILD_GLES2=OFF \
    -DBUILD_GLES3=OFF -DBUILD_SHARED=ON -DBUILD_STATIC=OFF -DUSE_LIBZIP=OFF -DUSE_MINIZIP=OFF -DUSE_PNG=OFF \
    -DUSE_ZLIB=OFF -DUSE_SQLITE3=OFF -DUSE_LZMA=OFF -DUSE_FFMPEG=OFF -DUSE_EPOXY=OFF -DUSE_DISCORD_RPC=OFF \
    -DUSE_EDITLINE=OFF -DM_CORE_GBA=ON -DM_CORE_GB=ON -DENABLE_SCRIPTING=OFF >/dev/null 2>&1
  cmake --build "$B" -j"$JOBS" >/dev/null 2>&1
  cp "$(ls "$B"/mgba_libretro*.so | head -1)" "$OUT"
  finish; exit 0
fi

# ---- Makefile cores: copy out of tree, compile through a shim that cleans host-specific flags ----
BUILD="$ROOT/build/android/core-build/$ABI/$ID"
rm -rf "$BUILD"; mkdir -p "$BUILD"; cp -R "$SRC/." "$BUILD/"
[ -x "$ROOT/scripts/patches/$ID.sh" ] && "$ROOT/scripts/patches/$ID.sh" "$BUILD"   # the same source patches the Apple builds carry (save-state and host-command fixes)
SHIM="$ROOT/build/android/shims/$ABI"; mkdir -p "$SHIM"
for tool in cc cxx; do
  real="$CCBIN"; EXTRA="-fPIC -Wno-implicit-function-declaration -Wno-int-conversion -Wno-error $CDEFS"
  [ "$tool" = cxx ] && { real="$CXXBIN"; EXTRA="-fPIC -Wno-deprecated-declarations -Wno-error"; }
  cat > "$SHIM/$tool" <<SH
#!/bin/bash
args=()
for a in "\$@"; do
  case "\$a" in
    -lrt|-lpthread|-lgomp|-fopenmp|-fopenmp=*|-march=native|-mtune=native|-Wl,--no-undefined|-Wl,-no-undefined|-Wl,--no-allow-shlib-undefined) ;;
    *) args+=("\$a") ;;
  esac
done
link=""; for a in "\${args[@]}"; do [ "\$a" = "-shared" ] && link="$ANDROID_LIBS"; done
exec "$real" $EXTRA $PAGE -static-libstdc++ -Wno-unused-command-line-argument "\${args[@]}" \$link
SH
  chmod +x "$SHIM/$tool"
done
cd "$BUILD/$SUBDIR"
AR="$NDK_BIN/llvm-ar"
# shellcheck disable=SC2086
make -f "$MAKEFILE" -j"$JOBS" platform=unix CC="$SHIM/cc" CXX="$SHIM/cxx" AR="$AR" $ANDROID_MAKEARGS $MAKEARGS >"$BUILD/build.log" 2>&1 || { tail -40 "$BUILD/build.log"; exit 1; }
LIB="$(ls -t ./*_libretro*.so ./*.so 2>/dev/null | head -1 || true)"
[ -n "$LIB" ] || { echo "no library produced"; tail -20 "$BUILD/build.log"; exit 1; }
cp "$LIB" "$OUT"
finish
