#!/bin/bash
# Source patch applied to the out-of-tree copy of the Uzebox core (libretro-uzem) before building (usage: $0 <build-dir>).
# The core's save state holds registers, I/O, RAM, the program counter and a few scanline fields, but leaves out timer 1's
# private counters, the interrupt-delay latches, the cycle bookkeeping, the SPI/SD transfer state, the latched joypad
# words and the EEPROM. A restored state therefore resumed a few cycles off and replayed differently from the original
# run (rewind, remote play and replay checks all diverged). Those fields are now appended to the state (the layout before
# them is unchanged, so an old state of the previous size still loads, without the extra block).
set -euo pipefail
B="$1"
python3 - "$B/avr8.h" "$B/uzem_libretro.cpp" <<'PY'
import sys, re
h, c = sys.argv[1:3]
s = open(h).read()
assert "private:" in s
open(h, "w").write(s.replace("private:", "public:"))
t = open(c).read()
anchor = "static cpu_state_buf_t cpu_state_buf;"
assert anchor in t
extra = r'''
/* Parlor: the CPU, timer and SPI state the base format forgot (see scripts/patches/uzem.sh). */
struct parlor_extra {
	unsigned cycleCounter, elapsedCycles, prevCyclesCounter, elapsedCyclesSleep, lastCyclesSleep;
	unsigned prevPortB, prevWDR, watchdogTimer, cycle_ctr_ins, T16_latch, TCNT1, timer1_next, timer1_base;
	unsigned itd_TIFR1, dly_out, dly_TCCR1B, dly_TCNT1L, dly_TCNT1H;
	int scanline_count;
	uint32_t latched_buttons[2], polled_buttons[2];
	uint8_t spiByte, spiTransfer, spiState, spiCommand, spiCommandDelay;
	uint16_t spiClock, spiCycleWait;
	uint32_t spiArg, spiByteCount;
	uint8_t spiResponseBuffer[12];
	int spiResponsePtr, spiResponseEnd;   /* offsets into spiResponseBuffer, -1 when null */
	uint8_t pixel_raw;
	uint8_t scanline_buf[2048];
	uint8_t eeprom[eepromSize];
};
static void parlor_extra_save(struct parlor_extra *x)
{
	memset(x, 0, sizeof(*x));
#define PE(f) x->f = uzebox.f
	PE(cycleCounter); PE(elapsedCycles); PE(prevCyclesCounter); PE(elapsedCyclesSleep); PE(lastCyclesSleep);
	PE(prevPortB); PE(prevWDR); PE(watchdogTimer); PE(cycle_ctr_ins); PE(T16_latch); PE(TCNT1); PE(timer1_next); PE(timer1_base);
	PE(itd_TIFR1); PE(dly_out); PE(dly_TCCR1B); PE(dly_TCNT1L); PE(dly_TCNT1H); PE(scanline_count);
	PE(spiByte); PE(spiTransfer); PE(spiState); PE(spiCommand); PE(spiCommandDelay); PE(spiClock); PE(spiCycleWait);
	PE(spiArg); PE(spiByteCount); PE(pixel_raw);
#undef PE
	x->latched_buttons[0] = uzebox.latched_buttons[0]; x->latched_buttons[1] = uzebox.latched_buttons[1];
	x->polled_buttons[0] = uzebox.idrv->buttons[0]; x->polled_buttons[1] = uzebox.idrv->buttons[1];
	memcpy(x->spiResponseBuffer, uzebox.spiResponseBuffer, sizeof(x->spiResponseBuffer));
	x->spiResponsePtr = uzebox.spiResponsePtr ? (int)(uzebox.spiResponsePtr - uzebox.spiResponseBuffer) : -1;
	x->spiResponseEnd = uzebox.spiResponseEnd ? (int)(uzebox.spiResponseEnd - uzebox.spiResponseBuffer) : -1;
	memcpy(x->scanline_buf, uzebox.scanline_buf, sizeof(x->scanline_buf));
	memcpy(x->eeprom, uzebox.eeprom, sizeof(x->eeprom));
}
static void parlor_extra_load(const struct parlor_extra *x)
{
#define PE(f) uzebox.f = x->f
	PE(cycleCounter); PE(elapsedCycles); PE(prevCyclesCounter); PE(elapsedCyclesSleep); PE(lastCyclesSleep);
	PE(prevPortB); PE(prevWDR); PE(watchdogTimer); PE(cycle_ctr_ins); PE(T16_latch); PE(TCNT1); PE(timer1_next); PE(timer1_base);
	PE(itd_TIFR1); PE(dly_out); PE(dly_TCCR1B); PE(dly_TCNT1L); PE(dly_TCNT1H); PE(scanline_count);
	PE(spiByte); PE(spiTransfer); PE(spiState); PE(spiCommand); PE(spiCommandDelay); PE(spiClock); PE(spiCycleWait);
	PE(spiArg); PE(spiByteCount); PE(pixel_raw);
#undef PE
	uzebox.latched_buttons[0] = x->latched_buttons[0]; uzebox.latched_buttons[1] = x->latched_buttons[1];
	uzebox.idrv->buttons[0] = x->polled_buttons[0]; uzebox.idrv->buttons[1] = x->polled_buttons[1];
	memcpy(uzebox.spiResponseBuffer, x->spiResponseBuffer, sizeof(x->spiResponseBuffer));
	uzebox.spiResponsePtr = x->spiResponsePtr >= 0 ? uzebox.spiResponseBuffer + x->spiResponsePtr : NULL;
	uzebox.spiResponseEnd = x->spiResponseEnd >= 0 ? uzebox.spiResponseBuffer + x->spiResponseEnd : NULL;
	memcpy(uzebox.scanline_buf, x->scanline_buf, sizeof(x->scanline_buf));
	memcpy(uzebox.eeprom, x->eeprom, sizeof(x->eeprom));
}
'''
t = t.replace(anchor, anchor + extra, 1)
# size
old = "return sizeof(cpu_state_buf) + sizeof(uzebox.r) + sizeof(uzebox.io) + sizeof(uzebox.sram);"
assert old in t
t = t.replace(old, "return sizeof(cpu_state_buf) + sizeof(uzebox.r) + sizeof(uzebox.io) + sizeof(uzebox.sram) + sizeof(struct parlor_extra);", 1)
# serialize
old = "\tint len = sizeof(cpu_state_buf) + sizeof(uzebox.r) + sizeof(uzebox.io) + sizeof(uzebox.sram);\n\tif (size >= len) {"
assert old in t
t = t.replace(old, "\tint len = sizeof(cpu_state_buf) + sizeof(uzebox.r) + sizeof(uzebox.io) + sizeof(uzebox.sram) + sizeof(struct parlor_extra);\n\tif (size >= len) {", 1)
old = "\t\tmemcpy(buf, &uzebox.sram[0], sizeof(uzebox.sram));\n\n\t\treturn true;"
assert old in t
t = t.replace(old, "\t\tmemcpy(buf, &uzebox.sram[0], sizeof(uzebox.sram));\n\t\tbuf += sizeof(uzebox.sram);\n\t\tparlor_extra_save((struct parlor_extra *)buf);\n\n\t\treturn true;", 1)
# unserialize
old = "\t\tmemcpy(&uzebox.sram[0], buf, sizeof(uzebox.sram));\n\n\t\tuzebox.pc"
assert old in t
t = t.replace(old, "\t\tmemcpy(&uzebox.sram[0], buf, sizeof(uzebox.sram));\n\t\tbuf += sizeof(uzebox.sram);\n\t\tif (size >= len + sizeof(struct parlor_extra))\n\t\t\tparlor_extra_load((const struct parlor_extra *)buf);\n\n\t\tuzebox.pc", 1)
open(c, "w").write(t)
PY
