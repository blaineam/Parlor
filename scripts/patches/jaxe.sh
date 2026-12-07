#!/bin/bash
# Source patch applied to the out-of-tree copy of jaxe (CHIP-8) before building (usage: $0 <build-dir>).
# The RND instruction used libc rand() seeded from the wall clock, and that state is not in the save state, so a
# restored state (rewind, remote play, replay) played out differently from the original run. RND now uses a small
# xorshift generator stored in the CHIP8 struct (which the core already serialises), seeded with a constant at init.
set -euo pipefail
B="$1"
python3 - "$B/include/chip8.h" "$B/src/chip8.c" <<'PY'
import sys
h, c = sys.argv[1:3]
s = open(h).read()
a = "    bool quirks[NUM_QUIRKS];"
assert a in s
open(h, "w").write(s.replace(a, a + "\n    uint32_t rng_state; /* Parlor: deterministic RND, part of the save state */", 1))
t = open(c).read()
a = "    srand(time(NULL));"
b = "(rand() % 0x100) & kk"
assert a in t and b in t
t = t.replace(a, "    chip8->rng_state = 0x2545F491u;", 1)
t = t.replace(b, "(chip8->rng_state ^= chip8->rng_state << 13, chip8->rng_state ^= chip8->rng_state >> 17, chip8->rng_state ^= chip8->rng_state << 5, (chip8->rng_state >> 8) & 0xFF) & kk", 1)
open(c, "w").write(t)
PY
