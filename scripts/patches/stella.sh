#!/bin/bash
# Source patches applied to the out-of-tree copy of Stella before building (usage: $0 <build-dir>).
# Remote play (rollback) needs load(save()) to give back exactly what was saved, and two saves of the same
# emulation moment to be identical.
#   * Audio::save() wrote the audio samples produced since the PREVIOUS save and then cleared them (inside a const
#     method), so every save() differed from the one before it and the state size depended on how often it was saved.
#     The samples are output only: the state now stores an empty list (the loader already copes with size 0).
#   * JitterEmulation::load() called setSensitivity() after reading the saved counters, and setSensitivity() zeroes
#     them (last-frame scanlines/vsync cycles, unstable count, jitter), so load(save()) lost them. They are restored
#     after the call.
#   * TIA::load() re-applied the "developer settings" AFTER reading the saved delay flags, overwriting them.
#     The settings are now applied first and the saved values win.
#   * Console::Console() seeded the emulator's random generator from the wall-clock tick counter. The generator
#     picks the power-on RAM/TIA contents, so every start (and every peer) began in a different state. With the host
#     option `stella_parlor_netplay` = "enabled" (read at load time through GET_VARIABLE; not in the option table) the
#     seed is a constant. Solo play keeps the clock seed.
set -euo pipefail
B="$1"
python3 - "$B/src/emucore/tia/TIA.cxx" "$B/src/emucore/tia/Audio.cxx" "$B/src/emucore/tia/frame-manager/JitterEmulation.cxx" <<'PY'
import sys
tia, audio, jitter = sys.argv[1], sys.argv[2], sys.argv[3]

s = open(tia).read()
tail = "    // Re-apply dev settings\n    applyDeveloperSettings();\n"
assert tail in s
s = s.replace(tail, "", 1)
head = "bool TIA::load(Serializer& in)\n{\n  try\n  {\n"
assert head in s
s = s.replace(head, head + "    // Parlor: apply the settings BEFORE the saved values are read, so the saved values win\n    applyDeveloperSettings();\n\n", 1)
open(tia, "w").write(s)

a = open(audio).read()
old = "    out.putLong(static_cast<uInt64>(mySamples.size()));\n    out.putByteArray(mySamples.data(), mySamples.size());\n"
assert old in a
a = a.replace(old, "    out.putLong(0);  // Parlor: samples are output only; saving them made every save differ\n", 1)
open(audio, "w").write(a)

# fixed power-on seed for remote play
console = tia.replace("tia/TIA.cxx", "Console.cxx")
c = open(console).read()
old = "  myOSystem.random().initSeed(static_cast<uInt32>(TimerManager::getTicks()));"
assert old in c
c = c.replace(old, "  myOSystem.random().initSeed(parlor_stella_fixed_seed ? 0x50415243u : static_cast<uInt32>(TimerManager::getTicks()));", 1)
anchor = "bool Console::save(Serializer& out) const"
assert anchor in c
c = c.replace(anchor, anchor, 1)
first_fn = c.index("Console::Console(")
c = c[:first_fn] + "extern bool parlor_stella_fixed_seed;  // set by the libretro wrapper (scripts/patches/stella.sh)\n\n" + c[first_fn:]
open(console, "w").write(c)

lib = tia.replace("emucore/tia/TIA.cxx", "os/libretro/libretro.cxx")
l = open(lib).read()
anchor = "static retro_environment_t environ_cb;"
assert anchor in l
l = l.replace(anchor, anchor + "\nbool parlor_stella_fixed_seed = false;", 1)
old = "bool retro_load_game(const struct retro_game_info *info)\n{\n  enum retro_pixel_format fmt = RETRO_PIXEL_FORMAT_XRGB8888;\n"
assert old in l
l = l.replace(old, old + "  {\n    struct retro_variable pv = { \"stella_parlor_netplay\", nullptr };\n    parlor_stella_fixed_seed = environ_cb(RETRO_ENVIRONMENT_GET_VARIABLE, &pv) && pv.value && !strcmp(pv.value, \"enabled\");\n  }\n", 1)
open(lib, "w").write(l)

j = open(jitter).read()
old = "  setSensitivity(mySensitivity);\n\n  return true;"
assert old in j
new = ("  // Parlor: setSensitivity() zeroes the counters just loaded; put them back\n"
       "  const Int32 lfs = myLastFrameScanlines, lfv = myLastFrameVsyncCycles, uc = myUnstableCount, jt = myJitter;\n"
       "  setSensitivity(mySensitivity);\n"
       "  myLastFrameScanlines = lfs; myLastFrameVsyncCycles = lfv; myUnstableCount = uc; myJitter = jt;\n\n  return true;")
j = j.replace(old, new, 1)
open(jitter, "w").write(j)
PY
grep -q "Parlor: apply the settings BEFORE" "$B/src/emucore/tia/TIA.cxx"
grep -q "Parlor: samples are output only" "$B/src/emucore/tia/Audio.cxx"
grep -q "Parlor: setSensitivity" "$B/src/emucore/tia/frame-manager/JitterEmulation.cxx"
grep -q "parlor_stella_fixed_seed" "$B/src/os/libretro/libretro.cxx"
grep -q "parlor_stella_fixed_seed" "$B/src/emucore/Console.cxx"
# StellaLIBRETRO::getVideoBuffer() caches the TIA surface pointer forever, but the console (and its TIASurface) is rebuilt when
# the host changes an option or the game is reset, leaving the cache pointing at freed memory: a use-after-free that valgrind
# shows on Linux (a crash there; macOS and Windows get away with it). Look the pointer up on every call.
python3 - "$B/src/os/libretro/StellaLIBRETRO.cxx" <<'PY'
import sys
p=sys.argv[1]; s=open(p).read()
a="  if (!render_surface)\n  {\n    const FBSurface& surface ="
assert a in s
s=s.replace(a,"  // Parlor: never trust a cached pointer, the surface is recreated with the console.\n  {\n    const FBSurface& surface =",1)
open(p,'w').write(s)
PY
