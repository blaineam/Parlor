#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Flash on the desktop, end to end, on a Linux runner under Xvfb (docs/FLASH.md section 13). CI only (never the Mac).
#   scripts/ci-flash-smoke.sh <parlor> <ruffle dir> <out dir>
# 1. the pinned player is the one on disk (hash), 2. an original movie (Homebrew/flash, Burrow Pop) imports as a Flash game,
# 3. Play opens the player's window and it draws, 4. a mouse click changes the picture, 5. Esc in the player's window takes it down
# and leaves Parlor on its library, 6. the player started with Parlor's arguments cannot reach a local web server (and the same
# player without the proxy argument can, so the check is not vacuous). Needs xdotool and ImageMagick; run it under xvfb-run.
set -u
exe="$(realpath "$1")"; ruf="$(realpath "$2")"; mkdir -p "$3"; out="$(realpath "$3")"
work="$(mktemp -d)"; export PARLOR_RUFFLE="$ruf"
cd "$(dirname "$0")/.."
pass=0
fail() { echo "FAIL: $*"; pass=1; }
ok() { echo "PASS: $*"; }

"$exe" --flash-check && ok "the player on disk is the pinned one" || { fail "flash-check"; exit 1; }

( cd Homebrew/flash && OUT="$work/burrowpop" python3 burrowpop.py ) || { fail "could not build the test movie"; exit 1; }
data="$work/data"
"$exe" --data "$data" "$work/burrowpop.swf" --shot "$out/flash-import.png" --shot-after 90
grep -q '"systemID" *: *"flash"' "$data/library.json" && ok "the movie was imported as a Flash game" || { fail "import: $(head -c 400 "$data/library.json" 2>/dev/null)"; exit 1; }

"$exe" --data "$data" --layout shelf --size 1280x800 --shot "$out/flash-library.png" --shot-after 60

first_window() { for _ in $(seq 1 60); do id="$(xdotool search --name "$1" 2>/dev/null | head -1)"; [ -n "$id" ] && { echo "$id"; return 0; }; sleep 0.5; done; return 1; }
colors() { convert "$1" -format %k info: ; }

PARLOR_FLASH_DEBUG=1 "$exe" --data "$data" --play burrowpop >"$work/parlor.log" 2>&1 &
ppid=$!
rid="$(first_window '^Ruffle')" || { fail "the player's window never opened"; cat "$work/parlor.log"; kill $ppid 2>/dev/null; exit 1; }
ok "the player's window opened ($rid)"
# No window manager under Xvfb: both windows open at the corner. Put the movie to the lower right so the screenshots show both.
xdotool windowmove "$rid" 730 400 2>/dev/null
sleep 5
import -window "$rid" "$out/flash-ruffle-window.png"
import -window root "$out/flash-screen.png"
pid_win="$(first_window '^Parlor')" && import -window "$pid_win" "$out/flash-parlor-playing.png"
n="$(colors "$out/flash-ruffle-window.png")"
[ "$n" -ge 6 ] && ok "the movie draws ($n colours in its window)" || fail "the player's window is blank ($n colours)"

# Mouse: Burrow Pop starts on a click. Move, click, and the picture must change.
xdotool mousemove --window "$rid" 275 200 click 1
sleep 2
import -window "$rid" "$out/flash-ruffle-after-click.png"
diff="$(compare -metric AE "$out/flash-ruffle-window.png" "$out/flash-ruffle-after-click.png" null: 2>&1 || true)"
[ "${diff%% *}" -gt 200 ] 2>/dev/null && ok "a click changes the picture ($diff pixels)" || fail "the click changed nothing ($diff)"

# Keyboard Esc in the player's window returns to the library: the player goes, Parlor stays.
xdotool windowfocus "$rid" 2>/dev/null; sleep 0.5
xdotool keydown Escape; sleep 0.4; xdotool keyup Escape
gone=0; for _ in $(seq 1 20); do pgrep -x ruffle >/dev/null || { gone=1; break; }; sleep 0.25; done
[ "$gone" = 1 ] && ok "Esc in the player's window ended it" || fail "the player is still running after Esc"
kill -0 $ppid 2>/dev/null && ok "Parlor is still running, on its library" || fail "Parlor exited with the player"
sleep 1
[ -n "${pid_win:-}" ] && import -window "$pid_win" "$out/flash-back-in-library.png"
kill $ppid 2>/dev/null; wait $ppid 2>/dev/null
pgrep -x ruffle >/dev/null && { fail "a player outlived Parlor"; pkill -x ruffle; } || ok "no player left behind"

# Closing Parlor while a movie plays takes the player with it.
"$exe" --data "$data" --play burrowpop >/dev/null 2>&1 & p2=$!
first_window '^Ruffle' >/dev/null || fail "second start: no window"
kill $p2 2>/dev/null; wait $p2 2>/dev/null; sleep 1
# (a SIGTERM skips Drop; the player is left to the OS here, so only report)
pgrep -x ruffle >/dev/null && { echo "NOTE: a hard kill of Parlor leaves the player running (cleaned up now)"; pkill -x ruffle; }

# The network: serve the movie from a local web server; with Parlor's arguments the server must never see a request.
mkdir -p "$work/web" && cp "$work/burrowpop.swf" "$work/web/movie.swf"
( cd "$work/web" && python3 -m http.server 18765 --bind 127.0.0.1 >"$work/http.log" 2>&1 ) & hp=$!
sleep 1
mapfile -t a < <("$exe" --flash-args "$work/burrowpop.swf" --data "$work/netdata")
unset 'a[-1]'
timeout 12 "$ruf/ruffle" "${a[@]}" http://127.0.0.1:18765/movie.swf >/dev/null 2>&1 || true
sealed="$(grep -c 'GET /movie.swf' "$work/http.log" || true)"
# Control: the same arguments with the proxy removed do fetch it.
b=(); skip=0; for x in "${a[@]}"; do if [ $skip = 1 ]; then skip=0; continue; fi; if [ "$x" = "--proxy" ]; then skip=1; continue; fi; b+=("$x"); done
timeout 12 "$ruf/ruffle" "${b[@]}" http://127.0.0.1:18765/movie.swf >/dev/null 2>&1 || true
open="$(grep -c 'GET /movie.swf' "$work/http.log" || true)"
kill $hp 2>/dev/null
[ "$sealed" = 0 ] && ok "with Parlor's arguments the player made no request" || fail "the sealed player made $sealed request(s)"
[ "${open:-0}" -ge 1 ] && ok "control: without the proxy argument it does fetch ($open)" || fail "control: the unsealed player fetched nothing, so the check proves nothing"

echo "screens written to $out"; ls -l "$out"
exit $pass
