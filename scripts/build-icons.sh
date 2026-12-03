#!/usr/bin/env bash
# Regenerates every icon asset from the SVG sources in docs/assets/icon/src
# and docs/assets/icon/glyphs. Needs: rsvg-convert, ImageMagick (magick).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/docs/assets/icon/src"
EXP="$ROOT/docs/assets/icon/export"
RES="$ROOT/Apple/Parlor/Resources"
SITE="$ROOT/docs/assets"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
mkdir -p "$EXP"

r() { rsvg-convert -w "$2" -h "${3:-$2}" "$SRC/$1.svg" -o "$4"; }   # r name w h out

# compose SIZE OUT layer... : render each src layer at SIZE and stack
compose() {
  local size=$1 out=$2; shift 2
  local first=1
  for l in "$@"; do
    rsvg-convert -w "$size" -h "$size" "$SRC/$l.svg" -o "$TMP/l.png"
    if [ $first = 1 ]; then cp "$TMP/l.png" "$out"; first=0
    else magick "$out" "$TMP/l.png" -compose over -composite "$out"; fi
  done
}
# squircle-ish mask (rounded square, full bleed) for macOS
round() { # in out size
  local s=$3 rad=$(( $3 * 2237 / 10000 ))
  magick "$1" \( -size ${s}x${s} xc:black -fill white -draw "roundrectangle 0,0,$((s-1)),$((s-1)),$rad,$rad" \) \
    -alpha off -compose CopyOpacity -composite "$2"
}

echo "== iOS / App Store"
IOS="$RES/Assets-iOS.xcassets/AppIcon.appiconset"; mkdir -p "$IOS"
compose 1024 "$IOS/icon-light.png" bg-light petals core
compose 1024 "$IOS/icon-dark.png"  bg-dark petals core
compose 1024 "$IOS/icon-tinted.png" bg-tinted petals-tinted core-tinted
magick "$IOS/icon-tinted.png" -colorspace Gray "$IOS/icon-tinted.png"
for f in light dark tinted; do magick "$IOS/icon-$f.png" -alpha off "$IOS/icon-$f.png"; done
cp "$IOS/icon-light.png" "$EXP/appstore-1024.png"; magick "$EXP/appstore-1024.png" -alpha off "$EXP/appstore-1024.png"
cp "$IOS/icon-dark.png" "$EXP/ios-dark-1024.png"; cp "$IOS/icon-tinted.png" "$EXP/ios-tinted-1024.png"

echo "== macOS"
MAC="$RES/Assets-macOS.xcassets/AppIcon.appiconset"; mkdir -p "$MAC"
for s in 16 32 64 128 256 512 1024; do
  compose $s "$TMP/m.png" bg-light petals core; round "$TMP/m.png" "$MAC/mac-$s.png" $s
done
cp "$MAC/mac-1024.png" "$EXP/macos-1024.png"

echo "== tvOS"
TV="$RES/Assets-tvOS.xcassets/App Icon & Top Shelf Image.brandassets"
tvlayers() { # dir W H : writes back/middle/front PNGs (centered square mark of side H*0.78)
  local dir=$1 W=$2 H=$3 side=$(( $3 * 92 / 100 ))
  rsvg-convert -w $W -h $H "$SRC/tv-back.svg" -o "$dir/Back.png"
  for l in Middle:petals Front:core; do
    rsvg-convert -w $side -h $side "$SRC/${l#*:}.svg" -o "$TMP/sq.png"
    magick -size ${W}x${H} xc:none "$TMP/sq.png" -gravity center -composite "$dir/${l%:*}.png"
  done
}
tvstack() { # stackname W H  (also writes @2x if $4 given)
  local name=$1 W=$2 H=$3 d="$TV/$1.imagestack"
  for L in Front Middle Back; do
    mkdir -p "$d/$L.imagestacklayer/Content.imageset"
  done
  mkdir -p "$TMP/tv"; tvlayers "$TMP/tv" $W $H
  [ -f "$TMP/tv/Back.png" ]
  for L in Front Middle Back; do
    local is="$d/$L.imagestacklayer/Content.imageset"
    cp "$TMP/tv/$L.png" "$is/$L.png"
    cat > "$is/Contents.json" <<J
{"images":[{"idiom":"tv","filename":"$L.png","scale":"1x"}],"info":{"author":"xcode","version":1}}
J
    echo '{"info":{"author":"xcode","version":1}}' > "$d/$L.imagestacklayer/Contents.json"
  done
  cat > "$d/Contents.json" <<J
{"layers":[{"filename":"Front.imagestacklayer"},{"filename":"Middle.imagestacklayer"},{"filename":"Back.imagestacklayer"}],"info":{"author":"xcode","version":1}}
J
}
rm -rf "$TV"; mkdir -p "$TV"
tvstack "App Icon - Large" 1280 768
tvstack "App Icon - Small" 400 240
# small @2x for sharper layers
for L in Front Middle Back; do :; done
shelf() { # name W H
  local name=$1 W=$2 H=$3 d="$TV/$1.imageset"; mkdir -p "$d"
  rsvg-convert -w $W -h $H "$SRC/tv-back.svg" -o "$TMP/sb.png"
  local side=$(( H * 96 / 100 ))
  rsvg-convert -w $side -h $side "$SRC/petals.svg" -o "$TMP/sp.png"
  rsvg-convert -w $side -h $side "$SRC/core.svg" -o "$TMP/sc.png"
  magick "$TMP/sb.png" "$TMP/sp.png" -gravity center -compose over -composite "$TMP/sc.png" -composite "$d/shelf.png"
  magick "$d/shelf.png" -alpha off "$d/shelf.png"
  cat > "$d/Contents.json" <<J
{"images":[{"idiom":"tv","filename":"shelf.png","scale":"1x"}],"info":{"author":"xcode","version":1}}
J
}
shelf "Top Shelf Image" 1920 720
shelf "Top Shelf Image Wide" 2320 720
cat > "$TV/Contents.json" <<'J'
{"assets":[
{"filename":"App Icon - Small.imagestack","idiom":"tv","role":"primary-app-icon","size":"400x240"},
{"filename":"App Icon - Large.imagestack","idiom":"tv","role":"primary-app-icon","size":"1280x768"},
{"filename":"Top Shelf Image Wide.imageset","idiom":"tv","role":"top-shelf-image-wide","size":"2320x720"},
{"filename":"Top Shelf Image.imageset","idiom":"tv","role":"top-shelf-image","size":"1920x720"}],
"info":{"author":"xcode","version":1}}
J
echo '{"info":{"author":"xcode","version":1}}' > "$RES/Assets-tvOS.xcassets/Contents.json"
echo '{"info":{"author":"xcode","version":1}}' > "$RES/Assets-iOS.xcassets/Contents.json"
echo '{"info":{"author":"xcode","version":1}}' > "$RES/Assets-macOS.xcassets/Contents.json"
cp "$TV/Top Shelf Image Wide.imageset/shelf.png" "$EXP/tvos-top-shelf-wide.png"
magick "$TMP/tv/Back.png" "$TMP/tv/Middle.png" -composite "$TMP/tv/Front.png" -composite "$EXP/tvos-large-flat.png"

echo "== Icon Composer layers"; mkdir -p "$ROOT/docs/assets/icon/Parlor.icon/Assets"; cp "$SRC/petals.svg" "$SRC/core.svg" "$ROOT/docs/assets/icon/Parlor.icon/Assets/"
echo "== appiconset manifests"
cat > "$IOS/Contents.json" <<'J'
{"images":[
{"filename":"icon-light.png","idiom":"universal","platform":"ios","size":"1024x1024"},
{"appearances":[{"appearance":"luminosity","value":"dark"}],"filename":"icon-dark.png","idiom":"universal","platform":"ios","size":"1024x1024"},
{"appearances":[{"appearance":"luminosity","value":"tinted"}],"filename":"icon-tinted.png","idiom":"universal","platform":"ios","size":"1024x1024"}],
"info":{"author":"xcode","version":1}}
J
cat > "$MAC/Contents.json" <<'J'
{"images":[
{"filename":"mac-16.png","idiom":"mac","scale":"1x","size":"16x16"},{"filename":"mac-32.png","idiom":"mac","scale":"2x","size":"16x16"},
{"filename":"mac-32.png","idiom":"mac","scale":"1x","size":"32x32"},{"filename":"mac-64.png","idiom":"mac","scale":"2x","size":"32x32"},
{"filename":"mac-128.png","idiom":"mac","scale":"1x","size":"128x128"},{"filename":"mac-256.png","idiom":"mac","scale":"2x","size":"128x128"},
{"filename":"mac-256.png","idiom":"mac","scale":"1x","size":"256x256"},{"filename":"mac-512.png","idiom":"mac","scale":"2x","size":"256x256"},
{"filename":"mac-512.png","idiom":"mac","scale":"1x","size":"512x512"},{"filename":"mac-1024.png","idiom":"mac","scale":"2x","size":"512x512"}],
"info":{"author":"xcode","version":1}}
J

echo "== website"
# favicon: mark on rounded indigo tile
compose 512 "$TMP/f.png" bg-light petals core; round "$TMP/f.png" "$TMP/f-r.png" 512
for s in 16 32 48 192; do magick "$TMP/f-r.png" -resize ${s}x${s} "$TMP/fav-$s.png"; done
cp "$TMP/fav-32.png" "$SITE/favicon-32.png"; cp "$TMP/fav-192.png" "$SITE/icon-192.png"
magick "$TMP/fav-16.png" "$TMP/fav-32.png" "$TMP/fav-48.png" "$SITE/favicon.ico"
cp "$SRC/favicon.svg" "$SITE/favicon.svg"
compose 180 "$SITE/apple-touch-icon.png" bg-light petals core; magick "$SITE/apple-touch-icon.png" -alpha off "$SITE/apple-touch-icon.png"
# social card 1200x630: mark + four player pips, textless so a rename never needs a redraw
rsvg-convert -w 1200 -h 630 "$SRC/social.svg" -o "$TMP/sc-bg.png"
rsvg-convert -w 520 -h 520 "$SRC/petals.svg" -o "$TMP/sc-p.png"; rsvg-convert -w 520 -h 520 "$SRC/core.svg" -o "$TMP/sc-c.png"
magick "$TMP/sc-bg.png" "$TMP/sc-p.png" -gravity center -geometry +0+0 -composite "$TMP/sc-c.png" -composite -alpha off "$SITE/social-card.png"

if [ -x "$ROOT/scripts/build-glyphs.sh" ]; then "$ROOT/scripts/build-glyphs.sh"; fi
echo "done"
