#!/bin/bash
# Source patch applied to the out-of-tree copy of the Atari800 core before building (usage: $0 <build-dir>).
# Atari800 runs a shell command when a program closes the emulated printer (P:) and the built-in monitor can run shell
# commands and open pipes. iOS and tvOS do not allow system() at all, and no emulated program should be able to start
# host processes on any platform, so all three call sites are compiled to failures.
set -euo pipefail
B="$1"
python3 - "$B/atari800/src/devices.c" "$B/atari800/src/monitor.c" <<'PY'
import sys
dev, mon = sys.argv[1:3]
d = open(dev).read()
a = "if ((retval = system(command)) == -1)"
assert a in d
open(dev, "w").write(d.replace(a, "if ((retval = -1) == -1) /* Parlor: no host commands */", 1))
m = open(mon).read()
a1, a2 = 'f = popen(filename, "w");', "if (system(s + 1) == -1) {"
assert a1 in m and a2 in m
m = m.replace(a1, "f = NULL; /* Parlor: no host pipes */", 1).replace(a2, "if (1) { /* Parlor: no host commands */", 1)
open(mon, "w").write(m)
PY
