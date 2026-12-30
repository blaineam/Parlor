#!/bin/sh
# The Mac direct download and CI build against packaging/macos/TetherKit, a copy of Tether's swift/TetherKit. The App Store build
# uses the Tether checkout itself, so a fix made there reaches the download only when this copy is refreshed.
#   scripts/sync-tetherkit.sh [Tether checkout]           refresh the copy (then commit it)
#   scripts/sync-tetherkit.sh --check [Tether checkout]   exit 1 if the copy is out of date
# Without a path it uses the sibling Tether checkout, else a fresh clone of github.com/blaineam/Tether.
set -eu
CHECK=""; [ "${1:-}" = "--check" ] && { CHECK=1; shift; }
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="${1:-$ROOT/../Tether}"
if [ ! -d "$SRC/swift/TetherKit/Sources/TetherKit" ]; then
  [ $# -eq 0 ] || { echo "no TetherKit at $SRC" >&2; exit 2; }
  TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
  git clone -q --depth 1 https://github.com/blaineam/Tether "$TMP/Tether"; SRC="$TMP/Tether"
fi
FROM="$SRC/swift/TetherKit"; TO="$ROOT/packaging/macos/TetherKit"
PING=Tests/TetherKitTests/WebSocketPingTests.swift
if [ -n "$CHECK" ]; then
  if diff -r "$FROM/Sources/TetherKit" "$TO/Sources/TetherKit" && diff "$FROM/$PING" "$TO/$PING"; then
    echo "TetherKit copy matches Tether $(git -C "$SRC" rev-parse --short HEAD 2>/dev/null || echo '?')"
  else
    echo "packaging/macos/TetherKit is out of date: run scripts/sync-tetherkit.sh and commit the result" >&2; exit 1
  fi
else
  rm -rf "$TO/Sources/TetherKit"; mkdir -p "$TO/Sources" "$TO/Tests/TetherKitTests"
  cp -R "$FROM/Sources/TetherKit" "$TO/Sources/TetherKit"; cp "$FROM/$PING" "$TO/$PING"
  echo "synced $FROM -> $TO"
fi
