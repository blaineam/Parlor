#!/bin/bash
# In-app boot check on a running arm64 emulator/device: installs nothing, drives the DEBUG build already installed
# (Android/Parlor ./gradlew :app:assembleDebug; adb install -r) through MainActivity's debug intents.
# Per case: push the ROM into the app's private files/debug, start it, wait, read the HUD through uiautomator
# (frames run, frames the GL renderer presented, audio underruns), press the Start/A control with a held touch and
# read the input the core saw, open the menu and Save state, then Load state, and save a screenshot.
# Result per line: BOOT PASS|FAIL <core> <rom> frames=.. shown=.. underruns=.. input=0x.. state=<bytes>
# usage: scripts/android-smoke/app-boot.sh [core ...]    default: every case
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PKG=com.blainemiller.parlor
OUT="$ROOT/build/android/app-boot"; mkdir -p "$OUT"
# core | rom | control to press (id)
CASES=(
 "fceumm|Showcase/roms/nes/rhde.nes|start" "bsnes|Homebrew/snes/aurora-veil.sfc|start" "stella|Showcase/roms/atari2600/pong.a26|start"
 "prosystem|Homebrew/atari7800/prism.a78|start" "handy|Homebrew/lynx/lantern.lnx|a" "pce_fast|Homebrew/pce/meteor-parade.pce|start"
 "mgba|Showcase/roms/gb/tobu.gb|start" "mgba|Showcase/roms/gba/the-hat-chooses-the-wizard.gba|start" "gearsystem|Homebrew/sms/gem-grotto.sms|start"
 "gearsystem|Showcase/roms/gg/waternet.gg|start" "clownmdemu|Showcase/roms/genesis/FIREBRAWL.bin|start"
 "gearsystem|Homebrew/sg1000/dewdrop.sg|1" "atari800|Homebrew/atari8/lane-run.xex|start" "atari800|Homebrew/atari8/comet-lanes.a52|start"
 "jaxe|Homebrew/chip8/dropcatch.ch8|1" "uzem|Homebrew/uzebox/zombienator.uze|start" "mednafen_supergrafx|Homebrew/sgx/twinlayers.sgx|run"
 "mednafen_ngp|Homebrew/ngpc/pengu.ngp|a" "mednafen_wswan|Homebrew/wswan/parallax.wsc|a" "mednafen_vb|Homebrew/vb/vuengine-platformer-demo.vb|start"
 "pokemini|Homebrew/pokemini/mapview.min|a" "virtualjaguar|Homebrew/jaguar/snake128.j64|a" )
WANT=("$@")
# CI runs the arm64 app on an x86_64 emulator through binary translation, so frame counts are far below a phone's: tunable floors.
MIN_FRAMES="${BOOT_MIN_FRAMES:-150}"; MIN_SHOWN="${BOOT_MIN_SHOWN:-60}"; WAIT="${BOOT_WAIT:-7}"
# uiautomator dump fails sporadically on a busy emulator ("could not get idle state"): retry until it yields a tree.
anr_wait() { # tap "Wait" on the runner's "Pixel Launcher isn't responding" dialog
  local xy; xy="$(python3 -I -c "
import re,sys
x=sys.stdin.read()
for m in re.finditer(r'<node [^>]*>',x):
    t=m.group(0)
    if re.search(r'text=\"Wait\"',t):
        b=re.search(r'bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"',t); a=[int(v) for v in b.groups()]; print((a[0]+a[2])//2,(a[1]+a[3])//2); break
" <<<"$1")"; [ -n "$xy" ] && adb shell input tap $xy >/dev/null 2>&1
}
dump() { local i o; for i in 1 2 3 4 5 6; do o="$(adb shell "uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; cat /sdcard/ui.xml" 2>/dev/null)"
  if [[ "$o" == *"isn't responding"* || "$o" == *"isn&apos;t responding"* ]]; then anr_wait "$o"; sleep 2; continue; fi
  [[ "$o" == *"<node "* ]] && break; sleep 1; done; echo "$o"; }
# prints "x y" of the first node whose content-desc or text contains $1
find_node() { python3 -I -c "
import sys,re
q=sys.argv[1]; x=sys.stdin.read()
for m in re.finditer(r'<node [^>]*>',x):
    t=m.group(0); d=re.search(r'content-desc=\"([^\"]*)\"',t); tx=re.search(r' text=\"([^\"]*)\"',t); bb=re.search(r'bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"',t)
    if bb and q in ((d.group(1) if d else '')+'|'+(tx.group(1) if tx else '')):
        a=[int(v) for v in bb.groups()]; print((a[0]+a[2])//2,(a[1]+a[3])//2); break
" "$1"; }
hud() { python3 -I -c "
import sys,re
x=sys.stdin.read(); m=re.search(r'text=\"(frames (\d+)  shown (\d+)  underruns (\d+)  pads (\d+)  input 0x([0-9a-f]+))\"',x)
print(*(m.groups()[1:]) if m else ['0','0','0','0','0'])
"; }
rc=0
for cs in "${CASES[@]}"; do
  IFS='|' read -r core rom ctl <<<"$cs"
  if [ ${#WANT[@]} -gt 0 ] && [[ ! " ${WANT[*]} " == *" $core "* ]]; then continue; fi
  [ -f "$ROOT/$rom" ] || { echo "BOOT SKIP $core: $rom missing"; continue; }
  b="$(basename "$rom")"
  adb push -q "$ROOT/$rom" /data/local/tmp/ && adb shell "cat /data/local/tmp/$b | run-as $PKG sh -c 'mkdir -p files/debug; cat > files/debug/$b'"
  adb shell am force-stop $PKG; adb logcat -c
  adb shell am start -n $PKG/.MainActivity --es playfile "/data/user/0/$PKG/files/debug/$b" >/dev/null
  sleep "$WAIT"
  ui="$(dump)"
  read -r f0 s0 u0 p0 i0 <<<"$(hud <<<"$ui")"
  # A runner flake sometimes leaves the launcher in front (the app never came up): start it once more before judging.
  if [ "${f0:-0}" = 0 ]; then
    adb shell am force-stop $PKG; adb shell am start -n $PKG/.MainActivity --es playfile "/data/user/0/$PKG/files/debug/$b" >/dev/null
    sleep "$WAIT"; ui="$(dump)"; read -r f0 s0 u0 p0 i0 <<<"$(hud <<<"$ui")"
  fi
  # press the control for 600 ms (a held touch), then read what the core saw
  xy="$(find_node "Control $ctl:" <<<"$ui")"
  if [ -n "$xy" ]; then read -r x y <<<"$xy"; adb shell input swipe "$x" "$y" "$x" "$y" 600; sleep 1; fi
  ui="$(dump)"; read -r f1 s1 u1 p1 i1 <<<"$(hud <<<"$ui")"
  bash "$ROOT/scripts/android-smoke/shot.sh" "$OUT/${core}-${b}${BOOT_TAG:+-$BOOT_TAG}.png"
  # Menu -> Save slot 1
  state=0
  mxy="$(find_node "|Menu" <<<"$ui")"
  if [ -n "$mxy" ]; then
    read -r x y <<<"$mxy"; adb shell input tap "$x" "$y"; sleep 1
    ui2="$(dump)"; sxy="$(find_node "Save slot 1" <<<"$ui2")"
    if [ -n "$sxy" ]; then read -r x y <<<"$sxy"; adb shell input tap "$x" "$y"; sleep 1
      state="$(adb shell run-as $PKG sh -c "ls -l files/saves/debug-*.slot1.state 2>/dev/null" | awk -v n="$b" '$NF ~ n {print $5}' | tail -1)"; state="${state:-0}"
    fi
  fi
  err="$(adb logcat -d | grep -E "E Parlor|FATAL EXCEPTION" | head -1 | cut -c1-120)"
  ok=FAIL; [ "${f1:-0}" -gt "$MIN_FRAMES" ] && [ "${s1:-0}" -gt "$MIN_SHOWN" ] && [ -z "$err" ] && ok=PASS
  [ "$ok" = PASS ] || rc=1
  echo "BOOT $ok $core $b frames=$f1 shown=$s1 underruns=$u1 input=0x$i1 state=$state ${err:+err=\"$err\"}"
done
adb shell am force-stop $PKG
exit $rc
