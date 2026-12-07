; SPDX-License-Identifier: AGPL-3.0-or-later
; Dewdrop: an original Sega SG-1000 homebrew for the Parlor project.
; Slide the leaf basket with the D-pad and catch the falling dewdrops. Red sparks cost a life; a missed
; drop costs one too. Button 1 starts and restarts. TMS9918 Graphics I mode, sprites for the basket and
; the falling things, SN76489 beeps. Art and data come from gen_data.py (original). Assembles with WLA-DX.
; No interrupts are used: the frame is paced by polling the VDP frame flag. RAM is cleared at boot.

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

.define V_BX     $C000   ; basket x
.define V_SC     $C001   ; score, 16 bit
.define V_LV     $C003   ; lives
.define V_FR     $C004   ; frame counter
.define V_RNG    $C005   ; random seed
.define V_STATE  $C006   ; 0 title, 1 playing, 2 game over
.define V_BEEP   $C007   ; beep frames left
.define V_SPAWN  $C008   ; frames until the next thing falls
.define V_PREV   $C009   ; previous buttons
.define V_NOTE   $C00A   ; scale position
.define V_SPD    $C00B   ; fall speed this frame
.define V_OBJ    $C010   ; 4 things x 4 bytes: active, x, y, kind (0 drop, 1 spark)

.macro VREG
  ld a,\2
  out ($BF),a
  ld a,$80 | \1
  out ($BF),a
.endm

.bank 0 slot 0
.org $0000
  di
  im 1
  ld sp,$C3F0
  jp Start

.org $0038
  reti
.org $0066
  retn

.org $0100
Start:
  ld hl,$C000
  ld de,$C001
  ld bc,$03EF
  ld (hl),0
  ldir
  ld a,$A7
  ld (V_RNG),a
  ld a,120
  ld (V_BX),a
  VREG 0,$00
  VREG 1,$82            ; 16K, display off, 16x16 sprites
  VREG 2,$05            ; name table  $1400
  VREG 3,$80            ; colour table $2000
  VREG 4,$00            ; patterns    $0000
  VREG 5,$36            ; sprite attributes $1B00
  VREG 6,$07            ; sprite patterns $3800
  VREG 7,$04            ; backdrop dark blue
  ld hl,$0000           ; pattern table
  call SetWrite
  ld hl,Patterns
  ld bc,2048
  call Block
  ld hl,$2000           ; colour table
  call SetWrite
  ld hl,Colors
  ld bc,32
  call Block
  ld hl,$3800           ; sprite patterns
  call SetWrite
  ld hl,Sprites
  ld bc,96
  call Block
  call SilenceAll
  call ShowTitle
  VREG 1,$C2            ; display on

Main:
  call WaitFrame
  call DrawSprites
  call Beeper
  ld hl,V_FR
  inc (hl)
  call Rand
  in a,($DC)
  cpl
  and $3F
  ld c,a                ; c = pressed buttons
  ld a,(V_PREV)
  cpl
  and c
  ld b,a                ; b = newly pressed
  ld a,c
  ld (V_PREV),a
  ld a,(V_STATE)
  or a
  jr z,_title
  cp 2
  jr z,_over
  call Play
  jp Main
_title:
  ld a,b
  and $30
  jp z,Main
  call NewGame
  jp Main
_over:
  ld a,b
  and $30
  jp z,Main
  call NewGame
  jp Main

; ---------------------------------------------------------------- game

NewGame:
  ld a,1
  ld (V_STATE),a
  ld a,120
  ld (V_BX),a
  ld a,3
  ld (V_LV),a
  ld hl,0
  ld (V_SC),hl
  ld a,30
  ld (V_SPAWN),a
  xor a
  ld (V_NOTE),a
  ld hl,V_OBJ
  ld de,V_OBJ+1
  ld bc,15
  ld (hl),0
  ldir
  call DrawField
  call DrawHud
  ret

Play:
  ; basket movement, 3 pixels a frame
  ld a,(V_BX)
  bit 2,c
  jr z,_noleft
  sub 3
  jr nc,_l1
  xor a
_l1:
  cp 8
  jr nc,_noleft
  ld a,8
_noleft:
  bit 3,c
  jr z,_noright
  add a,3
  cp 232
  jr c,_noright
  ld a,232
_noright:
  ld (V_BX),a
  ; spawn
  ld a,(V_SPAWN)
  dec a
  ld (V_SPAWN),a
  jr nz,_nospawn
  call Spawn
_nospawn:
  ; fall speed grows with the score: 1 to 4 pixels a frame
  ld a,(V_SC)
  srl a
  srl a
  srl a
  cp 3
  jr c,_sp
  ld a,3
_sp:
  inc a
  ld (V_SPD),a
  ld ix,V_OBJ
  ld b,4
_obj:
  push bc
  ld a,(ix+0)
  or a
  jp z,_next
  ld a,(ix+2)
  ld hl,V_SPD
  add a,(hl)
  ld (ix+2),a
  cp 142                ; reaches the basket's rim
  jr c,_next
  cp 168
  jr nc,_ground
  ; within the basket's band: caught?
  ld a,(ix+1)
  ld hl,V_BX
  sub (hl)
  jr nc,_pos
  neg
_pos:
  cp 14
  jr nc,_next
  ld (ix+0),0
  ld a,(ix+3)
  or a
  jr nz,_hurt
  ld hl,(V_SC)
  inc hl
  ld (V_SC),hl
  call BeepCatch
  call DrawHud
  jr _next
_hurt:
  call Hurt
  jr _next
_ground:
  ld (ix+0),0
  ld a,(ix+3)
  or a
  jr nz,_next            ; a spark that hits the ground is harmless
  call Hurt
_next:
  ld bc,4
  add ix,bc
  pop bc
  djnz _obj
  ret

Hurt:
  ld a,(V_LV)
  dec a
  ld (V_LV),a
  call BeepHurt
  call DrawHud
  ld a,(V_LV)
  or a
  ret nz
  ld a,2
  ld (V_STATE),a
  call ShowOver
  ret

Spawn:
  ; find a free slot
  ld ix,V_OBJ
  ld b,4
  ld de,4
_find:
  ld a,(ix+0)
  or a
  jr z,_free
  add ix,de
  djnz _find
  jr _again
_free:
  ld (ix+0),1
  ld (ix+2),0
  call Rand
  ld c,a
  ld a,(V_FR)
  add a,c
  cp 224
  jr c,_x
  sub 224
_x:
  add a,8
  ld (ix+1),a
  call Rand
  and 3
  ld (ix+3),0
  jr nz,_again
  ld (ix+3),1           ; one in four is a spark
_again:
  ; next spawn sooner as the score grows
  ld a,(V_SC)
  srl a
  srl a
  cp 20
  jr c,_gap
  ld a,20
_gap:
  ld c,a
  ld a,52
  sub c
  ld c,a
  call Rand
  and 15
  add a,c
  ld (V_SPAWN),a
  ret

Rand:
  ld a,(V_RNG)
  srl a
  jr nc,_r
  xor $B8
_r:
  ld (V_RNG),a
  ret

; ---------------------------------------------------------------- video

WaitFrame:
  in a,($BF)
_w:
  in a,($BF)
  and $80
  jr z,_w
  ret

SetWrite:               ; HL = VRAM address
  ld a,l
  out ($BF),a
  ld a,h
  or $40
  out ($BF),a
  ret

Block:                  ; copy BC bytes from HL to VRAM
  ld a,(hl)
  out ($BE),a
  inc hl
  dec bc
  ld a,b
  or c
  jr nz,Block
  ret

DrawField:
  ld hl,$1400
  call SetWrite
  ld hl,Field
  ld bc,768
  jp Block

Text:                   ; HL = zero-terminated string, VRAM address already set
  ld a,(hl)
  or a
  ret z
  out ($BE),a
  inc hl
  jr Text

At:                     ; DE = row*32+col, sets the VRAM write address
  ld hl,$1400
  add hl,de
  jp SetWrite

DrawHud:
  ld de,1
  call At
  ld hl,sScore
  call Text
  ld hl,(V_SC)
  call Num5
  ld de,20
  call At
  ld hl,sLives
  call Text
  ld a,(V_LV)
  add a,$30
  out ($BE),a
  ret

Num5:
  ld de,10000
  call _digit
  ld de,1000
  call _digit
  ld de,100
  call _digit
  ld de,10
  call _digit
  ld a,l
  add a,$30
  out ($BE),a
  ret
_digit:
  ld a,$2F
_d1:
  inc a
  or a
  sbc hl,de
  jr nc,_d1
  add hl,de
  out ($BE),a
  ret

ShowTitle:
  call DrawField
  ld de,8*32+12
  call At
  ld hl,sTitle
  call Text
  ld de,11*32+7
  call At
  ld hl,sSlide
  call Text
  ld de,13*32+7
  call At
  ld hl,sSpark
  call Text
  ld de,17*32+9
  call At
  ld hl,sPress
  call Text
  ret

ShowOver:
  ld de,9*32+11
  call At
  ld hl,sOver
  call Text
  ld de,12*32+8
  call At
  ld hl,sAgain
  call Text
  ret

DrawSprites:
  ld hl,$1B00
  call SetWrite
  ld a,151              ; basket
  out ($BE),a
  ld a,(V_BX)
  out ($BE),a
  xor a
  out ($BE),a
  ld a,9
  out ($BE),a
  ld a,(V_STATE)
  cp 1
  ld ix,V_OBJ
  ld b,4
_s:
  jr nz,_hide
  ld a,(ix+0)
  or a
  jr z,_hide
  ld a,(ix+2)
  dec a
  out ($BE),a
  ld a,(ix+1)
  out ($BE),a
  ld a,(ix+3)
  or a
  jr nz,_sparkspr
  ld a,4
  out ($BE),a
  ld a,7
  out ($BE),a
  jr _snext
_sparkspr:
  ld a,8
  out ($BE),a
  ld a,8
  out ($BE),a
  jr _snext
_hide:
  ld a,$E0
  out ($BE),a
  xor a
  out ($BE),a
  out ($BE),a
  out ($BE),a
_snext:
  ld de,4
  add ix,de
  ld a,(V_STATE)
  cp 1
  djnz _s
  ld a,$D0              ; end of sprite list
  out ($BE),a
  ret

; ---------------------------------------------------------------- sound (SN76489)

SilenceAll:
  ld a,$9F
  out ($7F),a
  ld a,$BF
  out ($7F),a
  ld a,$DF
  out ($7F),a
  ld a,$FF
  out ($7F),a
  ret

Beeper:
  ld a,(V_BEEP)
  or a
  ret z
  dec a
  ld (V_BEEP),a
  jp nz,_fade
  jp SilenceAll
_fade:
  cp 6
  ret nc
  ld a,$93              ; quieter for the last frames
  out ($7F),a
  ret

BeepCatch:
  ld a,(V_NOTE)
  ld c,a
  inc a
  cp 6
  jr c,_n
  xor a
_n:
  ld (V_NOTE),a
  ld b,0
  ld hl,Notes
  add hl,bc
  ld a,(hl)
  ld c,a
  and $0F
  or $80
  out ($7F),a           ; low four bits of the period, channel 0
  ld a,c
  srl a
  srl a
  srl a
  srl a
  out ($7F),a           ; high bits
  ld a,$90
  out ($7F),a           ; full volume
  ld a,10
  ld (V_BEEP),a
  ret

BeepHurt:
  ld a,$E5              ; noise, medium rate
  out ($7F),a
  ld a,$F0
  out ($7F),a
  ld a,18
  ld (V_BEEP),a
  ret

Notes:                  ; SN76489 tone periods (C D E G A C), all below 256 so one byte holds each
  .db $D6,$BF,$AA,$8F,$7F,$6B

; ---------------------------------------------------------------- text and data

sTitle:  .db "DEWDROP",0
sSlide:  .db "SLIDE TO CATCH THE DROPS",0
sSpark:  .db "SPARKS COST A LIFE",0
sPress:  .db "PRESS BUTTON 1",0
sOver:   .db "GAME OVER",0
sAgain:  .db "BUTTON 1 TO PLAY AGAIN",0
sScore:  .db "SCORE ",0
sLives:  .db "LIVES ",0

Patterns: .incbin "patterns.bin"
Colors:   .incbin "colors.bin"
Sprites:  .incbin "sprites.bin"
Field:    .incbin "bg.bin"
