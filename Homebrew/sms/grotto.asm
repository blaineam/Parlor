; SPDX-License-Identifier: AGPL-3.0-or-later
; Gem Grotto: an original falling-gem puzzle for the Sega Master System (Parlor project).
;
; Three-gem columns fall into a cave shaft 6 wide and 11 tall. Line up three or more matching gems
; (across, down or diagonally) to shatter them; gems above fall and can chain. Every 15 gems the cave
; speeds up. The shaft filling to the top ends the game. One or two players side by side; in two-player
; play, chains and big clears send junk rows to the other shaft, and the first to top out loses.
;
; Controls (pad 1, and pad 2 in two-player play):
;   Left / Right  slide the column      Down  fall fast       Up  drop to the floor
;   Button 1  cycle gems down           Button 2  cycle gems up         Pause  pause
;   Title: Up/Down choose 1 or 2 players, either button starts.
;   Game over: button 1 plays again, button 2 returns to the title.
;
; All art, music and code are original. Deterministic: all RAM cleared at boot, one fixed-seed 16-bit LFSR
; advanced only by input timing and game logic (no clocks, no uninitialised reads).
; Assembles with WLA-DX (wla-z80).

.memorymap
defaultslot 0
slotsize $8000
slot 0 $0000
.endme
.rombankmap
bankstotal 1
banksize $8000
banks 1
.endro
.emptyfill $00
.smsheader
  productcode 80, 79, 1
  version 0
  regioncode 4
  reservedspace 0, 0
.endsms

.include "data/layout.inc"

; ---- global RAM ----
.define G_STATE  $C000   ; 0 title, 1 playing, 2 game over
.define G_MODE   $C001   ; players, 1 or 2
.define G_FRAME  $C002
.define G_RNGL   $C003   ; global LFSR (2 bytes): title entropy, junk rows
.define G_NMI    $C005
.define G_PAUSE  $C006
.define G_SEL    $C007
.define G_STMR   $C008
.define G_WIN    $C009   ; 0 none (1P), 1 or 2 winner, 3 draw
.define G_HI0    $C00A
.define G_HI1    $C00B
.define G_HI2    $C00C
.define G_CAP    $C00D
.define G_CAPOVR $C00E
.define G_I      $C00F
.define G_FB     $C010   ; 2 bytes
.define G_IN1    $C012
.define G_IN2    $C013
.define G_NEW1   $C014
.define G_NEW2   $C015
.define G_IN     $C016
.define G_NEW    $C017
.define G_D      $C018
.define G_NEWBEST $C019
.define G_PHASE  $C01A
.define G_SEED   $C01B   ; 2 bytes
.define G_CAPN   $C01D
.define M_POS    $C020
.define M_TMR    $C021
.define M_AGEM   $C022
.define M_AGEB   $C023
.define M_MUTE   $C024
.define S_T      $C028
.define S_P      $C029   ; 2 bytes
.define S_D      $C02B   ; 2 bytes
.define N_T      $C02D

.define P1   $C100
.define P2   $C200
.define MBUF $C300       ; match scratch, 112 bytes
.define MBUFH $C3

; ---- player struct offsets (struct + field + shadow = $100 bytes) ----
.define sPH     0
.define sTMR    1
.define sCOL    2
.define sROW    3
.define sG0     4
.define sG1     5
.define sG2     6
.define sN0     7
.define sN1     8
.define sN2     9
.define sFT     10
.define sLVL    11
.define sCLR    12
.define sCHN    13
.define sDAS    15
.define sSC0    16
.define sSC1    17
.define sSC2    18
.define sJUNK   19
.define sRNGL   20
.define sRNGH   21
.define sBASE   22       ; 9 bytes copied from a layout table: BASE SCX SCY LVX LVY NXC NXR JNX JNY
.define sSCX    23
.define sSCY    24
.define sLVX    25
.define sLVY    26
.define sNXC    27
.define sNXR    28
.define sJNX    29
.define sJNY    30
.define sDIRTY  31
.define sATK    32
.define sID     33
.define sF      $38      ; field: 8 columns x 14 rows (cols 6,7 and rows 11-13 hold $FF walls)
.define sS      $A8      ; what the screen shows, 8 x 11
.define sSDELTA $70      ; sS - sF

.define PHASE_DEAD  0
.define PHASE_SPAWN 1
.define PHASE_FALL  2
.define PHASE_FLASH 3
.define PHASE_GRAV  4

.define SFX_MOVE 0
.define SFX_ROT  1
.define SFX_LOCK 2
.define SFX_CLR1 3
.define SFX_LVL  6
.define SFX_START 7
.define SFX_OVER 8
.define SFX_JUNK 9
.define SFX_SEL  10

.define FLASH_FRAMES 28
.define GRAV_DELAY   8

.macro VDPREG
  ld a,\2
  out ($BF),a
  ld a,$80 | \1
  out ($BF),a
.endm

.macro PLAYSFX
  ld a,\1
  call Sfx
.endm

.macro PRINT
  ld hl,\1
  ld de,$3800+(\3*32+\2)*2
  call PrintStr
.endm

.bank 0 slot 0
.org $0000
  di
  im 1
  ld sp,$DFF0
  jp Start

.org $0038
  reti

.org $0066                    ; Pause button
  push af
  ld a,1
  ld (G_NMI),a
  pop af
  retn

.org $0100
Start:
  ld hl,$C000                 ; clear all work RAM
  ld de,$C001
  ld bc,$1FFF
  ld (hl),0
  ldir

  ld hl,VdpRegs               ; video registers
  ld b,11
  ld c,$80
@regs:
  ld a,(hl)
  out ($BF),a
  ld a,c
  out ($BF),a
  inc hl
  inc c
  djnz @regs

  ld hl,$0000                 ; clear VRAM
  call SetWrite
  ld bc,$4000
@clr:
  xor a
  out ($BE),a
  dec bc
  ld a,b
  or c
  jr nz,@clr

  ld hl,$0000                 ; tiles
  call SetWrite
  ld hl,Tiles
  ld bc,TilesEnd-Tiles
  call CopyVram
  ld hl,$3F00                 ; no sprites
  call SetWrite
  ld a,$D0
  out ($BE),a

  xor a                       ; palette
  out ($BF),a
  ld a,$C0
  out ($BF),a
  ld hl,Palette
  ld bc,32
  call CopyVram

  ld a,$9F                    ; silence PSG
  out ($7F),a
  ld a,$BF
  out ($7F),a
  ld a,$DF
  out ($7F),a
  ld a,$FF
  out ($7F),a

  ld hl,$ACE1                 ; fixed seed
  ld (G_RNGL),hl
  in a,($BF)                  ; clear stale frame flag
  call EnterTitle

MainLoop:
  call WaitVBlank
  ld hl,G_FRAME
  inc (hl)
  call ReadPads
  ld a,(G_STATE)
  or a
  jr nz,@n0
  call TitleFrame
  jr @common
@n0:
  cp 1
  jr nz,@n1
  call PlayFrame
  jr @common
@n1:
  call OverFrame
@common:
  call UpdateMusic
  call UpdateSfx
  jp MainLoop

WaitVBlank:
@w:
  in a,($BF)
  rlca
  jr nc,@w
  ret

SetWrite:                     ; HL = VRAM address
  ld a,l
  out ($BF),a
  ld a,h
  or $40
  out ($BF),a
  ret

CopyVram:                     ; HL = source, BC = count, address already set
  ld a,(hl)
  out ($BE),a
  inc hl
  dec bc
  ld a,b
  or c
  jr nz,CopyVram
  ret

DisplayOff:
  VDPREG 1,$80
  ret
DisplayOn:
  VDPREG 1,$C0
  ret

ClearNameTable:
  ld hl,$3800
  call SetWrite
  ld bc,1536
@c:
  xor a
  out ($BE),a
  dec bc
  ld a,b
  or c
  jr nz,@c
  ret

CalcAddr:                     ; D = column, E = row -> HL = name table address
  ld l,e
  ld h,0
  add hl,hl
  add hl,hl
  add hl,hl
  add hl,hl
  add hl,hl
  ld e,d
  ld d,0
  add hl,de
  add hl,hl
  ld de,$3800
  add hl,de
  ret

PrintStr:                     ; HL = zero-terminated ASCII, DE = name table address
  ex de,hl
  call SetWrite
  ex de,hl
@l:
  ld a,(hl)
  or a
  ret z
  sub 16
  out ($BE),a
  xor a
  out ($BE),a
  inc hl
  jr @l

PrintAt:                      ; HL = string, D = column, E = row
  push hl
  call CalcAddr
  ex de,hl
  pop hl
  jp PrintStr

PutChar:                      ; A = ASCII, D = column, E = row
  push af
  call CalcAddr
  call SetWrite
  pop af
  sub 16
  out ($BE),a
  xor a
  out ($BE),a
  ret

PutBCD:                       ; A = two BCD digits
  ld b,a
  rrca
  rrca
  rrca
  rrca
  and $0F
  add a,32
  out ($BE),a
  xor a
  out ($BE),a
  ld a,b
  and $0F
  add a,32
  out ($BE),a
  xor a
  out ($BE),a
  ret

DrawBlock:                    ; HL = address, A = first of four consecutive tiles (TL TR BL BR)
  push hl
  push af
  call SetWrite
  pop af
  ld b,a
  out ($BE),a
  xor a
  out ($BE),a
  ld a,b
  inc a
  out ($BE),a
  xor a
  out ($BE),a
  pop hl
  ld de,64
  add hl,de
  call SetWrite
  ld a,b
  add a,2
  out ($BE),a
  xor a
  out ($BE),a
  ld a,b
  add a,3
  out ($BE),a
  xor a
  out ($BE),a
  ret

DrawGemAt:                    ; HL = address, C = cell value (0 empty, 1-6 gems, 7 burst); clobbers all
  push hl
  call SetWrite
  ld a,c
  add a,a
  add a,a
  add a,c
  ld e,a
  ld d,0
  ld hl,CellTab
  add hl,de
  ld d,(hl)
  inc hl
  ld a,(hl)
  out ($BE),a
  ld a,d
  out ($BE),a
  inc hl
  ld a,(hl)
  out ($BE),a
  ld a,d
  out ($BE),a
  inc hl
  pop bc
  push hl
  ld hl,64
  add hl,bc
  call SetWrite
  pop hl
  ld a,(hl)
  out ($BE),a
  ld a,d
  out ($BE),a
  inc hl
  ld a,(hl)
  out ($BE),a
  ld a,d
  out ($BE),a
  ret

; ---- random ----
LfsrStep8:                    ; HL = state -> HL stepped 8 bits, A = mixed byte; clobbers B
  ld b,8
@l:
  srl h
  rr l
  jr nc,@n
  ld a,h
  xor $B4
  ld h,a
@n:
  djnz @l
  ld a,h
  xor l
  ret

PlayerRand:                   ; IX = player -> A = 1..6, from the player's own sequence
  push hl
  push bc
  ld l,(ix+sRNGL)
  ld h,(ix+sRNGH)
  call LfsrStep8
  ld (ix+sRNGL),l
  ld (ix+sRNGH),h
@m:
  cp 6
  jr c,@d
  sub 6
  jr @m
@d:
  inc a
  pop bc
  pop hl
  ret

RandGlobal:                   ; A = 1..6 from the global LFSR; preserves BC, DE, HL
  push hl
  push bc
  ld hl,(G_RNGL)
  call LfsrStep8
  ld (G_RNGL),hl
@m:
  cp 6
  jr c,@d
  sub 6
  jr @m
@d:
  inc a
  pop bc
  pop hl
  ret

; ---- pads ----
; bits: 0 up, 1 down, 2 left, 3 right, 4 button 1, 5 button 2 (set = pressed), same for both players
ReadPads:
  in a,($DC)
  cpl
  ld b,a
  in a,($DD)
  cpl
  ld c,a
  ld a,b
  and $3F
  ld d,a
  ld a,b
  rlca
  rlca
  and 3
  ld e,a
  ld a,c
  and $0F
  add a,a
  add a,a
  or e
  ld e,a
  ld a,(G_IN1)
  cpl
  and d
  ld (G_NEW1),a
  ld a,d
  ld (G_IN1),a
  ld a,(G_IN2)
  cpl
  and e
  ld (G_NEW2),a
  ld a,e
  ld (G_IN2),a
  ret

; ================= title =================
EnterTitle:
  call DisplayOff
  call ClearNameTable
  xor a
  ld (G_STATE),a
  ld (M_MUTE),a
  ld (G_PAUSE),a
  ld (G_PHASE),a
  ld hl,TitleTab
  ld b,9
@t:
  push bc
  ld d,(hl)
  inc hl
  ld e,(hl)
  inc hl
  ld a,(hl)
  inc hl
  push hl
  push af
  call CalcAddr
  pop af
  call DrawBlock
  pop hl
  pop bc
  djnz @t
  PRINT StrOrig,4,1
  PRINT StrOne,11,14
  PRINT StrTwo,11,16
  PRINT StrBest,12,19
  ld d,17
  ld e,19
  call CalcAddr
  call SetWrite
  ld a,(G_HI2)
  call PutBCD
  ld a,(G_HI1)
  call PutBCD
  ld a,(G_HI0)
  call PutBCD
  PRINT StrHelp1,3,21
  PRINT StrHelp2,4,22
  call DrawCursor
  call TitleGems
  call DisplayOn
  ret

DrawCursor:
  ld d,9
  ld e,14
  ld a,32
  call PutChar
  ld d,9
  ld e,16
  ld a,32
  call PutChar
  ld a,(G_SEL)
  add a,a
  add a,14
  ld e,a
  ld d,9
  ld a,62
  call PutChar
  ret

TitleGems:
  ld hl,$3800+(10*32+10)*2
  ld a,(G_PHASE)
  ld c,a
  ld b,6
@g:
  push bc
  push hl
  ld a,c
  inc a
  ld c,a
  call DrawGemAt
  pop hl
  ld de,4
  add hl,de
  pop bc
  inc c
  ld a,c
  cp 6
  jr c,@k
  ld c,0
@k:
  djnz @g
  ret

TitleFrame:
  ld hl,(G_RNGL)              ; entropy from when and how the player presses
  call LfsrStep8
  ld (G_RNGL),hl
  ld a,(G_NEW1)
  ld b,a
  ld a,(G_NEW2)
  or b
  ld b,a
  and 3
  jr z,@nosel
  ld a,(G_SEL)
  xor 1
  ld (G_SEL),a
  call DrawCursor
  PLAYSFX SFX_SEL
  jr @anim
@nosel:
  ld a,b
  and $30
  jr z,@anim
  ld a,(G_SEL)
  inc a
  ld (G_MODE),a
  jp EnterGame
@anim:
  ld a,(G_FRAME)
  and $1F
  ret nz
  ld a,(G_PHASE)
  inc a
  cp 6
  jr c,@ph
  xor a
@ph:
  ld (G_PHASE),a
  jp TitleGems

; ================= starting a game =================
EnterGame:
  call DisplayOff
  call ClearNameTable
  ld a,1
  ld (G_STATE),a
  xor a
  ld (G_PAUSE),a
  ld (M_MUTE),a
  ld (G_WIN),a
  ld (G_NEWBEST),a
  ld (G_NMI),a
  ld hl,(G_RNGL)
  call LfsrStep8
  ld (G_RNGL),hl
  ld (G_SEED),hl
  ld a,(G_MODE)
  cp 2
  jr z,@two
  ld ix,P1                    ; one player: centred shaft with side panels
  ld hl,Layout1P
  ld a,1
  call InitPlayer
  call DrawWalls
  PRINT StrScore,2,3
  PRINT StrLevel,2,7
  PRINT StrBest,2,11
  PRINT StrNext,24,3
  ld d,2
  ld e,12
  call CalcAddr
  call SetWrite
  ld a,(G_HI2)
  call PutBCD
  ld a,(G_HI1)
  call PutBCD
  ld a,(G_HI0)
  call PutBCD
  jr @go
@two:
  ld ix,P1
  ld hl,Layout2P1
  ld a,1
  call InitPlayer
  call DrawWalls
  ld ix,P2
  ld hl,Layout2P2
  ld a,2
  call InitPlayer
  call DrawWalls
  PRINT StrP1,1,0
  PRINT StrP2,19,0
  PRINT StrNext,14,3
  PRINT StrLv,15,12
  PRINT StrJunk,14,16
@go:
  ld a,255
  ld (G_CAPOVR),a
  call RenderAll
  call DisplayOn
  PLAYSFX SFX_START
  ret

DrawWalls:                    ; IX = player
  ld d,(ix+sBASE)
  dec d
  ld e,1
  call CalcAddr
  ld b,22
@w1:
  push bc
  push hl
  call SetWrite
  ld a,T_WALL
  out ($BE),a
  xor a
  out ($BE),a
  pop hl
  ld de,64
  add hl,de
  pop bc
  djnz @w1
  ld a,(ix+sBASE)
  add a,12
  ld d,a
  ld e,1
  call CalcAddr
  ld b,22
@w2:
  push bc
  push hl
  call SetWrite
  ld a,T_WALL
  out ($BE),a
  xor a
  out ($BE),a
  pop hl
  ld de,64
  add hl,de
  pop bc
  djnz @w2
  ld d,(ix+sBASE)
  dec d
  ld e,23
  call CalcAddr
  call SetWrite
  ld b,14
@w3:
  ld a,T_WALL
  out ($BE),a
  xor a
  out ($BE),a
  djnz @w3
  ret

InitPlayer:                   ; IX = player, A = id, HL = layout table (9 bytes)
  push hl
  push af
  push ix
  pop hl
  ld d,h
  ld e,l
  inc de
  ld bc,$FF
  ld (hl),0
  ldir
  push ix
  pop hl
  ld bc,sF-8
  add hl,bc
  ld b,8                      ; sentinel before the field
  ld a,$FF
@p:
  ld (hl),a
  inc hl
  djnz @p
  push hl                     ; field start
  ld de,88                    ; rows 11-13: floor
  add hl,de
  ld b,24
@f:
  ld (hl),a
  inc hl
  djnz @f
  pop hl
  ld de,6                     ; columns 6 and 7 of rows 0-10: walls
  add hl,de
  ld b,11
  ld de,7
@r:
  ld (hl),a
  inc hl
  ld (hl),a
  add hl,de
  djnz @r
  push ix                     ; shadow: show nothing yet
  pop hl
  ld bc,sS
  add hl,bc
  ld d,h
  ld e,l
  inc de
  ld (hl),$FE
  ld bc,87
  ldir
  pop af
  ld (ix+sID),a
  pop hl
  push ix
  pop de
  ex de,hl
  ld bc,sBASE
  add hl,bc
  ex de,hl
  ld bc,9
  ldir
  ld (ix+sPH),PHASE_SPAWN
  ld (ix+sLVL),1
  ld (ix+sDIRTY),$FF
  ld hl,(G_SEED)
  ld (ix+sRNGL),l
  ld (ix+sRNGH),h
  call NewNext
.ifdef DBGJUNK                 ; test build only: start with junk waiting
  ld (ix+sJUNK),3
.endif
  ret

NewNext:
  call PlayerRand
  ld (ix+sN0),a
  call PlayerRand
  ld (ix+sN1),a
  call PlayerRand
  ld (ix+sN2),a
  ret

; ================= rendering =================
RenderAll:
  ld a,(G_CAPOVR)
  or a
  jr nz,@o
  ld a,10
@o:
  ld (G_CAP),a
  xor a
  ld (G_CAPOVR),a
  ld ix,P1
  call RenderField
  call HudUpdate
  ld a,(G_MODE)
  cp 2
  ret nz
  ld ix,P2
  call RenderField
  jp HudUpdate

GetF:                         ; IX -> HL = field
  push ix
  pop hl
  ld de,sF
  add hl,de
  ret

RenderField:                  ; draws up to G_CAP changed cells of the shaft
  ld a,(G_CAP)
  ld (G_CAPN),a
  call GetF
  ld (G_FB),hl
  xor a
  ld (G_I),a
@loop:
  and 7
  cp 6
  jr nc,@next
  ld hl,(G_FB)
  ld a,(G_I)
  add a,l
  ld l,a
  ld a,(hl)
  bit 6,a
  jr z,@nf
  and $3F
  ld c,a
  ld a,(G_FRAME)
  and 4
  ld a,c
  jr nz,@nf
  ld a,7
@nf:
  ld c,a
  ld a,l
  add a,sSDELTA
  ld l,a
  ld a,(hl)
  cp c
  jr z,@next
  ld (hl),c
  call DrawCell
  ld hl,G_CAPN
  dec (hl)
  ret z
@next:
  ld a,(G_I)
  inc a
  ld (G_I),a
  cp 88
  jr c,@loop
  ret

DrawCell:                     ; G_I = cell index, C = value, IX = player
  ld a,(G_I)
  rrca
  rrca
  rrca
  and $1F
  ld l,0
  ld h,a
  srl h
  rr l
  ld de,$3840
  add hl,de
  ld a,(G_I)
  and 7
  add a,a
  add a,a
  ld e,a
  ld a,(ix+sBASE)
  add a,a
  add a,e
  ld e,a
  ld d,0
  add hl,de
  jp DrawGemAt

HudUpdate:
  ld a,(ix+sDIRTY)
  or a
  ret z
  ld (G_D),a
  ld (ix+sDIRTY),0
  and 1
  call nz,DrawScore
  ld a,(G_D)
  and 2
  call nz,DrawLevel
  ld a,(G_D)
  and 4
  call nz,DrawNext
  ld a,(G_D)
  and 8
  call nz,DrawJunk
  ret

DrawScore:
  ld d,(ix+sSCX)
  ld e,(ix+sSCY)
  call CalcAddr
  call SetWrite
  ld a,(ix+sSC2)
  call PutBCD
  ld a,(ix+sSC1)
  call PutBCD
  ld a,(ix+sSC0)
  jp PutBCD

DrawLevel:
  ld d,(ix+sLVX)
  ld e,(ix+sLVY)
  call CalcAddr
  call SetWrite
  ld a,(ix+sLVL)
  ld b,0
@t:
  cp 10
  jr c,@u
  sub 10
  inc b
  jr @t
@u:
  ld c,a
  ld a,b
  add a,32
  out ($BE),a
  xor a
  out ($BE),a
  ld a,c
  add a,32
  out ($BE),a
  xor a
  out ($BE),a
  ret

DrawNext:
  ld d,(ix+sNXC)
  ld e,(ix+sNXR)
  call CalcAddr
  push hl
  ld c,(ix+sN0)
  call DrawGemAt
  pop hl
  ld de,128
  add hl,de
  push hl
  ld c,(ix+sN1)
  call DrawGemAt
  pop hl
  ld de,128
  add hl,de
  ld c,(ix+sN2)
  jp DrawGemAt

DrawJunk:                     ; two-player only: "!n" under JUNK
  ld a,(G_MODE)
  cp 2
  ret nz
  ld d,(ix+sJNX)
  ld e,(ix+sJNY)
  call CalcAddr
  call SetWrite
  ld a,(ix+sJUNK)
  or a
  jr nz,@j
  xor a
  out ($BE),a
  out ($BE),a
  out ($BE),a
  out ($BE),a
  ret
@j:
  add a,32
  ld b,a
  ld a,33-16
  out ($BE),a
  xor a
  out ($BE),a
  ld a,b
  out ($BE),a
  xor a
  out ($BE),a
  ret

InvalidateShadow:             ; IX = player
  push ix
  pop hl
  ld bc,sS
  add hl,bc
  ld d,h
  ld e,l
  inc de
  ld (hl),$FE
  ld bc,87
  ldir
  ret

; ================= play =================
PlayFrame:
  ld a,(G_NMI)
  or a
  jr z,@np
  xor a
  ld (G_NMI),a
  ld a,(G_PAUSE)
  xor 1
  ld (G_PAUSE),a
  jr z,@resume
  ld ix,P1
  call ShowPaused
  ld a,(G_MODE)
  cp 2
  ret nz
  ld ix,P2
  jp ShowPaused
@resume:
  ld ix,P1
  call InvalidateShadow
  ld ix,P2
  call InvalidateShadow
  ld a,255
  ld (G_CAPOVR),a
@np:
  ld a,(G_PAUSE)
  or a
  ret nz
  call RenderAll
  ld a,(G_IN1)
  ld (G_IN),a
  ld a,(G_NEW1)
  ld (G_NEW),a
  ld ix,P1
  call PlayerStep
  ld a,(G_MODE)
  cp 2
  jr nz,@end
  ld a,(G_IN2)
  ld (G_IN),a
  ld a,(G_NEW2)
  ld (G_NEW),a
  ld ix,P2
  call PlayerStep
@end:
  jp CheckEnd

ShowPaused:
  ld hl,StrPaused
  ld d,(ix+sBASE)
  ld e,11
  jp PrintAt

PlayerStep:
  ld a,(ix+sPH)
  cp PHASE_FALL
  jp z,StepFall
  cp PHASE_SPAWN
  jp z,StepSpawn
  cp PHASE_FLASH
  jp z,StepFlash
  cp PHASE_GRAV
  jp z,StepGrav
  ret

PieceCellPtr:                 ; HL = field + ROW*8 + COL
  push ix
  pop hl
  ld a,(ix+sROW)
  add a,a
  add a,a
  add a,a
  add a,(ix+sCOL)
  add a,sF
  ld e,a
  ld d,0
  add hl,de
  ret

DrawPiece:
  call PieceCellPtr
  ld de,8
  ld a,(ix+sG0)
  ld (hl),a
  add hl,de
  ld a,(ix+sG1)
  ld (hl),a
  add hl,de
  ld a,(ix+sG2)
  ld (hl),a
  ret

ErasePiece:
  call PieceCellPtr
  ld de,8
  xor a
  ld (hl),a
  add hl,de
  ld (hl),a
  add hl,de
  ld (hl),a
  ret

BelowFree:                    ; Z = the cell under the column is empty
  call PieceCellPtr
  ld de,24
  add hl,de
  ld a,(hl)
  or a
  ret

Col3Free:                     ; HL = top cell of a column of three; Z = all empty
  ld de,8
  ld a,(hl)
  add hl,de
  or (hl)
  add hl,de
  or (hl)
  ret

TryMove:
  ld a,(G_IN)
  and $0C
  cp $0C
  ret z
  ld c,a
  call PieceCellPtr
  bit 2,c
  jr z,@right
  dec hl
  call Col3Free
  ret nz
  dec (ix+sCOL)
  PLAYSFX SFX_MOVE
  ret
@right:
  inc hl
  call Col3Free
  ret nz
  inc (ix+sCOL)
  PLAYSFX SFX_MOVE
  ret

ReloadFT:
  ld a,(ix+sLVL)
  dec a
  ld e,a
  ld d,0
  ld hl,SpeedTab
  add hl,de
  ld a,(hl)
  ld (ix+sFT),a
  ret

StepFall:
  call ErasePiece
  ld a,(G_NEW)
  bit 4,a
  jr z,@n1
  ld a,(ix+sG2)               ; button 1: bottom gem goes to the top
  ld b,(ix+sG1)
  ld c,(ix+sG0)
  ld (ix+sG0),a
  ld (ix+sG1),c
  ld (ix+sG2),b
  PLAYSFX SFX_ROT
@n1:
  ld a,(G_NEW)
  bit 5,a
  jr z,@n2
  ld a,(ix+sG1)               ; button 2: top gem goes to the bottom
  ld b,(ix+sG2)
  ld c,(ix+sG0)
  ld (ix+sG0),a
  ld (ix+sG1),b
  ld (ix+sG2),c
  PLAYSFX SFX_ROT
@n2:
  ld a,(G_IN)
  and $0C
  jr nz,@h
  ld (ix+sDAS),0
  jr @v
@h:
  ld a,(ix+sDAS)
  or a
  jr nz,@hc
  call TryMove
  ld (ix+sDAS),15
  jr @v
@hc:
  dec a
  ld (ix+sDAS),a
  jr nz,@v
  call TryMove
  ld (ix+sDAS),4
@v:
  ld a,(G_NEW)
  bit 0,a
  jr z,@soft
@hd:
  call BelowFree
  jr nz,@lock
  inc (ix+sROW)
  jr @hd
@soft:
  ld a,(G_IN)
  bit 1,a
  jr z,@g
  ld a,(ix+sFT)
  cp 3
  jr c,@g
  ld (ix+sFT),2
@g:
  dec (ix+sFT)
  jr nz,@done
  call ReloadFT
  call BelowFree
  jr nz,@lock
  inc (ix+sROW)
@done:
  jp DrawPiece
@lock:
  call DrawPiece
  PLAYSFX SFX_LOCK
  jp StartScan

StepSpawn:
  ld a,(ix+sJUNK)
  or a
  jr z,@spawn
  dec (ix+sJUNK)
  ld a,(ix+sDIRTY)
  or 8
  ld (ix+sDIRTY),a
  call InsertJunk
  jr c,@die
  ld (ix+sPH),PHASE_GRAV
  ld (ix+sTMR),6
  PLAYSFX SFX_JUNK
  ret
@spawn:
  call GetF
  inc hl
  inc hl
  call Col3Free
  jr nz,@die
  ld a,(ix+sN0)
  ld (ix+sG0),a
  ld a,(ix+sN1)
  ld (ix+sG1),a
  ld a,(ix+sN2)
  ld (ix+sG2),a
  call NewNext
  ld (ix+sCOL),2
  ld (ix+sROW),0
  ld (ix+sDAS),0
  ld a,(ix+sDIRTY)
  or 4
  ld (ix+sDIRTY),a
  call ReloadFT
  ld (ix+sPH),PHASE_FALL
  jp DrawPiece
@die:
  ld (ix+sPH),PHASE_DEAD
  ret

InsertJunk:                   ; carry set = top row was occupied (topped out)
  call GetF
  push hl
  ld b,6
  xor a
@c:
  or (hl)
  inc hl
  djnz @c
  pop hl
  or a
  jr z,@ok
  scf
  ret
@ok:
  push hl
  pop de
  ld bc,8
  add hl,bc
  ld bc,80
  ldir
  ex de,hl                    ; HL = row 10
  ld b,6
@j:
  push bc
  push hl
@r:
  call RandGlobal
  pop hl
  push hl
  ld c,a
  ld a,b
  cp 6
  jr z,@acc
  dec hl
  ld a,(hl)
  inc hl
  cp c
  jr z,@r
@acc:
  ld a,c
  pop hl
  pop bc
  ld (hl),a
  inc hl
  djnz @j
  or a
  ret

; scan for matches: 4 directions (right, down, down-right, down-left), marks cells with bit 6
CheckDir:                     ; HL = cell, C = value, B = step; carry = 3 in a line
  push hl
  ld e,b
  ld d,0
  add hl,de
  ld a,(hl)
  cp c
  jr nz,@no
  add hl,de
  ld a,(hl)
  cp c
  jr nz,@no
  pop hl
  scf
  ret
@no:
  pop hl
  or a
  ret

MarkDir:                      ; HL = cell (in field), B = step
  push hl
  ld a,l
  sub sF
  ld e,a
  ld d,MBUFH
  ld a,1
  ld (de),a
  ld a,e
  add a,b
  ld e,a
  ld a,1
  ld (de),a
  ld a,e
  add a,b
  ld e,a
  ld a,1
  ld (de),a
  pop hl
  ret

ScanMatches:                  ; IX = player; flags matched cells, A = how many
  ld hl,MBUF
  ld de,MBUF+1
  ld bc,111
  ld (hl),0
  ldir
  call GetF
  ld (G_FB),hl
  xor a
  ld (G_I),a
@si:
  and 7
  cp 6
  jr nc,@skip
  ld hl,(G_FB)
  ld a,(G_I)
  add a,l
  ld l,a
  ld a,(hl)
  or a
  jr z,@skip
  ld c,a
  ld b,1
  call CheckDir
  call c,MarkDir
  ld b,8
  call CheckDir
  call c,MarkDir
  ld b,9
  call CheckDir
  call c,MarkDir
  ld b,7
  call CheckDir
  call c,MarkDir
@skip:
  ld a,(G_I)
  inc a
  ld (G_I),a
  cp 88
  jr c,@si
  ld hl,(G_FB)
  ld de,MBUF
  ld b,88
  ld c,0
@ap:
  ld a,(de)
  or a
  jr z,@nx
  ld a,(hl)
  or $40
  ld (hl),a
  inc c
@nx:
  inc hl
  inc de
  djnz @ap
  ld a,c
  ret

ClearFlagged:                 ; A = gems removed
  call GetF
  ld b,88
  ld c,0
@c:
  bit 6,(hl)
  jr z,@n
  ld (hl),0
  inc c
@n:
  inc hl
  djnz @c
  ld a,c
  ret

GravityStep:                  ; each unsupported gem falls one cell; A = nonzero if any moved
  call GetF
  ld bc,79
  add hl,bc
  ld b,80
  ld c,0
@g:
  ld a,(hl)
  or a
  jr z,@gn
  ld d,a
  push hl
  ld a,8
  add a,l
  ld l,a
  ld a,(hl)
  or a
  jr nz,@gp
  ld (hl),d
  pop hl
  ld (hl),0
  ld c,1
  jr @gn
@gp:
  pop hl
@gn:
  dec hl
  djnz @g
  ld a,c
  ret

StartScan:
  call ScanMatches
  or a
  jr z,@none
  inc (ix+sCHN)
  ld (ix+sPH),PHASE_FLASH
  ld (ix+sTMR),FLASH_FRAMES
  ld a,(ix+sCHN)
  cp 3
  jr c,@s
  ld a,3
@s:
  add a,SFX_CLR1-1
  jp Sfx
@none:
  ld (ix+sCHN),0
  ld (ix+sPH),PHASE_SPAWN
  ret

StepFlash:
  dec (ix+sTMR)
  ret nz
  call ClearFlagged
  ld (ix+sATK),a
  ld b,a
  ld a,(ix+sCHN)
  cp 10
  jr c,@c1
  ld a,9
@c1:
  add a,a
  add a,a
  add a,a
  add a,a
  ld c,a
@pl:
  ld a,(ix+sSC0)
  add a,c
  daa
  ld (ix+sSC0),a
  ld a,(ix+sSC1)
  adc a,0
  daa
  ld (ix+sSC1),a
  ld a,(ix+sSC2)
  adc a,0
  daa
  ld (ix+sSC2),a
  djnz @pl
  ld a,(ix+sCLR)              ; every 15 gems the cave speeds up
  add a,(ix+sATK)
@lv:
  cp 15
  jr c,@lvd
  sub 15
  ld c,a
  ld a,(ix+sLVL)
  cp 15
  jr nc,@cap
  inc (ix+sLVL)
  PLAYSFX SFX_LVL
@cap:
  ld a,c
  jr @lv
@lvd:
  ld (ix+sCLR),a
  ld a,(G_MODE)               ; two players: chains and big clears send junk rows
  cp 2
  jr nz,@na
  ld a,(ix+sCHN)
  dec a
  ld c,a
  ld a,(ix+sATK)
  cp 5
  jr c,@a1
  inc c
@a1:
  ld a,c
  or a
  jr z,@na
  ld a,(ix+sJUNK)             ; first pay off junk waiting on our own side
  sub c
  jr c,@send
  ld (ix+sJUNK),a
  jr @nad
@send:
  neg
  ld c,a
  ld (ix+sJUNK),0
  ld iy,P2
  ld a,(ix+sID)
  cp 2
  jr nz,@o
  ld iy,P1
@o:
  ld a,(iy+sJUNK)
  add a,c
  cp 5
  jr c,@s2
  ld a,4
@s2:
  ld (iy+sJUNK),a
  ld a,(iy+sDIRTY)
  or 8
  ld (iy+sDIRTY),a
@nad:
  ld a,(ix+sDIRTY)
  or 8
  ld (ix+sDIRTY),a
@na:
  ld a,(ix+sDIRTY)
  or 3
  ld (ix+sDIRTY),a
  ld (ix+sPH),PHASE_GRAV
  ld (ix+sTMR),GRAV_DELAY
  ret

StepGrav:
  dec (ix+sTMR)
  ret nz
  ld (ix+sTMR),3
  call GravityStep
  or a
  ret nz
  jp StartScan

; ================= ending =================
CheckEnd:
  ld a,(G_MODE)
  cp 2
  jr z,@two
  ld a,(P1+sPH)
  or a
  ret nz
  xor a
  ld (G_WIN),a
  jp GameOver
@two:
  ld a,(P1+sPH)
  or a
  jr z,@p1dead
  ld a,(P2+sPH)
  or a
  ret nz
  ld a,1
  ld (G_WIN),a
  jp GameOver
@p1dead:
  ld a,(P2+sPH)
  or a
  jr z,@both
  ld a,2
  ld (G_WIN),a
  jp GameOver
@both:
  ld a,3
  ld (G_WIN),a
  jp GameOver

GameOver:
  ld a,255
  ld (G_CAPOVR),a
  call RenderAll              ; flush the last cells before the message goes on top
  ld a,2
  ld (G_STATE),a
  xor a
  ld (G_STMR),a
  ld a,(G_MODE)
  cp 1
  jr nz,@nobest
  ld a,(G_HI2)                ; keep the best score
  ld hl,P1+sSC2
  cp (hl)
  jr c,@new
  jr nz,@nobest
  ld a,(G_HI1)
  dec hl
  cp (hl)
  jr c,@new
  jr nz,@nobest
  ld a,(G_HI0)
  dec hl
  cp (hl)
  jr c,@new
  jr @nobest
@new:
  ld a,(P1+sSC0)
  ld (G_HI0),a
  ld a,(P1+sSC1)
  ld (G_HI1),a
  ld a,(P1+sSC2)
  ld (G_HI2),a
  ld a,1
  ld (G_NEWBEST),a
@nobest:
  ld a,1
  ld (M_MUTE),a
  PLAYSFX SFX_OVER
  ld ix,P1
  call OverBox
  ld a,(G_MODE)
  cp 2
  ret nz
  ld ix,P2
  jp OverBox

OverBox:                      ; IX = player
  ld a,(G_WIN)
  cp (ix+sID)
  ld hl,StrWinner
  jr z,@ok
  ld a,(G_WIN)
  cp 3
  ld hl,StrDraw
  jr z,@ok
  ld hl,StrOver
@ok:
  ld d,(ix+sBASE)
  ld e,9
  call PrintAt
  ld hl,StrAgain
  ld d,(ix+sBASE)
  ld e,12
  call PrintAt
  ld hl,StrToTitle
  ld d,(ix+sBASE)
  ld e,14
  call PrintAt
  ld a,(G_NEWBEST)
  or a
  ret z
  ld hl,StrNewBest
  ld d,(ix+sBASE)
  ld e,16
  jp PrintAt

OverFrame:
  ld a,(G_STMR)
  cp 255
  jr z,@t
  inc a
  ld (G_STMR),a
@t:
  cp 40
  ret c
  ld a,(G_NEW1)
  ld b,a
  ld a,(G_NEW2)
  or b
  bit 4,a
  jp nz,EnterGame
  bit 5,a
  jp nz,EnterTitle
  ret

; ================= sound =================
PsgTone:                      ; B = channel latch base ($80 $A0 $C0), DE = 10-bit period
  ld a,e
  and $0F
  or b
  out ($7F),a
  ld a,e
  rrca
  rrca
  rrca
  rrca
  and $0F
  ld c,a
  ld a,d
  rlca
  rlca
  rlca
  rlca
  and $30
  or c
  out ($7F),a
  ret

UpdateMusic:
  ld a,(M_MUTE)
  ld b,a
  ld a,(G_PAUSE)
  or b
  jr z,@on
  ld a,$9F
  out ($7F),a
  ld a,$BF
  out ($7F),a
  ret
@on:
  ld a,(M_AGEM)
  cp 15
  jr nc,@a1
  inc a
  ld (M_AGEM),a
@a1:
  ld a,(M_AGEB)
  cp 15
  jr nc,@a2
  inc a
  ld (M_AGEB),a
@a2:
  ld a,(M_TMR)
  or a
  jr z,@step
  dec a
  ld (M_TMR),a
  jr @vol
@step:
  ld a,7
  ld (M_TMR),a
  ld a,(M_POS)
  ld l,a
  ld h,0
  add hl,hl
  add hl,hl
  ld de,MusicData
  add hl,de
  ld e,(hl)
  inc hl
  ld d,(hl)
  inc hl
  ld a,e
  or d
  jr z,@nm
  push hl
  ld b,$80
  call PsgTone
  xor a
  ld (M_AGEM),a
  pop hl
@nm:
  ld e,(hl)
  inc hl
  ld d,(hl)
  ld a,e
  or d
  jr z,@nb
  ld b,$A0
  call PsgTone
  xor a
  ld (M_AGEB),a
@nb:
  ld a,(M_POS)
  inc a
  and 127
  ld (M_POS),a
@vol:
  ld a,(M_AGEM)
  add a,3
  cp 15
  jr c,@va
  ld a,15
@va:
  or $90
  out ($7F),a
  ld a,(M_AGEB)
  srl a
  add a,4
  or $B0
  out ($7F),a
  ret

Sfx:                          ; A = effect id
  push hl
  push de
  ld l,a
  ld h,0
  add hl,hl
  add hl,hl
  add hl,hl
  ld de,SfxTab
  add hl,de
  ld e,(hl)
  inc hl
  ld d,(hl)
  inc hl
  ld (S_P),de
  ld e,(hl)
  inc hl
  ld d,(hl)
  inc hl
  ld (S_D),de
  ld a,(hl)
  ld (S_T),a
  inc hl
  ld a,(hl)
  ld (N_T),a
  inc hl
  ld a,(hl)
  out ($7F),a
  pop de
  pop hl
  ret

UpdateSfx:
  ld a,(S_T)
  or a
  jr z,@toff
  dec a
  ld (S_T),a
  ld de,(S_P)
  ld b,$C0
  call PsgTone
  ld hl,(S_P)
  ld de,(S_D)
  add hl,de
  ld a,h
  and 3
  ld h,a
  ld (S_P),hl
  ld a,(S_T)
  cp 9
  jr c,@v
  ld a,9
@v:
  ld b,a
  ld a,10
  sub b
  or $D0
  out ($7F),a
  jr @noise
@toff:
  ld a,$DF
  out ($7F),a
@noise:
  ld a,(N_T)
  or a
  jr z,@noff
  dec a
  ld (N_T),a
  cp 6
  jr c,@nv
  ld a,6
@nv:
  ld b,a
  ld a,9
  sub b
  or $F0
  out ($7F),a
  ret
@noff:
  ld a,$FF
  out ($7F),a
  ret

; ================= data =================
VdpRegs:
  .db $04,$80,$FF,$FF,$FF,$7F,$FF,$00,$00,$00,$FF

SpeedTab:                     ; frames per row by level 1-15
  .db 36,32,28,25,22,19,16,14,12,10,8,7,6,5,4

SfxTab:                       ; period, period step per frame, frames, noise frames, noise control, pad
  .dw 180, 0
  .db 2, 0, $E5, 0
  .dw 140, 0
  .db 3, 0, $E5, 0
  .dw 640, -12
  .db 5, 4, $E6, 0
  .dw 330, -14
  .db 14, 0, $E5, 0
  .dw 250, -10
  .db 16, 0, $E5, 0
  .dw 190, -8
  .db 18, 0, $E5, 0
  .dw 400, -5
  .db 28, 0, $E5, 0
  .dw 360, -6
  .db 20, 0, $E5, 0
  .dw 150, 9
  .db 60, 30, $E7, 0
  .dw 800, -10
  .db 10, 10, $E4, 0
  .dw 240, 0
  .db 3, 0, $E5, 0

CellTab:                      ; attribute (palette), TL, TR, BL, BR per value 0-7
  .db 0, T_EMPTY, T_EMPTY+1, T_EMPTY+2, T_EMPTY+3
  .db 0, T_GEM+0, T_GEM+1, T_GEM+2, T_GEM+3
  .db 0, T_GEM+4, T_GEM+5, T_GEM+6, T_GEM+7
  .db 0, T_GEM+8, T_GEM+9, T_GEM+10, T_GEM+11
  .db 8, T_GEM+12, T_GEM+13, T_GEM+14, T_GEM+15
  .db 8, T_GEM+16, T_GEM+17, T_GEM+18, T_GEM+19
  .db 8, T_GEM+20, T_GEM+21, T_GEM+22, T_GEM+23
  .db 0, T_BURST, T_BURST+1, T_BURST+2, T_BURST+3

Layout1P:                     ; BASE SCX SCY LVX LVY NXC NXR JNX JNY
  .db 10, 2, 4, 3, 8, 25, 4, 0, 0
Layout2P1:
  .db 1, 4, 0, 14, 13, 14, 4, 14, 17
Layout2P2:
  .db 19, 22, 0, 16, 13, 16, 4, 16, 17

TitleTab:                     ; column, row, first tile of a 2x2 letter
  .db 13,3,T_BIG+0
  .db 15,3,T_BIG+4
  .db 17,3,T_BIG+8
  .db 10,6,T_BIG+0
  .db 12,6,T_BIG+12
  .db 14,6,T_BIG+16
  .db 16,6,T_BIG+20
  .db 18,6,T_BIG+20
  .db 20,6,T_BIG+16

StrOrig:    .db "ORIGINAL PARLOR HOMEBREW",0
StrOne:     .db "1 PLAYER",0
StrTwo:     .db "2 PLAYERS",0
StrBest:    .db "BEST",0
StrHelp1:   .db "LEFT RIGHT MOVE  DOWN FAST",0
StrHelp2:   .db "1 2 TURN GEMS  UP DROP",0
StrScore:   .db "SCORE",0
StrLevel:   .db "LEVEL",0
StrNext:    .db "NEXT",0
StrP1:      .db "P1",0
StrP2:      .db "P2",0
StrLv:      .db "LV",0
StrJunk:    .db "JUNK",0
StrPaused:  .db "   PAUSED   ",0
StrOver:    .db " GAME OVER  ",0
StrWinner:  .db "   WINNER   ",0
StrDraw:    .db "    DRAW    ",0
StrAgain:   .db "1 PLAY AGAIN",0
StrToTitle: .db "2  TITLE    ",0
StrNewBest: .db "  NEW BEST  ",0

MusicData:
  .incbin "data/music.bin"

Tiles:
  .incbin "data/tiles.bin"
TilesEnd:
Palette:
  .incbin "data/pal.bin"
