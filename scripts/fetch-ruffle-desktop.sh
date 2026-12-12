#!/usr/bin/env bash
# Fetches the pinned Ruffle desktop player for one target into <outdir>/ruffle/ (docs/FLASH.md section 13).
#   scripts/fetch-ruffle-desktop.sh <win-x64|win-arm64|linux-x64> <outdir>
# The archive is checked against scripts/ruffle-pin.txt BEFORE it is unpacked and the unpacked player is checked again after; any
# mismatch stops the build. Writes <outdir>/ruffle/{ruffle|ruffle.exe, LICENSE.md, VERSION} and the licence texts Parlor shows.
# Runs in CI on the runners (never on the owner's Mac). Needs curl, tar/unzip, sha256sum (or shasum).
set -euo pipefail
target="${1:?target: win-x64, win-arm64 or linux-x64}"
out="${2:?output directory}"
here="$(cd "$(dirname "$0")" && pwd)"
pin="$here/ruffle-pin.txt"

sha() { if command -v sha256sum >/dev/null; then sha256sum "$1" | awk '{print $1}'; else shasum -a 256 "$1" | awk '{print $1}'; fi; }

version="$(awk '$1=="version"{print $2}' "$pin")"
read -r archive asha exe esha < <(awk -v t="$target" '$1==t{print $2, $3, $4, $5}' "$pin")
[ -n "${archive:-}" ] || { echo "no Ruffle pin for target '$target' in $pin" >&2; exit 1; }

work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
url="https://github.com/ruffle-rs/ruffle/releases/download/v$version/$archive"
echo "fetching $url"
curl -fsSL --retry 4 --retry-delay 3 -o "$work/$archive" "$url"
got="$(sha "$work/$archive")"
[ "$got" = "$asha" ] || { echo "Ruffle archive hash mismatch: got $got, pinned $asha" >&2; exit 1; }

mkdir -p "$work/x"
case "$archive" in
  *.zip) unzip -q -o "$work/$archive" -d "$work/x" ;;
  *.tar.gz) tar xzf "$work/$archive" -C "$work/x" ;;
  *) echo "unknown archive type $archive" >&2; exit 1 ;;
esac
got="$(sha "$work/x/$exe")"
[ "$got" = "$esha" ] || { echo "Ruffle player hash mismatch: got $got, pinned $esha" >&2; exit 1; }

dest="$out/ruffle"
rm -rf "$dest"; mkdir -p "$dest"
cp "$work/x/$exe" "$dest/$exe"; chmod +x "$dest/$exe"
cp "$work/x/LICENSE.md" "$dest/LICENSE.md"
cp "$here/../Apple/Parlor/Resources/Flash/ruffle/LICENSE_MIT" "$dest/LICENSE_MIT"
cp "$here/../Apple/Parlor/Resources/Flash/ruffle/LICENSE_APACHE" "$dest/LICENSE_APACHE"
echo "$version" > "$dest/VERSION"
echo "Ruffle $version for $target ready in $dest ($(wc -c < "$dest/$exe") bytes, sha256 $esha)"
