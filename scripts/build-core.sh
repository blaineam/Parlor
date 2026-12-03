#!/bin/bash
# Build a libretro core for an Apple SDK without per-core Makefile patches.
# usage: build-core.sh <core-id> <sdk>   sdk: iphonesimulator|iphoneos|macosx|appletvsimulator|appletvos
# Makefile-based cores are driven through a compiler shim that retargets clang to the SDK and
# strips Linux/macOS-only linker flags. mGBA uses CMake (scripts/build-core-mgba.sh).
set -euo pipefail
ID="$1"; SDK="${2:-iphonesimulator}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/build/cores/$SDK"; mkdir -p "$OUT"
RECIPES="$ROOT/scripts/core-recipes.sh"
# shellcheck disable=SC1090
source "$RECIPES"
recipe "$ID"   # sets REPO PIN SUBDIR MAKEFILE MAKEARGS LIBNAME
if [ "$ID" = mgba ]; then exec "$ROOT/scripts/build-core-mgba.sh" "$SDK"; fi
case "$ID" in bumperbash|sliceshowdown|pizzapuck|toppingpanic) # our own original no-content cores, built straight from Cores/<id>/<id>.c

  case "$SDK" in
    iphonesimulator) T="arm64-apple-ios17.0-simulator" ;; iphoneos) T="arm64-apple-ios17.0" ;; macosx) T="arm64-apple-macos14.0" ;;
    appletvsimulator) T="arm64-apple-tvos17.0-simulator" ;; appletvos) T="arm64-apple-tvos17.0" ;; *) exit 2 ;;
  esac
  mkdir -p "$OUT"
  clang -std=c99 -O2 -Wall -Wextra -Werror -fvisibility=hidden -fno-strict-aliasing -dynamiclib -target "$T" -isysroot "$(xcrun --sdk "$SDK" --show-sdk-path)" \
    "$ROOT/Cores/$ID/$ID.c" -o "$OUT/${ID}_libretro.dylib"
  echo "built $OUT/${ID}_libretro.dylib"; exit 0 ;;
esac

case "$SDK" in
  iphonesimulator) TARGET="arm64-apple-ios17.0-simulator" ;;
  iphoneos) TARGET="arm64-apple-ios17.0" ;;
  macosx) TARGET="arm64-apple-macos14.0" ;;
  appletvsimulator) TARGET="arm64-apple-tvos17.0-simulator" ;;
  appletvos) TARGET="arm64-apple-tvos17.0" ;;
  *) echo "unknown sdk"; exit 2 ;;
esac
SYSROOT="$(xcrun --sdk "$SDK" --show-sdk-path)"
SRC="$ROOT/build/core-src/$ID"
if [ ! -d "$SRC/.git" ]; then
  mkdir -p "$ROOT/build/core-src"
  git clone -q --recurse-submodules --shallow-submodules "$REPO" "$SRC"
fi
git -C "$SRC" fetch -q --depth 1 origin "$PIN" 2>/dev/null || true
git -C "$SRC" checkout -q "$PIN" 2>/dev/null || git -C "$SRC" checkout -q FETCH_HEAD
git -C "$SRC" submodule update -q --init --recursive --depth 1 2>/dev/null || true
BUILD="$ROOT/build/core-build/$SDK/$ID"
if [ "${KEEP_BUILD:-0}" != 1 ] || [ ! -d "$BUILD" ]; then rm -rf "$BUILD"; mkdir -p "$BUILD"; cp -R "$SRC/." "$BUILD/"; fi   # KEEP_BUILD=1 resumes an interrupted build   # out-of-tree so SDKs never share objects
SHIM="$ROOT/build/shims/$SDK"; mkdir -p "$SHIM"
for tool in cc cxx; do
  real=clang; EXTRA="-std=gnu99 -Wno-implicit-function-declaration -Wno-int-conversion -Dfdopen=fdopen $CDEFS"; [ "$tool" = cxx ] && { real=clang++; EXTRA='-Wno-invalid-specialization -Wno-deprecated-declarations'; }
  cat > "$SHIM/$tool" <<SH
#!/bin/bash
args=(); skip=0
for a in "\$@"; do
  if [ \$skip = 1 ]; then skip=0; continue; fi
  case "\$a" in
    -arch) skip=1 ;;
    -isysroot) skip=1 ;;
    -mmacosx-version-min=*|-miphoneos-version-min=*|-mtvos-version-min=*|-march=native|-mcpu=*|-mtune=*) ;;
    -Wl,--version-script=*|-Wl,-version-script=*|-fopenmp|-lgomp|-lrt|-fopenmp=*|-Wl,--no-undefined|-Wl,-no-undefined|-Wl,--as-needed|-Wl,-Bsymbolic|-Wl,--gc-sections|-Wl,--no-as-needed|-Wl,-soname=*|-Wl,--no-allow-shlib-undefined|-Wl,-z,*) ;;
    -std=gnu99|-std=c99|-std=c11) ;;
    -shared) args+=(-dynamiclib -Wl,-undefined,dynamic_lookup) ;;
    *) args+=("\$a") ;;
  esac
done
exec $real $EXTRA -target $TARGET -isysroot "$SYSROOT" "\${args[@]}"
SH
  chmod +x "$SHIM/$tool"
done
( cd "$BUILD" && [ -z "${PREPATCH:-}" ] || eval "$PREPATCH" )   # build-tree-only fixes (macOS has no <malloc.h>)
[ -d "$BUILD/shim-inc" ] && export C_INCLUDE_PATH="$BUILD/shim-inc" CPLUS_INCLUDE_PATH="$BUILD/shim-inc"
cd "$BUILD/$SUBDIR"
MAKEARGS="${MAKEARGS//@CXX@/$SHIM/cxx}"; MAKEARGS="${MAKEARGS//@CC@/$SHIM/cc}"
# shellcheck disable=SC2086
make -f "$MAKEFILE" -j4 platform=$PLATFORM CC="$SHIM/cc" CXX="$SHIM/cxx" AR=ar $MAKEARGS >"$BUILD/build.log" 2>&1 || { tail -30 "$BUILD/build.log"; exit 1; }
LIB="$(ls -t ./*_libretro*.so ./*_libretro*.dylib ./*.dylib ./*.so 2>/dev/null | head -1 || true)"
[ -n "$LIB" ] || { echo "no library produced"; tail -20 "$BUILD/build.log"; exit 1; }
cp "$LIB" "$OUT/${ID}_libretro.dylib"
echo "built $OUT/${ID}_libretro.dylib ($(git -C "$SRC" rev-parse --short HEAD))"
