#!/bin/bash
# Manual check of Parlor's RTMP publisher against a throw-away local ingest (no external service, no account).
#   scripts/capture-rtmp-test.sh [seconds]
# In Parlor: Go live -> Custom -> rtmp://127.0.0.1:1935/live , any stream key. The output is saved to build/rtmp-capture.flv.
set -euo pipefail
command -v ffmpeg >/dev/null || { echo "ffmpeg not installed (brew install ffmpeg)"; exit 1; }
mkdir -p "$(dirname "$0")/../build"
OUT="$(cd "$(dirname "$0")/.." && pwd)/build/rtmp-capture.flv"
ffmpeg -hide_banner -y -listen 1 -i rtmp://127.0.0.1:1935/live/test -t "${1:-15}" -c copy "$OUT"
ffprobe -hide_banner "$OUT"
