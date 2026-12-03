#!/bin/bash
# Source patches applied to the out-of-tree copy of PPSSPP before building (usage: $0 <build-dir>).
set -euo pipefail
B="$1"
# cpu_features' hwcaps.c needs Linux getauxval (<sys/auxv.h> or dlopen of libc.so); Apple has neither.
sed -i '' 's/\$(filter win32,\$(PLATFORM_EXT))/$(filter win32 darwin,$(PLATFORM_EXT))/' "$B/libretro/Makefile.common"
