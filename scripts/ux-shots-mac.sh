#!/bin/bash
# Mac screens: the app snapshots its own window (--snapshot), so no screen-recording permission is needed.
# usage: ux-shots-mac.sh <path to Parlor.app>
set -uo pipefail
APP="$1"; OUT="$(cd "$(dirname "$0")/.." && pwd)/docs/assets/ux"; mkdir -p "$OUT"
# The sandboxed app cannot write where we can read, so snapshot with an ad-hoc-signed, unsandboxed copy.
W="$(mktemp -d)"; cp -R "$APP" "$W/Parlor.app"
cat > "$W/ent.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>com.apple.security.cs.disable-library-validation</key><true/></dict></plist>
PL
# Own bundle id and a scratch library: the capture must never read or write the installed Parlor's preferences or games.
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.blainemiller.parlor.shots" "$W/Parlor.app/Contents/Info.plist"
export PARLOR_DATA_ROOT="$W/data"
codesign --force --deep --sign - --entitlements "$W/ent.plist" "$W/Parlor.app" >/dev/null 2>&1
snap() { local n="$1"; shift; [ -n "${ONLY:-}" ] && [ "$ONLY" != "$n" ] && return; rm -f "$OUT/mac-$n.png"; for try in 1 2 3; do defaults delete com.blainemiller.parlor.shots >/dev/null 2>&1; rm -rf "$PARLOR_DATA_ROOT"; timeout 90 "$W/Parlor.app/Contents/MacOS/Parlor" --snapshot "$OUT/mac-$n.png" "$@" >/dev/null 2>&1 & local app=$!; sleep 3; open "$W/Parlor.app" >/dev/null 2>&1; wait $app; [ -f "$OUT/mac-$n.png" ] && { echo "shot mac-$n"; return; }; done; echo "FAILED mac-$n"; }
snap library-wall --seed-demo --layout wall
snap library-grid --seed-demo --layout grid
snap library-list --seed-demo --layout list
snap library-shelves --seed-demo --layout shelf
snap settings --seed-demo --sheet settings
snap editor --seed-demo --screen editor
snap room --seed-demo --screen room
snap join --seed-demo --screen join
snap controllers --seed-demo --screen controllers
snap systems --seed-demo --screen systems
defaults delete com.blainemiller.parlor.shots >/dev/null 2>&1
rm -rf "$W"
