#!/bin/bash
# Source patches applied to the out-of-tree copy of ProSystem (Atari 7800) before building (usage: $0 <build-dir>).
# The core's save state left out two pieces of timing state the next frame depends on:
#   * `prosystem_cycles`: the CPU cycles that spilled over the end of the last scanline (the frame loop does
#     `prosystem_cycles %= 456` and carries the remainder), and
#   * the RIOT timer (counter value, interval, elapsed flag, clocks, "timing" flag).
# After a load the next frame therefore started a few cycles off and ended on a different instruction, so a replayed
# frame differed from the one that was played. Both are now stored in 64 extra bytes at the end of the state
# (the state size grows by 64; the layout before that is untouched, so old save states of the previous size still load:
# libretro.c accepts both sizes and the extra block is only read from the new size).
set -euo pipefail
B="$1"
python3 - "$B/core/ProSystem.c" "$B/core/Riot.c" "$B/core/Riot.h" "$B/core/libretro.c" <<'PY'
import sys
psys, riot, riot_h, lib = sys.argv[1:5]

# --- Riot: plain-bytes accessors for its private timer state
r = open(riot).read()
r += '''
/* Parlor: timer state for remote play (little-endian, 16 bytes). */
void riot_SaveExtra(uint8_t* b)
{
   b[0] = riot_timing; b[1] = riot_elapsed; b[2] = riot_intervals; b[3] = riot_dra; b[4] = riot_drb;
   b[5] = (uint8_t)riot_timer; b[6] = (uint8_t)(riot_timer >> 8);
   b[7] = (uint8_t)riot_clocks; b[8] = (uint8_t)(riot_clocks >> 8);
   b[9] = (uint8_t)riot_currentTime; b[10] = (uint8_t)(riot_currentTime >> 8);
   b[11] = (uint8_t)(riot_currentTime >> 16); b[12] = (uint8_t)(riot_currentTime >> 24);
}

void riot_LoadExtra(const uint8_t* b)
{
   riot_timing = b[0] != 0; riot_elapsed = b[1] != 0; riot_intervals = b[2]; riot_dra = b[3]; riot_drb = b[4];
   riot_timer = (uint16_t)(b[5] | (b[6] << 8));
   riot_clocks = (uint16_t)(b[7] | (b[8] << 8));
   riot_currentTime = (int)((uint32_t)b[9] | ((uint32_t)b[10] << 8) | ((uint32_t)b[11] << 16) | ((uint32_t)b[12] << 24));
}
'''
open(riot, "w").write(r)

h = open(riot_h).read()
anchor = "extern void riot_Reset(void);"
assert anchor in h
h = h.replace(anchor, anchor + "\nextern void riot_SaveExtra(uint8_t* b);\nextern void riot_LoadExtra(const uint8_t* b);", 1)
open(riot_h, "w").write(h)

# --- libretro.c: state sizes grow by 64 bytes
l = open(lib).read()
assert "#define SAVE_STATE_SIZE                49221" in l and "#define FAST_SAVE_STATE_SIZE           83968" in l
l = l.replace("#define SAVE_STATE_SIZE                49221", "#define SAVE_STATE_SIZE                (49221 + 64)")
l = l.replace("#define FAST_SAVE_STATE_SIZE           83968", "#define FAST_SAVE_STATE_SIZE           (83968 + 64)")
old_unser = """   fast_savestates = get_fast_savestates();
   if ((fast_savestates && size != FAST_SAVE_STATE_SIZE) || (!fast_savestates && size != SAVE_STATE_SIZE))
      return false;

   return prosystem_Load((const char*)data, fast_savestates);"""
assert old_unser in l
new_unser = """   fast_savestates = get_fast_savestates();
   if (fast_savestates ? (size != FAST_SAVE_STATE_SIZE && size != FAST_SAVE_STATE_SIZE - 64) : (size != SAVE_STATE_SIZE && size != SAVE_STATE_SIZE - 64))
      return false;

   prosystem_state_has_extra = (size == (fast_savestates ? FAST_SAVE_STATE_SIZE : SAVE_STATE_SIZE));
   return prosystem_Load((const char*)data, fast_savestates);"""
l = l.replace(old_unser, new_unser, 1)
open(lib, "w").write(l)

# --- ProSystem.h: the flag libretro.c sets before a load
ph = open(psys.replace("ProSystem.c", "ProSystem.h")).read()
anchor = "extern bool prosystem_Load(const char *buffer, bool fast_saves);"
assert anchor in ph
ph = ph.replace(anchor, anchor + "\nextern bool prosystem_state_has_extra;", 1)
open(psys.replace("ProSystem.c", "ProSystem.h"), "w").write(ph)

# --- ProSystem.c: wrap Save/Load
p = open(psys).read()
assert "bool prosystem_Save(char *buffer, bool fast_saves)\n{" in p and "bool prosystem_Load(const char *buffer, bool fast_saves)\n{" in p
p = p.replace("bool prosystem_Save(char *buffer, bool fast_saves)\n{", "static bool prosystem_SaveBase(char *buffer, bool fast_saves)\n{", 1)
p = p.replace("bool prosystem_Load(const char *buffer, bool fast_saves)\n{", "static bool prosystem_LoadBase(const char *buffer, bool fast_saves)\n{", 1)
p += '''
/* Parlor: the timing state the base format forgot (see scripts/patches/prosystem.sh). It sits after the old
 * state size: 49221 bytes (normal) or 83968 bytes (fast saves). */
#define PARLOR_EXTRA_AT(fast) ((fast) ? 83968u : 49221u)
bool prosystem_state_has_extra = true;

bool prosystem_Save(char *buffer, bool fast_saves)
{
   uint8_t* x;
   if(!prosystem_SaveBase(buffer, fast_saves))
      return false;
   x = (uint8_t*)buffer + PARLOR_EXTRA_AT(fast_saves);
   memset(x, 0, 64);
   x[0] = 1;
   x[1] = (uint8_t)prosystem_cycles; x[2] = (uint8_t)(prosystem_cycles >> 8);
   x[3] = (uint8_t)(prosystem_cycles >> 16); x[4] = (uint8_t)(prosystem_cycles >> 24);
   riot_SaveExtra(x + 8);
   return true;
}

bool prosystem_Load(const char *buffer, bool fast_saves)
{
   const uint8_t* x;
   if(!prosystem_LoadBase(buffer, fast_saves))
      return false;
   x = (const uint8_t*)buffer + PARLOR_EXTRA_AT(fast_saves);
   if(prosystem_state_has_extra && x[0] == 1)
   {
      prosystem_cycles = (uint32_t)x[1] | ((uint32_t)x[2] << 8) | ((uint32_t)x[3] << 16) | ((uint32_t)x[4] << 24);
      riot_LoadExtra(x + 8);
   }
   return true;
}
'''
open(psys, "w").write(p)
PY
grep -q "riot_LoadExtra" "$B/core/ProSystem.c"
