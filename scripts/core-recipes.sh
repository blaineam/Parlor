# Core recipes: id -> repo, pinned commit (or branch/tag), subdir, makefile, extra make args.
# PIN=HEAD means "current default branch tip at build time" until a commit is recorded in cores.lock.
recipe() {
  REPO=""; PIN=HEAD; SUBDIR="."; MAKEFILE="Makefile.libretro"; MAKEARGS=""
  case "$1" in
    fceumm)   REPO=https://github.com/libretro/libretro-fceumm.git ;;
    stella)   REPO=https://github.com/libretro/stella2023.git; SUBDIR=src/os/libretro; MAKEFILE=Makefile ;;
    handy)    REPO=https://github.com/libretro/libretro-handy.git; MAKEFILE=Makefile ;;
    prosystem) REPO=https://github.com/libretro/prosystem-libretro.git; MAKEFILE=Makefile ;;
    pce_fast) REPO=https://github.com/libretro/beetle-pce-fast-libretro.git; MAKEFILE=Makefile ;;
    pcsx_rearmed) REPO=https://github.com/libretro/pcsx_rearmed.git; MAKEFILE=Makefile.libretro; MAKEARGS="DYNAREC=0 HAVE_NEON=0 BUILTIN_GPU=unai HAVE_CDROM=0" ;;
    bsnes)    REPO=https://github.com/libretro/bsnes.git; SUBDIR=bsnes; MAKEFILE=GNUmakefile; MAKEARGS="target=libretro binary=library build=performance local=false" ;;
    mesen_s)  REPO=https://github.com/libretro/Mesen-S.git; SUBDIR=Libretro; MAKEFILE=Makefile ;;
    mgba)     REPO=https://github.com/libretro/mgba.git ;;
    *) echo "unknown core $1" >&2; exit 2 ;;
  esac
}
