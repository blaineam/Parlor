#!/bin/sh
# Copy the owner's private Miller Suite registry into the app's resources (git-ignored). Without it the app builds fine but has no Player Won.
set -eu
SRC="${1:-$(cd "$(dirname "$0")/../.." && pwd)/_private/miller-suite-registry.json}"
DST="$(cd "$(dirname "$0")/.." && pwd)/Apple/Parlor/Resources/miller-suite-registry.json"
[ -f "$SRC" ] || { echo "no registry at $SRC (pass its path as \$1)" >&2; exit 1; }
cp "$SRC" "$DST"; echo "provided $DST"
