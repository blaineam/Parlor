#!/bin/bash
# Per-core Android smoke test on a running arm64 emulator/device (adb). Builds ph_smoke with the NDK,
# pushes cores + ROMs to /data/local/tmp/parlor-smoke, runs each, prints SMOKE lines (also to docs table input).
# usage: scripts/android-smoke/run.sh [core ...]   default: every core with a case below
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
ABI=arm64-v8a
B="$ROOT/build/android/smoke"; mkdir -p "$B"
# SMOKE_PREBUILT=1: ph_smoke was built earlier (CI builds it in the build job, the emulator job only runs it).
if [ "${SMOKE_PREBUILT:-0}" != 1 ]; then
  source "$ROOT/scripts/android-env.sh"; T="$(abi_target $ABI)"
  "$NDK_BIN/${T}$API-clang" -O2 -fPIE -pie -Wl,-z,max-page-size=16384 -I"$ROOT/crates/parlor-host/include" "$ROOT/scripts/android-smoke/ph_smoke.c" \
    "$ROOT/build/android/host/$ABI/libparlor_host.a" -llog -lm -ldl -o "$B/ph_smoke"
fi
D=/data/local/tmp/parlor-smoke
adb shell "mkdir -p $D" ; adb push -q "$B/ph_smoke" $D/
# core | rom (repo-relative, - for none)
CASES=(
 "fceumm|Showcase/roms/nes/rhde.nes" "stella|Showcase/roms/atari2600/2048.bin" "prosystem|Homebrew/atari7800/prism.a78"
 "gearsystem|Homebrew/sms/gem-grotto.sms" "clownmdemu|Showcase/roms/genesis/FIREBRAWL.bin" "handy|Homebrew/lynx/lantern.lnx"
 "pce_fast|Homebrew/pce/meteor-parade.pce" "bsnes|Homebrew/snes/aurora-veil.sfc" "mgba|Showcase/roms/gba/the-hat-chooses-the-wizard.gba"
 "mgba|Showcase/roms/gb/tobu.gb" "gearsystem|Showcase/roms/gg/waternet.gg" "pcsx_rearmed|info"
 "bumperbash|-" "sliceshowdown|-" "pizzapuck|-" "toppingpanic|-"
 "gearsystem|Homebrew/sg1000/dewdrop.sg" "atari800|Homebrew/atari8/lane-run.xex" "atari800|Homebrew/atari8/comet-lanes.a52"
 "jaxe|Homebrew/chip8/dropcatch.ch8" "uzem|Homebrew/uzebox/zombienator.uze" "mednafen_supergrafx|Homebrew/sgx/twinlayers.sgx"
 "mednafen_ngp|Homebrew/ngpc/pengu.ngp" "mednafen_wswan|Homebrew/wswan/parallax.wsc" "mednafen_vb|Homebrew/vb/vuengine-platformer-demo.vb"
 "pokemini|Homebrew/pokemini/mapview.min" "virtualjaguar|Homebrew/jaguar/snake128.j64" )
WANT=("$@"); rc=0
for cs in "${CASES[@]}"; do
  core="${cs%%|*}"; rom="${cs#*|}"
  if [ ${#WANT[@]} -gt 0 ] && [[ ! " ${WANT[*]} " == *" $core "* ]]; then continue; fi
  [ "$rom" = "-" ] || [ "$rom" = info ] || { [ -f "$ROOT/$rom" ] || { echo "SMOKE SKIP $core: $rom missing"; continue; }; adb push -q "$ROOT/$rom" $D/; }
  adb push -q "$ROOT/Android/Parlor/app/src/main/jniLibs/$ABI/lib${core}_libretro.so" $D/
  r="$rom"; [ "$rom" = "-" ] || [ "$rom" = info ] || r="$D/$(basename "$rom")"
  adb shell "cd $D && ./ph_smoke $D/lib${core}_libretro.so $r 600" | sed "s|^|[$(basename "$rom")] |" || rc=1
done
exit $rc
