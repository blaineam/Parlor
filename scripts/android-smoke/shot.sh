#!/bin/bash
# usage: shot.sh <out.png>  screencap that survives multi-display AVDs (foldable profiles print "[Warning] Multiple displays" before the PNG)
adb exec-out screencap -p | python3 -I -c "
import sys
d=sys.stdin.buffer.read(); i=d.find(b'\x89PNG')
open(sys.argv[1],'wb').write(d[i:] if i>=0 else d)" "$1"
