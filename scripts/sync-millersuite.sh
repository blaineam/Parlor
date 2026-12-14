#!/bin/sh
# Refresh the in-repo library-only copy of the shared Miller Suite package (packaging/macos/MillerSuite) from the private
# checkout at <Apps>/_shared/MillerSuite. CI has no access to that checkout, so it copies this one into place instead (the same
# way it provides TetherKit). Run after the package changes, and commit the result.
set -eu
SRC="${1:-$(cd "$(dirname "$0")/../.." && pwd)/_shared/MillerSuite}"
DST="$(cd "$(dirname "$0")/.." && pwd)/packaging/macos/MillerSuite"
[ -f "$SRC/Package.swift" ] || { echo "no MillerSuite at $SRC (pass its path as \$1)" >&2; exit 1; }
rm -rf "$DST/Sources"; mkdir -p "$DST"
cp -R "$SRC/Sources" "$DST/Sources"
# Library only: the tests live with the package.
grep -v 'testTarget' "$SRC/Package.swift" > "$DST/Package.swift"
echo "synced $SRC -> $DST"
