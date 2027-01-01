# Core recipes: id -> repo, pinned commit (or branch/tag), subdir, makefile, extra make args.
# PIN=HEAD means "current default branch tip at build time" until a commit is recorded in cores.lock.
recipe() {
  REPO=""; PLATFORM=unix; PIN=HEAD; SUBDIR="."; MAKEFILE="Makefile.libretro"; MAKEARGS=""; CDEFS=""
  case "$1" in
    fceumm)   REPO=https://github.com/libretro/libretro-fceumm.git ;;
    stella)   REPO=https://github.com/libretro/stella2023.git; SUBDIR=src/os/libretro; MAKEFILE=Makefile ;;
    handy)    REPO=https://github.com/libretro/libretro-handy.git; MAKEFILE=Makefile; PLATFORM=osx ;;
    prosystem) REPO=https://github.com/libretro/prosystem-libretro.git; MAKEFILE=Makefile ;;
    pce_fast) REPO=https://github.com/libretro/beetle-pce-fast-libretro.git; MAKEFILE=Makefile ;;
    pcsx_rearmed) REPO=https://github.com/libretro/pcsx_rearmed.git; MAKEFILE=Makefile.libretro; MAKEARGS="DYNAREC=0 HAVE_NEON=0 BUILTIN_GPU=unai HAVE_PHYSICAL_CDROM=0"; CDEFS="-DTVOS" ;;   # -DTVOS also skips the dynarec-only ptrace(TRACEME) hack, which we never want in a store build
    # Atari 8-bit computers and the 5200 console: one core, built-in AltirraOS replacement ROMs (no BIOS files needed).
    atari800) REPO=https://github.com/libretro/libretro-atari800.git; PIN=87ed799f7c7f4366f4253169a1cddc7efb9ab80d; MAKEFILE=Makefile; PLATFORM=osx ;;
    # CHIP-8 / SUPER-CHIP / XO-CHIP interpreter (MIT).
    jaxe)     REPO=https://github.com/kurtjd/jaxe.git; PIN=c767afd785e01a15bcd575a2d93b737add82b675; MAKEFILE=Makefile.libretro; PLATFORM=osx ;;
    # Uzebox (AVR game console): uzem libretro core, MIT sources (gdbserver.cpp, GPL, is not compiled).
    uzem)     REPO=https://github.com/libretro/libretro-uzem.git; PIN=d991ee94547c8294abc1c4cb73d63116aa58b5bc; MAKEFILE=Makefile.libretro; PLATFORM=osx ;;
    # Round 2 cores (pinned to the commits whose licence headers were read).
    mednafen_ngp) REPO=https://github.com/libretro/beetle-ngp-libretro.git; PIN=a50d5ac288a81f2104ddf43195a4efdd15c72227; MAKEFILE=Makefile; PLATFORM=osx ;;
    mednafen_wswan) REPO=https://github.com/libretro/beetle-wswan-libretro.git; PIN=4b01295838ea89e3f1355bbe4cb5cf98aa6108cd; MAKEFILE=Makefile; PLATFORM=osx ;;
    mednafen_vb) REPO=https://github.com/libretro/beetle-vb-libretro.git; PIN=3d8052cfee21bf3987545edc684c37f150155d4f; MAKEFILE=Makefile; PLATFORM=osx ;;
    mednafen_supergrafx) REPO=https://github.com/libretro/beetle-supergrafx-libretro.git; PIN=9c11dcd213a79d57d2c86313971631af801f2cdc; MAKEFILE=Makefile; PLATFORM=osx ;;
    pokemini) REPO=https://github.com/libretro/PokeMini.git; PIN=132111b76343559860532a1ccc094f93f1ed5650; MAKEFILE=Makefile.libretro; PLATFORM=osx ;;
    virtualjaguar) REPO=https://github.com/libretro/virtualjaguar-libretro.git; PIN=941e0e3f3247544f1b769847f26e87fd86755d5b; MAKEFILE=Makefile; PLATFORM=osx ;;
    bsnes)    REPO=https://github.com/libretro/bsnes.git; MAKEFILE=Makefile; PLATFORM=osx ;;
    mesen_s)  REPO=https://github.com/libretro/Mesen-S.git; SUBDIR=Libretro; MAKEFILE=Makefile ;;
    gearsystem) REPO=https://github.com/drhelius/Gearsystem.git; SUBDIR=platforms/libretro; MAKEFILE=Makefile ;;
    blastem)  REPO=https://github.com/libretro/blastem.git; MAKEFILE=Makefile.libretro ;;
    clownmdemu) REPO=https://github.com/Clownacy/clownmdemu-libretro.git; MAKEFILE=Makefile ;;
    # Launch-list cores. Built by build-core.sh but only embedded once listed in shippable-cores.txt.
    melonds)  REPO=https://github.com/libretro/melonDS.git; MAKEFILE=Makefile; MAKEARGS="JIT_ARCH= HAVE_OPENGL=0" ;;
    # DS with Wi-Fi: JesseTG/melonds-ds (GPL-3.0), CMake build with its own pins, driven by scripts/build-core-melonds-ds.sh.
    melonds_ds) REPO=https://github.com/JesseTG/melonds-ds.git ;;
    # DS alternative: DeSmuME (GPL-2.0-or-later), software rasteriser, no JIT.
    desmume)  REPO=https://github.com/libretro/desmume.git; SUBDIR=desmume/src/frontend/libretro; MAKEFILE=Makefile.libretro; MAKEARGS="DESMUME_JIT=0 DESMUME_JIT_ARM=0 DESMUME_OPENGL=0"
      case "${SDK:-}" in macosx) PLATFORM=osx ;; iphone*) PLATFORM=ios-arm64 ;; appletv*) PLATFORM=tvos-arm64 ;; esac ;;
    # PSP: GL backend (desktop core GL on macOS, GLES on iOS/tvOS) through the host's GL bridge; the CPU runs as an interpreter (no JIT in store builds).
    ppsspp)   REPO=https://github.com/hrydgard/ppsspp.git; PIN=a21c3f379f22b94b5e6e5d500607fdc05635604f; SUBDIR=libretro; MAKEFILE=Makefile; MAKEARGS="TARGET_ARCH=arm64 WITH_DYNAREC=1"; CDEFS="-DPNG_ARM_NEON_OPT=0"   # the arm64 JIT sources are linked (PPSSPP_ARCH(ARM64) needs them) but never run: the host answers GET_JIT_CAPABLE=false
      case "${SDK:-}" in macosx) PLATFORM=osx ;; iphone*) PLATFORM=ios-arm64 ;; appletv*) PLATFORM=tvos-arm64 ;; esac ;;
    # N64: GLideN64 (GL / GLES3) through the host's GL bridge. parallel-RDP/RSP need Vulkan and a JIT (lightning): off. No dynarec: cached interpreter.
    # HAVE_THR_AL=0: angrylion is under the non-commercial MAME licence and must not be compiled in (the upstream Makefile turns it on for Apple and Windows).
    mupen64plus_next) REPO=https://github.com/libretro/mupen64plus-libretro-nx.git; MAKEFILE=Makefile; MAKEARGS="HAVE_PARALLEL_RDP=0 HAVE_PARALLEL_RSP=0 HAVE_THR_AL=0 WITH_DYNAREC="
      case "${SDK:-}" in macosx) PLATFORM=osx ;; iphone*) PLATFORM=ios-arm64 ;; appletv*) PLATFORM=tvos-arm64 ;; esac ;;
    bumperbash|sliceshowdown|pizzapuck|toppingpanic|gltest) REPO=local ;;
    mgba)     REPO=https://github.com/libretro/mgba.git ;;
    *) echo "unknown core $1" >&2; exit 2 ;;
  esac
}
