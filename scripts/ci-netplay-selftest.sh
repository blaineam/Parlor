#!/usr/bin/env bash
# Two Parlor desktop peers play the original Bumper Bash through the Tether relay (the deployed one unless PARLOR_RELAY is set),
# each in its own process (libretro cores are process-global). Passes only when both run to the end with no desync and the
# confirmed-frame hashes they computed agree. Usage: ci-netplay-selftest.sh <parlor binary> <bumperbash core> [frames]
set -u
BIN="$1"; CORE="$2"; FRAMES="${3:-900}"
D="$(mktemp -d)"
"$BIN" --net-selftest host --core "$CORE" --core-id bumperbash --frames "$FRAMES" --out "$D/host.txt" >"$D/host.log" 2>&1 &
HP=$!
CODE=""
for _ in $(seq 1 60); do
  CODE="$(sed -n 's/^ROOM //p' "$D/host.log" | head -1)"
  [ -n "$CODE" ] && break
  sleep 1
done
if [ -z "$CODE" ]; then echo "host never got a room"; cat "$D/host.log"; kill $HP 2>/dev/null; exit 1; fi
echo "room $CODE on ${PARLOR_RELAY:-the deployed relay}"
"$BIN" --net-selftest join --code "$CODE" --core "$CORE" --core-id bumperbash --frames "$FRAMES" --out "$D/guest.txt" >"$D/guest.log" 2>&1 &
GP=$!
wait $HP; HR=$?
wait $GP; GR=$?
echo "--- host"; cat "$D/host.log"; echo "--- guest"; cat "$D/guest.log"
[ $HR -eq 0 ] && [ $GR -eq 0 ] || { echo "a peer failed (host $HR, guest $GR)"; exit 1; }
python3 - "$D/host.txt" "$D/guest.txt" <<'PY'
import sys
a, b = [dict(l.split(":") for l in open(p).read().split()) for p in sys.argv[1:3]]
common = sorted(set(a) & set(b), key=int)
bad = [f for f in common if a[f] != b[f]]
print(f"{len(common)} confirmed frames hashed by both peers, {len(bad)} differ")
sys.exit(1 if bad or len(common) < 5 else 0)
PY
