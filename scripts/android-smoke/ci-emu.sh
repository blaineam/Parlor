#!/bin/bash
# Runs inside android-emulator-runner (an x86_64 KVM emulator whose Android 15 image translates arm64-v8a through
# libndk_translation: GitHub has no arm64 hardware with virtualization, so this is the only CI path for the arm64-only app).
# usage: ci-emu.sh <mode> <out-dir>
#   core     per-core headless smoke (run.sh) over every case + debug-app boot cases (app-boot.sh) for every core
#   release  install the signed RELEASE apk, boot it, check the library, play one starter game per family it can reach
#   editions the free limits on a real game: the Google Play build has no cheats, long rewind, 60 s jump or fourth slot and says nothing about
#            them; the direct build shows them locked and opens the club screen; a member has them
#   layout   boot two cores in the debug app on this AVD profile (tablet / foldable) and screenshot the library + game
# Exit status is non-zero when any case failed; logs and screenshots land in <out-dir>.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"; MODE="${1:?mode}"; OUT="${2:?out}"; mkdir -p "$OUT"
PKG=com.blainemiller.parlor; rc=0
adb shell getprop ro.product.cpu.abilist | tee "$OUT/abilist.txt"
adb shell getprop ro.product.model >> "$OUT/abilist.txt"
adb shell wm size >> "$OUT/abilist.txt"; adb shell wm density >> "$OUT/abilist.txt"
APKDIR="$ROOT/qa-apks"
anr_wait() { # tap "Wait" on the runner's "Pixel Launcher isn't responding" dialog
  local xy; xy="$(python3 -I -c "
import re,sys
x=sys.stdin.read()
for m in re.finditer(r'<node [^>]*>',x):
    t=m.group(0)
    if re.search(r'text=\"Wait\"',t):
        b=re.search(r'bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"',t); a=[int(v) for v in b.groups()]; print((a[0]+a[2])//2,(a[1]+a[3])//2); break
" <<<"$1")"; [ -n "$xy" ] && adb shell input tap $xy >/dev/null 2>&1
}
dump() { local i o; for i in 1 2 3 4 5 6; do o="$(adb shell "uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; cat /sdcard/ui.xml" 2>/dev/null)"
  if [[ "$o" == *"isn't responding"* || "$o" == *"isn&apos;t responding"* ]]; then anr_wait "$o"; sleep 2; continue; fi
  [[ "$o" == *"<node "* ]] && break; sleep 2; done; echo "$o"; }
# tap_desc <content-desc-or-text>: taps the centre of the first node whose content-desc or text equals the argument
tap_desc() {
  local xy; xy="$(dump | python3 -I -c "
import re,sys
x=sys.stdin.read(); w=sys.argv[1]
for m in re.finditer(r'<node [^>]*>',x):
    t=m.group(0)
    if re.search(r'(content-desc|text)=\"'+re.escape(w)+r'\"',t):
        b=re.search(r'bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"',t); a=[int(v) for v in b.groups()]; print((a[0]+a[2])//2,(a[1]+a[3])//2); break
" "$1")"
  [ -n "$xy" ] && adb shell input tap $xy
}
# tap_re <regex>: like tap_desc, but the argument is a regex matched against the text or content-desc value (for strings with apostrophes, which the dump may escape)
tap_re() {
  local xy; xy="$(dump | python3 -I -c "
import re,sys
x=sys.stdin.read(); w=sys.argv[1]
for m in re.finditer(r'<node [^>]*>',x):
    t=m.group(0)
    if re.search(r'(content-desc|text)=\"'+w+r'\"',t):
        b=re.search(r'bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"',t); a=[int(v) for v in b.groups()]; print((a[0]+a[2])//2,(a[1]+a[3])//2); break
" "$1")"
  [ -n "$xy" ] && adb shell input tap $xy
}
# An emulator "Pixel Launcher isn't responding" dialog covers the screen and the UI dump sees only it (a known flake of this runner): never show ANR dialogs.
adb shell settings put global hide_error_dialogs 1 >/dev/null 2>&1
# The system's "Viewing full screen" hint covers the first immersive screen (the seat) and the UI dump sees only the hint: mark it as already seen.
adb shell settings put secure immersive_mode_confirmations confirmed >/dev/null 2>&1
# Debug-only extra of the direct build: behave as for a Neon Club member, so the lanes need no licence (a release build ignores it).
MEMBER="--ez club_member true"
install_apk() { adb uninstall $PKG >/dev/null 2>&1; adb install -r -g "$1" 2>&1 | tail -1; }

case "$MODE" in
core)
  SMOKE_PREBUILT=1 bash "$ROOT/scripts/android-smoke/run.sh" 2>&1 | tee "$OUT/smoke.txt"; [ "${PIPESTATUS[0]}" = 0 ] || rc=1
  install_apk "$APKDIR/app-debug.apk"
  BOOT_MIN_FRAMES="${BOOT_MIN_FRAMES:-30}" BOOT_MIN_SHOWN="${BOOT_MIN_SHOWN:-10}" BOOT_WAIT="${BOOT_WAIT:-12}" \
    bash "$ROOT/scripts/android-smoke/app-boot.sh" 2>&1 | tee "$OUT/boot.txt"; [ "${PIPESTATUS[0]}" = 0 ] || rc=1
  cp "$ROOT"/build/android/app-boot/*.png "$OUT/" 2>/dev/null
  ;;
cheats)
  # Cheats on a real game: add a Game Genie code (validated by the Rust engine), switch it on, then look the game up in the community database.
  install_apk "$APKDIR/app-direct-debug.apk"   # the direct build: the Google Play one has no cheats, long rewind or 60 s jump (mode editions checks that)
  exec > >(tee -a "$OUT/cheats.txt") 2>&1
  SH="bash $ROOT/scripts/android-smoke/shot.sh"
  ROM="Showcase/roms/nes/rhde.nes"; b="Super Mario Bros.nes"
  adb push -q "$ROOT/$ROM" /data/local/tmp/smb.nes && adb shell "cat /data/local/tmp/smb.nes | run-as $PKG sh -c 'mkdir -p files/debug; cat > \"files/debug/$b\"'"
  adb shell run-as $PKG sh -c 'rm -rf files/cheats' 2>/dev/null
  adb shell am force-stop $PKG; adb logcat -c
  adb shell am start -n $PKG/.MainActivity $MEMBER --es playfile "'/data/user/0/$PKG/files/debug/$b'" >/dev/null
  sleep 14
  has() { dump | grep -qE "$1"; }
  tap_class() {   # tap the Nth (1-based) node of an Android class
    local xy; xy="$(dump | python3 -I -c "
import re,sys
x=sys.stdin.read(); cls=sys.argv[1]; n=int(sys.argv[2]); k=0
for m in re.finditer(r'<node [^>]*>',x):
    t=m.group(0)
    if 'class=\"'+cls+'\"' in t:
        k+=1
        if k==n:
            b=re.search(r'bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"',t); a=[int(v) for v in b.groups()]; print((a[0]+a[2])//2,(a[1]+a[3])//2); break
" "$1" "$2")"
    [ -n "$xy" ] && adb shell input tap $xy
  }
  tap_attr() {   # tap the first node whose attribute is "true" (e.g. checkable)
    local xy; xy="$(dump | python3 -I -c "
import re,sys
x=sys.stdin.read(); a=sys.argv[1]
for m in re.finditer(r'<node [^>]*>',x):
    t=m.group(0)
    if a+'=\"true\"' in t:
        b=re.search(r'bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"',t); a2=[int(v) for v in b.groups()]; print((a2[0]+a2[2])//2,(a2[1]+a2[3])//2); break
" "$1")"
    [ -n "$xy" ] && adb shell input tap $xy
  }
  tap_re "Control menu: Menu"; sleep 2; tap_re "Cheats"; sleep 2; $SH "$OUT/c1-cheats-empty.png"
  has "No codes yet" && echo "CHEATS PASS: the cheat manager opens with no codes" || { echo "CHEATS FAIL: the cheat manager did not open"; rc=1; }
  tap_re "Add code"; sleep 2
  tap_class android.widget.EditText 1; sleep 1; adb shell input text "Infinite%slives"; sleep 1
  tap_class android.widget.EditText 2; sleep 1; adb shell input text "SXIOPO"; sleep 2
  adb shell input keyevent KEYCODE_BACK; sleep 1; $SH "$OUT/c2-editor.png"
  has "Recognised" && echo "CHEATS PASS: the Rust engine recognised the Game Genie code" || { echo "CHEATS FAIL: the code was not recognised"; rc=1; }
  tap_re "Save"; sleep 2; $SH "$OUT/c3-list.png"
  tap_attr checkable; sleep 2; $SH "$OUT/c4-enabled.png"
  has "(CORE|MEMORY)" && echo "CHEATS PASS: the code is applied to the running core" || { echo "CHEATS FAIL: the code was not applied"; rc=1; }
  adb shell run-as $PKG cat files/cheats/debug-Super_Mario_Bros.nes.json 2>/dev/null | head -c 300 | tee "$OUT/cheats-store.json"; echo
  tap_re "Download codes"; sleep 2
  tap_re "Look up codes for .*"; for i in $(seq 1 15); do sleep 2; has "(Added|No community codes|Couldn.t reach|Super Mario Bros)" && break; done; $SH "$OUT/c5-download.png"
  if has "Couldn.t reach"; then echo "CHEATS FAIL: the cheat database was unreachable"; rc=1; else echo "CHEATS PASS: the community database answered"; fi
  adb logcat -d -s Parlor:I > "$OUT/logcat-parlor.txt"
  ;;
ra)
  # RetroAchievements against a scripted stand-in server (scripts/android-smoke/ra-mock.py; the app is pointed at it by a debug-only intent extra):
  # sign in from the settings screen, play a game with one always-true achievement (softcore: unlock toast + achievements page + the unlock
  # reaches the server), then switch hardcore on (reset event, cheats and state loading locked). Credentials here are fixed test values for the mock.
  install_apk "$APKDIR/app-direct-debug.apk"   # the direct build: the Google Play one has no cheats, long rewind or 60 s jump (mode editions checks that)
  exec > >(tee -a "$OUT/ra.txt") 2>&1
  SH="bash $ROOT/scripts/android-smoke/shot.sh"
  ROM="Showcase/roms/nes/rhde.nes"; b="Super Mario Bros.nes"
  adb push -q "$ROOT/$ROM" /data/local/tmp/smb.nes && adb shell "cat /data/local/tmp/smb.nes | run-as $PKG sh -c 'mkdir -p files/debug; cat > \"files/debug/$b\"'"
  adb shell run-as $PKG sh -c 'rm -rf files/ra files/saves shared_prefs/ra.xml shared_prefs/ra-vault.xml' 2>/dev/null
  MOCKLOG="$OUT/ra-server.log"; : > "$MOCKLOG"
  python3 "$ROOT/scripts/android-smoke/ra-mock.py" 8077 "$MOCKLOG" & MOCK=$!
  sleep 1; adb reverse tcp:8077 tcp:8077
  HOST="http://127.0.0.1:8077"
  has() { dump | grep -qE "$1"; }
  wait_for() { local i; for i in $(seq 1 "$2"); do has "$1" && return 0; sleep 2; done; return 1; }
  tap_class() {
    local xy; xy="$(dump | python3 -I -c "
import re,sys
x=sys.stdin.read(); cls=sys.argv[1]; n=int(sys.argv[2]); k=0
for m in re.finditer(r'<node [^>]*>',x):
    t=m.group(0)
    if 'class=\"'+cls+'\"' in t:
        k+=1
        if k==n:
            b=re.search(r'bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"',t); a=[int(v) for v in b.groups()]; print((a[0]+a[2])//2,(a[1]+a[3])//2); break
" "$1" "$2")"
    [ -n "$xy" ] && adb shell input tap $xy
  }
  adb shell am force-stop $PKG; adb logcat -c
  adb shell am start -n $PKG/.MainActivity $MEMBER --es ra_host "$HOST" >/dev/null; sleep 10
  tap_desc "About"; sleep 2; tap_re "RetroAchievements"; sleep 2; $SH "$OUT/r1-signed-out.png"
  tap_class android.widget.EditText 1; sleep 1; adb shell input text "tester"; sleep 1
  tap_class android.widget.EditText 2; sleep 1; adb shell input text "mockpass"; sleep 1
  adb shell input keyevent KEYCODE_BACK; sleep 1
  tap_re "Sign in"; sleep 4; $SH "$OUT/r2-signed-in.png"
  has "Signed in as tester" && echo "RA PASS: signed in through the settings screen" || { echo "RA FAIL: sign-in did not complete"; rc=1; }
  # the token is sealed in the Android Keystore-backed vault and appears in no file in clear text
  if adb shell run-as $PKG sh -c 'grep -rl MOCKTOKEN files shared_prefs 2>/dev/null' | grep -q .; then echo "RA FAIL: the token is stored in clear text"; rc=1; else echo "RA PASS: the token is not in any app file in clear text"; fi
  adb shell am force-stop $PKG; adb logcat -c
  adb shell am start -n $PKG/.MainActivity $MEMBER --es ra_host "$HOST" --es playfile "'/data/user/0/$PKG/files/debug/$b'" >/dev/null
  # The toast stays up 4.5 s and a UI dump takes 1 to 3 s on this runner, so a dump can miss it: poll back to back (no sleep), and when the
  # screen was never caught, fall back to the app's own "toast shown" log line (the toast is posted before it is drawn).
  FOUND=0; for i in $(seq 1 40); do if has "Always on"; then FOUND=1; $SH "$OUT/r3-unlock-toast.png"; break; fi; adb logcat -d -s Parlor:I | grep -q "ra toast shown: Achievement" && [ $i -gt 12 ] && break; done
  if [ $FOUND = 1 ]; then echo "RA PASS: the unlock toast appeared"
  elif adb logcat -d -s Parlor:I | grep -q "ra toast shown: Achievement"; then echo "RA PASS: the unlock toast was posted (the poll missed the 4.5 s on-screen window; no screenshot)"
  else echo "RA FAIL: no unlock toast"; rc=1; fi
  sleep 6; tap_re "Control menu: Menu"; sleep 2; $SH "$OUT/r4-pause-menu.png"
  tap_re "Achievements"; sleep 3; $SH "$OUT/r5-achievements.png"
  has "1 of 1" && echo "RA PASS: the achievements page lists the unlocked set (1 of 1)" || { echo "RA FAIL: the achievements page does not show 1 of 1"; rc=1; }
  adb logcat -d -s Parlor:I | grep -q "ra unlocked 1" && echo "RA PASS: rcheevos unlocked achievement 1" || { echo "RA FAIL: no unlock in the log"; rc=1; }
  grep -q "^awardachievement: .*a=1" "$MOCKLOG" && echo "RA PASS: the unlock reached the server" || { echo "RA FAIL: the unlock was not submitted"; rc=1; }
  grep -q "t=MASKED" "$MOCKLOG" && echo "RA PASS: requests carry the token (masked in this log)" || true
  # leaderboards: the tab lists the game's board, opening it asks the stand-in server for the top 10
  tap_desc "Leaderboards"; sleep 2; $SH "$OUT/r5b-leaderboards.png"
  has "Fast Lap" && echo "RA PASS: the leaderboards tab lists the game's leaderboard" || { echo "RA FAIL: no leaderboard listed"; rc=1; }
  tap_re "Fast Lap"; sleep 4; $SH "$OUT/r5c-leaderboard-top.png"
  if has "Ace" && has "Bea" && has "1234"; then echo "RA PASS: the leaderboard shows the top scores from the server"; else echo "RA FAIL: the top scores did not show"; rc=1; fi
  grep -q "^lbinfo: .*i=9" "$MOCKLOG" && echo "RA PASS: the top 10 was requested for leaderboard 9" || { echo "RA FAIL: no lbinfo request"; rc=1; }
  tap_desc "Back"; sleep 1; tap_desc "Achievements"; sleep 1
  # hardcore on: the game resets and cheats / state loading are locked
  tap_desc "Hardcore mode"; sleep 3; $SH "$OUT/r6-hardcore.png"
  adb logcat -d -s Parlor:I | grep -q "ra reset requested" && echo "RA PASS: switching hardcore on reset the game" || { echo "RA FAIL: hardcore did not reset the game"; rc=1; }
  adb shell input keyevent KEYCODE_BACK; sleep 2; tap_re "Control menu: Menu"; sleep 2; tap_re "Cheats"; sleep 2; $SH "$OUT/r7-cheats-locked.png"
  tap_re "Control menu: Menu"; sleep 2
  tap_desc "Save slot 1"; sleep 1; tap_re "Control menu: Menu"; sleep 2; tap_desc "Load slot 1"; sleep 1; $SH "$OUT/r8-load-locked.png"
  adb logcat -d -s Parlor:I | grep -q "slot 1 load ok" && { echo "RA FAIL: a state was loaded in hardcore"; rc=1; } || echo "RA PASS: loading states is locked in hardcore"
  adb logcat -d -s Parlor:I > "$OUT/logcat-parlor.txt"; adb logcat -d > "$OUT/logcat-full.txt"; adb shell run-as $PKG ls -R shared_prefs files/ra > "$OUT/app-files.txt" 2>&1
  grep -q "ra-vault" "$OUT/app-files.txt" && echo "RA PASS: the token is sealed in the vault file" || { echo "RA FAIL: no vault file"; rc=1; }
  grep -q "^login2: .*t=MASKED" "$MOCKLOG" && echo "RA PASS: the next launch signed in again from the vault token alone (no password)" || { echo "RA FAIL: the saved session did not sign in again"; rc=1; }
  grep -q "hardcore: cheats locked" "$OUT/logcat-parlor.txt" && echo "RA PASS: cheats are locked in hardcore" || { echo "RA FAIL: cheats were not locked in hardcore"; rc=1; }
  # offline list outside a game: the server is gone, the game is not running, and the list and the badge pictures still show from disk
  kill $MOCK 2>/dev/null; sleep 1
  adb shell "run-as $PKG ls files/ra/snapshots files/ra/badges" > "$OUT/ra-snapshots.txt" 2>&1
  grep -q "4242.json" "$OUT/ra-snapshots.txt" && echo "RA PASS: the game's list was saved after the session" || { echo "RA FAIL: no saved list"; rc=1; }
  [ "$(grep -c '\.img' "$OUT/ra-snapshots.txt")" -ge 2 ] && echo "RA PASS: the badge pictures were saved to disk" || { echo "RA FAIL: badges not on disk"; rc=1; }
  adb shell am force-stop $PKG; adb logcat -c
  adb shell am start -n $PKG/.MainActivity $MEMBER --es ra_host "$HOST" >/dev/null; sleep 8
  tap_desc "About"; sleep 2; tap_re "RetroAchievements"; sleep 2; $SH "$OUT/r9-your-games.png"
  has "Your games" && has "Fixture Quest" && echo "RA PASS: Your games lists the game outside a running game" || { echo "RA FAIL: Your games is empty"; rc=1; }
  tap_re "Fixture Quest"; sleep 3; $SH "$OUT/r10-offline-list.png"
  if has "Always on" && has "1 of 1" && has "from your last session"; then echo "RA PASS: the saved list opens offline with the server off"; else echo "RA FAIL: the saved list did not open"; rc=1; fi
  ;;
settings)
  # Settings: the "go back" length, a system's rewind level, one core option saved and applied to the next game, and the Controllers and
  # Credits screens in German (per-app locale). Values are read back from the app's own files and log; screenshots show each screen.
  install_apk "$APKDIR/app-direct-debug.apk"   # the direct build: the Google Play one has no cheats, long rewind or 60 s jump (mode editions checks that)
  exec > >(tee -a "$OUT/settings.txt") 2>&1
  SH="bash $ROOT/scripts/android-smoke/shot.sh"
  ROM="Showcase/roms/nes/rhde.nes"; b="Super Mario Bros.nes"
  adb push -q "$ROOT/$ROM" /data/local/tmp/smb.nes && adb shell "cat /data/local/tmp/smb.nes | run-as $PKG sh -c 'mkdir -p files/debug; cat > \"files/debug/$b\"'"
  adb shell run-as $PKG sh -c 'rm -rf files/coreopts files/coreopts-cache files/saves shared_prefs/settings.xml' 2>/dev/null
  has() { dump | grep -qE "$1"; }
  wait_for() { local i; for i in $(seq 1 "$2"); do has "$1" && return 0; sleep 2; done; return 1; }
  adb shell am force-stop $PKG; adb logcat -c
  adb shell am start -n $PKG/.MainActivity $MEMBER >/dev/null; sleep 10
  tap_desc "About"; sleep 2; tap_desc "Settings"; sleep 2; $SH "$OUT/t1-settings.png"
  tap_re "Filter 60 seconds"; sleep 1; tap_desc "Systems and cores"; sleep 2; $SH "$OUT/t2-systems.png"
  adb shell run-as $PKG cat shared_prefs/settings.xml > "$OUT/settings-prefs.xml" 2>&1
  grep -q 'rewind.jumpSeconds" value="60"' "$OUT/settings-prefs.xml" && echo "SET PASS: the go-back length (60 s) was saved" || { echo "SET FAIL: go-back length not saved"; rc=1; }
  tap_re "Nintendo Entertainment System.*"; sleep 2
  tap_re "Filter Long"; sleep 1; $SH "$OUT/t3-system-rewind.png"
  adb shell run-as $PKG cat shared_prefs/settings.xml > "$OUT/settings-prefs.xml" 2>&1
  grep -q 'rewind.level.nes">long' "$OUT/settings-prefs.xml" && echo "SET PASS: the rewind level for the system was saved" || { echo "SET FAIL: rewind level not saved"; rc=1; }
  has "Reaches|minutes" && echo "SET PASS: the summary sentence follows the level" || { echo "SET FAIL: no rewind summary"; rc=1; }
  tap_re "Core options.*"; sleep 2
  wait_for "Search options" 15; sleep 3; $SH "$OUT/t4-core-options.png"
  adb shell run-as $PKG cat files/coreopts-cache/fceumm.json > "$OUT/catalog.json" 2>&1
  python3 -I - "$OUT/catalog.json" > "$OUT/pick.txt" <<'PY'
import json,sys
c=json.load(open(sys.argv[1]))
for o in c["options"]:
    if o.get("visible",True) and len(o["values"])>1:
        cur=o["value"]; other=[v for v in o["values"] if v["value"]!=cur][0]
        print(o["key"]); print(o["desc"]); print(other["value"]); print(other["label"]); break
PY
  mapfile -t PICK < "$OUT/pick.txt"
  if [ -z "${PICK[0]:-}" ]; then echo "SET FAIL: the core declared no options"; rc=1; else
    echo "SET PASS: the core's own option catalog was read (${PICK[0]})"
    ESC="$(python3 -I -c 'import re,sys;print(".*"+re.escape(sys.argv[1])+".*")' "${PICK[1]}")"
    tap_re "$ESC"; sleep 1; LBL="$(python3 -I -c 'import re,sys;print(re.escape(sys.argv[1]))' "${PICK[3]}")"
    $SH "$OUT/t5-option-open.png"; tap_re "$LBL(, .*)?"; sleep 4; $SH "$OUT/t6-option-changed.png"
    adb shell run-as $PKG cat files/coreopts/fceumm.json > "$OUT/coreopts.json" 2>&1
    grep -q "\"${PICK[0]}\":\"${PICK[2]}\"" "$OUT/coreopts.json" && echo "SET PASS: the changed option was saved" || { echo "SET FAIL: option not saved"; cat "$OUT/coreopts.json"; rc=1; }
  fi
  adb shell am force-stop $PKG; adb logcat -c
  adb shell am start -n $PKG/.MainActivity $MEMBER --es playfile "'/data/user/0/$PKG/files/debug/$b'" >/dev/null; sleep 18; $SH "$OUT/t7-playing.png"
  adb logcat -d -s Parlor:I > "$OUT/logcat-parlor.txt"
  grep -q "core options applied: [1-9]" "$OUT/logcat-parlor.txt" && echo "SET PASS: the saved option reached the core when the game started" || { echo "SET FAIL: saved options not applied to the game"; rc=1; }
  grep -q "rewind level=LONG" "$OUT/logcat-parlor.txt" && echo "SET PASS: the saved rewind level reached the game" || { echo "SET FAIL: rewind level not applied"; rc=1; }
  # Per-game options from the pause menu: the running core's own list, one change kept for this game only (over the core-wide value),
  # one the core only reads at start (restart-needed notice), then the file layout and a reset.
  python3 -I - "$OUT/catalog.json" "${PICK[0]:-}" > "$OUT/pick2.txt" <<'PY'
import json,sys
c=json.load(open(sys.argv[1])); skip=sys.argv[2]
def pick(restart):
    for o in c["options"]:
        if o["key"]==skip or not o.get("visible",True) or len(o["values"])<2: continue
        if (o.get("apply")=="restart" or "restart" in o.get("desc","").lower())!=restart: continue
        cur=o["value"]; other=[v for v in o["values"] if v["value"]!=cur][0]
        return [o["key"],o["desc"],other["value"],other["label"]]
    return ["","","",""]
for r in (False,True):
    for x in pick(r): print(x)
PY
  mapfile -t P2 < "$OUT/pick2.txt"
  tap_re "Control menu: Menu"; sleep 2; tap_desc "Game options"; sleep 3
  wait_for "Use for this game only" 15; sleep 2; $SH "$OUT/g1-game-options.png"
  has "Use for this game only" && echo "SET PASS: the pause menu opens the running core's options" || { echo "SET FAIL: no game options screen"; rc=1; }
  GID="debug-Super_Mario_Bros.nes"
  tap_re ".*Use for this game only.*"; sleep 1
  has "kept for .* and no other game" && echo "SET PASS: the game-only switch says where changes go" || { echo "SET FAIL: game-only note missing"; rc=1; }
  if [ -n "${P2[0]}" ]; then
    E2="$(python3 -I -c 'import re,sys;print(".*"+re.escape(sys.argv[1])+".*")' "${P2[1]}")"; L2="$(python3 -I -c 'import re,sys;print(re.escape(sys.argv[1]))' "${P2[3]}")"
    tap_re "$E2"; sleep 1; tap_re "$L2(, .*)?"; sleep 2; $SH "$OUT/g2-game-only-set.png"
    adb shell "run-as $PKG cat files/coreopts/fceumm.json" > "$OUT/coreopts-game.json" 2>&1
    python3 -I - "$OUT/coreopts-game.json" "$GID" "${P2[0]}" "${P2[2]}" "${PICK[0]:-}" "${PICK[2]:-}" <<'PY' && echo "SET PASS: the change is kept for this game only, the core-wide value is untouched" || { echo "SET FAIL: per-game value not stored beside the core-wide one"; rc=1; }
import json,sys
o=json.load(open(sys.argv[1])); g=o["games"][sys.argv[2]]
assert g[sys.argv[3]]==sys.argv[4], g
assert sys.argv[3] not in o.get("user",{}), o
if sys.argv[5]: assert o["user"][sys.argv[5]]==sys.argv[6], o
PY
    has "This game" && echo "SET PASS: the option is marked as this game's" || { echo "SET FAIL: no this-game mark"; rc=1; }
  else echo "SET FAIL: no live option to change"; rc=1; fi
  if [ -n "${P2[4]}" ]; then
    E3="$(python3 -I -c 'import re,sys;print(".*"+re.escape(sys.argv[1])+".*")' "${P2[5]}")"; L3="$(python3 -I -c 'import re,sys;print(re.escape(sys.argv[1]))' "${P2[7]}")"
    tap_re "$E3"; sleep 1; tap_re "$L3(, .*)?"; sleep 2; $SH "$OUT/g3-option-set.png"
  else echo "SET FAIL: no start-only option to change"; rc=1; fi
  tap_desc "Back"; sleep 2; $SH "$OUT/g4-back-in-game.png"
  read W H < <(adb shell wm size | grep -oE '[0-9]+x[0-9]+' | tail -1 | tr x ' ')
  sleep 3   # the core runs again and reads the changed option, which tells it the option is start-only
  tap_re "Control menu: Menu"; sleep 2; tap_desc "Game options"; sleep 3
  tap_re ".*Use for this game only.*"; sleep 1
  $SH "$OUT/g4b-restart-needed.png"
  has "Restart needed" && has "Restart game" && echo "SET PASS: a start-only option lists under Restart needed with a Restart game button" || { echo "SET FAIL: no restart notice"; rc=1; }
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do adb shell input swipe $((W/2)) $((H*3/4)) $((W/2)) $((H/8)) 250; done; sleep 1
  tap_re "Reset this game's options"; sleep 2; $SH "$OUT/g5-reset-confirm.png"
  tap_desc "Reset"; sleep 2
  adb shell "run-as $PKG cat files/coreopts/fceumm.json" > "$OUT/coreopts-game2.json" 2>&1
  python3 -I - "$OUT/coreopts-game2.json" "$GID" <<'PY' && echo "SET PASS: resetting the game's options leaves the core-wide ones" || { echo "SET FAIL: reset wrong"; rc=1; }
import json,sys
o=json.load(open(sys.argv[1])); assert not o.get("games",{}).get(sys.argv[2]), o; assert o.get("user"), o
PY
  adb shell am force-stop $PKG
  # Controllers and Credits in German
  adb shell am force-stop $PKG
  adb shell cmd locale set-app-locales $PKG --locales de >/dev/null 2>&1
  adb shell am start -n $PKG/.MainActivity $MEMBER >/dev/null; sleep 10
  tap_desc "Info"; sleep 2; $SH "$OUT/t8-about-de.png"
  tap_re "Controller"; sleep 3; $SH "$OUT/t9-controllers-de.png"
  has "Touch-Steuerung" && echo "SET PASS: the Controllers screen is translated (German)" || { echo "SET FAIL: Controllers screen not translated"; rc=1; }
  adb shell input keyevent KEYCODE_BACK; sleep 2; tap_re "Danksagung und Lizenzen"; sleep 3; $SH "$OUT/t10-credits-de.png"
  has "Schriftzug des Logos" && echo "SET PASS: Credits are translated and credit the wordmark font" || { echo "SET FAIL: Credits not translated"; rc=1; }
  # the pause menu and the game screen's accessibility names in German: every label is a translated resource (no English left)
  adb shell am force-stop $PKG; adb shell am start -n $PKG/.MainActivity $MEMBER --es playfile "'/data/user/0/$PKG/files/debug/$b'" >/dev/null; sleep 15
  tap_re "Steuerung menu: Menü"; sleep 2; $SH "$OUT/t11-pause-de.png"; dump > "$OUT/pause-de.xml"
  MISS=""; for w in "Fortsetzen" "Zurücksetzen" "Vorspulen" "Zurück zur Bibliothek" "Erfolge" "Controller" "Speicherplatz 1 sichern" "Speicherplatz 1 laden" "Sekunden zurück"; do grep -q "$w" "$OUT/pause-de.xml" || MISS="$MISS [$w]"; done
  [ -z "$MISS" ] && echo "SET PASS: the pause menu is in German" || { echo "SET FAIL: pause menu words missing:$MISS"; rc=1; }
  LEFT=""; for w in 'text="Resume"' 'text="Reset"' 'Fast forward' 'Back to library' 'text="Achievements"' 'text="Controllers"' 'Save slot' 'Load slot'; do grep -q "$w" "$OUT/pause-de.xml" && LEFT="$LEFT [$w]"; done
  [ -z "$LEFT" ] && echo "SET PASS: no English label is left in the German pause menu" || { echo "SET FAIL: English left in the pause menu:$LEFT"; rc=1; }
  adb shell cmd locale set-app-locales $PKG --locales "" >/dev/null 2>&1
  ;;
library)
  # Library: favorites, sort, the three layouts, the game editor (title, cover lookup) and a stored cover. Values are read back from the app's own
  # files; screenshots show each state. The cover picture comes from a debug-only intent extra (the system picker cannot be scripted).
  install_apk "$APKDIR/app-debug.apk"
  exec > >(tee -a "$OUT/library.txt") 2>&1
  SH="bash $ROOT/scripts/android-smoke/shot.sh"
  has() { dump | grep -qE "$1"; }
  tap_class() {
    local xy; xy="$(dump | python3 -I -c "
import re,sys
x=sys.stdin.read(); cls=sys.argv[1]; back=int(sys.argv[2]) if len(sys.argv)>2 else 1; pts=[]
for m in re.finditer(r'<node [^>]*>',x):
    t=m.group(0)
    if 'class=\"'+cls+'\"' in t:
        b=re.search(r'bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"',t); a=[int(v) for v in b.groups()]; pts.append(((a[0]+a[2])//2,(a[1]+a[3])//2))
if len(pts)>=back: print(*pts[-back])
" "$1" "${2:-1}")"
    [ -n "$xy" ] && adb shell input tap $xy
  }
  long_re() {
    local xy; xy="$(dump | python3 -I -c "
import re,sys
x=sys.stdin.read(); w=sys.argv[1]
for m in re.finditer(r'<node [^>]*>',x):
    t=m.group(0)
    if re.search(r'(content-desc|text)=\"'+w+r'\"',t):
        b=re.search(r'bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"',t); a=[int(v) for v in b.groups()]; print((a[0]+a[2])//2,(a[1]+a[3])//2); break
" "$1")"
    [ -n "$xy" ] && adb shell input swipe $xy $xy 900
  }
  libjson() { adb shell run-as $PKG cat files/library.json 2>/dev/null; }
  uiprefs() { adb shell run-as $PKG cat shared_prefs/ui.xml 2>/dev/null; }
  adb shell run-as $PKG sh -c 'rm -rf files/library.json files/games files/covers shared_prefs/ui.xml' 2>/dev/null
  adb shell am force-stop $PKG; adb logcat -c
  adb shell am start -n $PKG/.MainActivity >/dev/null; sleep 12; $SH "$OUT/l1-shelf.png"
  long_re "Concentration Room, .*"; sleep 2; $SH "$OUT/l2-long-press.png"
  tap_desc "Add to favorites"; sleep 2
  libjson | python3 -I -c "
import json,sys
a=json.load(sys.stdin); sys.exit(0 if any(g['title']=='Concentration Room' and g.get('favorite') for g in a) else 1)" && echo "LIB PASS: a long press marks the game as a favorite (saved)" || { echo "LIB FAIL: favorite not saved"; rc=1; }
  tap_re "Filter Favorites"; sleep 2; $SH "$OUT/l3-favorites.png"
  if has "Concentration Room" && ! has "Annalog"; then echo "LIB PASS: the Favorites chip shows only favorites"; else echo "LIB FAIL: Favorites chip filter wrong"; rc=1; fi
  tap_re "Filter Favorites"; sleep 1
  tap_re "Filter Sort: Title"; sleep 1; tap_desc "Recently added"; sleep 2; $SH "$OUT/l4-sort.png"
  uiprefs | grep -q 'name="sort">Added' && echo "LIB PASS: the sort order was saved" || { echo "LIB FAIL: sort not saved"; rc=1; }
  tap_desc "Layout"; sleep 1; tap_desc "List"; sleep 2; $SH "$OUT/l5-list.png"
  uiprefs | grep -q 'name="layout">List' && echo "LIB PASS: the List layout was chosen and saved" || { echo "LIB FAIL: layout not saved"; rc=1; }
  tap_desc "Layout"; sleep 1; tap_desc "Covers"; sleep 2; $SH "$OUT/l6-covers.png"
  # The Wall: cabinets, and handhelds drawn as handhelds (the screenshots are checked by eye; the layout choice and a tile are checked here)
  tap_desc "Layout"; sleep 1; tap_desc "Wall"; sleep 3; $SH "$OUT/l6a-wall.png"
  uiprefs | grep -q 'name="layout">Wall' && echo "LIB PASS: the Wall layout was chosen and saved" || { echo "LIB FAIL: Wall layout not saved"; rc=1; }
  has "Twin Layers|Drop Catch|Comet Lanes" && echo "LIB PASS: the wall lists the games as tiles" || { echo "LIB FAIL: no wall tiles"; rc=1; }
  adb shell input swipe 540 1700 540 500 400; sleep 2; $SH "$OUT/l6b-wall-scrolled.png"
  adb shell input swipe 540 1700 540 500 400; sleep 2; $SH "$OUT/l6c-wall-more.png"
  tap_desc "Layout"; sleep 1; tap_desc "Covers"; sleep 2
  tap_re "Filter Sort: Recently added"; sleep 1; tap_desc "Title"; sleep 2
  tap_class android.widget.EditText; sleep 1; adb shell input text "Concentration"; adb shell input keyevent KEYCODE_ENTER; sleep 2
  long_re "Concentration Room, .*"; sleep 2; tap_desc "Edit title and cover"; sleep 2; $SH "$OUT/l7-editor.png"
  tap_class android.widget.EditText 2; sleep 1; adb shell input keyevent KEYCODE_MOVE_END; adb shell input keyevent --longpress KEYCODE_DEL KEYCODE_DEL KEYCODE_DEL KEYCODE_DEL KEYCODE_DEL KEYCODE_DEL KEYCODE_DEL KEYCODE_DEL KEYCODE_DEL KEYCODE_DEL KEYCODE_DEL KEYCODE_DEL KEYCODE_DEL KEYCODE_DEL KEYCODE_DEL KEYCODE_DEL KEYCODE_DEL KEYCODE_DEL KEYCODE_DEL KEYCODE_DEL; adb shell input text "Renamed%sRoom"; sleep 1
  adb shell input keyevent KEYCODE_ENTER; sleep 1
  tap_desc "Find cover online"; FOUND=0; for i in $(seq 1 20); do if has "artwork|Cover added"; then FOUND=1; break; fi; sleep 2; done; $SH "$OUT/l8-find-cover.png"
  [ $FOUND = 1 ] && echo "LIB PASS: Find cover online ran and said what it found" || { echo "LIB FAIL: no answer from the cover lookup"; rc=1; }
  adb shell input keyevent KEYCODE_BACK; sleep 1   # the keyboard is still up after the lookup: Back hides it (the dialog stays)
  tap_desc "Save"; sleep 2
  libjson | grep -q 'Renamed Room' && echo "LIB PASS: the edited title was saved" || { echo "LIB FAIL: title not saved"; rc=1; }
  python3 -I - <<'PY'
import struct,zlib
w,h=300,400
raw=b''.join(b'\x00'+b''.join(bytes((255-(y*155//h), 60+(x*120//w), 157)) for x in range(w)) for y in range(h))
def ch(t,d): return struct.pack('>I',len(d))+t+d+struct.pack('>I',zlib.crc32(t+d)&0xffffffff)
open('/tmp/cover.png','wb').write(b'\x89PNG\r\n\x1a\n'+ch(b'IHDR',struct.pack('>IIBBBBB',w,h,8,2,0,0,0))+ch(b'IDAT',zlib.compress(raw))+ch(b'IEND',b''))
PY
  adb push -q /tmp/cover.png /data/local/tmp/cover.png && adb shell "cat /data/local/tmp/cover.png | run-as $PKG sh -c 'mkdir -p files/debug; cat > files/debug/cover.png'"
  adb shell am force-stop $PKG
  adb shell am start -n $PKG/.MainActivity --es set_cover "starter-gem-grotto:/data/user/0/$PKG/files/debug/cover.png" >/dev/null; sleep 12; tap_class android.widget.EditText; sleep 1; adb shell input text "Gem"; adb shell input keyevent KEYCODE_ENTER; sleep 2; $SH "$OUT/l9-cover.png"
  adb shell run-as $PKG ls files/covers > "$OUT/covers-ls.txt" 2>&1
  grep -q '\.jpg' "$OUT/covers-ls.txt" && libjson | grep -q '"coverCustom":true' && echo "LIB PASS: a picked cover was stored (downscaled JPEG) and kept as the player's own" || { echo "LIB FAIL: cover not stored"; rc=1; }
  # Identification against a libretro-database list (served by a local stand-in; the real source is the libretro-database repository). The list
  # holds the CRC-32 of a clean NES dump (header skipped), so the game must be matched by content, not by its file name.
  DATROOT="$(mktemp -d)"; mkdir -p "$DATROOT/metadat/no-intro"
  python3 -I - "$ROOT/Showcase/roms/nes/rhde.nes" "$DATROOT/metadat/no-intro/Nintendo - Nintendo Entertainment System.dat" <<'PY'
import sys,zlib
d=open(sys.argv[1],'rb').read(); body=d[16:] if d[:4]==b'NES\x1a' else d
open(sys.argv[2],'w').write('clrmamepro (\n\tname "Nintendo - Nintendo Entertainment System"\n)\n\ngame (\n\tname "Concentration Champions (USA) (Rev 2)"\n\tregion "USA"\n\trom ( name "Concentration Champions (USA) (Rev 2).nes" size %d crc %08x )\n)\n' % (len(body), zlib.crc32(body)&0xffffffff))
PY
  python3 -m http.server 8078 --bind 127.0.0.1 --directory "$DATROOT" > "$OUT/dat-server.log" 2>&1 & DATSRV=$!
  adb reverse tcp:8078 tcp:8078; sleep 1
  adb push -q "$ROOT/Showcase/roms/nes/rhde.nes" /data/local/tmp/aa.nes && adb shell "cat /data/local/tmp/aa.nes | run-as $PKG sh -c 'mkdir -p files/debug; cat > files/debug/Aa_Plain_Room.nes'"
  adb shell am force-stop $PKG
  adb shell am start -n $PKG/.MainActivity --es dat_base http://127.0.0.1:8078 --es addfile "/data/user/0/$PKG/files/debug/Aa_Plain_Room.nes" >/dev/null; sleep 12
  has "Aa Plain Room" && echo "LIB PASS: the added game shows its file's own title before identification" || { echo "LIB FAIL: game not added"; rc=1; }
  adb shell "run-as $PKG ls files/databases" > "$OUT/db-before.txt" 2>&1
  grep -q "Nintendo" "$OUT/db-before.txt" && { echo "LIB FAIL: a list was downloaded before the player asked"; rc=1; } || echo "LIB PASS: nothing is downloaded until the player asks"
  long_re "Aa Plain Room, .*"; sleep 2; tap_desc "Edit title and cover"; sleep 2
  read W H < <(adb shell wm size | grep -oE '[0-9]+x[0-9]+' | tail -1 | tr x ' '); CX=$((W/2)); CY=$((H/2))
  adb shell input swipe $CX $((CY+300)) $CX $((CY-500)) 300; sleep 1; $SH "$OUT/i1-editor-identity.png"
  has "Not identified yet" && echo "LIB PASS: the editor says the game is not identified yet" || { echo "LIB FAIL: no not-identified line"; rc=1; }
  tap_class android.widget.EditText; sleep 1; adb shell input text "champions"; sleep 1; adb shell input keyevent KEYCODE_BACK; sleep 1
  tap_desc "Search"; for i in $(seq 1 15); do has "Concentration Champions" && break; sleep 2; done; sleep 1; $SH "$OUT/i2-search-results.png"
  has "Concentration Champions" && echo "LIB PASS: a title search finds the game in the downloaded list" || { echo "LIB FAIL: search found nothing"; rc=1; }
  adb shell "run-as $PKG ls files/databases" > "$OUT/db-after.txt" 2>&1
  grep -q "Nintendo - Nintendo Entertainment System.dat" "$OUT/db-after.txt" && echo "LIB PASS: the list was downloaded when the player searched and is kept on the device" || { echo "LIB FAIL: list not cached"; rc=1; }
  grep -q "GET /metadat/no-intro/Nintendo%20-%20Nintendo%20Entertainment%20System.dat" "$OUT/dat-server.log" && echo "LIB PASS: the request was the libretro-database path for the system" || { echo "LIB FAIL: unexpected request"; rc=1; }
  tap_re "Concentration Champions.*"; sleep 2; $SH "$OUT/i3-picked.png"
  libjson | python3 -I -c "
import json,sys
a=json.load(sys.stdin); g=[x for x in a if x['id']=='debug-Aa_Plain_Room.nes'][0]
sys.exit(0 if g['dbTitle']=='Concentration Champions (USA) (Rev 2)' and g['identityPinned'] and g['identified'] and g['region']=='USA' else 1)" && echo "LIB PASS: the picked identity was saved (database name, region, pinned)" || { echo "LIB FAIL: picked identity not saved"; rc=1; }
  tap_desc "Identify from the database"; for i in $(seq 1 15); do has "Matched by" && break; sleep 2; done; sleep 1; $SH "$OUT/i4-identified.png"
  has "Matched by CRC-32" && echo "LIB PASS: Identify matched the dump by its CRC-32 (header skipped)" || { echo "LIB FAIL: no CRC match"; rc=1; }
  adb shell input swipe $CX $((CY-300)) $CX $((CY+700)) 300; sleep 1
  tap_desc "Save"; sleep 2; $SH "$OUT/i5-library-identified.png"
  tap_class android.widget.EditText; sleep 1; adb shell input text "Champions"; sleep 2; $SH "$OUT/i6-library-search.png"
  has "Concentration Champions" && ! has "Aa Plain Room" && echo "LIB PASS: the library shows the database title" || { echo "LIB FAIL: library title not updated"; rc=1; }
  kill $DATSRV 2>/dev/null; adb reverse --remove tcp:8078 2>/dev/null
  adb logcat -d -s AndroidRuntime:E > "$OUT/crash.txt"; [ -s "$OUT/crash.txt" ] && { echo "LIB FAIL: crash"; rc=1; } || echo "LIB PASS: no crash"
  ;;
slots)
  # Save-state slots and rewind on a real game: hold to rewind, save to slot 1, jump back, load slot 1 (screenshots + logcat + the state file).
  install_apk "$APKDIR/app-debug.apk"
  exec > >(tee -a "$OUT/slots.txt") 2>&1
  SH="bash $ROOT/scripts/android-smoke/shot.sh"
  ROM="Showcase/roms/nes/rhde.nes"; b="$(basename "$ROM")"
  adb push -q "$ROOT/$ROM" /data/local/tmp/ && adb shell "cat /data/local/tmp/$b | run-as $PKG sh -c 'mkdir -p files/debug; cat > files/debug/$b'"
  adb shell run-as $PKG sh -c 'rm -f files/saves/*.state' 2>/dev/null
  adb shell am force-stop $PKG; adb logcat -c
  adb shell am start -n $PKG/.MainActivity --es playfile "/data/user/0/$PKG/files/debug/$b" >/dev/null
  sleep 16; $SH "$OUT/s1-playing.png"
  center() { dump | python3 -I -c "
import re,sys
x=sys.stdin.read(); w=sys.argv[1]
for m in re.finditer(r'<node [^>]*>',x):
    t=m.group(0)
    if re.search(r'(content-desc|text)=\"'+w+r'\"',t):
        b=re.search(r'bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"',t); a=[int(v) for v in b.groups()]; print((a[0]+a[2])//2,(a[1]+a[3])//2); break
" "$1"; }
  RW="$(center 'Hold to rewind')"
  if [ -z "$RW" ]; then echo "SLOTS FAIL: no Rewind control on screen"; rc=1; else
    adb shell input swipe $RW $RW 4000 &   # a 4 s press = hold to rewind
    SW=$!; sleep 2.5; $SH "$OUT/s2-rewinding.png"; wait $SW; sleep 1
    adb logcat -d -s Parlor:I | grep -q "rewind ended after" && echo "SLOTS PASS: hold to rewind ran ($(adb logcat -d -s Parlor:I | grep 'rewind ended after' | tail -1 | sed 's/.*rewind/rewind/'))" || { echo "SLOTS FAIL: hold to rewind never ran"; rc=1; }
  fi
  tap_re "Control menu: Menu"; sleep 2; $SH "$OUT/s3-pause-menu.png"
  tap_desc "Save slot 1"; sleep 1; $SH "$OUT/s4-saved-toast.png"; sleep 2
  SZ="$(adb shell run-as $PKG ls -l files/saves 2>&1 | tee "$OUT/saves-ls.txt" | grep 'slot1.state' | awk '{print $5}' | tail -1)"
  [ "${SZ:-0}" -gt 1000 ] && echo "SLOTS PASS: slot 1 written ($SZ bytes)" || { echo "SLOTS FAIL: slot 1 not written"; rc=1; }
  tap_re "Control menu: Menu"; sleep 2; $SH "$OUT/s5-pause-saved.png"
  tap_re "Go back 30 seconds"; sleep 1; $SH "$OUT/s6-jumped.png"; sleep 2
  adb logcat -d -s Parlor:I | grep -q "rewind jump asked=30 got=[1-9]" && echo "SLOTS PASS: jump back moved ($(adb logcat -d -s Parlor:I | grep 'rewind jump' | tail -1 | sed 's/.*rewind/rewind/'))" || { echo "SLOTS FAIL: jump back did not move"; rc=1; }
  tap_re "Control menu: Menu"; sleep 2; tap_desc "Load slot 1"; sleep 1; $SH "$OUT/s7-loaded.png"
  adb logcat -d -s Parlor:I | grep -q "slot 1 load ok=true" && echo "SLOTS PASS: Load slot 1 loaded the state" || { echo "SLOTS FAIL: Load slot 1 did not load the state"; rc=1; }
  adb logcat -d -s Parlor:I > "$OUT/logcat-parlor.txt"
  ;;
editions)
  exec > >(tee -a "$OUT/editions.txt") 2>&1
  SH="bash $ROOT/scripts/android-smoke/shot.sh"
  ROM="Showcase/roms/nes/rhde.nes"; b="Super Mario Bros.nes"
  read W H < <(adb shell wm size | grep -oE '[0-9]+x[0-9]+' | tail -1 | tr x ' ')
  ok() { echo "EDITIONS PASS: $1"; }; bad() { echo "EDITIONS FAIL: $1"; rc=1; }
  # A game with saved choices that need the club (long rewind, 60 seconds, an enabled code), as an older version left them.
  prepare() {
    install_apk "$1"
    adb push -q "$ROOT/$ROM" /data/local/tmp/smb.nes && adb shell "cat /data/local/tmp/smb.nes | run-as $PKG sh -c 'mkdir -p files/debug; cat > \"files/debug/$b\"'"
    printf '%s' '<?xml version="1.0" encoding="utf-8" standalone="yes" ?><map><int name="rewind.jumpSeconds" value="60" /><string name="rewind.level.nes">long</string></map>' > "$OUT/old-settings.xml"
    adb push -q "$OUT/old-settings.xml" /data/local/tmp/old-settings.xml && adb shell "cat /data/local/tmp/old-settings.xml | run-as $PKG sh -c 'mkdir -p shared_prefs; cat > shared_prefs/settings.xml'"
  }
  play() { adb shell am force-stop $PKG; adb logcat -c; adb shell am start -n $PKG/.MainActivity $1 --es playfile "'/data/user/0/$PKG/files/debug/$b'" >/dev/null; sleep 16; tap_re "Control menu: Menu"; sleep 2; }
  # The whole pause menu's words: before and after scrolling to its end.
  menu_words() { dump > "$OUT/$1-menu.xml"; $SH "$OUT/$1-menu.png"; adb shell input swipe $((W/2)) $((H*2/3)) $((W/2)) $((H/4)) 300; sleep 1; dump >> "$OUT/$1-menu.xml"; $SH "$OUT/$1-menu-end.png"; }
  in_menu() { grep -qE "(text|content-desc)=\"$2\"" "$OUT/$1-menu.xml"; }
  level() { adb logcat -d -s Parlor:I | grep -oE "rewind level=[A-Z]+" | tail -1; }

  prepare "$APKDIR/app-debug.apk"; play ""; menu_words play
  in_menu play "Go back 30 seconds" && ok "Play: a saved 60 s goes back 30" || bad "Play: no 30 s jump in the menu"
  [ "$(level)" = "rewind level=SHORT" ] && ok "Play: a saved long rewind plays as short" || bad "Play: $(level)"
  in_menu play "Save slot 3" && ! in_menu play "Save slot 4" && ok "Play: three slots" || bad "Play: the slots are wrong"
  if grep -qiE "cheat|neon club|60 seconds|upgrade|member|premium" "$OUT/play-menu.xml"; then bad "Play: the menu mentions what is not there"; else ok "Play: the menu says nothing about what is not there"; fi
  adb shell am force-stop $PKG; adb shell am start -n $PKG/.MainActivity >/dev/null; sleep 8
  tap_desc "About"; sleep 2; tap_desc "Settings"; sleep 2; $SH "$OUT/play-settings.png"; dump > "$OUT/play-settings.xml"
  grep -q "30 seconds" "$OUT/play-settings.xml" || bad "Play: the settings did not open"
  tap_desc "Systems and cores"; sleep 2; tap_re "Nintendo Entertainment System.*"; sleep 2; dump >> "$OUT/play-settings.xml"; $SH "$OUT/play-system.png"
  if grep -qiE "neon club|60 seconds|Filter Long|member|premium" "$OUT/play-settings.xml"; then bad "Play: settings offer or mention a club feature"; else ok "Play: settings have no 60 s, no long rewind and no mention of them"; fi

  prepare "$APKDIR/app-direct-debug.apk"; play "--ez club_member false"; menu_words free
  in_menu free "Go back 30 seconds" && [ "$(level)" = "rewind level=SHORT" ] && ok "Direct, no licence: 30 s and short rewind" || bad "Direct, no licence: $(level)"
  in_menu free "Cheats, Neon Club feature" && in_menu free "More save slots, Neon Club feature" && ! in_menu free "Save slot 4" && ok "Direct, no licence: cheats and more slots are locked" || bad "Direct, no licence: the locks are missing"
  tap_re "Cheats, Neon Club feature"; sleep 2; dump > "$OUT/club.xml"; $SH "$OUT/club-sheet.png"
  grep -q "Get the Neon Club" "$OUT/club.xml" && ok "Direct, no licence: a locked row opens the club screen" || bad "Direct, no licence: the club screen did not open"

  play "$MEMBER"; menu_words member
  in_menu member "Go back 60 seconds" && [ "$(level)" = "rewind level=LONG" ] && ok "Member: 60 s and long rewind are used again" || bad "Member: $(level)"
  in_menu member "Slot 12" && ! grep -q "Neon Club feature" "$OUT/member-menu.xml" && ok "Member: twelve slots, no locks" || bad "Member: slots or locks are wrong"
  play "$MEMBER"; tap_desc "Slot 5"; sleep 1; tap_desc "Save slot 5"; sleep 2
  adb shell run-as $PKG ls files/saves | grep -q "slot5.state" && ok "Member: slot 5 was saved" || bad "Member: slot 5 was not saved"
  # The membership ends: the save in slot 5 is still there to load, and slot 4 is not offered.
  play "--ez club_member false"; menu_words lapsed
  in_menu lapsed "Load slot 5" && ! in_menu lapsed "Save slot 4" && ok "Lapsed: slot 5 can still be loaded" || bad "Lapsed: slot 5 is gone"
  adb logcat -c; adb shell input swipe $((W/2)) $((H/3)) $((W/2)) $((H*3/4)) 300; sleep 1; tap_desc "Load slot 5"; sleep 2
  adb logcat -d -s Parlor:I | grep -q "slot 5 load ok=true" && ok "Lapsed: slot 5 loads" || bad "Lapsed: slot 5 did not load"
  adb logcat -d -s AndroidRuntime:E > "$OUT/crash.txt"; [ -s "$OUT/crash.txt" ] && bad "crash" || ok "no crash"
  ;;
layout)
  install_apk "$APKDIR/app-debug.apk"
  adb shell am start -n $PKG/.MainActivity >/dev/null; sleep 8; bash "$ROOT/scripts/android-smoke/shot.sh" "$OUT/library-portrait.png"
  adb shell settings put system accelerometer_rotation 0; adb shell settings put system user_rotation 1; sleep 3
  bash "$ROOT/scripts/android-smoke/shot.sh" "$OUT/library-landscape.png"
  dump > "$OUT/library-landscape.xml"
  # Sidebar: regular width AND enough height (tablet, unfolded foldable) shows the systems in a sidebar; a phone in landscape keeps the chips.
  DPI="$(adb shell wm density | grep -i physical | sed 's/.*: *//')"
  # What to expect is read from the screen as it really was: the window's size in the dump (a foldable's natural orientation is landscape, so the rotation names cannot be trusted).
  sidebar_expected() { python3 -I - "$1" "$DPI" <<'PY'
import re,sys
x=open(sys.argv[1]).read(); d=int(sys.argv[2])
dims=[(int(w),int(h)) for w,h in re.findall(r'bounds="\[0,0\]\[(\d+),(\d+)\]"',x)]
w,h=max(dims,key=lambda t:t[0]*t[1]); print("yes" if w*160/d>=720 and h*160/d>=480 else "no")
PY
  }
  echo "landscape $(sidebar_expected "$OUT/library-landscape.xml")" > "$OUT/expect-sidebar.txt"
  if grep -q "^landscape yes" "$OUT/expect-sidebar.txt"; then
    grep -q 'Sidebar: All' "$OUT/library-landscape.xml" && echo "LAYOUT PASS: regular-width landscape shows the sidebar" || { echo "LAYOUT FAIL: no sidebar at this width"; rc=1; }
    tap_re "Sidebar: Nintendo Entertainment System"; sleep 2; bash "$ROOT/scripts/android-smoke/shot.sh" "$OUT/sidebar-nes.png"
    dump > "$OUT/sidebar-nes.xml"
    python3 -I - "$OUT/sidebar-nes.xml" <<'PY' && echo "LAYOUT PASS: choosing a system in the sidebar filters the shelf to it" || { echo "LAYOUT FAIL: sidebar selection did not take"; rc=1; }
import re,sys
x=open(sys.argv[1]).read()
ok='Concentration Room' in x and 'Bumper Bash' not in x   # an NES game is shown and the Arcade row (first in the unfiltered shelf) is gone
sys.exit(0 if ok else 1)
PY
    tap_re "Sidebar: All"; sleep 1
  else
    grep -q 'Sidebar: All' "$OUT/library-landscape.xml" && { echo "LAYOUT FAIL: a short or narrow screen got the sidebar"; rc=1; } || echo "LAYOUT PASS: a phone-sized landscape screen keeps the chips (no sidebar)"
  fi
  adb shell settings put system user_rotation 0; sleep 2
  dump > "$OUT/library-portrait.xml"
  echo "portrait $(sidebar_expected "$OUT/library-portrait.xml")" >> "$OUT/expect-sidebar.txt"; cat "$OUT/expect-sidebar.txt"
  if grep -q "^portrait yes" "$OUT/expect-sidebar.txt"; then grep -q 'Sidebar: All' "$OUT/library-portrait.xml" && echo "LAYOUT PASS: regular-width portrait shows the sidebar" || { echo "LAYOUT FAIL: no sidebar in portrait"; rc=1; }
  else grep -q 'Sidebar: All' "$OUT/library-portrait.xml" && { echo "LAYOUT FAIL: portrait phone got the sidebar"; rc=1; } || echo "LAYOUT PASS: portrait keeps the chips"; fi
  BOOT_MIN_FRAMES=30 BOOT_MIN_SHOWN=10 BOOT_WAIT=12 bash "$ROOT/scripts/android-smoke/app-boot.sh" mgba fceumm 2>&1 | tee "$OUT/boot.txt"; [ "${PIPESTATUS[0]}" = 0 ] || rc=1
  adb shell settings put system user_rotation 1; sleep 2
  BOOT_MIN_FRAMES=30 BOOT_MIN_SHOWN=10 BOOT_WAIT=12 BOOT_TAG=landscape bash "$ROOT/scripts/android-smoke/app-boot.sh" mgba 2>&1 | tee -a "$OUT/boot.txt"; [ "${PIPESTATUS[0]}" = 0 ] || rc=1
  cp "$ROOT"/build/android/app-boot/*.png "$OUT/" 2>/dev/null
  ;;
link)
  # Invite links: fire the real VIEW intents the relay's links produce, cold and warm, and read the join sheet off the screen.
  install_apk "$APKDIR/app-debug.apk"
  adb shell dumpsys package $PKG | grep -iE "tether-relay|neonparlor|autoVerify|domain" | head -20 | tee "$OUT/link-filters.txt"
  adb shell pm get-app-links $PKG 2>&1 | tee -a "$OUT/link-filters.txt"
  adb shell am force-stop $PKG
  # cold start, room link
  adb shell am start -W -a android.intent.action.VIEW -c android.intent.category.BROWSABLE -n $PKG/.MainActivity -d "https://tether-relay.wemiller.workers.dev/parlor/?c=K7QM" | tee "$OUT/link-cold.txt"; sleep 4
  ui="$(dump)"; echo "$ui" > "$OUT/link-cold.xml"; bash "$ROOT/scripts/android-smoke/shot.sh" "$OUT/link-cold-room.png"
  grep -q 'K7QM' "$OUT/link-cold.xml" && grep -q 'Join a booth' "$OUT/link-cold.xml" && echo "LINK PASS cold room link shows code K7QM" || { echo "LINK FAIL cold room link"; rc=1; }
  # warm start (app already running on the join sheet), seat link with a secret
  adb shell am start -W -a android.intent.action.VIEW -c android.intent.category.BROWSABLE -n $PKG/.MainActivity -d "https://tether-relay.wemiller.workers.dev/seat/?c=ZX92#s=ABCD2345" >/dev/null; sleep 3
  ui="$(dump)"; echo "$ui" > "$OUT/link-warm.xml"; bash "$ROOT/scripts/android-smoke/shot.sh" "$OUT/link-warm-seat.png"
  grep -q 'ZX92' "$OUT/link-warm.xml" && echo "LINK PASS warm seat link shows code ZX92" || { echo "LINK FAIL warm seat link"; rc=1; }
  # play the seat inside the app: the relay's seat page loads in the in-app view with the code and the secret from the link; Leave comes back to the join sheet
  grep -q 'Play here as a controller' "$OUT/link-warm.xml" && echo "LINK PASS seat link offers Play here as a controller" || { echo "LINK FAIL no Play here button"; rc=1; }
  tap_desc "Play here as a controller"; sleep 2
  seat_ok=0; for i in 1 2 3 4 5 6 7 8; do dump > "$OUT/seat.xml"; if grep -q 'Ask to join' "$OUT/seat.xml"; then seat_ok=1; break; fi; sleep 3; done
  bash "$ROOT/scripts/android-smoke/shot.sh" "$OUT/seat-page.png"
  grep -q 'Seat in room ZX92' "$OUT/seat.xml" && echo "LINK PASS seat screen names room ZX92" || { echo "LINK FAIL seat screen header"; rc=1; }
  [ $seat_ok = 1 ] && echo "LINK PASS the relay's seat page loaded in the app (Ask to join)" || { echo "LINK FAIL seat page did not load ($(grep -c 'seat-failed\|could not be opened' "$OUT/seat.xml") failure markers)"; rc=1; echo "LINK screen shows: $(grep -oE '(text|content-desc|package)="[^"]+"' "$OUT/seat.xml" | sort -u | head -20 | tr '\n' ' ')"; }
  tap_desc "Leave"; sleep 2; dump > "$OUT/seat-left.xml"
  grep -q 'ZX92' "$OUT/seat-left.xml" && grep -q 'Play here as a controller' "$OUT/seat-left.xml" && echo "LINK PASS Leave returns to the join sheet" || { echo "LINK FAIL Leave did not return"; rc=1; }
  # the app scheme, and a link without a verified host must resolve to this app through the implicit intent too
  adb shell am start -W -a android.intent.action.VIEW -d "neonparlor://join?c=QQ11" >/dev/null; sleep 3
  dump > "$OUT/link-scheme.xml"; bash "$ROOT/scripts/android-smoke/shot.sh" "$OUT/link-scheme.png"
  grep -q 'QQ11' "$OUT/link-scheme.xml" && echo "LINK PASS neonparlor:// join shows code QQ11" || { echo "LINK FAIL neonparlor scheme"; rc=1; }
  # Until the relay serves assetlinks.json Android does not auto-verify the domain, so the link opens the system chooser; Parlor must be one of its choices.
  # Screens that were restyled: library grid, search, About, then the system chip filter (screenshots only, read by a person)
  adb shell am force-stop $PKG; adb shell am start -n $PKG/.MainActivity >/dev/null; sleep 10
  tap_desc "Layout"; sleep 1; tap_desc "Covers"; sleep 3; bash "$ROOT/scripts/android-smoke/shot.sh" "$OUT/library-grid.png"
  tap_desc "Layout"; sleep 1; tap_desc "Shelves"; sleep 1; tap_desc "Filter NES"; sleep 2; bash "$ROOT/scripts/android-smoke/shot.sh" "$OUT/library-nes-chip.png"
  tap_desc "Filter All"; sleep 1; adb shell input tap 540 400; adb shell input text "bash"; sleep 2; bash "$ROOT/scripts/android-smoke/shot.sh" "$OUT/library-search.png"
  adb shell input keyevent KEYCODE_BACK; sleep 1   # closes the keyboard only; a second BACK would leave the app
  tap_desc "About"; sleep 2; bash "$ROOT/scripts/android-smoke/shot.sh" "$OUT/about.png"
  adb shell cmd package query-activities --brief -a android.intent.action.VIEW -c android.intent.category.BROWSABLE -d "https://tether-relay.wemiller.workers.dev/parlor/?c=K7QM" | tee "$OUT/link-resolve.txt"
  grep -q "$PKG" "$OUT/link-resolve.txt" && echo "LINK PASS https link offers Parlor" || { echo "LINK FAIL https link does not offer Parlor"; rc=1; }
  ;;
netplay|share)   # share: only part C
  # Remote play against the DEPLOYED Tether relay with a stand-in peer: the Parlor desktop build (Linux x86_64, original Bumper Bash core)
  # run headless as `--net-selftest`. A: this app hosts and the peer joins. B: the peer hosts and this app joins through a link.
  # Each side runs the real room, relay and rollback netcode; a peer exits 0 only when the match ran to the end with no desync.
  # Both are Bumper Bash, whose allow-list status is "verified" (Android arm64 under translation vs Linux x86_64 must agree).
  exec > >(tee -a "$OUT/netplay.txt") 2>&1
  PEER="$ROOT/qa-peer"; chmod +x "$PEER/parlor"
  install_apk "$APKDIR/app-debug.apk"
  long_desc() {   # long-press the centre of the first node whose content-desc equals the argument
    local xy; xy="$(dump | python3 -I -c "
import re,sys
x=sys.stdin.read(); w=sys.argv[1]
for m in re.finditer(r'<node [^>]*>',x):
    t=m.group(0)
    if re.search(r'content-desc=\"'+re.escape(w)+r'\"',t):
        b=re.search(r'bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"',t); a=[int(v) for v in b.groups()]; print((a[0]+a[2])//2,(a[1]+a[3])//2); break
" "$1")"
    [ -n "$xy" ] && adb shell input swipe $xy $xy 900
  }
  has() { dump | grep -qE "$1"; }
  inapp() { adb shell dumpsys window 2>/dev/null | grep -E "mCurrentFocus" | grep -q "$PKG"; }
  scroll_down() { inapp && adb shell input swipe 540 1900 540 600 300; sleep 1; }
  waitfor() { local i; for i in $(seq 1 "${2:-30}"); do has "$1" && return 0; sleep 2; done; return 1; }
  SH="bash $ROOT/scripts/android-smoke/shot.sh"
  if [ "$MODE" = netplay ]; then
  # ---- A: the app hosts ----
  adb logcat -c; adb shell am force-stop $PKG; adb shell am start -n $PKG/.MainActivity >/dev/null; sleep 12
  long_desc "Bumper Bash, Parlor Arcade"; sleep 2; $SH "$OUT/a1-game-menu.png"
  tap_desc "Play with friends"; sleep 3
  CODE=""; for i in $(seq 1 40); do CODE="$(adb logcat -d -s Parlor:I | sed -n 's/.*netplay room \([A-Z0-9]*\).*/\1/p' | tail -1)"; [ -n "$CODE" ] && break; sleep 1; done
  if [ -z "$CODE" ]; then echo "NETPLAY FAIL A: the app never opened a room"; rc=1; $SH "$OUT/a-fail.png"; else
    echo "NETPLAY room $CODE (app hosts)"; sleep 2; $SH "$OUT/a2-host-lobby-alone.png"
    has "$CODE" && echo "NETPLAY PASS A: the room code is on screen" || { echo "NETPLAY FAIL A: code not on screen"; rc=1; }
    "$PEER/parlor" --net-selftest join --code "$CODE" --core "$PEER/bumperbash_libretro.so" --core-id bumperbash --frames 600 --out "$OUT/peer-a.txt" >"$OUT/peer-a.log" 2>&1 &
    GP=$!
    waitfor "Guest" 30 && echo "NETPLAY PASS A: the stand-in guest took a seat and is ready" || { echo "NETPLAY FAIL A: the guest never showed up in the booth"; rc=1; }
    $SH "$OUT/a3-host-lobby-two.png"; scroll_down
    tap_re "I(&apos;|')m ready"; sleep 2; scroll_down
    tap_re "Start the game"; sleep 6; $SH "$OUT/a4-host-playing.png"
    wait $GP; GR=$?; tail -5 "$OUT/peer-a.log"
    [ $GR -eq 0 ] && echo "NETPLAY PASS A: the match ran to the end with no desync (guest exit 0)" || { echo "NETPLAY FAIL A: guest exit $GR"; rc=1; }
  fi
  # ---- B: the peer hosts, the app joins from an invite link ----
  adb shell am force-stop $PKG; adb shell am start -n $PKG/.MainActivity >/dev/null; sleep 8
  "$PEER/parlor" --net-selftest host --core "$PEER/bumperbash_libretro.so" --core-id bumperbash --frames 600 --out "$OUT/peer-b.txt" >"$OUT/peer-b.log" 2>&1 &
  HP=$!
  PC=""; for i in $(seq 1 60); do PC="$(sed -n 's/^ROOM //p' "$OUT/peer-b.log" | head -1)"; [ -n "$PC" ] && break; sleep 1; done
  if [ -z "$PC" ]; then echo "NETPLAY FAIL B: the stand-in host never got a room"; rc=1; kill $HP 2>/dev/null; else
    echo "NETPLAY room $PC (stand-in hosts)"
    adb shell am start -W -a android.intent.action.VIEW -d "neonparlor://join?c=$PC" >/dev/null; sleep 3
    inapp || { adb shell am start -W -a android.intent.action.VIEW -d "neonparlor://join?c=$PC" >/dev/null; sleep 3; }
    tap_desc "Join"; sleep 3
    scroll_down
    waitfor "I(&apos;|')m ready" 10 && tap_re "I(&apos;|')m ready"; sleep 2
    $SH "$OUT/b2-guest-lobby.png"; sleep 5; $SH "$OUT/b3-guest-playing.png"
    wait $HP; HR=$?; tail -5 "$OUT/peer-b.log"
    [ $HR -eq 0 ] && echo "NETPLAY PASS B: the app joined from a link and the match ran with no desync (host exit 0)" || { echo "NETPLAY FAIL B: host exit $HR"; rc=1; }
  fi
  fi
  # ---- C: nothing in common. The stand-in opens a room with a game only it has; the app suggests it, readies up, and plays it from the stand-in's stream. ----
  adb shell am force-stop $PKG; adb shell am start -n $PKG/.MainActivity >/dev/null; sleep 8
  cp "$PEER/bumperbash_libretro.so" "$PEER/fceumm_libretro.so"   # the stand-in offers a game only for a core it has; which core really runs does not matter here
  PARLOR_CORES="$PEER" "$PEER/parlor" --net-selftest share --core "$PEER/bumperbash_libretro.so" --frames 900 >"$OUT/peer-c.log" 2>&1 &
  HP=$!
  PC=""; for i in $(seq 1 60); do PC="$(sed -n 's/^ROOM //p' "$OUT/peer-c.log" | head -1)"; [ -n "$PC" ] && break; sleep 1; done
  if [ -z "$PC" ]; then echo "NETPLAY FAIL C: the stand-in never got a room"; tail -3 "$OUT/peer-c.log"; rc=1; kill $HP 2>/dev/null; else
    echo "NETPLAY room $PC (stand-in shares its own game)"
    adb shell am start -W -a android.intent.action.VIEW -d "neonparlor://join?c=$PC" >/dev/null; sleep 3
    tap_desc "Join"; sleep 6
    seen=0; for i in 1 2 3 4 5 6 7 8; do has "Only the stand-in has this" && { seen=1; break; }; scroll_down; done
    [ $seen = 1 ] && has "Stand-in(&apos;|')s library" && echo "NETPLAY PASS C: the room lists the stand-in's game and whose it is" || { echo "NETPLAY FAIL C: the stand-in's game is not on screen"; rc=1; dump | grep -oE '(text|content-desc)="[^"]+"|bounds="[^"]+"' | tail -90; }
    # the Suggest button on the same row as that title
    xy="$(dump | python3 -I -c "
import re,sys
x=sys.stdin.read(); rows=[]
for m in re.finditer(r'<node [^>]*>',x):
    t=m.group(0); w=re.search(r'text=\"([^\"]*)\"',t); b=re.search(r'bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"',t)
    if w and b: a=[int(v) for v in b.groups()]; rows.append((w.group(1),(a[0]+a[2])//2,(a[1]+a[3])//2))
y=[r[2] for r in rows if r[0]=='Only the stand-in has this']; s=[r for r in rows if r[0]=='Suggest']
if y and s: r=min(s,key=lambda r:abs(r[2]-y[-1])); print(r[1],r[2])
")"
    [ -n "$xy" ] && adb shell input tap $xy; sleep 3; $SH "$OUT/c1-shelf.png"
    waitfor "I(&apos;|')m ready" 4 || { scroll_down; scroll_down; }
    waitfor "I(&apos;|')m ready" 6 && tap_re "I(&apos;|')m ready"
    for i in $(seq 1 40); do grep -q "SHARE the guest is in seat\|^FAIL" "$OUT/peer-c.log" && break; sleep 2; done
    sleep 4; $SH "$OUT/c2-seat.png"
    # what the seat page itself says about the picture (the emulator may have no H.264 decoder a web view accepts)
    python3 "$ROOT/scripts/android-smoke/webview-eval.py" $PKG '(async () => { const v = document.getElementById("v"), codecs = RTCRtpReceiver.getCapabilities("video").codecs.map((c) => c.mimeType + " " + (c.sdpFmtpLine || "")); const st = []; (await S.pc.getStats()).forEach((r) => { if (r.type === "inbound-rtp") st.push({ kind: r.kind, bytes: r.bytesReceived, packets: r.packetsReceived, frames: r.framesReceived, decoded: r.framesDecoded, keys: r.keyFramesDecoded, dec: r.decoderImplementation, pli: r.pliCount }); }); return { size: [v.videoWidth, v.videoHeight], state: S.pc.connectionState, st, h264: codecs.filter((c) => /264/.test(c)), n: codecs.length }; })()' > "$OUT/c-page.json" 2>&1; echo "NETPLAY C: seat page: $(tail -1 "$OUT/c-page.json" | cut -c1-420)"
    python3 -I -c 'import json,sys; r=json.loads(open(sys.argv[1]).read().splitlines()[-1]); sys.exit(0 if r["size"][0] and any((s.get("decoded") or 0) > 30 for s in r["st"]) else 1)' "$OUT/c-page.json" && echo "NETPLAY PASS C: the stand-in's picture is on the app's screen" || { echo "NETPLAY FAIL C: no picture on the seat page"; rc=1; }
    # hold a finger on many spots of the lower half: some of them are buttons of the seat page's pad
    for k in 1 2 3; do for y in 1500 1700 1900 2100; do for x in 160 300 440 640 780 920; do adb shell input swipe $x $y $x $y 120; done; done; grep -q "SHARE the guest pressed" "$OUT/peer-c.log" && break; done
    adb exec-out screencap -p > "$OUT/c3-seat.png"; python3 -I - "$OUT/c3-seat.png" <<'PY' || true
import struct,sys,zlib
d=open(sys.argv[1],'rb').read(); i=8; z=b''
while i<len(d):
    n,=struct.unpack('>I',d[i:i+4]); t=d[i+4:i+8]
    if t==b'IHDR': w,h,_,ct=struct.unpack('>IIBB',d[i+8:i+18])
    if t==b'IDAT': z+=d[i+8:i+8+n]
    i+=12+n
bpp={2:3,6:4}[ct]; raw=zlib.decompress(z); st=w*bpp; prev=bytearray(st); seen=set()
for y in range(h//2):
    f=raw[y*(st+1)]; r=bytearray(raw[y*(st+1)+1:(y+1)*(st+1)])
    for x in range(st):
        a=r[x-bpp] if x>=bpp else 0; b=prev[x]; c=prev[x-bpp] if x>=bpp else 0
        if f==1: r[x]=(r[x]+a)&255
        elif f==2: r[x]=(r[x]+b)&255
        elif f==3: r[x]=(r[x]+(a+b)//2)&255
        elif f==4:
            p=a+b-c; pa,pb,pc=abs(p-a),abs(p-b),abs(p-c); r[x]=(r[x]+(a if pa<=pb and pa<=pc else b if pb<=pc else c))&255
    prev=r
    if y%8==0: seen.update(bytes(r[x:x+3]) for x in range(0,st,bpp*8))
print("NETPLAY C: distinct colours in the top half of the seat screen:",len(seen))
PY
    # the stand-in quits its game, keeps the room open for a few seconds, then leaves: the app must be back at picking in between
    back=0; for i in $(seq 1 25); do has "Pick a game together" && { back=1; break; }; kill -0 $HP 2>/dev/null || break; sleep 1; done
    [ $back = 1 ] && echo "NETPLAY PASS C: the app is back in the room" || { echo "NETPLAY FAIL C: the app is not back in the room"; rc=1; }
    wait $HP; HR=$?; cat "$OUT/peer-c.log" | tail -12
    [ $HR -eq 0 ] && echo "NETPLAY PASS C: played a game only the stand-in has, and the room went on after it" || { echo "NETPLAY FAIL C: stand-in exit $HR"; rc=1; dump | grep -oE '(text|content-desc)="[^"]+"' | sort -u | head -40; }
  fi
  adb logcat -d -s Parlor:I > "$OUT/logcat-parlor.txt"; cp "$OUT/logcat-parlor.txt" "$OUT/netplay-logcat.txt"
  ;;
release)
  REL="$(ls "$APKDIR"/app-release*.apk 2>/dev/null | head -1)"
  [ -n "$REL" ] || { echo "RELEASE SKIP: no release apk (the signing secrets are not available on this run)"; exit 0; }
  echo "RELEASE apk: $REL ($(stat -c %s "$REL") bytes)" | tee "$OUT/release.txt"
  install_apk "$REL" | tee -a "$OUT/release.txt"
  adb shell dumpsys package $PKG | grep -E "versionName|versionCode|targetSdk|primaryCpuAbi|flags=" | head -6 | tee -a "$OUT/release.txt"
  adb logcat -c; adb shell am start -W -n $PKG/.MainActivity | tee -a "$OUT/release.txt"; sleep 8
  ui="$(dump)"; echo "$ui" > "$OUT/library.xml"; bash "$ROOT/scripts/android-smoke/shot.sh" "$OUT/release-library.png"
  python3 -I - "$OUT/library.xml" <<'PY' | tee -a "$OUT/release.txt"
import re,sys
x=open(sys.argv[1]).read()
d=re.findall(r'content-desc="([^"]+, [^"]+)"',x)
print("RELEASE library cards visible:",len(d)); [print("  card:",c) for c in d[:12]]
print("RELEASE Add games button:", "Add games" in x, " About:", ">About<" in x or 'text="About"' in x)
print("RELEASE not-in-build cards:", sum('core not in this build' in c for c in d))
PY
  grep -q "Add games" "$OUT/library.xml" || { echo "RELEASE FAIL: library did not render"; rc=1; }
  # play one game per system family: relaunch, scroll the shelf k screens, tap the first card whose system has not been played yet
  played="|"
  for k in 0 1 2 3 4 5 6 7 8; do
    adb shell am force-stop $PKG; adb shell am start -n $PKG/.MainActivity >/dev/null; sleep 5
    for ((j=0;j<k;j++)); do adb shell input swipe 540 1900 540 500 300; sleep 1; done
    ui="$(dump)"
    xy="$(python3 -I -c "
import re,sys
x=sys.stdin.read(); played=sys.argv[1]
for m in re.finditer(r'<node [^>]*>',x):
    t=m.group(0); d=re.search(r'content-desc=\"([^\"]+), ([^\"]+)\"',t); bb=re.search(r'bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"',t)
    if d and bb and not d.group(1).startswith('Control') and 'core not' not in d.group(2) and '|'+d.group(2)+'|' not in played:
        a=[int(v) for v in bb.groups()]
        if a[3]-a[1] > 150 and a[2] > a[0]: print((a[0]+a[2])//2,(a[1]+a[3])//2,d.group(2),'::',d.group(1)); break
" "$played" <<<"$ui")"
    [ -n "$xy" ] || continue
    read -r x y rest <<<"$xy"; sysn="${rest%% :: *}"; name="${rest##* :: }"; played="$played$sysn|"
    adb logcat -c; adb shell input tap "$x" "$y"; sleep 8
    bash "$ROOT/scripts/android-smoke/shot.sh" "$OUT/release-play-$k.png"
    pid="$(adb shell pidof $PKG | tr -d '\r')"; crash="$(adb logcat -d | grep -E "FATAL EXCEPTION|E Parlor|Fatal signal" | head -2 | cut -c1-160)"
    if [ -n "$pid" ] && [ -z "$crash" ]; then echo "RELEASE PASS played '$name' [$sysn] pid=$pid" | tee -a "$OUT/release.txt"; else echo "RELEASE FAIL '$name' [$sysn] pid=${pid:-dead} $crash" | tee -a "$OUT/release.txt"; rc=1; fi
  done
  adb shell am force-stop $PKG; adb shell am start -n $PKG/.MainActivity >/dev/null; sleep 5
  adb shell pidof $PKG >/dev/null && echo "RELEASE PASS relaunch alive" || { echo "RELEASE FAIL relaunch"; rc=1; }
  ;;
esac
adb logcat -d -s Parlor:V AndroidRuntime:E DEBUG:F > "$OUT/logcat.txt" 2>/dev/null
exit $rc
