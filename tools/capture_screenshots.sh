#!/bin/bash
# App Store screenshots for Parlor (Neon Parlor), caption-free so one base set serves every locale.
#
#   Tools/capture_screenshots.sh [iphone|ipad|tv|mac|all]      default: all
#   SKIP_BUILD=1   reuse the Debug builds in $DD       ONLY=<scene>   one scene     SKIP_UPLOAD (see upload_screenshots.sh)
#
# Output: screenshots/<rawKey>/NN-name.png at the exact App Store sizes
#   iphone-6.9 1320x2868 (APP_IPHONE_67)   ipad-13 2064x2752 (APP_IPAD_PRO_3GEN_129)
#   appletv    3840x2160 (APP_APPLE_TV)    mac     2880x1800 (APP_DESKTOP)
#
# Only allowed content is shown (docs/ASC-NOTES.md): the four original Parlor Arcade games that need no files
# (`--starter-ids bumperbash,sliceshowdown,pizzapuck,toppingpanic`), the app's own screens, and demo room names.
# Every run uses a scratch data root (PARLOR_DATA_ROOT), never anybody's real library, and a sandbox-free Debug build.
# Simulators are shut down afterwards when this script booted them. Builds go through the shared build lock.
#
# Debug hooks used (all DEBUG-only): --install-starter --starter-ids, --layout, --hide-sidebar, --autoplay <title>,
# --pause-after <s>, --sheet settings, --screen room|controllers|touch, --seed-demo, and on the Mac
# --snapshot <png> [--snapshot-after s] [--window-size 1440x900] (renders the window AND paints the Metal game frame into it,
# so no Screen Recording permission is needed).
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${OUT:-$ROOT/screenshots}"
DD="${DD:-/tmp/parlor-shots-dd}"
PROJ="$ROOT/Apple/Parlor/Parlor.xcodeproj"
BID=com.blainemiller.parlor
IDS="bumperbash,sliceshowdown,pizzapuck,toppingpanic"
STARTER=(--install-starter --starter-ids "$IDS")
WHICH="${1:-all}"

# iPhone 17 Pro Max = 1320x2868; iPad Pro 13-inch (M5) = 2064x2752; Apple TV 4K (3rd generation) = 1920x1080 at 2x = 3840x2160 via sips.
IPHONE_NAME="${IPHONE_NAME:-iPhone 17 Pro Max}"
IPAD_NAME="${IPAD_NAME:-iPad Pro 13-inch (M5)}"
TV_NAME="${TV_NAME:-Apple TV 4K (3rd generation)}"

build() { # scheme sdk destination
  [ -n "${SKIP_BUILD:-}" ] && return 0
  PARLOR_SKIP_HOST=1 lockf -k /tmp/parlor-build.lock xcodebuild -project "$PROJ" -scheme "$1" -configuration Debug -sdk "$2" \
    -destination "$3" -derivedDataPath "$DD" CODE_SIGNING_ALLOWED=NO build > "/tmp/parlor-shots-$1.log" 2>&1 \
    || { echo "build $1 failed, see /tmp/parlor-shots-$1.log"; exit 1; }
}

udid_for() { # name -> first available simulator with exactly this name
  xcrun simctl list devices available -j | python3 -I -c "
import json,sys
n=sys.argv[1]
for rt,ds in json.load(sys.stdin)['devices'].items():
    for d in ds:
        if d['name']==n: print(d['udid']); sys.exit(0)
sys.exit(1)" "$1"
}

# sim_run <udid> <rawKey> <app> <sdk dir> <scenes...>   scenes are "name|wait|args..."
sim_run() {
  local U="$1" KEY="$2" APP="$3"; shift 3
  local dir="$OUT/$KEY"; mkdir -p "$dir"
  local was; was=$(xcrun simctl list devices | grep "$U" | grep -c Booted || true)
  xcrun simctl boot "$U" 2>/dev/null || true
  xcrun simctl bootstatus "$U" -b >/dev/null 2>&1
  xcrun simctl ui "$U" appearance dark
  xcrun simctl status_bar "$U" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 2>/dev/null || true
  xcrun simctl uninstall "$U" $BID 2>/dev/null || true
  xcrun simctl install "$U" "$APP"
  local scene n w args i=0
  for scene in "$@"; do
    i=$((i + 1)); IFS='|' read -r n w args <<< "$scene"
    [ -n "${ONLY:-}" ] && [ "$ONLY" != "$n" ] && continue
    xcrun simctl terminate "$U" $BID 2>/dev/null || true
    local root; root="$(mktemp -d /tmp/parlor-shots-root.XXXX)"
    # shellcheck disable=SC2086
    SIMCTL_CHILD_PARLOR_DATA_ROOT="$root" timeout 120 xcrun simctl launch "$U" $BID $args >/dev/null
    sleep "$w"
    local f; f="$dir/$(printf '%02d' $i)-$n.png"
    timeout 60 xcrun simctl io "$U" screenshot "$f" >/dev/null 2>&1 && echo "shot $KEY/$(basename "$f")"
    xcrun simctl terminate "$U" $BID 2>/dev/null || true
    rm -rf "$root"
  done
  xcrun simctl status_bar "$U" clear 2>/dev/null || true
  [ "$was" = 0 ] && xcrun simctl shutdown "$U"
  return 0
}

# Scenes shared by iPhone and iPad. (No game-running scene on simulators: cores load too slowly there and the loading cover names the
# system. The Mac captures the game and the pause menu with the real frame.) "name|seconds to wait|launch arguments"
SCENES_IOS=(
  "library|12|${STARTER[*]} --layout wall"
  "play-with-friends|8|--seed-demo --screen room"
  "settings|12|${STARTER[*]} --sheet settings"
  "controllers|8|--seed-demo --screen controllers"
)
SCENES_TV=(
  "library|14|${STARTER[*]} --layout wall"
  "play-with-friends|10|--seed-demo --screen room"
  # (tvOS settings and controllers screens are not store-ready yet: sheet clipped, plain rows. Add them back when redesigned.)
)

capture_iphone() {
  build Parlor iphonesimulator 'generic/platform=iOS Simulator'
  sim_run "$(udid_for "$IPHONE_NAME")" iphone-6.9 "$DD/Build/Products/Debug-iphonesimulator/Parlor.app" "${SCENES_IOS[@]}"
}
capture_ipad() {
  build Parlor iphonesimulator 'generic/platform=iOS Simulator'
  sim_run "$(udid_for "$IPAD_NAME")" ipad-13 "$DD/Build/Products/Debug-iphonesimulator/Parlor.app" "${SCENES_IOS[@]}"
}
capture_tv() {
  build ParlorTV appletvsimulator 'generic/platform=tvOS Simulator'
  sim_run "$(udid_for "$TV_NAME")" appletv "$DD/Build/Products/Debug-appletvsimulator/Parlor.app" "${SCENES_TV[@]}"
  # The 4K simulator screenshots at 1920x1080 points x2 already; make sure of the size (3840x2160).
  for f in "$OUT"/appletv/*.png; do
    [ -f "$f" ] || continue
    w=$(sips -g pixelWidth "$f" | awk '/pixelWidth/{print $2}')
    [ "$w" = 1920 ] && sips -z 2160 3840 "$f" >/dev/null
  done
}

# Mac: the app snapshots its own window, game frame included (Debug build, ad-hoc signed unsandboxed copy).
capture_mac() {
  build ParlorMac macosx 'platform=macOS'
  local APP="$DD/Build/Products/Debug/Parlor.app" W; W="$(mktemp -d /tmp/parlor-shots-mac.XXXX)"
  local dir="$OUT/mac"; mkdir -p "$dir"
  cp -R "$APP" "$W/Parlor.app"
  cat > "$W/ent.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>com.apple.security.cs.disable-library-validation</key><true/></dict></plist>
PL
  codesign --force --deep --sign - --entitlements "$W/ent.plist" "$W/Parlor.app" >/dev/null 2>&1
  local i=0 scene n after args
  # "name|snapshot-after seconds|launch arguments" (all at 1440x900 points, 2x = 2880x1800)
  for scene in \
    "library|10|${STARTER[*]} --layout wall --hide-sidebar" \
    "game|25|${STARTER[*]} --autoplay Bumper --press 3@8" \
    "pause|25|${STARTER[*]} --autoplay Pizza --pause-after 14" \
    "play-with-friends|8|--seed-demo --screen room" \
    "settings|10|${STARTER[*]} --sheet settings"; do
    i=$((i + 1)); IFS='|' read -r n after args <<< "$scene"
    [ -n "${ONLY:-}" ] && [ "$ONLY" != "$n" ] && continue
    local f; f="$dir/$(printf '%02d' $i)-$n.png"; rm -f "$f"
    local root; root="$(mktemp -d /tmp/parlor-shots-root.XXXX)"
    for try in 1 2 3; do
      # shellcheck disable=SC2086
      PARLOR_DATA_ROOT="$root" timeout 150 "$W/Parlor.app/Contents/MacOS/Parlor" --snapshot "$f" --snapshot-after "$after" --window-size 1440x900 $args >/dev/null 2>&1
      [ -f "$f" ] && { echo "shot mac/$(basename "$f")"; break; }
    done
    rm -rf "$root"
  done
  rm -rf "$W"
}

case "$WHICH" in
  iphone) capture_iphone ;;
  ipad) capture_ipad ;;
  tv) capture_tv ;;
  mac) capture_mac ;;
  all) capture_iphone; capture_ipad; capture_tv; capture_mac ;;
  *) echo "usage: $0 [iphone|ipad|tv|mac|all]"; exit 2 ;;
esac
