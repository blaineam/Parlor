#!/bin/bash
# Source patches applied to the out-of-tree copy of mGBA before building (usage: $0 <build-dir>).
# Remote play (netplay) needs a core that replays a frame bit-identically from a saved state, so everything the
# libretro wrapper keeps outside the save state is made deterministic behind ONE host option, read through
# RETRO_ENVIRONMENT_GET_VARIABLE: `mgba_parlor_netplay` = "enabled". The key is not declared in the core's option
# table, so it never shows up in the settings UI: only the host's netplay start sets it. Solo play is unchanged.
#   * turbo buttons (X/Y/L2/R2): cycleturbo() flips a static toggle on every retro_run and it is not in the state
#   * wall clock: the GB (MBC3) and GBA (GPIO) real-time clocks read time(); netplay uses mGBA's own fake epoch,
#     which advances with emulated frames only, so both peers (and every replay) see the same time
set -euo pipefail
B="$1"
python3 - "$B/src/platform/libretro/libretro.c" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()

# 1. flag + helper, declared before cycleturbo()
a = s.index("int16_t cycleturbo(")
helper = '''/* Parlor: deterministic mode for remote play (see scripts/patches/mgba.sh). */
static bool parlorDeterministic = false;

static void parlorSyncDeterministic(void) {
	struct retro_variable var = { .key = "mgba_parlor_netplay", .value = 0 };
	bool want = environCallback(RETRO_ENVIRONMENT_GET_VARIABLE, &var) && var.value && strcmp(var.value, "enabled") == 0;
	if (want == parlorDeterministic || !core) {
		return;
	}
	parlorDeterministic = want;
	if (want) {
		core->rtc.override = RTC_FAKE_EPOCH;
		core->rtc.value = 1767225600000LL; /* 2026-01-01T00:00:00Z in ms; advances with emulated frames only */
	} else {
		core->rtc.override = RTC_NO_OVERRIDE;
	}
}

'''
s = s[:a] + helper + s[a:]

# 2. no turbo in deterministic mode
s = s.replace("int16_t cycleturbo(bool a, bool b, bool l, bool r) {\n\tint16_t buttons = 0;",
              "int16_t cycleturbo(bool a, bool b, bool l, bool r) {\n\tint16_t buttons = 0;\n\tif (parlorDeterministic) {\n\t\treturn 0;\n\t}", 1)

# 3. sync the option at the start of every frame
s = s.replace("\tinputPollCallback();\n\n\tbool updated = false;", "\tinputPollCallback();\n\tparlorSyncDeterministic();\n\n\tbool updated = false;", 1)
open(p, "w").write(s)
PY
grep -q "parlorSyncDeterministic();" "$B/src/platform/libretro/libretro.c"
grep -q "if (parlorDeterministic)" "$B/src/platform/libretro/libretro.c"
