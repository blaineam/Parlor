#!/bin/bash
# Guards the universal-link entitlement: present in the App Store/TestFlight sets, absent from the Developer ID
# (direct DMG) set, which has no provisioning profile and would fail to launch with a restricted entitlement.
set -euo pipefail
S="$(cd "$(dirname "$0")/.." && pwd)/Apple/Parlor/Support"
for f in Parlor Parlor-prodck Parlor-mac; do
  grep -q 'applinks:tether-relay.wemiller.workers.dev' "$S/$f.entitlements" || { echo "missing applinks in $f.entitlements"; exit 1; }
done
if grep -q 'associated-domains' "$S/Parlor-mac-direct.entitlements"; then echo "associated-domains must not be in Parlor-mac-direct.entitlements"; exit 1; fi
echo "applinks entitlements ok"
