#!/bin/bash
# Neon Club screen on one simulator (iPhone, iPad or Apple TV): non-member, member and (iOS) German and Japanese.
# usage: club-shots.sh <simulator UDID> <prefix> <path to Parlor.app> <out dir>   (run in CI or the QA guest, never on the owner's Mac)
set -uo pipefail
UDID="$1"; PFX="$2"; APP="$3"; OUT="$4"; mkdir -p "$OUT"
BID=com.blainemiller.parlor
xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b >/dev/null 2>&1
xcrun simctl ui "$UDID" appearance dark 2>/dev/null || true
xcrun simctl status_bar "$UDID" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 2>/dev/null || true
xcrun simctl install "$UDID" "$APP"
shot() { local n="$1"; shift
  xcrun simctl terminate "$UDID" $BID 2>/dev/null || true
  xcrun simctl launch --stderr="$OUT/$PFX-$n.err" "$UDID" $BID "$@" 2>&1 | sed "s/^/launch $n: /"
  sleep "${WAIT:-8}"
  [ -s "$OUT/$PFX-$n.err" ] && { echo "stderr($n):"; head -20 "$OUT/$PFX-$n.err"; }
  xcrun simctl spawn "$UDID" launchctl list 2>/dev/null | grep -c "$BID" | sed "s/^/running($n): /"
  xcrun simctl io "$UDID" screenshot "$OUT/$PFX-$n.png" >/dev/null 2>&1 && echo "shot $PFX-$n"
}
shot club --seed-demo --screen club --club-demo
shot club-member --seed-demo --screen club --club-demo --club-member
shot settings --seed-demo --screen settings
case "$PFX" in
  tv*) ;;
  *) shot club-de --seed-demo --screen club --club-demo -AppleLanguages "(de)" -AppleLocale de_DE
     shot club-ja --seed-demo --screen club --club-demo -AppleLanguages "(ja)" -AppleLocale ja_JP ;;
esac
xcrun simctl terminate "$UDID" $BID 2>/dev/null || true
xcrun simctl status_bar "$UDID" clear 2>/dev/null || true
for f in $(ls -t ~/Library/Logs/DiagnosticReports/Parlor-*.ips 2>/dev/null | head -2); do echo "crash: $f"; python3 - "$f" <<'PY'
import json,sys
t=open(sys.argv[1]).read().split("\n",1)
d=json.loads(t[1]) if len(t)>1 else {}
print("exception:",d.get("exception"),"asi:",d.get("asi"),"faultingThread:",d.get("faultingThread"),"keys:",list(d.keys())[:40])
imgs=d.get("usedImages",[])
for th in d.get("threads",[]):
    if th.get("triggered") or th.get("id")==d.get("faultingThread"):
        for fr in th.get("frames",[])[:18]:
            im=imgs[fr["imageIndex"]] if fr.get("imageIndex",-1)>=0 and fr["imageIndex"]<len(imgs) else {}
            print("  ",im.get("name","?"),fr.get("symbol","?"),fr.get("sourceFile",""),fr.get("sourceLine",""))
PY
done
