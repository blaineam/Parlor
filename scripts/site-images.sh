#!/bin/bash
# Web-sized product images for the marketing site (docs/assets/app/*.jpg) from the App Store capture set (screenshots/, see tools/capture_screenshots.sh).
# The cartridge image is iphone-covers (the Media shelf): ONLY=covers tools/capture_screenshots.sh iphone, then this script.
# Only the app's own screens with the bundled demo content appear (no commercial titles).   Run, then: python3 -I scripts/build-site.py
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=docs/assets/app; mkdir -p "$OUT"
S=screenshots
conv() { # src dest maxwidth
  [ -f "$1" ] || { echo "missing $1" >&2; return 0; }
  sips -s format jpeg -s formatOptions 82 -Z "$3" "$1" --out "$OUT/$2.jpg" >/dev/null && echo "$2"
}
conv "$S/iphone-6.9/01-library.png"     iphone-library     720
conv "$S/iphone-6.9/04-covers.png"      iphone-covers      720
conv "$S/iphone-6.9/05-friends.png"     iphone-friends     720
conv "$S/iphone-6.9/06-controllers.png" iphone-controllers 720
conv "$S/iphone-6.9/08-settings.png"    iphone-settings    720
conv "$S/ipad-13/01-library.png"        ipad-library       1100
conv "$S/mac/01-library.png"            mac-library        1400
conv "$S/appletv/01-library.png"        tv-library         1400
