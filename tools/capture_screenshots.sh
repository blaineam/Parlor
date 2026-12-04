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
# Only allowed content is shown (docs/ASC-NOTES.md): the bundled Parlor Arcade games and bundled homebrew (the `IDS` list below), the app's
# own screens and demo room names ("Alex"). Short system names are fine; no commercial titles, other platforms or personal names (so no List layout).
# Every run uses a scratch data root (PARLOR_DATA_ROOT), never anybody's real library, and a sandbox-free Debug build.
# Simulators are shut down afterwards when this script booted them. Builds go through the shared build lock.
# Game-running and pause scenes exist for the Mac only: the simulator builds have no Parlor Arcade cores ("Can't start this game").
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
# The wide shelf: every bundled Parlor Arcade game plus the bundled homebrew (all openly licensed, THIRD_PARTY_NOTICES.md). Short system names
# (NES, SNES, Game Boy...) are allowed on cabinets and chips; commercial titles and art never appear because none are installed (scratch data root).
# Left out on purpose: pong-2600 (a famous commercial title name) and geometrix (its title screen names its author).
IDS="bumperbash,sliceshowdown,pizzapuck,toppingpanic,aurora-veil,gem-grotto,meteor-parade,ripple-duel,prism-chase,lantern-drift,moonlap,tidebeat,dimmer,fizzpop,furniture-fight,firebrawl,annalog,thwaite,concentration-room,tobu,tobu-deluxe,dawn-will-come,hat-wizard,robotfindskitten,libbet,ucity,grimlight,kleleatoms,cyloid,legendary-spear,berta-butterflies,gothicvania"
STARTER=(--install-starter --starter-ids "$IDS")
NATIVE=(--install-starter --starter-ids "bumperbash,sliceshowdown,pizzapuck,toppingpanic")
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
  "library|20|${STARTER[*]} --layout wall"
  "covers|20|${STARTER[*]} --layout grid"
  # (game and pause scenes are Mac only: on iOS/tvOS simulators the Parlor Arcade cores are not available, "Can't start this game", black frame.)
  "play-with-friends|10|--seed-demo --screen room"
  "controllers|10|--seed-demo --screen controllers"
  # (the Systems and cores screen is left out: it shows full console names and "SOON / No core in this build" rows.)
  "nes-cabinets|20|${STARTER[*]} --layout wall --filter nes"
  "gbc-covers|20|${STARTER[*]} --layout grid --filter gbc"
  # (no list layout: it prints the homebrew authors' personal names.)
  "settings|15|${STARTER[*]} --layout wall --sheet settings"
)
# iPad: no filtered-system scenes (their page titles spell out full console names and the page is mostly empty).
SCENES_IPAD=()
for _s in "${SCENES_IOS[@]}"; do case "$_s" in nes-cabinets*|gbc-covers*) ;; *) SCENES_IPAD+=("$_s") ;; esac; done
SCENES_TV=(
  "library|20|${STARTER[*]} --layout wall"
  "covers|20|${STARTER[*]} --layout grid"
  "nes-cabinets|20|${STARTER[*]} --layout wall --filter nes"
  "gbc-covers|20|${STARTER[*]} --layout grid --filter gbc"
  # (tvOS room screen is clipped ("Lea..." button) and settings/controllers are not store-ready yet.)
)

# iPadOS draws a small grey window-resize grabber in the bottom-right corner of every simulator screenshot. Cover it with the pixels
# from just above it (the backgrounds and cabinet sides are vertically uniform there).
fix_ipad_corner() {
  python3 -I - "$@" <<'PY'
import sys
from PIL import Image
for f in sys.argv[1:]:
    if "covers" in f:
        # The grabber sits over a cover's horizontal bands (cover edge at x 2031): repeat each row's pixel from just left of it
        # (inside the cover) and from just right of it (outside), which suits stripes and flat backgrounds.
        im = Image.open(f).convert("RGB"); w, h = im.size; px = im.load()
        for y in range(h - 107, h):
            for x in range(w - 72, w):
                px[x, y] = px[1992, y] if x < 2031 else px[w - 3, y]
        im.save(f); continue
    im = Image.open(f).convert("RGB"); w, h = im.size
    box = (w - 72, h - 107, w, h)   # the grabber sits at about x 1999-2048, y 2654-2728 of 2064x2752
    # Cabinet walls: copy one cabinet row (626 px) up so the stripes and panel line up; plain screens: just 90 px up.
    dy = 626 if ("library" in f or "settings" in f) else 90
    im.paste(im.crop((box[0], box[1] - dy, box[2], box[3] - dy)), box[:2]); im.save(f)
PY
}
capture_iphone() {
  build Parlor iphonesimulator 'generic/platform=iOS Simulator'
  sim_run "$(udid_for "$IPHONE_NAME")" iphone-6.9 "$DD/Build/Products/Debug-iphonesimulator/Parlor.app" "${SCENES_IOS[@]}"
}
capture_ipad() {
  build Parlor iphonesimulator 'generic/platform=iOS Simulator'
  sim_run "$(udid_for "$IPAD_NAME")" ipad-13 "$DD/Build/Products/Debug-iphonesimulator/Parlor.app" "${SCENES_IPAD[@]}"
  fix_ipad_corner "$OUT"/ipad-13/*.png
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
    "pause|8|--seed-demo --screen pause" \
    "play-with-friends|8|--seed-demo --screen room" \
    "settings|10|${STARTER[*]} --layout wall --hide-sidebar --sheet settings --compose-sheet --shot-sync-idle"; do
    i=$((i + 1)); IFS='|' read -r n after args <<< "$scene"
    [ -n "${ONLY:-}" ] && [ "$ONLY" != "$n" ] && continue
    local f; f="$dir/$(printf '%02d' $i)-$n.png"; rm -f "$f"
    local root; root="$(mktemp -d /tmp/parlor-shots-root.XXXX)"
    # Launched from a plain shell, SwiftUI sometimes never opens the default window (NSApp.windows stays empty and the run exits
    # without a PNG). A "reopen" event from LaunchServices creates it, so poke the running copy once shortly after launch.
    for try in 1 2 3; do
      pkill -f "Parlor.app/Contents/MacOS/Parlor" >/dev/null 2>&1
      # shellcheck disable=SC2086
      PARLOR_DATA_ROOT="$root" timeout 150 "$W/Parlor.app/Contents/MacOS/Parlor" --snapshot "$f" --snapshot-after "$after" --window-size 1440x900 $args >/dev/null 2>&1 &
      local app=$!
      sleep 3; open "$W/Parlor.app" >/dev/null 2>&1
      wait "$app"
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
