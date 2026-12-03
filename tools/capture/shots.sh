#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Regenerates docs/assets/shots/<slug>-<n>.png from the Showcase ROMs.
# Cores are local, screenshot-only builds in build/cores/macosx (never shipped).
# usage: tools/capture/shots.sh   (run `make -C tools/capture` first)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CAP="$ROOT/build/capture"; CORES="$ROOT/build/cores/macosx"; ROMS="$ROOT/Showcase/roms"
OUT="$ROOT/docs/assets/shots"; TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

# shot <slug> <n> <core> <rom> <frame> [capture args...]
shot() {
  local slug=$1 n=$2 core=$3 rom=$4 frame=$5; shift 5
  "$CAP" --core "$CORES/$core" --rom "$ROMS/$rom" --out "$TMP/s" --frames $((frame + 1)) --shots "$frame" "$@" >/dev/null
  mv "$TMP/s-$frame.png" "$OUT/$slug-$n.png"
  echo "$slug-$n"
}
FC=fceumm_libretro.dylib; MG=mgba_libretro.dylib; GP=genesis_plus_gx_libretro.dylib

# RHDE: Furniture Fight (2 players)
RH1="100:start:4,200:a:4,300:a:4,400:a:4,500:a:4,600:start:4"; RH2="250:a:4,350:a:4,450:a:4"
shot furniture-fight 1 $FC nes/rhde.nes 150 --scale 4
shot furniture-fight 2 $FC nes/rhde.nes 1250 --scale 4 --p1 "$RH1" --p2 "$RH2"

# Concentration Room
f=400; C1="100:start:4,200:start:4,300:a:4,360:a:4"
for d in up left down right up right down left; do C1="$C1,${f}:$d:8,$((f+25)):a:4"; f=$((f+60)); done
shot concentration-room 1 $FC nes/croom.nes 60 --scale 4
shot concentration-room 2 $FC nes/croom.nes 740 --scale 4 --p1 "$C1"

# Thwaite
T1="100:start:4,200:start:4,300:a:4,400:a:4,500:a:4,600:b:4,700:a:4"; f=600
for i in $(seq 1 12); do T1="$T1,${f}:b+right:6,$((f+10)):b:2,$((f+20)):up+left:10,$((f+34)):a:2,$((f+40)):a:2"; f=$((f+60)); done
shot thwaite 1 $FC nes/thwaite128.nes 380 --scale 4 --p1 "$T1"
shot thwaite 2 $FC nes/thwaite128.nes 900 --scale 4 --p1 "$T1"

# Annalog
A1="200:start:4,350:start:4,500:a:4,600:start:4,700:a:4,800:a:4,900:start:4,1000:a:4,1100:a:4,1200:left:300,1550:right:12,1650:b:3,1800:right:300,2100:a:4,2150:right:300,2500:right:300"
shot annalog 1 $FC nes/annalog.nes 300 --scale 4 --p1 "$A1"
shot annalog 2 $FC nes/annalog.nes 2250 --scale 4 --p1 "$A1"

# Tobu Tobu Girl and Deluxe (title, then the attract-mode run)
TB="200:start:4,300:a:4,400:a:4,500:start:4,600:a:4,700:a:4,800:right:20,900:a:4,1000:left:30,1100:a:4,1200:right:30,1300:a:4,1500:a:4"
shot tobu 1 $MG gb/tobu.gb 1799 --scale 4 --p1 "$TB"
shot tobu 2 $MG gb/tobu.gb 900 --scale 4 --p1 "$TB"
shot tobu-deluxe 1 $MG gb/tobudx.gb 1799 --scale 4 --p1 "$TB"
shot tobu-deluxe 2 $MG gb/tobudx.gb 1000 --scale 4 --p1 "$TB"

# Dawn Will Come
D1="200:start:4,300:a:4,400:start:4,500:a:4,600:a:4,700:a:4,800:a:4,900:right:60,1000:a:4,1100:down:60,1200:a:4,1300:right:80,1500:a:4,1600:up:80,1800:a:4"
shot dawn-will-come 1 $MG gb/DawnWillCome.gb 300 --scale 4 --p1 "$D1"
shot dawn-will-come 2 $MG gb/DawnWillCome.gb 2100 --scale 4 --p1 "$D1"

# GBA
G1="200:start:4,300:a:4,400:start:4,500:a:4,600:a:4,700:a:4,800:right:100,1000:a:4,1050:right:150,1250:a:4,1300:right:200,1550:a:4,1600:right:200,1850:a:4,1900:right:200"
shot hat-wizard 1 $MG gba/the-hat-chooses-the-wizard.gba 150 --scale 4 --p1 "$G1"
shot hat-wizard 2 $MG gba/the-hat-chooses-the-wizard.gba 2100 --scale 4 --p1 "$G1"
PN="300:a:5,400:b:5,500:start:5"
shot purple-night 1 $MG gba/the-purple-night.gba 305 --scale 4 --p1 "$PN"
shot purple-night 2 $MG gba/the-purple-night.gba 1005 --scale 4 --p1 "$PN"

# FIREBRAWL (2 players, Genesis Plus GX used locally for capture only)
F1="200:start:4"; F2=""
for i in $(seq 0 40); do f=$((500 + i*40))
  F1="$F1,${f}:right:12,$((f+14)):b:3,$((f+22)):a:3,$((f+30)):y:3"
  F2="$F2${F2:+,}$((f+5)):left:10,$((f+20)):a:3,$((f+28)):b:3,$((f+34)):x:3"
done
shot firebrawl 1 $GP genesis/FIREBRAWL.bin 150 --scale 3 --p1 "$F1" --p2 "$F2"
shot firebrawl 2 $GP genesis/FIREBRAWL.bin 680 --scale 3 --p1 "$F1" --p2 "$F2"

# 2048 for the Atari 2600 (Stella seeds its RNG randomly, so tile layouts differ per run)
P="100:start:3,200:a:3"; f=300
for n in $(seq 1 60); do
  case $((n % 4)) in 0) d=left;; 1) d=up;; 2) d=right;; 3) d=down;; esac
  [ $((n % 7)) = 0 ] && d=left
  P="$P,${f}:$d:3"; f=$((f + 50))
done
S=stella_libretro.dylib
shot 2048-2600 1 $S atari2600/2048.bin 1800 --scale 4 --p1 "$P"
shot 2048-2600 2 $S atari2600/2048.bin 2700 --scale 4 --p1 "$P"
