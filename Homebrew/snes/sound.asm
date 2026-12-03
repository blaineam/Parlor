; SPDX-License-Identifier: AGPL-3.0-or-later
; Sound program for the Nebula Orbs SNES test cartridge (SPC700), original to the Parlor project.
; Loaded into SPC RAM at $0200 by the CPU through the IPL boot protocol.
; Port 0 is a trigger counter; ports 1/2 carry the 14-bit pitch (hi/lo). Each change of
; port 0 key-ons voice 0 (a looping 16-sample square-wave BRR block with a decay envelope).
.memorymap
defaultslot 0
slotsize $0200
slot 0 $0200
.endme
.rombankmap
bankstotal 1
banksize $0200
banks 1
.endro
.emptyfill $00

.macro DSPW
  mov $f2,#\1
  mov $f3,#\2
.endm

.bank 0 slot 0
.org 0
Start:
  mov x,#$ef
  mov sp,x
  DSPW $6c,$20        ; FLG: unmute, no echo writes
  DSPW $0c,$7f
  DSPW $1c,$7f
  DSPW $2c,$00
  DSPW $3c,$00
  DSPW $4d,$00
  DSPW $2d,$00
  DSPW $3d,$00
  DSPW $5c,$00
  DSPW $5d,$03        ; sample directory at $0300
  DSPW $00,$60        ; voice 0 volume
  DSPW $01,$60
  DSPW $04,$00        ; source number 0
  DSPW $05,$ff        ; ADSR on, attack 15, decay 7
  DSPW $06,$4e        ; sustain level 2/8, release-rate 14
  mov a,$f4
  mov $00,a
Loop:
  mov a,$f4
  cmp a,$00
  beq Loop
  mov $00,a
  mov a,$f5
  mov $f2,#$03
  mov $f3,a
  mov a,$f6
  mov $f2,#$02
  mov $f3,a
  DSPW $5c,$00
  DSPW $4c,$01
  bra Loop

.org $100             ; sample directory at $0300
  .dw $0310, $0310
.org $110             ; BRR block: range 10, filter 0, loop+end; 8 high then 8 low samples
  .db $a3, $77, $77, $77, $77, $88, $88, $88, $88
