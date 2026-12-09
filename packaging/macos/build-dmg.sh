#!/bin/bash
set -euo pipefail

# Parlor for Mac, direct download: build the Release app, sign it (Developer ID, or ad hoc), optionally notarise and staple,
# and package it as a DMG. Run on a macOS machine with Xcode, XcodeGen and Rust; the Rust host (build/host/macosx) and the
# bundled cores (build/cores/macosx) must already be built (scripts/build-host.sh macosx, scripts/build-all-cores.sh macosx).
# Cores are bundled by scripts/embed-cores.sh, never downloaded.
#
#   packaging/macos/build-dmg.sh --out DIR [--version X.Y.Z] [--notarize]
#
# Signing identity: SIGN_IDENTITY env (a name or SHA-1 of a "Developer ID Application" certificate in the keychain);
# when unset the build is ad hoc signed (Parlor-<v>-macos-adhoc.dmg, cannot be notarised, Gatekeeper refuses it).
# --notarize needs a Developer ID identity and NOTARY_KEY_PATH (App Store Connect API key .p8), NOTARY_KEY_ID, NOTARY_ISSUER_ID.
# Entitlements: Support/Parlor-mac-direct.entitlements (the App Store set without iCloud/CloudKit/push), docs/MACOS-DISTRIBUTION.md.

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
APPLE="$ROOT/Apple/Parlor"
APP_NAME="Parlor"
OUT_DIR=""; VERSION=""; NOTARIZE=false
while [ $# -gt 0 ]; do
  case $1 in
    --out) OUT_DIR="$2"; shift ;;
    --version) VERSION="$2"; shift ;;
    --notarize) NOTARIZE=true ;;
    *) echo "unknown argument: $1"; exit 2 ;;
  esac
  shift
done
[ -n "$OUT_DIR" ] || { echo "--out DIR is required"; exit 2; }
mkdir -p "$OUT_DIR"; OUT_DIR="$(cd "$OUT_DIR" && pwd)"

ID="${SIGN_IDENTITY:-}"; ADHOC=false
if [ -z "$ID" ] || [ "$ID" = "-" ]; then ADHOC=true; ID="-"; fi
if [ "$ADHOC" = true ] && [ "$NOTARIZE" = true ]; then echo "error: --notarize needs SIGN_IDENTITY (Developer ID Application)"; exit 2; fi
if [ "$NOTARIZE" = true ]; then
  for v in NOTARY_KEY_PATH NOTARY_KEY_ID NOTARY_ISSUER_ID; do [ -n "${!v:-}" ] || { echo "error: $v is not set"; exit 2; }; done
fi
TS="--timestamp"; [ "$ADHOC" = true ] && TS="--timestamp=none"

[ -f "$ROOT/build/host/macosx/libparlor_host.a" ] || { echo "error: build/host/macosx/libparlor_host.a missing (scripts/build-host.sh macosx)"; exit 1; }
CORES=$(find "$ROOT/build/cores/macosx" -name '*_libretro.dylib' 2>/dev/null | wc -l | tr -d ' ')
[ "$CORES" -gt 0 ] || { echo "error: no cores in build/cores/macosx (scripts/build-all-cores.sh macosx)"; exit 1; }
echo "Host library present, $CORES core(s) to bundle"

[ -n "$VERSION" ] || VERSION=$(awk -F'"' '/MARKETING_VERSION/ {print $2; exit}' "$APPLE/project.yml")

# --- build ---------------------------------------------------------------------------------------------
echo "=== Building $APP_NAME $VERSION (Release, $([ "$ADHOC" = true ] && echo "ad hoc" || echo "Developer ID")) ==="
( cd "$APPLE" && xcodegen generate >/dev/null )
DD="$OUT_DIR/dd"
EXTRA=()
[ -n "${APPLE_TEAM_ID:-}" ] && EXTRA+=(DEVELOPMENT_TEAM="$APPLE_TEAM_ID")
set +e
xcodebuild -project "$APPLE/Parlor.xcodeproj" -scheme ParlorMac -configuration Release -destination 'generic/platform=macOS' \
  -derivedDataPath "$DD" MARKETING_VERSION="$VERSION" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$ID" CODE_SIGNING_REQUIRED=YES CODE_SIGNING_ALLOWED=YES \
  PROVISIONING_PROFILE_SPECIFIER="" CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
  CODE_SIGN_ENTITLEMENTS=Support/Parlor-mac-direct.entitlements OTHER_CODE_SIGN_FLAGS="$TS" \
  ${EXTRA[@]+"${EXTRA[@]}"} build >"$OUT_DIR/xcodebuild.log" 2>&1
rc=$?
set -e
if [ $rc -ne 0 ]; then echo "xcodebuild failed (exit $rc); last lines:"; tail -60 "$OUT_DIR/xcodebuild.log"; exit 1; fi
SRC_APP="$DD/Build/Products/Release/$APP_NAME.app"
[ -d "$SRC_APP" ] || { echo "error: $SRC_APP not found"; exit 1; }

STAGE=$(mktemp -d "${TMPDIR:-/tmp}/parlor-dmg.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/$APP_NAME.app"
ditto "$SRC_APP" "$APP"
xattr -cr "$APP" 2>/dev/null || true

# --- sign inside out -----------------------------------------------------------------------------------
# embed-cores.sh signs each core framework without the hardened runtime or a secure timestamp, which notarisation rejects,
# so every nested bundle is signed again here (frameworks first, then the app with its entitlements).
echo "=== Signing (hardened runtime) ==="
shopt -s nullglob
for fw in "$APP"/Contents/Frameworks/*.framework; do
  codesign --force --sign "$ID" --options runtime $TS "$fw"
done
shopt -u nullglob
codesign --force --sign "$ID" --options runtime $TS --entitlements "$APPLE/Support/Parlor-mac-direct.entitlements" "$APP"
codesign --verify --strict --deep --verbose=2 "$APP"

notarize() { # notarize <file>: submit with the ASC API key and wait; fails the build unless Accepted
  local log; log=$(xcrun notarytool submit "$1" --key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID" --wait --output-format json)
  echo "$log"
  local id; id=$(echo "$log" | /usr/bin/python3 -c 'import json,sys; print(json.load(sys.stdin).get("id",""))')
  if ! grep -q '"status" *: *"Accepted"' <<<"$log"; then
    [ -n "$id" ] && xcrun notarytool log "$id" --key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID" || true
    echo "error: notarisation of $1 was not accepted"; exit 1
  fi
}

if [ "$NOTARIZE" = true ]; then
  echo "=== Notarising the app ==="
  ditto -c -k --keepParent "$APP" "$STAGE/app.zip"
  notarize "$STAGE/app.zip"
  xcrun stapler staple "$APP"
fi

# --- DMG -----------------------------------------------------------------------------------------------
echo "=== Creating DMG ==="
VOLNAME="Neon Parlor"
DMG_NAME="$APP_NAME-$VERSION-macos.dmg"; [ "$ADHOC" = true ] && DMG_NAME="$APP_NAME-$VERSION-macos-adhoc.dmg"
DMG="$OUT_DIR/$DMG_NAME"; rm -f "$DMG"
BG="$STAGE/dmg-background.png"
swift "$ROOT/packaging/macos/generate-dmg-background.swift" "$ROOT/docs/assets/icon/export/macos-1024.png" "$BG"
DMG_TEMP="$STAGE/parlor-temp.dmg"
SIZE_MB=$(( $(du -sm "$APP" | cut -f1) + 40 ))
hdiutil detach "/Volumes/$VOLNAME" -force >/dev/null 2>&1 || true
hdiutil create -volname "$VOLNAME" -fs HFS+ -size "${SIZE_MB}m" "$DMG_TEMP" -quiet
ATTACH_OUT=$(hdiutil attach -readwrite -noverify "$DMG_TEMP")
DEVICE=$(echo "$ATTACH_OUT" | head -1 | awk '{print $1}')
VOLUME="/Volumes/$VOLNAME"
ditto "$APP" "$VOLUME/$APP_NAME.app"
ln -s /Applications "$VOLUME/Applications"
mkdir -p "$VOLUME/.background"
COPYFILE_DISABLE=1 cp "$BG" "$VOLUME/.background/background.png"
SetFile -a V "$VOLUME/.background" 2>/dev/null || true
sleep 2
# Finder lays the window out and writes .DS_Store (needs the GUI session a hosted macOS runner has; verify-dmg.sh fails the build
# if the layout is missing, so an unstyled DMG can never ship unnoticed).
osascript <<APPLESCRIPT || echo "WARNING: Finder layout step failed; verify-dmg.sh will fail on the missing layout"
tell application "Finder"
    tell disk "$VOLNAME"
        open
        delay 2
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set bounds of container window to {100, 100, 760, 500}
        set viewOptions to icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 100
        set background picture of viewOptions to file ".background:background.png"
        set position of item "$APP_NAME.app" of container window to {165, 185}
        set position of item "Applications" of container window to {495, 185}
        close
        delay 1
        open
        delay 2
        close
    end tell
end tell
APPLESCRIPT
sync; sleep 2
hdiutil detach "$DEVICE" -quiet 2>/dev/null || hdiutil detach "$DEVICE" -force -quiet 2>/dev/null || true
hdiutil convert "$DMG_TEMP" -format UDZO -imagekey zlib-level=9 -o "$DMG" -quiet
[ "$ADHOC" = false ] && codesign --force --sign "$ID" --timestamp "$DMG"

if [ "$NOTARIZE" = true ]; then
  echo "=== Notarising the DMG ==="
  notarize "$DMG"
  xcrun stapler staple "$DMG"
fi
echo "DMG: $DMG ($(du -h "$DMG" | cut -f1))$([ "$NOTARIZE" = true ] || echo ' NOT notarised')"
