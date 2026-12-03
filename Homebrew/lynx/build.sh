#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Builds lantern.lnx with cc65 (brew install cc65) and stamps the LYNX header name fields.
set -e
cd "$(dirname "$0")"
cl65 -t lynx -O -o lantern.lnx lantern.c
rm -f lantern.o
python3 - <<'PY'
d = bytearray(open("lantern.lnx", "rb").read())
assert d[:4] == b"LYNX"
d[10:42] = b"LANTERN DRIFT".ljust(32, b"\0")
d[42:58] = b"Parlor project".ljust(16, b"\0")
open("lantern.lnx", "wb").write(d)
PY
echo "lantern.lnx $(wc -c < lantern.lnx) bytes"
