#!/bin/bash
# Mounts the DMG and checks what a user would get. With PARLOR_EXPECT_NOTARIZED=1 also the stapled ticket and Gatekeeper.
#   packaging/macos/verify-dmg.sh path/to/Parlor-X-macos.dmg
set -euo pipefail
dmg="$1"; mnt=$(mktemp -d)
hdiutil attach "$dmg" -mountpoint "$mnt" -nobrowse -readonly >/dev/null
trap 'hdiutil detach "$mnt" >/dev/null 2>&1 || true' EXIT
app="$mnt/Parlor.app"
[ -d "$app" ] && [ -L "$mnt/Applications" ] || { echo "FAIL: DMG layout"; exit 1; }
codesign --verify --strict --deep "$app"
[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")" = com.blainemiller.parlor ] || { echo "FAIL: bundle id"; exit 1; }

# The app must carry its icon: the DMG window shows the generic "prohibited" icon without it.
icon=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconFile' "$app/Contents/Info.plist" 2>/dev/null || true)
icon_name=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconName' "$app/Contents/Info.plist" 2>/dev/null || true)
[ -n "$icon$icon_name" ] || { echo "FAIL: Info.plist has no CFBundleIconFile or CFBundleIconName"; exit 1; }
ls "$app"/Contents/Resources/*.icns >/dev/null 2>&1 || { echo "FAIL: no .icns in Parlor.app/Contents/Resources"; exit 1; }
{ [ -f "$app/Contents/Resources/${icon%.icns}.icns" ] || [ -f "$app/Contents/Resources/Assets.car" ]; } || { echo "FAIL: icon $icon not found in Resources"; exit 1; }

ent=$(codesign -d --entitlements - --xml "$app" 2>/dev/null | plutil -convert xml1 -o - -)
for want in com.apple.security.app-sandbox com.apple.security.network.client com.apple.security.cs.disable-library-validation; do
  grep -q "$want" <<<"$ent" || { echo "FAIL: missing entitlement $want"; exit 1; }
done
# Nothing that needs a provisioning profile may remain (the launch would be killed), and no debugger entitlement (notarisation rejects it).
for bad in com.apple.developer. com.apple.security.get-task-allow; do
  ! grep -q "$bad" <<<"$ent" || { echo "FAIL: forbidden entitlement $bad present"; echo "$ent"; exit 1; }
done
[ ! -f "$app/Contents/embedded.provisionprofile" ] || { echo "FAIL: provisioning profile embedded"; exit 1; }

# Every Mach-O (app, cores) must carry the hardened runtime; a real Developer ID signature also needs a secure timestamp.
n=0; cores=0
while IFS= read -r -d '' f; do
  grep -q 'Mach-O' <<<"$(file -b "$f")" || continue
  n=$((n+1)); case "$f" in *_libretro.framework/*) cores=$((cores+1)) ;; esac
  info=$(codesign -dvv "$f" 2>&1) || { echo "FAIL: unsigned Mach-O $f"; exit 1; }
  grep -q 'flags=.*runtime' <<<"$info" || { echo "FAIL: hardened runtime off for $f"; exit 1; }
  if [ "${PARLOR_EXPECT_NOTARIZED:-0}" = 1 ]; then grep -q '^Timestamp=' <<<"$info" || { echo "FAIL: no secure timestamp on $f"; exit 1; }; fi
done < <(find "$app" -type f -print0)
[ "$cores" -gt 0 ] || { echo "FAIL: no bundled libretro cores found"; exit 1; }
echo "checked $n Mach-O files, $cores core binaries"

if [ "${PARLOR_EXPECT_NOTARIZED:-0}" = 1 ]; then
  xcrun stapler validate "$dmg"
  xcrun stapler validate "$app"
  spctl -a -t open --context context:primary-signature -v "$dmg"
  spctl -a -t exec -vv "$app"
fi
[ -f "$mnt/.background/background.png" ] || { echo "FAIL: DMG has no .background/background.png (styled window)"; exit 1; }
[ -f "$mnt/.DS_Store" ] || { echo "FAIL: DMG has no .DS_Store (Finder layout was not written)"; exit 1; }
[ "$(diskutil info "$mnt" 2>/dev/null | awk -F': *' '/Volume Name/ {print $2}')" = "Neon Parlor" ] || echo "NOTE: volume name is not Neon Parlor"
echo "DMG ok (styled: background image and Finder layout present)"
