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
    # lib/ and the native symbol tables of an AAB (Play Console only, never delivered) name the shared emulation engine's functions.
    hits="$(grep -rail --exclude-dir=lib --exclude-dir=com.android.tools.build.debugsymbols -- "$m" "$d" 2>/dev/null || true)"
    if [ -n "$hits" ]; then
      echo "::error::$f contains '$m' (licence, purchase or direct-build-only code in the Play build) in: $(sed "s#^$d/##" <<<"$hits" | head -5 | tr '\n' ' ')"; fail=1
    fi
  done
  rm -rf "$d"
  echo "checked $f"
done
exit "$fail"
