#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# A shipped core DLL must run on a PC with no MSYS2/MinGW installed: it may import Windows system DLLs only. Prints the imports and
# fails when one is a toolchain runtime (libgcc, libstdc++, libwinpthread, libc++, libunwind ...) or anything else named lib*.dll.
# usage: check-core-imports.sh <core.dll>    (Linux .so files: prints the needed libraries, fails on none of them)
set -euo pipefail
F="$1"
OBJDUMP=objdump; command -v "$OBJDUMP" >/dev/null 2>&1 || OBJDUMP=llvm-objdump
case "$F" in
  *.dll)
    imports="$("$OBJDUMP" -p "$F" | grep -i 'DLL Name:' | sed 's/.*DLL Name: *//' | tr -d '\r' | sort -u)"
    echo "$F imports:"; echo "$imports" | sed 's/^/  /'
    if echo "$imports" | grep -iE '^(lib|msys|cyg)'; then echo "FAIL: $F depends on a toolchain runtime DLL that is not on a player's PC" >&2; exit 1; fi ;;
  *.so)
    echo "$F needs:"; "$OBJDUMP" -p "$F" | grep NEEDED | sed 's/^ */  /' ;;
esac
