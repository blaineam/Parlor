#!/bin/bash
# Source patches applied to the out-of-tree copy of PPSSPP before building (usage: $0 <build-dir>).
set -euo pipefail
B="$1"
# cpu_features' hwcaps.c needs Linux getauxval (<sys/auxv.h> or dlopen of libc.so); Apple has neither.
sed -i '' 's/\$(filter win32,\$(PLATFORM_EXT))/$(filter win32 darwin,$(PLATFORM_EXT))/' "$B/libretro/Makefile.common"
# "ios-arm64" / "tvos-arm64" also contain "arm64" and were swallowed by the generic Linux aarch64 branch: match that word exactly.
sed -i '' 's/findstring arm64,\$(platform)/filter arm64,$(platform)/' "$B/libretro/Makefile"
# The iOS/tvOS blocks carry 32-bit ARM leftovers that do not apply to arm64.
sed -i '' 's/-dynamiclib -marm/-dynamiclib/; /CPUFLAGS += -DARMv5_ONLY -DARM/d' "$B/libretro/Makefile"
# system() is unavailable on iOS/tvOS (and a store app must not shell out): the "open ini file" helper just fails.
sed -i '' 's/int retval = system(iniFile.c_str());/int retval = -1; \/\/ no system() on iOS\/tvOS/' "$B/Common/File/FileUtil.cpp"
# Lua's os.execute: no shell on iOS/tvOS.
sed -i '' 's/#define l_system(cmd)	system(cmd)/#define l_system(cmd)	(-1)/' "$B/ext/lua/loslib.c"
