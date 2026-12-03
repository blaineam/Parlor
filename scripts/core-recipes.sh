# Core recipes: id -> repo, pinned commit (or branch/tag), subdir, makefile, extra make args.
# PIN=HEAD means "current default branch tip at build time" until a commit is recorded in cores.lock.
recipe() {
  PREPATCH=""; REPO=""; PLATFORM=unix; PIN=HEAD; SUBDIR="."; MAKEFILE="Makefile.libretro"; MAKEARGS=""; CDEFS=""
  case "$1" in
    fceumm)   REPO=https://github.com/libretro/libretro-fceumm.git ;;
    stella)   REPO=https://github.com/libretro/stella2023.git; SUBDIR=src/os/libretro; MAKEFILE=Makefile ;;
    handy)    REPO=https://github.com/libretro/libretro-handy.git; MAKEFILE=Makefile; PLATFORM=osx ;;
    prosystem) REPO=https://github.com/libretro/prosystem-libretro.git; MAKEFILE=Makefile ;;
    pce_fast) REPO=https://github.com/libretro/beetle-pce-fast-libretro.git; MAKEFILE=Makefile ;;
    pcsx_rearmed) REPO=https://github.com/libretro/pcsx_rearmed.git; MAKEFILE=Makefile.libretro; MAKEARGS="DYNAREC=0 HAVE_NEON=0 BUILTIN_GPU=unai HAVE_PHYSICAL_CDROM=0"; CDEFS="-DTVOS" ;;   # -DTVOS also skips the dynarec-only ptrace(TRACEME) hack, which we never want in a store build
    bsnes)    REPO=https://github.com/libretro/bsnes.git; MAKEFILE=Makefile; PLATFORM=osx ;;
    mesen_s)  REPO=https://github.com/libretro/Mesen-S.git; SUBDIR=Libretro; MAKEFILE=Makefile ;;
    gearsystem) REPO=https://github.com/drhelius/Gearsystem.git; SUBDIR=platforms/libretro; MAKEFILE=Makefile ;;
    blastem)  REPO=https://github.com/libretro/blastem.git; MAKEFILE=Makefile.libretro ;;
    clownmdemu) REPO=https://github.com/Clownacy/clownmdemu-libretro.git; MAKEFILE=Makefile ;;
    # Launch-list cores. Built by build-core.sh but only embedded once listed in shippable-cores.txt.
    melonds)  REPO=https://github.com/libretro/melonDS.git; MAKEFILE=Makefile; MAKEARGS="JIT_ARCH= HAVE_OPENGL=0" ;;
    ppsspp)   REPO=https://github.com/hrydgard/ppsspp.git; SUBDIR=libretro; MAKEFILE=Makefile; MAKEARGS="HAVE_HW_RENDER=0 HAVE_JIT=0" ;;   # PLANNED: needs host GL/Vulkan path
    mupen64plus_next) REPO=https://github.com/libretro/mupen64plus-libretro-nx.git; MAKEFILE=Makefile; PREPATCH='grep -q dyna_stop libretro/libretro.c || for f in dyna_jump dyna_stop dyna_start dynarec_jump_to dynarec_fin_block dynarec_notcompiled; do printf "\nvoid $f(void) {} /* never reached: the cached interpreter is used */\n" >> libretro/libretro.c; done; printf "\n#include <stdlib.h>\nvoid *memalign(size_t a, size_t n) { void *p = 0; return posix_memalign(&p, a, n) ? 0 : p; }\n" >> libretro/libretro.c; mkdir -p shim-inc/GL; : > shim-inc/fp.h; printf "#include <malloc/malloc.h>\n" > shim-inc/malloc.h; printf "#include <stddef.h>\n#define GL_SILENCE_DEPRECATION 1\n#include <OpenGL/gl3.h>\n#include <OpenGL/gl3ext.h>\n#define GL_STACK_OVERFLOW 0x0503\n#define GL_STACK_UNDERFLOW 0x0504\n" > shim-inc/GL/gl.h; printf "#include <OpenGL/gl3ext.h>\n" > shim-inc/GL/glext.h'; MAKEARGS="HAVE_PARALLEL_RDP=0 HAVE_PARALLEL_RSP=0 WITH_DYNAREC= GL_LIB=-Wl,-framework,OpenGL" ;;   # PLANNED: needs host GL/Vulkan path
    bumperbash|sliceshowdown|pizzapuck|toppingpanic) REPO=local ;;
    mgba)     REPO=https://github.com/libretro/mgba.git ;;
    *) echo "unknown core $1" >&2; exit 2 ;;
  esac
}
