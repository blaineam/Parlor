#!/usr/bin/env bash
# Google Play policy guard: the Play-distributed Android build must contain no Neon Club licence code, no licence strings and no purchase link,
# and nothing of the features that only the direct build has: no cheats (code, database address or words) and no text about a club.
# Usage: scripts/check-android-play-purity.sh <apk-or-aab> [...]. The licence module exists only in the `-Psideload` variant (docs/NEON-CLUB.md).
set -euo pipefail
[ "$#" -ge 1 ] || { echo "usage: $0 <apk|aab>..." >&2; exit 2; }
markers=('com/blainemiller/parlor/licence' 'NCL1' 'licensed.wemiller.com' 'licensed-test.wemiller.com' 'parlor/neon-club' 'club_support_note' 'club_get' 'club_enter'
  'club_' 'neon club' 'cheat')
fail=0
for f in "$@"; do
  d="$(mktemp -d)"; unzip -q -o "$f" -d "$d"
  for m in "${markers[@]}"; do
    if grep -rail --exclude-dir=lib -- "$m" "$d" >/dev/null 2>&1; then
      echo "::error::$f contains '$m' (licence, purchase or direct-build-only code in the Play build)"; fail=1
    fi
  done
  rm -rf "$d"
  echo "checked $f"
done
exit "$fail"
