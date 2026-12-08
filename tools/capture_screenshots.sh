#!/bin/bash
# App Store screenshots for Parlor (Neon Parlor), caption-free so one base set serves every locale.
#
#   Tools/capture_screenshots.sh [iphone|ipad|tv|mac|all]      default: all
#   IPHONE_UDID / IPAD_UDID / TV_UDID pick a simulator when several share a name.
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
# The cartridge shot ("covers", the Media shelf layout): systems whose games stand on cartridges or cards, so several different shells with
# printed cover labels fit on one screen. No Parlor Arcade entries (that collection is drawn as plain cover tiles and would take the top row),
# no titles that spell out a console name, and --short-system-names for the shelf headers. Shelves are ordered by era, then system.
# The phone gets no extra 8-bit row, so the 16-bit shells stay above the fold.
# Systems the starter pack has no homebrew for (SG-1000, Atari 8-bit/5200, Neo Geo Pocket, WonderSwan, Virtual Boy, Pokemon Mini, Jaguar,
# SuperGrafx, CHIP-8, Uzebox) get rows with original covers drawn by tools/capture/make_seed_covers.py (debug hook --seed-extra, no ROMs).
# No Arcade ids here: that collection draws a row of plain tiles above the shelves.
# Each device shows a different number of shelves, so each gets its own mix of classics and new systems (one seed folder per mix):
#   phone  3 shelves   NES (3 carts), SG-1000, Atari 5200
#   iPad   6 shelves   Handheld era: Game Boy, Game Boy Color, Game Boy Advance, Neo Geo Pocket, WonderSwan
#   Mac/TV 3-4 shelves Handheld era: Game Boy (3), Neo Geo Pocket, WonderSwan
seed() { python3 -I "$ROOT/tools/capture/make_seed_covers.py" "$1" "$2" >/dev/null || exit 1; }
seed /tmp/parlor-seed-phone sg1000,atari5200
seed /tmp/parlor-seed-pad ngpc,wswan
seed /tmp/parlor-seed-wide ngpc,wswan
seed /tmp/parlor-seed-tv ngpc
CARTS_PHONE=(--install-starter --starter-ids "${CART_IDS_PHONE:-furniture-fight,annalog,thwaite}" --seed-extra /tmp/parlor-seed-phone --short-system-names)
CARTS_PAD=(--install-starter --starter-ids "${CART_IDS_PAD:-tobu,libbet,big2small,tobu-deluxe,dawn-will-come,ucity,hat-wizard,grimlight}" --seed-extra /tmp/parlor-seed-pad --short-system-names --era handheld)
CARTS_WIDE=(--install-starter --starter-ids "${CART_IDS_WIDE:-tobu,libbet,big2small}" --seed-extra /tmp/parlor-seed-wide --short-system-names --era handheld)
# Apple TV: the header and chips are pinned and a shelf is about a third of the screen, so exactly two whole shelves (a classic and a new
# system) fit; a third would be cut by the screen edge.
CARTS_TV=(--install-starter --starter-ids "${CART_IDS_TV:-tobu,libbet,big2small}" --seed-extra /tmp/parlor-seed-tv --short-system-names --era handheld)
WHICH="${1:-all}"

# iPhone 17 Pro Max = 1320x2868; iPad Pro 13-inch (M5) = 2064x2752; Apple TV 4K (3rd generation) = 1920x1080 at 2x = 3840x2160 via sips.
IPHONE_NAME="${IPHONE_NAME:-iPhone 17 Pro Max}"
IPAD_NAME="${IPAD_NAME:-iPad Pro 13-inch (M5)}"
TV_NAME="${TV_NAME:-Apple TV 4K (3rd generation)}"

build() { # scheme sdk destination
  [ -n "${SKIP_BUILD:-}" ] && return 0
  # The shared build lock is a directory (mkdir is atomic); remove it as soon as the build ends, whatever the result.
  while ! mkdir /tmp/parlor-build.lock 2>/dev/null; do sleep 20; done
  local rc=0
  PARLOR_SKIP_HOST=1 xcodebuild -project "$PROJ" -scheme "$1" -configuration Debug -sdk "$2" \
    -destination "$3" -derivedDataPath "$DD" CODE_SIGNING_ALLOWED=NO build > "/tmp/parlor-shots-$1.log" 2>&1 || rc=$?
  rmdir /tmp/parlor-build.lock
  [ "$rc" = 0 ] || { echo "build $1 failed, see /tmp/parlor-shots-$1.log"; exit 1; }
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
  # "Hide controls a connected controller has" is on by default and the simulator reports a virtual controller, which would hide the touch
  # skins in every game shot: override it globally for the capture (the key is deleted again below, and the next run reinstalls the app).
  local hex; hex=$(printf '{"hideWithController":false}' | xxd -p | tr -d '\n')
  xcrun simctl spawn "$U" defaults write $BID touch.global -data "$hex" 2>/dev/null || true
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
  xcrun simctl spawn "$U" defaults delete $BID touch.global 2>/dev/null || true
  xcrun simctl status_bar "$U" clear 2>/dev/null || true
  [ "$was" = 0 ] && xcrun simctl shutdown "$U"
  return 0
}

# Scenes shared by iPhone and iPad. (No game-running scene on simulators: cores load too slowly there and the loading cover names the
# system. The Mac captures the game and the pause menu with the real frame.) "name|seconds to wait|launch arguments"
SCENES_IOS=(
  "library|20|${STARTER[*]} --layout wall"
  "game|40|--install-starter --starter-ids thwaite --autoplay Thwaite --press 3@25"
  "pause|50|--install-starter --starter-ids aurora-veil --autoplay Aurora --press 3@20 --pause-after 32"
  "covers|20|${CARTS_PHONE[*]} --layout shelf --scroll-y ${COVERS_SCROLL:-100}"
  "skins|40|--install-starter --starter-ids aurora-veil --autoplay Aurora --press 3@20"
  "skins2|45|--install-starter --starter-ids tidebeat --autoplay Tidebeat"
  "friends|10|--seed-demo --screen room"
  "controllers|10|--seed-demo --screen controllers"
  "rewind|37|--install-starter --starter-ids aurora-veil --autoplay Aurora --press 3@20 --rewind-hold 4@34"
  "settings|15|${STARTER[*]} --layout wall --sheet settings"
)
# iPad: same scenes; the wider screen shows more shelves.
SCENES_IPAD=("${SCENES_IOS[@]/${CARTS_PHONE[*]} --layout shelf --scroll-y ${COVERS_SCROLL:-100}/${CARTS_PAD[*]} --layout shelf}")
SCENES_TV=(
  "library|20|${STARTER[*]} --layout wall"
  "game|35|${STARTER[*]} --autoplay Bumper --press 3@12"
  "pause|30|${STARTER[*]} --autoplay Bumper --press 3@12 --pause-after 24"
  "covers|20|${CARTS_TV[*]} --layout shelf"
  "rewind|23|${STARTER[*]} --autoplay Bumper --press 3@12 --rewind-hold 4@20"
  "settings|15|${STARTER[*]} --layout wall --sheet settings"
)

# iPadOS draws a small grey window-resize grabber in the bottom-right corner of every simulator screenshot. Cover it with the pixels
# from just above it (the backgrounds and cabinet sides are vertically uniform there).
fix_ipad_corner() {
  python3 -I - "$@" <<'PY'
import sys
from PIL import Image
for f in sys.argv[1:]:
    im = Image.open(f).convert("RGB"); w, h = im.size
    box = (w - 72, h - 107, w, h)   # the grabber sits at about x 1999-2055, y 2654-2745 of 2064x2752
    if "covers" in f:
        # Shelf rows end with an info button just above this corner: patch only the grabber, from the empty rows right above it.
        im.paste(im.crop((w - 72, h - 144, w, h - 72)), (w - 72, h - 72)); im.save(f); continue
    # Cabinet walls: copy one cabinet row (626 px) up so the stripes and panel line up; plain screens: just 90 px up.
    dy = 626 if ("library" in f or "settings" in f) else 90
    im.paste(im.crop((box[0], box[1] - dy, box[2], box[3] - dy)), box[:2]); im.save(f)
PY
}
capture_iphone() {
  build Parlor iphonesimulator 'generic/platform=iOS Simulator'
  sim_run "${IPHONE_UDID:-$(udid_for "$IPHONE_NAME")}" iphone-6.9 "$DD/Build/Products/Debug-iphonesimulator/Parlor.app" "${SCENES_IOS[@]}"
}
capture_ipad() {
  build Parlor iphonesimulator 'generic/platform=iOS Simulator'
  sim_run "${IPAD_UDID:-$(udid_for "$IPAD_NAME")}" ipad-13 "$DD/Build/Products/Debug-iphonesimulator/Parlor.app" "${SCENES_IPAD[@]}"
  fix_ipad_corner "$OUT"/ipad-13/*.png
}
capture_tv() {
  build ParlorTV appletvsimulator 'generic/platform=tvOS Simulator'
  sim_run "${TV_UDID:-$(udid_for "$TV_NAME")}" appletv "$DD/Build/Products/Debug-appletvsimulator/Parlor.app" "${SCENES_TV[@]}"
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
  # Its own bundle id: preferences (the library layout is persisted), saved window state and Keychain items of this copy are separate
  # from the installed Parlor, whose data a capture must never touch. PARLOR_DATA_ROOT below moves the library itself.
  local SHOTS_BID="$BID.shots"
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $SHOTS_BID" "$W/Parlor.app/Contents/Info.plist"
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
    "settings|10|${STARTER[*]} --layout wall --hide-sidebar --sheet settings --compose-sheet --shot-sync-idle" \
    "covers|10|${CARTS_WIDE[*]} --layout shelf --hide-sidebar"; do
    i=$((i + 1)); IFS='|' read -r n after args <<< "$scene"
    [ -n "${ONLY:-}" ] && [ "$ONLY" != "$n" ] && continue
    local f; f="$dir/$(printf '%02d' $i)-$n.png"; rm -f "$f"
    local root; root="$(mktemp -d /tmp/parlor-shots-root.XXXX)"
    # Launched from a plain shell, SwiftUI sometimes never opens the default window (NSApp.windows stays empty and the run exits
    # without a PNG). A "reopen" event from LaunchServices creates it, so poke the running copy once shortly after launch.
    for try in 1 2 3; do
      pkill -f "$W/Parlor.app/Contents/MacOS/Parlor" >/dev/null 2>&1   # only this copy, never an installed Parlor
      defaults delete "$SHOTS_BID" >/dev/null 2>&1
      # shellcheck disable=SC2086
      PARLOR_DATA_ROOT="$root" timeout 150 "$W/Parlor.app/Contents/MacOS/Parlor" --snapshot "$f" --snapshot-after "$after" --window-size 1440x900 $args >/dev/null 2>&1 &
      local app=$!
      sleep 3; open "$W/Parlor.app" >/dev/null 2>&1
      wait "$app"
      [ -f "$f" ] && { echo "shot mac/$(basename "$f")"; break; }
    done
    rm -rf "$root"
  done
  defaults delete "$SHOTS_BID" >/dev/null 2>&1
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
