#!/bin/bash
# Xcode build phase: wrap each built core dylib in a signed .framework inside the app bundle.
# Cores ship in the bundle (App Review 2.5.2), never downloaded.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SDK="${PLATFORM_NAME:-iphonesimulator}"
DEST="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH"
CORE="mgba_libretro"
DYLIB="$ROOT/build/cores/$SDK/$CORE.dylib"
[ -f "$DYLIB" ] || "$ROOT/scripts/build-core-mgba.sh" "$SDK"
FW="$DEST/$CORE.framework"
rm -rf "$FW"; mkdir -p "$FW"
cp "$DYLIB" "$FW/$CORE"
install_name_tool -id "@rpath/$CORE.framework/$CORE" "$FW/$CORE"
cat > "$FW/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>$CORE</string>
<key>CFBundleIdentifier</key><string>com.blainemiller.parlor.core.mgba</string>
<key>CFBundleName</key><string>$CORE</string>
<key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleShortVersionString</key><string>0.11</string>
<key>CFBundleVersion</key><string>1</string>
<key>MinimumOSVersion</key><string>17.0</string>
</dict></plist>
PL
codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" --timestamp=none "$FW"
