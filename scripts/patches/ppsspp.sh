#!/bin/bash
# Source patches applied to the out-of-tree copy of PPSSPP before building (usage: $0 <build-dir>).
set -euo pipefail
B="$1"
# BSD sed (macOS) wants -i '', GNU sed (Linux, MSYS2) wants -i alone.
sedi() { if sed --version >/dev/null 2>&1; then sed -i "$@"; else sed -i "" "$@"; fi; }
# cpu_features' hwcaps.c needs Linux getauxval (<sys/auxv.h> or dlopen of libc.so); Apple has neither.
sedi 's/\$(filter win32,\$(PLATFORM_EXT))/$(filter win32 darwin,$(PLATFORM_EXT))/' "$B/libretro/Makefile.common"
# "ios-arm64" / "tvos-arm64" also contain "arm64" and were swallowed by the generic Linux aarch64 branch: match that word exactly.
sedi 's/findstring arm64,\$(platform)/filter arm64,$(platform)/' "$B/libretro/Makefile"
# The iOS/tvOS blocks carry 32-bit ARM leftovers that do not apply to arm64.
sedi 's/-dynamiclib -marm/-dynamiclib/; /CPUFLAGS += -DARMv5_ONLY -DARM/d' "$B/libretro/Makefile"
# system() is unavailable on iOS/tvOS (and a store app must not shell out): the "open ini file" helper just fails.
sedi 's/int retval = system(iniFile.c_str());/int retval = -1; \/\/ no system() on iOS\/tvOS/' "$B/Common/File/FileUtil.cpp"
# Lua's os.execute: no shell on iOS/tvOS.
sedi 's/#define l_system(cmd)	system(cmd)/#define l_system(cmd)	(-1)/' "$B/ext/lua/loslib.c"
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
sedi 's/coreParam.bUseVertexDecoderJit = System_GetPropertyBool(SYSPROP_CAN_JIT);/coreParam.bUseVertexDecoderJit = false;/' "$B/libretro/libretro.cpp"
# Booting is asynchronous (retro_run finishes it), but `gpu` already exists while the loader thread is still inside
# mipsr4k.Reset(). retro_serialize*/retro_unserialize used `!gpu` as "not ready", so a frontend that serializes or restores
# right after load (autosave / resume probes) fell through, and their trailing EmuThreadStart() launched the emulation
# thread over a half-booted CPU: MIPSState::RunLoopUntil read a null `jit` (crash on device, where boot is slower).
# Not ready now means "still booting" as well, and the emulation thread never starts before the boot finishes.
python3 - "$B/libretro/libretro.cpp" <<'PY'
import sys
p=sys.argv[1]; s=open(p).read()
assert s.count("if (!gpu) // The HW renderer isn't ready on first pass.")==2
s=s.replace("if (!gpu) // The HW renderer isn't ready on first pass.","if (!gpu || g_pendingBoot) // The HW renderer isn't ready on first pass, nor is the CPU while the boot is running.")
a="   // The HW renderer isn't ready on first pass.\n   // So we save the data until we are ready to use it.\n   if (!gpu) {"
assert a in s
s=s.replace(a,a.replace("if (!gpu) {","if (!gpu || g_pendingBoot) {"))
b="   void EmuThreadStart() {\n"
assert b in s
s=s.replace(b,b+"      if (g_pendingBoot)\n         return; // the boot thread is still building the CPU\n")
open(p,'w').write(s)
PY
# Belt and braces: a missing JIT object (IR interpreter or native) must never be dereferenced; fall back to the plain interpreter.
python3 - "$B/Core/MIPS/MIPS.cpp" <<'PY'
import sys
p=sys.argv[1]; s=open(p).read()
a="\t\tProcessPendingInvalidates();\n\t\tjit->RunLoopUntil(globalTicks);\n\t\tbreak;"
assert a in s
s=s.replace(a,"\t\tProcessPendingInvalidates();\n\t\tif (!jit)\n\t\t\treturn MIPSInterpret_RunUntil(this, globalTicks);  // Parlor: never dereference a missing jit\n\t\tjit->RunLoopUntil(globalTicks);\n\t\tbreak;")
open(p,'w').write(s)
PY
# MinGW clang on Windows arm64 has no MSVC _ReadStatusReg / ARM64_FPCR: use the inline-asm path there.
python3 - "$B/Core/MIPS/MIPS.cpp" <<'PY'
import sys
p=sys.argv[1]; s=open(p).read()
for t in ("return _ReadStatusReg", "_WriteStatusReg"):
    s=s.replace("#if PPSSPP_PLATFORM(WINDOWS)\n\t"+t, "#if PPSSPP_PLATFORM(WINDOWS) && defined(_MSC_VER)\n\t"+t)
open(p,'w').write(s)
PY
