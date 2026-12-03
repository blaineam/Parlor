#!/bin/bash
# Xcode build phase: wrap every built core dylib for this SDK in a signed .framework inside the app bundle.
# Cores ship in the bundle (App Review 2.5.2), never downloaded. Missing cores are simply not installed.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SDK="${PLATFORM_NAME:-iphonesimulator}"
DEST="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH"
mkdir -p "$DEST"; rm -rf "$DEST"/*_libretro.framework
# Rust host static library for this SDK
[ -f "$ROOT/build/host/$SDK/libparlor_host.a" ] || "$ROOT/scripts/build-host.sh" "$SDK" >&2
for DYLIB in "$ROOT/build/cores/$SDK/"*_libretro.dylib; do
  [ -f "$DYLIB" ] || continue
  CORE="$(basename "$DYLIB" .dylib)"
  grep -qx "${CORE%_libretro}" <(grep -v '^#' "$ROOT/scripts/shippable-cores.txt") || { echo "skipping non-shippable core $CORE" >&2; continue; }
  FW="$DEST/$CORE.framework"
  rm -rf "$FW"
  if [ "$SDK" = macosx ]; then
    mkdir -p "$FW/Versions/A/Resources"; PLIST="$FW/Versions/A/Resources/Info.plist"
    cp "$DYLIB" "$FW/Versions/A/$CORE"
    ln -s A "$FW/Versions/Current"; ln -s "Versions/Current/$CORE" "$FW/$CORE"; ln -s Versions/Current/Resources "$FW/Resources"
  else
    mkdir -p "$FW"; PLIST="$FW/Info.plist"
    cp "$DYLIB" "$FW/$CORE"
  fi
  ID="$(echo "${CORE%_libretro}" | tr '_' '-')"
  # App Store validation needs the minimum OS and the supported platform in every embedded framework (error 90360).
  case "$SDK" in
    iphoneos|iphonesimulator) PLAT=iPhoneOS; MIN="${IPHONEOS_DEPLOYMENT_TARGET:-17.0}"; MINKEY=MinimumOSVersion ;;
    appletvos|appletvsimulator) PLAT=AppleTVOS; MIN="${TVOS_DEPLOYMENT_TARGET:-17.0}"; MINKEY=MinimumOSVersion ;;
    *) PLAT=MacOSX; MIN="${MACOSX_DEPLOYMENT_TARGET:-14.0}"; MINKEY=LSMinimumSystemVersion ;;
  esac
  cat > "$PLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>$CORE</string>
<key>CFBundleIdentifier</key><string>com.blainemiller.parlor.core.$ID</string>
<key>CFBundleName</key><string>$CORE</string>
<key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleSupportedPlatforms</key><array><string>$PLAT</string></array>
<key>$MINKEY</key><string>$MIN</string>
</dict></plist>
PL
  # Lean bundle: drop local symbols and debug info (cores export only retro_* globals; dlsym still works).
  if [ "$SDK" = macosx ]; then strip -x -S "$FW/Versions/A/$CORE" 2>/dev/null || true; else strip -x -S "$FW/$CORE" 2>/dev/null || true; fi
  xattr -cr "$FW" 2>/dev/null || true   # iCloud/Finder xattrs break codesign
  codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" --timestamp=none "$FW"
done
