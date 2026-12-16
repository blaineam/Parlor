; SPDX-License-Identifier: AGPL-3.0-or-later
; Sound program for the Aurora Veil SNES game (SPC700), original to the Parlor project.
; Loaded into SPC RAM at $0200 by the CPU through the IPL boot protocol (2 KB).
;
; Voices: 0 melody (sine), 1 bass (sine), 2 arpeggio (triangle) play an 8-bar looping song from songdata.inc;
; voice 4 plays sound effects as a pitch slide, voice 6 is the noise generator for crash effects.
; CPU -> SPC ports: F4 = command counter (a change means a new command), F5 = effect id, F6 = song tempo
; (timer ticks of 10 ms per step). Effect table entries: pitch(2), pitch delta per tick(2), ticks, flags, volume, pad.
; Flags: 1 noise burst, 2 music off, 4 music on (restart).
.memorymap
defaultslot 0
slotsize $0800
slot 0 $0200
.endme
.rombankmap
bankstotal 1
banksize $0800
banks 1
.endro
.emptyfill $00

.define LASTCMD $00
.define TICKS $01
.define STEP $02
.define SFXDUR $03
.define PREG $04
.define KONM $06
.define MUSON $07
.define TEMPO $08
.define KOFFP $09
.define SFXFLG $0a
.define SFXVOL $0b
.define SFXP $10
.define SFXD $12

.macro DSPW
  mov $f2,#\1
  mov $f3,#\2
.endm

.bank 0 slot 0
.org 0
Start:
  mov x,#$ef
  mov sp,x
  mov a,#$00
  mov x,#$1f
_clr:
  mov $00+x,a
  dec x
  bpl _clr
  DSPW $6c,$3a        ; FLG: unmute, echo writes off, noise clock $1a
  DSPW $0c,$7f        ; main volume
  DSPW $1c,$7f
  DSPW $2c,$00        ; echo volume off
  DSPW $3c,$00
  DSPW $4d,$00
  DSPW $2d,$00
  DSPW $3d,$40        ; voice 6 is the noise voice
  DSPW $5c,$00
  DSPW $4c,$00
  DSPW $5d,$08        ; sample directory at $0800
  DSPW $00,$30        ; voice 0 melody: sine, soft attack
  DSPW $01,$30
  DSPW $04,$01
  DSPW $05,$de
  DSPW $06,$ca
  DSPW $10,$3c        ; voice 1 bass
  DSPW $11,$3c
  DSPW $14,$01
  DSPW $15,$de
  DSPW $16,$ca
  DSPW $20,$1c        ; voice 2 arpeggio: triangle pluck
  DSPW $21,$1c
  DSPW $24,$02
  DSPW $25,$ff
  DSPW $26,$32
  DSPW $44,$00        ; voice 4 effects: square, sustained until key off
  DSPW $45,$ff
  DSPW $46,$e0
  DSPW $64,$00        ; voice 6 noise burst
  DSPW $65,$ff
  DSPW $66,$14
  mov TEMPO,#24
  mov MUSON,#1
  mov TICKS,#$fe
  mov a,$f4
  mov LASTCMD,a
  mov $fa,#80         ; timer 0: 8 kHz / 80 = 100 Hz
  mov $f1,#$01
Main:
  call !CheckCmd
  mov a,$fd
  beq Main
  call !OnTick
  bra Main

CheckCmd:
  mov a,$f4
  cmp a,LASTCMD
  bne _new
  ret
_new:
  mov LASTCMD,a
  mov a,$f6
  beq _nt
  mov TEMPO,a
_nt:
  mov a,$f5
  bne _have
  ret
_have:
  asl a
  asl a
  asl a
  mov x,a
  mov a,!SfxTab+x
  mov SFXP,a
  inc x
  mov a,!SfxTab+x
  mov SFXP+1,a
  inc x
  mov a,!SfxTab+x
  mov SFXD,a
  inc x
  mov a,!SfxTab+x
  mov SFXD+1,a
  inc x
  mov a,!SfxTab+x
  mov SFXDUR,a
  inc x
  mov a,!SfxTab+x
  mov SFXFLG,a
  inc x
  mov a,!SfxTab+x
  mov SFXVOL,a
  DSPW $5c,$00
  mov KOFFP,#0
  mov $f2,#$40
  mov $f3,SFXVOL
  mov $f2,#$41
  mov $f3,SFXVOL
  mov $f2,#$42
  mov $f3,SFXP
  mov $f2,#$43
  mov $f3,SFXP+1
  mov KONM,#$10
  mov a,SFXFLG
  and a,#1
  beq _nn
  DSPW $60,$30
  DSPW $61,$30
  or KONM,#$40
_nn:
  mov a,SFXFLG
  and a,#2
  beq _nm
  mov MUSON,#0        ; music off: release its voices
  DSPW $5c,$07
  mov KOFFP,#1
_nm:
  mov a,SFXFLG
  and a,#4
  beq _kon
  mov MUSON,#1        ; music on: restart the song
  mov TICKS,#$fe
  mov STEP,#0
_kon:
  mov $f2,#$4c
  mov $f3,KONM
  mov x,#20
_dl:
  dec x
  bne _dl
  ret

OnTick:
  mov a,KOFFP
  beq _nk
  DSPW $5c,$00
  mov KOFFP,#0
_nk:
  mov a,MUSON
  beq _sfx
  mov a,TICKS
  inc a
  mov TICKS,a
  cmp a,TEMPO
  bcc _sfx
  mov TICKS,#0
  call !MusicStep
_sfx:
  mov a,SFXDUR
  beq _done
  dec SFXDUR
  movw ya,SFXP
  addw ya,SFXD
  movw SFXP,ya
  mov $f2,#$42
  mov $f3,SFXP
  mov $f2,#$43
  mov $f3,SFXP+1
  mov a,SFXDUR
  bne _done
  DSPW $5c,$50        ; effect over: key off voices 4 and 6
  mov KOFFP,#1
_done:
  ret

MusicStep:
  mov KONM,#0
  mov x,STEP
  mov a,!SongMel+x
  beq _mb
  mov y,a
  mov PREG,#$02
  call !SetPitch
  or KONM,#$01
_mb:
  mov a,!SongBass+x
  beq _ma
  mov y,a
  mov PREG,#$12
  call !SetPitch
  or KONM,#$02
_ma:
  mov a,!SongArp+x
  beq _mk
  mov y,a
  mov PREG,#$22
  call !SetPitch
  or KONM,#$04
_mk:
  mov a,KONM
  beq _adv
  mov $f2,#$4c
  mov $f3,a
  mov x,#20
_dl2:
  dec x
  bne _dl2
_adv:
  mov a,STEP
  inc a
  and a,#$3f
  mov STEP,a
  ret

SetPitch:               ; Y = note id, PREG = pitch low register of the voice
  mov a,!PitchLo+y
  mov $f2,PREG
  mov $f3,a
  mov a,PREG
  inc a
  mov $f2,a
  mov a,!PitchHi+y
  mov $f3,a
  ret

.include "songdata.inc"

.org $600               ; = $0800: sample directory (4 bytes per entry: start, loop)
  .dw $0810, $0810, $0822, $0822, $0834, $0834
.org $610
.include "sampdata.inc"
