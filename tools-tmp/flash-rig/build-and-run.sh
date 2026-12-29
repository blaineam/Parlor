#!/bin/bash
# usage: build-and-run.sh mac|sim  (rig dir prepared at $RIG)
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; repo="$(cd "$here/../.." && pwd)"; mode="$1"
src=("$here/main.swift" "$repo/Apple/Parlor/Sources/Flash/FlashSchemeHandler.swift" "$repo/Apple/Parlor/Sources/Flash/FlashRuntime.swift")
app="$RUNNER_TEMP/$mode/Rig.app"
plist() { cat <<P
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.parlor.flashrig</string><key>CFBundleExecutable</key><string>RigApp</string><key>CFBundleName</key><string>Rig</string>
<key>CFBundlePackageType</key><string>APPL</string><key>CFBundleVersion</key><string>1</string><key>CFBundleShortVersionString</key><string>1</string><key>UILaunchScreen</key><dict/></dict></plist>
P
}
if [ "$mode" = mac ]; then
  mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"; plist > "$app/Contents/Info.plist"; cp -R "$RIG" "$app/Contents/Resources/rig"
  swiftc -parse-as-library -swift-version 5 -target arm64-apple-macos14.0 "${src[@]}" -o "$app/Contents/MacOS/RigApp" 2>&1 | grep error: ; codesign -s - -f "$app"
  perl -e 'alarm 1500; exec @ARGV' "$app/Contents/MacOS/RigApp" 2>/dev/null
else
  mkdir -p "$app"; plist > "$app/Info.plist"; cp -R "$RIG" "$app/rig"
  xcrun -sdk iphonesimulator swiftc -parse-as-library -swift-version 5 -target arm64-apple-ios17.0-simulator "${src[@]}" -o "$app/RigApp" 2>&1 | grep -v warning: | tail -25; [ -f "$app/RigApp" ] || exit 1; codesign -s - -f "$app"
  xcrun simctl list runtimes | grep iOS
  xcrun simctl list runtimes -j | python3 -c "
import json,sys
for x in json.load(sys.stdin)['runtimes']:
    if x['platform']=='iOS' and x['isAvailable']:
        t=[d for d in x['supportedDeviceTypes'] if 'Pro Max' in d['name']]
        print(x['identifier']+'|'+sorted(t,key=lambda d:int(''.join(c for c in d['name'] if c.isdigit()) or 0))[-1]['identifier'])" > /tmp/rts
  tail -${RUNTIMES:-1} /tmp/rts | while IFS='|' read -r rt dt; do
    echo "== $rt $dt"; u=$(xcrun simctl create rig "$dt" "$rt"); xcrun simctl boot "$u"; xcrun simctl bootstatus "$u" -b >/dev/null; xcrun simctl install "$u" "$app"
    rm -f /tmp/rig.log; SIMCTL_CHILD_RIGLOG=/tmp/rig.log xcrun simctl launch "$u" com.parlor.flashrig </dev/null
    for k in $(seq 1 100); do sleep 5; grep -q RIG-DONE /tmp/rig.log 2>/dev/null && break; done; cat /tmp/rig.log; xcrun simctl shutdown "$u"
  done
fi
