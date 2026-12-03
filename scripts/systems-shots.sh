#!/bin/bash
# System-identity screenshots into docs/assets/systems/<prefix>-<name>.png (see docs/SYSTEMS-UX.md).
#   sim:  systems-shots.sh sim <simulator UDID> <prefix> <path to Parlor.app> [full|lite]
#   mac:  systems-shots.sh mac <path to Parlor.app> [full|lite]
# The simulator is booted if needed and shut down afterwards only if we booted it.
set -uo pipefail
MODE="$1"; OUT="$(cd "$(dirname "$0")/.." && pwd)/docs/assets/systems"; mkdir -p "$OUT"
BID=com.blainemiller.parlor
DETAIL="nes snes n64 psx psp genesis atari7800 gb gba nds"
if [ "$MODE" = sim ]; then
  UDID="$2"; PFX="$3"; APP="$4"; SCOPE="${5:-full}"
  WAS=$(xcrun simctl list devices | grep "$UDID" | grep -c Booted || true)
  xcrun simctl boot "$UDID" 2>/dev/null || true
  xcrun simctl bootstatus "$UDID" -b >/dev/null 2>&1
  xcrun simctl ui "$UDID" appearance dark
  xcrun simctl status_bar "$UDID" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 2>/dev/null || true
  xcrun simctl uninstall "$UDID" $BID 2>/dev/null; xcrun simctl install "$UDID" "$APP"
  shot() { local n="$1"; shift; xcrun simctl terminate "$UDID" $BID 2>/dev/null || true; xcrun simctl launch "$UDID" $BID "$@" >/dev/null 2>&1; sleep "${WAIT:-4}"; xcrun simctl io "$UDID" screenshot "$OUT/$PFX-$n.png" >/dev/null 2>&1; echo "shot $PFX-$n"; }
else
  APP="$2"; SCOPE="${3:-full}"; PFX=mac
  W="$(mktemp -d)"; cp -R "$APP" "$W/Parlor.app"
  cat > "$W/ent.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>com.apple.security.cs.disable-library-validation</key><true/></dict></plist>
PL
  codesign --force --deep --sign - --entitlements "$W/ent.plist" "$W/Parlor.app" >/dev/null 2>&1
  shot() { local n="$1"; shift; rm -f "$OUT/mac-$n.png"; for try in 1 2 3; do timeout 90 "$W/Parlor.app/Contents/MacOS/Parlor" --snapshot "$OUT/mac-$n.png" "$@" >/dev/null 2>&1; [ -f "$OUT/mac-$n.png" ] && { echo "shot mac-$n"; return; }; done; echo "FAILED mac-$n"; }
fi
for c in media screen spine; do
  shot "wall-$c" --systems-gallery wall --systems-concept $c
  [ "$SCOPE" = full ] && shot "chips-$c" --systems-gallery chips --systems-concept $c
done
shot sheet --systems-gallery sheet
shot library-media --seed-demo --layout shelves
for s in $DETAIL; do [ "$SCOPE" = full ] && shot "detail-$s" --systems-gallery detail --systems-id $s; done
case "$PFX" in tv*) ;; *) shot sidebar --systems-gallery sidebar ;; esac
if [ "$MODE" = sim ]; then xcrun simctl status_bar "$UDID" clear 2>/dev/null || true; [ "$WAS" = 0 ] && xcrun simctl shutdown "$UDID"; else rm -rf "$W"; fi
