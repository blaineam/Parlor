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
# No code generation, ever (hardened runtime / App Review 2.5.2 / no MAP_JIT): upstream only asks the host on iOS and says
# "yes" on macOS and tvOS, which left the vertex-decoder JIT running. Answer false on every platform; this also keeps the CPU on the IR interpreter.
python3 - "$B/libretro/libretro.cpp" <<'PY'
import sys,re
p=sys.argv[1]; s=open(p).read()
a=s.index("case SYSPROP_CAN_JIT:"); b=s.index("case SYSPROP_ENOUGH_RAM_FOR_FULL_ISO:")
s=s[:a]+"case SYSPROP_CAN_JIT:\n      return false; // Parlor: never generate code\n   "+s[b:]
open(p,'w').write(s)
PY
grep -q "Parlor: never generate code" "$B/libretro/libretro.cpp"
# Belt and braces: the vertex decoder JIT config default is off too.
sed -i '' 's/coreParam.bUseVertexDecoderJit = System_GetPropertyBool(SYSPROP_CAN_JIT);/coreParam.bUseVertexDecoderJit = false;/' "$B/libretro/libretro.cpp"
