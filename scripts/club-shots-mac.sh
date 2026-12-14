#!/bin/bash
# Neon Club screen on macOS: the app snapshots its own window (--snapshot), as scripts/ux-shots-mac.sh does. CI only.
# usage: club-shots-mac.sh <path to Parlor.app> <out dir>
set -uo pipefail
APP="$1"; OUT="$2"; mkdir -p "$OUT"
W="$(mktemp -d)"; cp -R "$APP" "$W/Parlor.app"
cat > "$W/ent.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>com.apple.security.cs.disable-library-validation</key><true/></dict></plist>
PL
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.blainemiller.parlor.shots" "$W/Parlor.app/Contents/Info.plist"
export PARLOR_DATA_ROOT="$W/data"
codesign --force --deep --sign - --entitlements "$W/ent.plist" "$W/Parlor.app" >/dev/null 2>&1
snap() { local n="$1"; shift; rm -f "$OUT/mac-$n.png"
  for try in 1 2 3; do
    defaults delete com.blainemiller.parlor.shots >/dev/null 2>&1; rm -rf "$PARLOR_DATA_ROOT"
    "$W/Parlor.app/Contents/MacOS/Parlor" --snapshot "$OUT/mac-$n.png" "$@" >"$OUT/mac-$n.log" 2>&1 & local app=$!
    ( sleep 90; kill $app 2>/dev/null ) & local dog=$!
    sleep 3; open "$W/Parlor.app" >/dev/null 2>&1; wait $app; kill $dog 2>/dev/null
    [ -f "$OUT/mac-$n.png" ] && { rm -f "$OUT/mac-$n.log"; echo "shot mac-$n"; return; }
  done; echo "FAILED mac-$n"; }
snap club --seed-demo --screen club --club-demo --window-size 900x1100
snap club-member --seed-demo --screen club --club-demo --club-member --window-size 900x1100
snap club-ja --seed-demo --screen club --club-demo --window-size 900x1100 -AppleLanguages "(ja)"
snap settings --seed-demo --screen settings
defaults delete com.blainemiller.parlor.shots >/dev/null 2>&1
rm -rf "$W"
