#!/usr/bin/env bash
# The APK that goes to GitHub Releases must be the direct edition (`-Psideload`), signed with the release key: refuses the Google Play edition,
# an unsigned APK and a debug-signed or debuggable one. Usage: scripts/check-android-direct.sh <apk>  (needs apksigner and aapt2 from the build tools).
set -euo pipefail
apk="${1:?usage: $0 <apk>}"
bt="$(ls -d "${ANDROID_SDK_ROOT:-${ANDROID_HOME:?}}"/build-tools/* | sort -V | tail -1)"
fail() { echo "::error::$apk: $1"; exit 1; }
certs="$("$bt/apksigner" verify --print-certs "$apk")" || fail "is not signed, or the signature does not verify"
grep -q "certificate SHA-256 digest" <<<"$certs" || fail "has no signing certificate"
if grep -qi "CN=Android Debug" <<<"$certs"; then fail "is signed with a debug key"; fi
badging="$("$bt/aapt2" dump badging "$apk")"
if grep -q "^application-debuggable" <<<"$badging"; then fail "is debuggable"; fi
# app/build.gradle.kts writes the edition into the manifest.
manifest="$("$bt/aapt2" dump xmltree --file AndroidManifest.xml "$apk")"
edition="$(grep -A2 'parlor.edition' <<<"$manifest" | sed -n 's/.*:value([^)]*)="\([a-z]*\)".*/\1/p' | head -1)"
[ "$edition" = direct ] || fail "is not the direct edition (edition: '${edition:-unknown}')"
d="$(mktemp -d)"; trap 'rm -rf "$d"' EXIT
unzip -q -o "$apk" -d "$d"
# A release never trusts the licensing test environment or a debug membership.
if grep -rqa --exclude-dir=lib -e 'TGxAhmjlQ5D795-w0d1RqMVeQQ-PywzZf3SWma90D-k' -e 'licensed-test.wemiller.com' -e 'club_member' "$d"; then fail "carries debug-only licence switches"; fi
if grep -rqa --exclude-dir=lib 'licensed.wemiller.com' "$d"; then echo "Neon Club: on sale in this APK"; else echo "Neon Club: not on sale in this APK (ClubRuntime.OPEN is false), its features are absent"; fi
echo "direct edition, release-signed: $apk"
