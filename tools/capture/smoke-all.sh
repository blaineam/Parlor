#!/bin/bash
# Smoke test + budget numbers for every shippable core, one at a time, using the freely redistributable ROMs in
# Homebrew/ and Showcase/roms/. Prints: core, ROM, status, size (KB, stripped copy), ms/frame (CPU), peak RSS (MB).
# usage: tools/capture/smoke-all.sh [sdk-dir=macosx]   (needs build/cores/<sdk>/*_libretro.dylib and `make -C tools/capture`)
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"; SDK="${1:-macosx}"; C="$ROOT/build/cores/$SDK"; Q="$ROOT/build/qacore"
H="$ROOT/Homebrew"; S="$ROOT/Showcase/roms"; T="$(mktemp -d)"
declare -a ROWS=(
 "mgba|$S/gb/tobu.gb|" "mgba|$S/gba/the-purple-night.gba|" "fceumm|$(ls "$S"/nes/*.nes 2>/dev/null | head -1)|"
 "bsnes|$H/snes/aurora-veil.sfc|" "stella|$H/atari2600/ripple.bin|" "prosystem|$H/atari7800/prism.a78|"
 "handy|$H/lynx/lantern.lnx|" "pce_fast|$H/pce/meteor-parade.pce|" "gearsystem|$H/sms/gem-grotto.sms|"
 "clownmdemu|$S/genesis/FIREBRAWL.bin|--press-start" "pcsx_rearmed||" "melonds||"
)
printf "%-14s %-26s %-9s %-6s %8s %10s %9s\n" core rom smoke qa sizeKB ms/frame rssMB
for r in "${ROWS[@]}"; do
  IFS='|' read -r core rom extra <<<"$r"; lib="$C/${core}_libretro.dylib"
  [ -f "$lib" ] || { printf "%-14s %-26s %-9s\n" "$core" "-" "NOT BUILT"; continue; }
  cp "$lib" "$T/x.dylib"; strip -x -S "$T/x.dylib" 2>/dev/null; kb=$(( $(stat -f%z "$T/x.dylib") / 1024 ))
  if [ -z "$rom" ] || [ ! -f "$rom" ]; then printf "%-14s %-26s %-9s %-6s %8d\n" "$core" "(no free ROM)" "UNTESTED" "-" "$kb"; continue; fi
  out="$T/o.txt"; /usr/bin/time -l "$Q" --core "$lib" --rom "$rom" --frames 1000 $extra >"$out" 2>"$T/e.txt"; rc=$?
  ms=$(grep -o 'ms_per_frame=[0-9.]*' "$out" | head -1 | cut -d= -f2); rss=$(awk '/maximum resident/{printf "%.0f",$1/1048576}' "$T/e.txt")
  # smoke = loads, video has content, audio is non-silent. qa = qacore's stricter determinism/rollback verdict (see docs/CORE-QA.md).
  cf=$(grep -o 'content_frames=[0-9]*' "$out" | head -1 | cut -d= -f2); an=$(grep -o 'audio_nonzero=[0-9]*' "$out" | head -1 | cut -d= -f2)
  sm=FAIL; [ "${cf:-0}" -gt 0 ] && [ "${an:-0}" -gt 0 ] && sm=PASS; qa=$(grep -o ' pass=[01]' "$out" | head -1 | cut -d= -f2)
  printf "%-14s %-26s %-9s %-6s %8d %10s %9s\n" "$core" "$(basename "$rom")" "$sm" "$([ "${qa:-0}" = 1 ] && echo pass || echo diff)" "$kb" "${ms:-?}" "${rss:-?}"
done
rm -rf "$T"
