#!/usr/bin/env bash
# Glyphs: author (gen-glyphs.py) -> SVG -> template imageset catalog + PNG previews + contact sheet.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
G="$ROOT/docs/assets/icon/glyphs"; EXP="$ROOT/docs/assets/icon/export/glyphs"
CAT="$ROOT/Apple/Parlor/Resources/Glyphs.xcassets"
python3 -I "$ROOT/scripts/gen-glyphs.py"
rm -rf "$CAT" "$EXP"; mkdir -p "$CAT" "$EXP"
echo '{"info":{"author":"xcode","version":1}}' > "$CAT/Contents.json"
for f in "$G"/*.svg; do
  n=$(basename "$f" .svg); d="$CAT/glyph-$n.imageset"; mkdir -p "$d"; cp "$f" "$d/$n.svg"
  cat > "$d/Contents.json" <<J
{"images":[{"filename":"$n.svg","idiom":"universal"}],"info":{"author":"xcode","version":1},"properties":{"preserves-vector-representation":true,"template-rendering-intent":"template"}}
J
  for s in 1 2 3; do rsvg-convert -w $((24*s)) -h $((24*s)) "$f" -o "$EXP/$n@${s}x.png"; done
done
# contact sheet: white-on-indigo tiles, 96px each, 8 per row
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
i=0
for f in "$G"/*.svg; do
  n=$(basename "$f" .svg)
  sed 's/stroke="#000"/stroke="#f4efff"/g; s/fill="#000"/fill="#f4efff"/g' "$f" > "$T/$n.svg"; rsvg-convert -w 72 -h 72 "$T/$n.svg" -o "$T/$n.png"
  magick -size 120x120 xc:'#170f3a' "$T/$n.png" -gravity center -composite "$T/tile$(printf %03d $i).png"; i=$((i+1))
done
magick montage "$T"/tile*.png -tile 8x -geometry +6+6 -background '#0b0720' "$ROOT/docs/assets/icon/glyph-sheet.png"
