#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Core x ROM QA for the Atari cores: two cold 3000-frame trace runs (per-frame video, audio and
# serialized-state hashes must match), a timing run, and a save@500/replay-200/restore/replay rollback test.
# usage: tools/capture/qa-atari.sh   (needs build/qa, build/cores/macosx/*.dylib and the ROMs built)
# Output: build/qa-out/atari/<core>__<rom>.txt and build/qa-out/atari/summary.txt
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"; QA="$ROOT/build/qa"; C="$ROOT/build/cores/macosx"; O="$ROOT/build/qa-out/atari"
mkdir -p "$O"; : > "$O/summary.txt"; export O
# inputs touch both ports and the buttons so the ROMs animate and make sound
P1="150:b:4,200:right:60,300:up:30,350:b:3,400:left:40,450:down:30,500:b:2,600:b:4,700:right:50,800:b:3"
P2="260:left:60,330:down:30,420:b:3,520:up:40,610:b:3,720:right:60,820:b:4"
L1="320:a:4,380:right:40,430:down:30,470:a:3,520:up:20,560:left:30,600:a:2,640:right:20,900:b:2"
run() { # label core rom p1 p2 [extra qa options]
  local label=$1 core=$2 rom=$3 p1=$4 p2=$5; shift 5
  local f="$O/$label.txt"; local args=(--core "$C/$core" --rom "$rom" --p1 "$p1" --p2 "$p2" "$@")
  {
    echo "## $label"
    "$QA" "${args[@]}" --mode trace --frames 3000 --trace "$O/$label.a" 2>/dev/null | sed 's/^/A: /'
    "$QA" "${args[@]}" --mode trace --frames 3000 --trace "$O/$label.b" 2>/dev/null | sed 's/^/B: /'
    paste -d' ' "$O/$label.a" "$O/$label.b" | awk '{v+=($2!=$6);a+=($3!=$7);s+=($4!=$8)} END{printf "DETERMINISM frames=%d video_differ=%d audio_differ=%d state_differ=%d (cold runs, per-frame hashes)\n",NR,v,a,s}'
    "$QA" "${args[@]}" --mode time --frames 3000 2>/dev/null
    "$QA" "${args[@]}" --mode rollback --at 500 --span 200 2>/dev/null
  } > "$f"
  cat "$f" >> "$O/summary.txt"
}
cd "$ROOT"
for core in stella2023_libretro.dylib stella_libretro.dylib; do
  [ -f "$C/$core" ] && run "${core%_libretro.dylib}__ripple" "$core" Homebrew/atari2600/ripple.bin "$P1" "$P2"
  [ -f "$C/$core" ] && [ -f Showcase/roms/atari2600/2048.bin ] && run "${core%_libretro.dylib}__2048" "$core" Showcase/roms/atari2600/2048.bin "100:start:3,200:a:3,300:right:3,400:down:3,500:left:3,600:up:3,700:right:3,800:down:3" ""
done
[ -f "$C/prosystem_libretro.dylib" ] && run prosystem__prism prosystem_libretro.dylib Homebrew/atari7800/prism.a78 "$P1" "$P2"
for core in handy_libretro.dylib mednafen_lynx_libretro.dylib; do
  [ -f "$C/$core" ] && run "${core%_libretro.dylib}__lantern" "$core" Homebrew/lynx/lantern.lnx "$L1" ""
done
# smoke tests: tiny throwaway ROMs (not shipped) for the two cores with no original test ROM
python3 - <<'PY'
import os
o = os.environ.get("O") or "build/qa-out/atari"
code = bytes([0xAD,0x0B,0xD4, 0x65,0x14, 0x8D,0x0A,0xD4, 0x8D,0x1A,0xD0, 0x4C,0x00,0x20])
open(o + "/smoke800.xex", "wb").write(bytes([0xFF,0xFF,0x00,0x20,len(code)-1,0x20]) + code + bytes([0xE0,0x02,0xE1,0x02,0x00,0x20]))
c5 = bytes([0x78,0xD8,0xAD,0x0B,0xD4,0x65,0x14,0x8D,0x0A,0xD4,0x8D,0x1A,0xC0,0x4C,0x01,0xB0])
rom = bytearray(0x1000); rom[:len(c5)] = c5; rom[0xFFD] = 0xFF; rom[0xFFF] = 0xB0
open(o + "/smoke5200.a52", "wb").write(rom)
PY
[ -f "$C/atari800_libretro.dylib" ] && run atari800__smoke atari800_libretro.dylib "$O/smoke800.xex" "" ""
[ -f "$C/a5200_libretro.dylib" ] && run a5200__smoke a5200_libretro.dylib "$O/smoke5200.a52" "" ""
echo "wrote $O/summary.txt"
