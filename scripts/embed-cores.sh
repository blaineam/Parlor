#!/bin/bash
# Xcode build phase: wrap every built core dylib for this SDK in a signed .framework inside the app bundle.
# Cores ship in the bundle (App Review 2.5.2), never downloaded. Missing cores are simply not installed.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SDK="${PLATFORM_NAME:-iphonesimulator}"
DEST="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH"
mkdir -p "$DEST"
# Rust host static library for this SDK
[ -f "$ROOT/build/host/$SDK/libparlor_host.a" ] || "$ROOT/scripts/build-host.sh" "$SDK" >&2
for DYLIB in "$ROOT/build/cores/$SDK/"*_libretro.dylib; do
  [ -f "$DYLIB" ] || continue
  CORE="$(basename "$DYLIB" .dylib)"
  FW="$DEST/$CORE.framework"
  rm -rf "$FW"; mkdir -p "$FW"
  cp "$DYLIB" "$FW/$CORE"
  install_name_tool -id "@rpath/$CORE.framework/$CORE" "$FW/$CORE"
  ID="$(echo "${CORE%_libretro}" | tr '_' '-')"
  cat > "$FW/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>$CORE</string>
<key>CFBundleIdentifier</key><string>com.blainemiller.parlor.core.$ID</string>
<key>CFBundleName</key><string>$CORE</string>
<key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
</dict></plist>
PL
  codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" --timestamp=none "$FW"
done
