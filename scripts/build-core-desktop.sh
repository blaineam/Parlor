#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Build a libretro core for Linux or Windows (run on a GitHub runner: bash on Ubuntu; MSYS2 on Windows, MINGW64 for x64 and
# CLANGARM64 for arm64). Every core Apple ships is built here from the same recipes, the same pins and the same source patches.
# usage: build-core-desktop.sh <core-id> <linux|windows> [outdir]
#   Our own original cores (Cores/<id>/<id>.c) build straight with the C compiler.
#   Makefile cores: recipe from core-recipes.sh, commit from scripts/cores.lock, scripts/patches/<id>.sh, then the core's own
#   libretro makefile through a compiler shim that removes flags the Windows linkers reject and links the C/C++ runtime into
#   the DLL (a core DLL must run on a PC with no MSYS2 or MinGW installed).
#   mgba and melonds_ds use CMake.
# Only ids in shippable-cores.txt are accepted. The result is <outdir>/<id>_libretro.{so,dll} (stripped).
# Environment: JOBS (default: all CPUs), KEEP_BUILD=1 (reuse objects), CC/CXX (override the compilers),
#              PARLOR_CORE_PIN=<sha> (build another commit than cores.lock), PARLOR_REQUIRE_PIN=1 (refuse a floating core).
set -euo pipefail
ID="${1:?usage: build-core-desktop.sh <core-id> <linux|windows> [outdir]}"; OS="${2:-linux}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${3:-$ROOT/build/cores/$OS}"; mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd)"   # absolute: the build changes directory
case "$OS" in linux) EXT=so ;; windows) EXT=dll ;; *) echo "os: linux|windows" >&2; exit 2 ;; esac
grep -qx "$ID" <(grep -v '^#' "$ROOT/scripts/shippable-cores.txt") || { echo "$ID is not in scripts/shippable-cores.txt: it must not be built for a package" >&2; exit 2; }
# shellcheck disable=SC1091
source "$ROOT/scripts/core-recipes.sh"
export PYTHONUTF8=1 PYTHONIOENCODING=utf-8   # patch scripts read upstream sources: UTF-8 even where the console codepage is not
JOBS="${JOBS:-$( (nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4) | head -1)}"
MACHINE="$(uname -m)"; case "$MACHINE" in x86_64|amd64) ARCH=x64 ;; aarch64|arm64) ARCH=arm64 ;; *) ARCH="$MACHINE" ;; esac
case "${MSYSTEM:-}" in CLANGARM64) ARCH=arm64 ;; MINGW64|CLANG64|UCRT64) ARCH=x64 ;; esac   # an arm64 runner's MSYS2 runs emulated and reports x86_64
if [ "$OS" = windows ]; then
  # MSYS2: CLANGARM64 has clang only; MINGW64 has gcc. CC/CXX from the environment win over both.
  if [ -z "${CC:-}" ]; then if [ "$ARCH" = x64 ] && command -v gcc >/dev/null 2>&1; then CC=gcc; CXX=g++; else CC=clang; CXX=clang++; fi; fi
else
  CC="${CC:-gcc}"
fi
# These three crash or misbehave when gcc 13 optimises them on Linux (stack traces in the boot log), and run correctly built by
# clang, which is what the Apple and Android builds use.
if [ "$OS" = linux ] && [ -z "${PARLOR_KEEP_GCC:-}" ] && command -v clang >/dev/null 2>&1; then
  case "$ID" in stella|mednafen_supergrafx|uzem) CC=clang; CXX=clang++ ;; esac
fi
if [ -z "${CXX:-}" ]; then case "$CC" in clang*) CXX=clang++ ;; *) CXX=g++ ;; esac; fi
export CC CXX
export GIT_CEILING_DIRECTORIES="$ROOT/build"   # the build copies live inside this repo: no core may stamp OUR git state into its version string
strip_tool() { case "$CC" in clang*) if command -v llvm-strip >/dev/null 2>&1; then llvm-strip "$@"; else strip "$@"; fi ;; *) strip "$@" ;; esac; }
faillog() { grep -nE ' error:|ld.lld: error|Error:|undefined (reference|symbol)|fatal error|No such file|\*\*\*' "$1" | cut -c1-300 | head -40; echo '--- tail'; tail -12 "$1" | cut -c1-300; }
finish() {
  # Debugging a crash on Windows arm64 (the boot test resolves names through DbgHelp): keep the symbols for these two for now.
  case "$ID-$OS-$ARCH" in ppsspp-windows-arm64|bsnes-windows-arm64) echo "built $1 (symbols kept)"; return 0 ;; esac
  strip_tool --strip-unneeded "$1" 2>/dev/null || strip_tool -S "$1" 2>/dev/null || true
  echo "built $1 ($(wc -c <"$1" | tr -d ' ') bytes, $OS-$ARCH${2:+, $2})"
}

# ---- our own original cores -------------------------------------------------------------------------------------------
case "$ID" in
  mupen64plus_next) CDEFS="-DNO_ASM" ;;   # interpreter: no dynarec linkage (dyna_jump and friends)
  bumperbash|sliceshowdown|pizzapuck|toppingpanic)
    if [ "$OS" = windows ]; then
      $CC -std=c99 -O2 -Wall -Wextra -shared -static -static-libgcc -DRETRO_API='__declspec(dllexport)' "$ROOT/Cores/$ID/$ID.c" -o "$OUT/${ID}_libretro.$EXT" -lm
    else
      $CC -std=c99 -O2 -Wall -Wextra -Werror -fPIC -shared -fvisibility=hidden -fno-strict-aliasing "$ROOT/Cores/$ID/$ID.c" -o "$OUT/${ID}_libretro.$EXT" -lm
    fi
    finish "$OUT/${ID}_libretro.$EXT" local; exit 0 ;;
esac

# ---- upstream cores: pinned checkout ------------------------------------------------------------------------------------
recipe "$ID"   # REPO PIN SUBDIR MAKEFILE MAKEARGS CDEFS
CDEFS=""       # the Apple recipe's CDEFS (-DTVOS and friends) are for Apple targets only
pin="${PARLOR_CORE_PIN:-$(grep -E "^$ID " "$ROOT/scripts/cores.lock" 2>/dev/null | awk '{print $2}' | head -1 || true)}"
if [ -z "$pin" ]; then
  [ -z "${PARLOR_REQUIRE_PIN:-}" ] || { echo "$ID has no pin in scripts/cores.lock: a release build refuses a floating core" >&2; exit 1; }
  echo "UNPINNED: $ID builds the default branch tip; record a commit in scripts/cores.lock" >&2
fi
SRC="$ROOT/build/core-src/$ID"
if [ ! -d "$SRC/.git" ]; then mkdir -p "$ROOT/build/core-src"; git clone -q "$REPO" "$SRC"; fi
if [ -n "$pin" ]; then
  git -C "$SRC" cat-file -e "$pin^{commit}" 2>/dev/null || git -C "$SRC" fetch -q origin "$pin" 2>/dev/null || git -C "$SRC" fetch -q --unshallow origin 2>/dev/null || git -C "$SRC" fetch -q origin
  git -C "$SRC" checkout -q -f "$pin"
else
  git -C "$SRC" fetch -q origin && git -C "$SRC" checkout -q -f FETCH_HEAD
fi
[ "$ID" = melonds_ds ] || git -C "$SRC" submodule update -q --init --recursive 2>/dev/null || true
SHA="$(git -C "$SRC" rev-parse HEAD)"
BUILD="$ROOT/build/core-build/$OS-$ARCH/$ID"
[ -n "${KEEP_BUILD:-}" ] || rm -rf "$BUILD"
mkdir -p "$BUILD"
# Out-of-tree copy without .git: the pinned checkout stays pristine, patches apply to the copy, and a core never stamps OUR repo state.
( cd "$SRC" && tar --exclude=.git -cf - . ) | ( cd "$BUILD" && tar -xf - )
# libco picks its aarch64 context switch (mmap, mprotect) before it looks at _WIN32, so Windows on Arm would not build.
# Most cores only need coroutines, so they take the fibre version there. bsnes keeps its save states in the coroutine stacks
# (co_serializable, co_derive), which fibres cannot do, so it keeps the aarch64 assembly and puts the switch code in .text.
if [ "$OS" = windows ]; then
  find "$BUILD" -name libco.c -print0 | while IFS= read -r -d '' f; do
    if [ "$ID" = bsnes ]; then
      python3 - "$(dirname "$f")/aarch64.c" <<'PY'
import sys
p=sys.argv[1]; s=open(p).read()
s=s.replace("#ifdef LIBCO_MPROTECT\n  #include <unistd.h>\n  #include <sys/mman.h>\n#endif","#if defined(LIBCO_MPROTECT) && !defined(_WIN32)\n  #include <unistd.h>\n  #include <sys/mman.h>\n#endif",1)
s=s.replace("#ifdef LIBCO_MPROTECT\n  alignas(4096)\n#else\n  section(text)\n#endif","#if defined(_WIN32)\n  __attribute__((section(\".text\")))\n#elif defined(LIBCO_MPROTECT)\n  alignas(4096)\n#else\n  section(text)\n#endif",1)
s=s.replace("static void co_init() {\n  #ifdef LIBCO_MPROTECT","static void co_init() {\n  #if defined(LIBCO_MPROTECT) && !defined(_WIN32)",1)
s=s.replace("#include \"settings.h\"\n","#include \"settings.h\"\n#ifdef _WIN32\n  #include <windows.h>\n#endif\n",1)
s=s.replace("static void co_init() {\n","static void co_init() {\n  #ifdef _WIN32\n  { DWORD old; VirtualProtect((void*)co_swap_function, sizeof co_swap_function, PAGE_EXECUTE_READ, &old); FlushInstructionCache(GetCurrentProcess(), (void*)co_swap_function, sizeof co_swap_function); }\n  #endif\n",1)
assert "defined(_WIN32)" in s and s.count("_WIN32")>=3
open(p,'w').write(s)
PY
    else
      sed -i.bak -E 's/^([[:space:]]*#[[:space:]]*elif[[:space:]]+defined\(__aarch64__\))[[:space:]]*$/\1 \&\& !defined(_WIN32)/' "$f" && rm -f "$f.bak"
    fi
  done
fi
if [ "$ID" != melonds_ds ] && [ -x "$ROOT/scripts/patches/$ID.sh" ]; then "$ROOT/scripts/patches/$ID.sh" "$BUILD"; fi

# ---- per-core desktop arguments ----------------------------------------------------------------------------------------------------------
# The Apple recipe in core-recipes.sh targets arm64 Macs and iOS; desktop picks the matching switches here.
DARGS=""
case "$ID" in
  mupen64plus_next) CDEFS="-DNO_ASM" ;;   # interpreter: no dynarec linkage (dyna_jump and friends)
  # Windows arm64: the arm64 GTE/LZMA assembler is Mach-O/ELF only, so ARCH=generic selects the C versions (the same GPU, "unai", as everywhere).
  pcsx_rearmed) DARGS="HAVE_CHD=1"; [ "$OS" = windows ] && [ "$ARCH" = arm64 ] && DARGS="$DARGS ARCH=generic" ;;
  virtualjaguar) [ "$ARCH" = arm64 ] && DARGS="BLITTER_SIMD=neon" ;;
  ppsspp)
    # Interpreters only (the host answers GET_JIT_CAPABLE=false and scripts/patches/ppsspp.sh forces the IR interpreter), so
    # the architecture is the machine's own; the recompiler sources still build because the architecture's code links them.
    MAKEARGS=""
    if [ "$ARCH" = arm64 ]; then DARGS="TARGET_ARCH=arm64 WITH_DYNAREC=1"; CDEFS="-DPNG_ARM_NEON_OPT=0 -DZSTD_DISABLE_ASM=1"; else DARGS="TARGET_ARCH=x86_64 WITH_DYNAREC=1"; CDEFS="-DZSTD_DISABLE_ASM=1"; fi ;;
esac
PLAT=unix; [ "$OS" = windows ] && PLAT=win

# ---- the compiler shim -------------------------------------------------------------------------------------------------
# Strips what a PE linker rejects, adds the waivers modern compilers need for old C, and links the runtime statically into
# the DLL (no libgcc / libstdc++ / libwinpthread / libc++ DLLs to ship or to miss).
SHIM="$ROOT/build/shims/$OS-$ARCH"; mkdir -p "$SHIM/inc"
: > "$SHIM/inc/arm64intr.h"   # clang's <arm64intr.h> forwards to a header only MSVC ships; MinGW-clang needs none of it
case "$OS" in windows) LINKRT="-static -static-libgcc -static-libstdc++ -lversion -liphlpapi -lws2_32 -lwinmm"; case "$CC" in clang*) LINKRT="$LINKRT -lwinpthread" ;; esac ;; *) LINKRT="-static-libgcc -static-libstdc++" ;; esac
for tool in cc cxx; do
  real="$CC"; EXTRA="-std=gnu17 -Wno-implicit-function-declaration -Wno-int-conversion -Wno-incompatible-pointer-types -Wno-return-type -Wno-implicit-int -Wno-error -fno-strict-aliasing -fwrapv $CDEFS"
  [ "$tool" = cxx ] && { real="$CXX"; EXTRA="-Wno-deprecated-declarations -Wno-error -Wno-narrowing -Wno-c++11-narrowing -fno-strict-aliasing -fwrapv $CDEFS"; [ "$OS" = windows ] && EXTRA="$EXTRA -fpermissive"; case "$CXX" in clang*) EXTRA="$EXTRA -include algorithm -include cstdint -include cstring -include cstdlib -include cfloat -include cmath -include climits -Wno-invalid-specialization -Wno-mismatched-tags -I$SHIM/inc" ;; esac; }   # libc++ includes less than libstdc++ did
  cat > "$SHIM/$tool" <<SH
#!/bin/bash
args=(); shared=0
for a in "\$@"; do
  case "\$a" in
    -lrt|-lpthread|-lgomp|-fopenmp|-fopenmp=*|-march=native|-mtune=native|-Wl,--no-undefined|-Wl,-no-undefined|-Wl,--no-allow-shlib-undefined|-Wl,--version-script=*|-Wl,-version-script=*|-Wl,--no-as-needed|-Wl,-soname=*|-Wl,-z,*) ;;
    -shared) shared=1; args+=("\$a") ;;
    *) args+=("\$a") ;;
  esac
done
LINK=""; [ \$shared = 1 ] && LINK="$LINKRT"
exec "$real" $EXTRA "\${args[@]}" \$LINK
SH
  chmod +x "$SHIM/$tool"
done

# ---- CMake cores ----------------------------------------------------------------------------------------------------------------
CMXX=""; case "$CXX" in clang*) CMXX="-include algorithm -include cstdint -include cstring -include cstdlib -include cfloat -include cmath -include climits -Wno-invalid-specialization -Wno-mismatched-tags" ;; esac
GEN=Ninja; command -v ninja >/dev/null 2>&1 || GEN="Unix Makefiles"
case "$ID" in
  mgba)
    cmake -S "$BUILD" -B "$BUILD/b" -G "$GEN" -DCMAKE_C_COMPILER="$CC" -DCMAKE_CXX_COMPILER="$CXX" -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DCMAKE_POSITION_INDEPENDENT_CODE=ON -DCMAKE_SHARED_LINKER_FLAGS="$LINKRT" \
      -DCMAKE_C_FLAGS="-Wno-implicit-function-declaration -Wno-int-conversion -Wno-incompatible-pointer-types" -DCMAKE_CXX_FLAGS="$CMXX" \
      -DBUILD_LIBRETRO=ON -DSKIP_LIBRARY=ON -DBUILD_QT=OFF -DBUILD_SDL=OFF -DBUILD_GL=OFF -DBUILD_GLES2=OFF \
      -DBUILD_GLES3=OFF -DBUILD_SHARED=ON -DBUILD_STATIC=OFF -DUSE_LIBZIP=OFF -DUSE_MINIZIP=OFF -DUSE_PNG=OFF \
      -DUSE_ZLIB=OFF -DUSE_SQLITE3=OFF -DUSE_LZMA=OFF -DUSE_FFMPEG=OFF -DUSE_EPOXY=OFF -DUSE_DISCORD_RPC=OFF \
      -DUSE_EDITLINE=OFF -DM_CORE_GBA=ON -DM_CORE_GB=ON -DENABLE_SCRIPTING=OFF >"$BUILD/configure.log" 2>&1 || { faillog "$BUILD/configure.log"; exit 1; }
    cmake --build "$BUILD/b" -j"$JOBS" >"$BUILD/build.log" 2>&1 || { faillog "$BUILD/build.log"; exit 1; }
    LIB="$(find "$BUILD/b" -name "*mgba_libretro*.$EXT" -type f | head -1)"
    [ -n "$LIB" ] || { echo "no library produced"; faillog "$BUILD/build.log"; exit 1; }
    cp "$LIB" "$OUT/${ID}_libretro.$EXT"; finish "$OUT/${ID}_libretro.$EXT" "$SHA"; exit 0 ;;
  melonds_ds)
    # JesseTG/melonds-ds (GPL-3.0), CMake + FetchContent. Software renderer only, JIT off, no direct (libpcap) Wi-Fi: the same
    # configuration the Apple build ships (scripts/build-core-melonds-ds.sh), so behaviour and saves agree across platforms.
    MELONDS_PIN=16f127dbb587a73371827ce79689c5d237c4b59b   # JesseTG/melonDS jtg/fix-uninitialized-opengl (same pin as Apple)
    "$ROOT/scripts/patches/melonds_ds.sh" core "$BUILD"
    ( cd "$BUILD" && git init -q && git add -A >/dev/null 2>&1 && git -c user.name=parlor -c user.email=parlor@localhost commit -q -m "melonds-ds $SHA" >/dev/null )
    export GIT_CEILING_DIRECTORIES="$ROOT/build"
    cmake -S "$BUILD" -B "$BUILD/b" -G "$GEN" -DCMAKE_C_COMPILER="$CC" -DCMAKE_CXX_COMPILER="$CXX" -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_SHARED_LINKER_FLAGS="$LINKRT" -DCMAKE_C_FLAGS="-Wno-implicit-function-declaration -Wno-int-conversion -Wno-incompatible-pointer-types" -DCMAKE_CXX_FLAGS="$CMXX" \
      -DBUILD_AS_SHARED_LIBRARY=ON -DENABLE_JIT=OFF -DENABLE_OPENGL=OFF -DENABLE_THREADED_RENDERER=ON -DBUILD_TESTING=OFF \
      -DMELONDS_REPOSITORY_TAG="$MELONDS_PIN" -DFETCHCONTENT_BASE_DIR="$BUILD/deps" -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
      >"$BUILD/configure.log" 2>&1 || { faillog "$BUILD/configure.log"; exit 1; }
    "$ROOT/scripts/patches/melonds_ds.sh" melonds "$BUILD/deps/melonds-src"
    cmake --build "$BUILD/b" -j"$JOBS" >"$BUILD/build.log" 2>&1 || { faillog "$BUILD/build.log"; exit 1; }
    LIB="$(find "$BUILD/b" -name "*melondsds_libretro*.$EXT" -type f | head -1)"
    [ -n "$LIB" ] || { echo "no library produced"; faillog "$BUILD/build.log"; exit 1; }
    cp "$LIB" "$OUT/${ID}_libretro.$EXT"; finish "$OUT/${ID}_libretro.$EXT" "$SHA"; exit 0 ;;
esac

# ---- Makefile cores ---------------------------------------------------------------------------------------------------------------------
cd "$BUILD/$SUBDIR"
AR_TOOL=ar; case "$CC" in clang*) command -v llvm-ar >/dev/null 2>&1 && AR_TOOL=llvm-ar ;; esac
MAKE=make; command -v make >/dev/null 2>&1 || MAKE=mingw32-make
# shellcheck disable=SC2086
$MAKE -f "$MAKEFILE" -j"$JOBS" platform=$PLAT CC="$SHIM/cc" CXX="$SHIM/cxx" AR="$AR_TOOL" $MAKEARGS $DARGS >"$BUILD/build.log" 2>&1 || { faillog "$BUILD/build.log"; exit 1; }
LIB="$(find . -maxdepth 3 -name "*_libretro*.$EXT" -type f | head -1 || true)"
[ -n "$LIB" ] || LIB="$(find . -maxdepth 3 -name "*.$EXT" -type f | head -1 || true)"
[ -n "$LIB" ] || { echo "no library produced"; faillog "$BUILD/build.log"; exit 1; }
cp "$LIB" "$OUT/${ID}_libretro.$EXT"
finish "$OUT/${ID}_libretro.$EXT" "$SHA"
