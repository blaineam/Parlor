#!/bin/bash
# Capture every screen on one simulator into docs/assets/ux/<prefix>-<name>.png.
# usage: ux-shots.sh <simulator UDID> <prefix> <path to Parlor.app>   (the simulator is booted if needed and shut down afterwards only if we booted it)
set -uo pipefail
UDID="$1"; PFX="$2"; APP="$3"
OUT="$(cd "$(dirname "$0")/.." && pwd)/docs/assets/ux"; mkdir -p "$OUT"
BID=com.blainemiller.parlor
WAS=$(xcrun simctl list devices | grep "$UDID" | grep -c Booted || true)
xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b >/dev/null 2>&1
xcrun simctl ui "$UDID" appearance dark
xcrun simctl status_bar "$UDID" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 2>/dev/null || true
xcrun simctl install "$UDID" "$APP"
shot() { # name, args...
  local n="$1"; shift
  [ -n "${ONLY:-}" ] && [ "$ONLY" != "$n" ] && return
  xcrun simctl terminate "$UDID" $BID 2>/dev/null || true
  xcrun simctl launch "$UDID" $BID "$@" >/dev/null 2>&1
  sleep "${WAIT:-3}"
  xcrun simctl io "$UDID" screenshot "$OUT/$PFX-$n.png" >/dev/null 2>&1
  echo "shot $PFX-$n"
}
xcrun simctl uninstall "$UDID" $BID; xcrun simctl install "$UDID" "$APP"
WAIT=2 shot onboarding
shot library-wall --seed-demo --layout wall
shot library-wall-handheld --seed-demo --layout wall --era handheld
shot library-grid --seed-demo --layout grid
shot library-list --seed-demo --layout list
shot library-shelves --seed-demo --layout shelf
shot settings --seed-demo --screen settings
shot controllers --seed-demo --screen controllers
case "$PFX" in tv*) ;; *) shot touch --seed-demo --screen touch ;; esac
shot cheats --seed-demo --screen cheats
shot achievements --seed-demo --screen achievements
shot systems --seed-demo --screen systems
shot editor --seed-demo --screen editor
shot join --seed-demo --screen join
shot pause --seed-demo --screen pause
shot room --seed-demo --screen room
xcrun simctl status_bar "$UDID" clear 2>/dev/null || true
[ "$WAS" = 0 ] && xcrun simctl shutdown "$UDID"
