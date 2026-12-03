#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Generates Showcase/roms/n64/rdpfill.z64: a tiny original N64 test ROM, written as raw MIPS machine code.

The program (no libraries, no RSP): points the VI at a 320x240 16-bit framebuffer in RDRAM, writes an RDP display
list (fill mode, scissor, red filled rectangle, sync) into RDRAM, kicks the RDP through DPC_START/DPC_END and
spins. A working video plugin shows a red rectangle (60,40)-(250,200) on black. It exercises the CPU core, the
RDP path and the host's GL bridge, with no copyrighted content. Usage: gen_rdpfill.py <out.z64>
"""
import struct
import sys

CODE_AT = 0x40  # the PIF boot stub copies the first 4 KiB of the ROM to DMEM and jumps to 0xA4000040
code = []


def lui(rt, imm): return 0x3C000000 | rt << 16 | (imm & 0xFFFF)
def ori(rt, rs, imm): return 0x34000000 | rs << 21 | rt << 16 | (imm & 0xFFFF)
def sw(rt, off, rs): return 0xAC000000 | rs << 21 | rt << 16 | (off & 0xFFFF)


def li(reg, val):
    code.append(lui(reg, val >> 16))
    code.append(ori(reg, reg, val & 0xFFFF))


def store(addr, val):
    li(8, addr)   # t0
    li(9, val)    # t1
    code.append(sw(9, 0, 8))


FB = 0x00200000       # framebuffer (physical)
DL = 0x00100000       # display list (physical)
KSEG1 = 0xA0000000
dl = [
    0xEF300000, 0x00000000,           # Set_Other_Modes: fill cycle
    0xFF10013F, FB,                   # Set_Color_Image: RGBA 16-bit, width 320
    0xED000000, 0x005003C0,           # Set_Scissor 0,0 .. 320,240
    0xF7000000, 0xF801F801,           # Set_Fill_Color: red (RGBA5551) twice
    0xF63E8320, 0x000F00A0,           # Fill_Rectangle (250,200)-(60,40) in 10.2 fixed point
    0xE9000000, 0x00000000,           # Sync_Full
]
for i, w in enumerate(dl):
    store(KSEG1 + DL + i * 4, w)
vi = [0x00000002, FB, 320, 2, 0, 0x03E52239, 0x0000020D, 0x00000C15, 0x0C150C15, 0x006C02EC, 0x002501FF, 0x000E0204, 0x00000200, 0x00000400]
for i, w in enumerate(vi):
    store(0xA4400000 + i * 4, w)
store(0xA4100000, DL)                    # DPC_START
store(0xA4100004, DL + len(dl) * 4)      # DPC_END: starts the RDP
code.append(0x1000FFFF)                  # b .
code.append(0)                           # nop

rom = bytearray(0x100000)
struct.pack_into(">IIII", rom, 0, 0x80371240, 0x0000000F, 0x80000400, 0x00001444)
rom[0x20:0x34] = b"PARLOR RDP FILL TEST "[:20]
rom[0x3B:0x3F] = b"NPRE"
rom[0x3E] = 0x45
for i, w in enumerate(code):
    struct.pack_into(">I", rom, CODE_AT + i * 4, w)
assert CODE_AT + len(code) * 4 < 0x1000
open(sys.argv[1], "wb").write(rom)
print(f"{sys.argv[1]}: {len(code)} instructions")
