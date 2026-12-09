#!/bin/sh
# Rebuilds burrowpop.swf (Burrow Pop, an original Parlor Flash game) with Python 3 only; no Adobe tool is involved.
set -e
cd "$(dirname "$0")"
python3 burrowpop.py
