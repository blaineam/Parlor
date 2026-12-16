; Screens: title, play field set-up, game over, parallax bands. Bank 1 (at $4000).

.bank 1 slot 2
.org 0

; ---- parallax bands: table = count, then (first line, speed fraction, speed whole pixels) per band
SetBands:
  ldy #0
  lda (PL),y
  sta NBD
  iny
  ldx #0
@b:
  lda (PL),y
  iny
  clc
  adc #64                  ; raster compare value = line + 64
  sta RCRL,x
  cla
  adc #0
  sta RCRH,x
  lda (PL),y
  iny
  sta BVF,x
  lda (PL),y
  iny
  sta BVI,x
  stz BXF,x
  stz BXP,x
  inx
  cpx NBD
  bne @b
  lda #$FF                 ; sentinel: a raster line that never comes
  sta RCRL,x
  lda #$03
  sta RCRH,x
  rts

ScrollBands:
  ldx #0
@s:
  clc
  lda BXF,x
  adc BVF,x
  sta BXF,x
  lda BXP,x
  adc BVI,x
  sta BXP,x
  inx
  cpx NBD
  bne @s
  rts

FlushScreen:               ; whole BAT shadow -> VRAM (display must be off)
  VDC 0, 0, 0
  st0 #2
  tia BATSH, $0002, 2048
  rts

EnableDisplay:
  st0 #7
  lda BXP
  sta.w $0002
  stz.w $0003
  st0 #6
  lda RCRL+1
  sta.w $0002
  lda RCRH+1
  sta.w $0003
  lda #1
  sta RK
  VDC 5, $CC, 0            ; sprites + BG on, vblank + raster IRQ
  lda.w $0000              ; clear stale VDC status
  lda #$04
  sta.w $1402              ; enable IRQ1 (VDC)
  cli
  rts

ClearObjs:
  ldx #NOBJ-1
@c:
  stz OT,x
  dex
  bpl @c
  rts

FillAttr:                  ; A = attribute byte, X = byte offset into BATSH, Y = number of cells
  sta T0
@f:
  lda T0
  sta.w BATSH+1,x
  inx
  inx
  dey
  bne @f
  rts

BlinkText:                 ; swap the colours of BG palette 5
  lda FRM
  lsr a
  lsr a
  lsr a
  lsr a
  and #1
  asl a
  asl a
  asl a
  tay
  ldx #0
@b:
  lda.w BlinkTab,y
  sta BLK,x
  iny
  inx
  cpx #8
  bne @b
  rts

; ---------------------------------------------------------------------------------------------- title
ShowTitle:
  sei
  VDC 5, 0, 0
  tii MapTitle, BATSH, 2048
  jsr ClearObjs
  lda #$31
  sta T0
  SETP StrHiScore
  SETQ 15*64+9*2
  jsr PutStr
  SETQ 15*64+18*2
  lda HIH
  jsr PutBcdQ
  lda HIM
  jsr PutBcdQ
  lda HIL
  jsr PutBcdQ
  lda #$11
  sta T0
  SETP Str1P
  SETQ 17*64+12*2
  jsr PutStr
  lda #$21
  sta T0
  SETP Str2P
  SETQ 19*64+12*2
  jsr PutStr
  lda #$51
  sta T0
  SETP StrPress
  SETQ 21*64+11*2
  jsr PutStr
  lda #$31
  sta T0
  SETP StrCredit
  SETQ 23*64+4*2
  jsr PutStr
  SETP BandsTitle
  jsr SetBands
  jsr FlushScreen
  lda #1
  sta FLCL
  stz FLCH
  stz GST
  stz FLN
  lda #30
  sta TTM
  lda #0
  jsr StartSong
  jmp EnableDisplay

TitleFrame:
  jsr ScrollBands
  lda PN0
  ora PN1
  and #(PADU|PADD)
  beq @nc
  lda CURS
  eor #1
  sta CURS
  lda #SFX_BLIP
  jsr Sfx
@nc:
  lda PN0
  ora PN1
  and #(PADRUN|PADI)
  beq @ns
  lda CURS
  ina
  sta NPL
  jmp NewGame
@ns:
  jsr BlinkText
  dec TTM
  bne @nm
  jsr SpawnRock
  jsr Rand
  and #31
  clc
  adc #36
  sta TTM
@nm:
  jsr UpdObjs
  jsr BeginSprites
  lda #102
  sta SXL
  stz SXH
  lda CURS
  beq @c0
  lda #212
  bra @c1
@c0:
  lda #196
@c1:
  sta SYL
  stz SYH
  lda FRM
  lsr a
  and #1
  sta SPT
  lda #$80
  sta SAL
  stz SAH
  jsr PutSpr
  jmp DrawObjs

; ---------------------------------------------------------------------------------------------- game over
ShowOver:
  sei
  VDC 5, 0, 0
  tii MapOver, BATSH, 2048
  jsr ClearObjs
  lda #3
  sta GST
  stz TTM
  lda #$11
  sta T0
  SETP StrP1Score
  SETQ 10*64+8*2
  jsr PutStr
  SETQ 10*64+17*2
  lda PSCH
  jsr PutBcdQ
  lda PSCM
  jsr PutBcdQ
  lda PSCL
  jsr PutBcdQ
  lda NPL
  cmp #2
  bne @no2
  lda #$21
  sta T0
  SETP StrP2Score
  SETQ 12*64+8*2
  jsr PutStr
  SETQ 12*64+17*2
  lda PSCH+1
  jsr PutBcdQ
  lda PSCM+1
  jsr PutBcdQ
  lda PSCL+1
  jsr PutBcdQ
@no2:
  lda #$31
  sta T0
  SETP StrHiScore
  SETQ 14*64+8*2
  jsr PutStr
  SETQ 14*64+17*2
  lda HIH
  jsr PutBcdQ
  lda HIM
  jsr PutBcdQ
  lda HIL
  jsr PutBcdQ
  lda NHI
  beq @nn
  lda #$41
  sta T0
  SETP StrNewHi
  SETQ 16*64+8*2
  jsr PutStr
@nn:
  lda #$51
  sta T0
  SETP StrPress
  SETQ 19*64+11*2
  jsr PutStr
  SETP BandsTitle
  jsr SetBands
  jsr FlushScreen
  lda #1
  sta FLCL
  stz FLCH
  stz FLN
  lda #2
  jsr StartSong
  jmp EnableDisplay

OverFrame:
  jsr ScrollBands
  jsr BlinkText
  lda TTM
  cmp #90
  bcs @ok
  inc TTM
  bra @bl
@ok:
  lda PN0
  ora PN1
  and #(PADRUN|PADI)
  beq @bl
  jmp ShowTitle
@bl:
  jmp BeginSprites

; ---------------------------------------------------------------------------------------------- play field
ShowPlay:
  sei
  VDC 5, 0, 0
  tii MapPlay, BATSH, 2048
  lda #$11                 ; player 1 HUD
  sta T0
  SETP StrP1
  SETQ 2+HB
  jsr PutStr
  lda #$11
  ldx #8+HB
  ldy #6
  jsr FillAttr
  lda #$11
  ldx #66+HB
  ldy #10
  jsr FillAttr
  lda #T_LIFE
  sta.w BATSH+66+HB
  lda #T_NOVA
  sta.w BATSH+72+HB
  lda #'P'-32
  sta.w BATSH+78+HB
  lda #'W'-32
  sta.w BATSH+80+HB
  lda NPL
  cmp #2
  bne @no2
  lda #$21                 ; player 2 HUD
  sta T0
  SETP StrP2
  SETQ 44+HB
  jsr PutStr
  lda #$21
  ldx #50+HB
  ldy #6
  jsr FillAttr
  lda #$21
  ldx #108+HB
  ldy #10
  jsr FillAttr
  lda #T_LIFE
  sta.w BATSH+108+HB
  lda #T_NOVA
  sta.w BATSH+114+HB
  lda #'P'-32
  sta.w BATSH+120+HB
  lda #'W'-32
  sta.w BATSH+122+HB
@no2:
  lda #$31
  sta T0
  SETP StrWave
  SETQ 24+HB
  jsr PutStr
  lda #$31
  ldx #34+HB
  ldy #2
  jsr FillAttr
  lda #$31
  sta T0
  SETP StrHi
  SETQ 88+HB
  jsr PutStr
  lda #$31
  ldx #94+HB
  ldy #6
  jsr FillAttr
  SETP BandsPlay
  jsr SetBands
  jsr FlushScreen
  lda #1
  sta FLCL
  stz FLCH
  stz FLN
  lda #1
  sta GST
  lda #$FF
  sta MSGD
  lda #1
  jsr StartSong
  jmp EnableDisplay
