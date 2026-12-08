#!/bin/bash
# Source patches applied to the out-of-tree copy of Mupen64Plus-Next before building (usage: $0 <build-dir>).
set -euo pipefail
B="$1"
# BSD sed (macOS) wants -i '', GNU sed (Linux, MSYS2) wants -i alone.
sedi() { if sed --version >/dev/null 2>&1; then sed -i "$@"; else sed -i "" "$@"; fi; }
# Bundled libpng treats every Apple target as classic MacOS (TARGET_OS_MAC is always defined) and includes <fp.h>.
sedi 's/ || defined(TARGET_OS_MAC)$//; s/defined(THINK_C) || defined(__SC__) || defined(TARGET_OS_MAC)/defined(THINK_C) || defined(__SC__)/' "$B/custom/dependencies/libpng/pngpriv.h"
# libretro-common's aarch64 libco does not save the callee-saved SIMD registers d8-d15 (AAPCS64), so values the
# compiler keeps in them across co_switch() are corrupted when the emulation coroutine runs. Save and restore them
# in the otherwise unused words 22..29 of the context buffer.
python3 - "$B/libretro-common/libco/aarch64.c" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
if "stp d8" not in s:
    s = s.replace('      "  mov x16, sp\\n"\n      "  stp x16, x30, [x1, #160]\\n"\n',
                  '      "  mov x16, sp\\n"\n      "  stp x16, x30, [x1, #160]\\n"\n'
                  '      "  stp d8,  d9,  [x1, #176]\\n"\n      "  stp d10, d11, [x1, #192]\\n"\n      "  stp d12, d13, [x1, #208]\\n"\n      "  stp d14, d15, [x1, #224]\\n"\n')
    s = s.replace('      "  ldp x16, x17, [x0, #160]\\n"\n',
                  '      "  ldp d8,  d9,  [x0, #176]\\n"\n      "  ldp d10, d11, [x0, #192]\\n"\n      "  ldp d12, d13, [x0, #208]\\n"\n      "  ldp d14, d15, [x0, #224]\\n"\n      "  ldp x16, x17, [x0, #160]\\n"\n')
    assert "stp d8" in s and "ldp d8" in s
    open(p, "w").write(s)
PY
# Debug aid: GLIDEN64_LOG=1 prints GLideN64 errors/warnings (LOG_ERROR..LOG_WARNING) to stderr; off by default.
if [ -n "${GLIDEN64_LOG:-}" ]; then
  python3 - "$B/GLideN64/src/Log.h" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
s = s.replace("#define LOG(A, ...)\n", '#define LOG(A, ...) do { if ((A) <= 4) { fprintf(stderr, "[GLideN64] "); fprintf(stderr, __VA_ARGS__); fprintf(stderr, "\\n"); } } while (0)\n')
open(p, "w").write(s)
PY
fi
# BufferedDrawer enables the rect VAO's barycoords attribute unconditionally but only points it at a buffer when the GL
# has coverage support (needs GL 4.2 image load/store; Apple's GL stops at 4.1). An enabled attribute without a buffer
# makes Apple's core profile fail every rect draw with GL_INVALID_OPERATION, so the whole picture stays black.
python3 - "$B/GLideN64/src/Graphics/OpenGLContext/opengl_BufferedDrawer.cpp" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
old = "enableVertexAttribArray(rectAttrib::barycoords, true);"
assert old in s or "rectAttrib::barycoords, _glinfo.coverage" in s
s = s.replace(old, "enableVertexAttribArray(rectAttrib::barycoords, _glinfo.coverage);")
open(p, "w").write(s)
PY
