#!/bin/bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; repo="$(cd "$here/../.." && pwd)"; mkdir -p "$RIG/games"; cd "$RUNNER_TEMP"
cp -R "$repo/Apple/Parlor/Resources/Flash/ruffle" "$RIG/r060"; cp "$here/new.html" "$here/control.html" "$here/nokeep.html" "$RIG/"
git -C "$repo" show 33a29cb1:Apple/Parlor/Resources/Flash/player.html > "$RIG/old.html"
curl -sSfL -o r080.zip https://github.com/ruffle-rs/ruffle/releases/download/v0.8.0/ruffle-0.8.0-web-selfhosted.zip; mkdir r080; (cd r080 && unzip -q ../r080.zip); cp -R r080 "$RIG/r080"
cp "$repo/Homebrew/flash/burrowpop.swf" "$RIG/games/"
get() { git clone -q --depth 1 "https://github.com/$1" src-$2; cp "src-$2/$3" "$RIG/games/$2.swf"; }
get carykh/5b 5b 5b.swf; get ianramzy/pixel-shooter pixel PixelShooter.swf; get ibnIrshad/cloudcopter copter helicopter-cs3.swf
get neocrey-workshop/onemoreshooter omsf bin/OMSF.swf; get juancarloschou/Game-shooting-gun-8 gun disparos_clases_3.swf
cp "$here/${CASES:-cases.json}" "$RIG/cases.json"; ls -la "$RIG" "$RIG/games"
