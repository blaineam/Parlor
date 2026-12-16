; Game rules: new game, per-frame play, players, waves, HUD. Continues bank 1.

NewGame:
  jsr ClearObjs
  ldx #1
@z:
  stz PST,x
  stz PLV,x
  stz PWL,x
  stz PSH,x
  stz PNV,x
  stz PCD,x
  stz PIN,x
  stz PRT,x
  stz PSCL,x
  stz PSCM,x
  stz PSCH,x
  dex
  bpl @z
  lda #3
  sta PLV
  lda #1
  sta PNV
  ldx #0
  jsr PlaceShip
  lda NPL
  cmp #2
  bne @1p
  lda #3
  sta PLV+1
  lda #1
  sta PNV+1
  ldx #1
  jsr PlaceShip
@1p:
  stz WAVE
  stz WAVB
  stz BOSSN
  stz BHP
  stz GOT
  stz NHI
  stz MSGT
  stz BHIT
  stz ISBOSS
.ifdef DBG_WAVE
  lda #DBG_WAVE
  sta WAVE
  sta WAVB
.endif
.ifdef DBG_POWER
  lda #3
  sta PWL
  sta PWL+1
  lda #5
  sta PNV
  sta PNV+1
.endif
  jsr StartWave
  jmp ShowPlay

PlaceShip:                 ; X = player: (re)create its ship object
  lda #1
  sta PST,x
  lda #120
  sta PIN,x
  txa
  clc
  adc #1
  sta OT,x
  stz OXF,x
  stz OYF,x
  stz VXF,x
  stz VXI,x
  stz VYF,x
  stz VYI,x
  lda #56
  sta OXL,x
  stz OXH,x
  lda #120
  ldy NPL
  cpy #2
  bne @y
  lda.w ShipY,x
@y:
  sta OYI,x
  jmp CenterOf

; ---------------------------------------------------------------------------------------------- one frame of play
PlayFrame:
  lda PN0
  ora PN1
  and #PADRUN
  beq @np
  lda #2
  sta GST
  jmp HushAudio
@np:
  jsr FlashFrame
  jsr ScrollBands
  jsr UpdPlayers
  jsr Director
  jsr UpdObjs
  jsr CalcCenters
  jsr Collide
  jsr CollidePlayers
  jsr CheckOver
  lda GST
  cmp #1
  bne @r
  jsr BuildHud
  jsr BeginSprites
  jmp DrawObjs
@r:
  rts

PauseFrame:
  lda PN0
  ora PN1
  and #PADRUN
  beq @s
  lda #1
  sta GST
  stz MSGT
  rts
@s:
  lda #3
  sta MSGI
  lda #2
  sta MSGT
  jmp BuildHud

FlashFrame:
  lda FLN
  beq @n
  dec FLN
  and #2
  beq @n
  lda #$5D
  sta FLCL
  stz FLCH
  rts
@n:
  lda #1
  sta FLCL
  stz FLCH
  rts

CheckOver:
  lda PST
  ora PST+1
  bne @no
  lda GOT
  beq @set
  dec GOT
  bne @no
  jmp ShowOver
@set:
  lda #120
  sta GOT
@no:
  rts

; ---------------------------------------------------------------------------------------------- players
UpdPlayers:
  ldx #0
  jsr UpdPlayer
  ldx #1
UpdPlayer:                 ; X = player (also its object slot)
  lda PST,x
  cmp #1
  beq @alive
  cmp #2
  bne @r
  dec PRT,x
  bne @r
  jmp PlaceShip
@r:
  rts
@alive:
  lda PIN,x
  beq @ni
  dec PIN,x
@ni:
  cpx #0
  bne @p2
  lda PD0
  sta T0
  lda PN0
  sta T1
  bra @go
@p2:
  lda PD1
  sta T0
  lda PN1
  sta T1
@go:
  lda T0
  and #PADL
  beq @nl
  sec
  lda OXL,x
  sbc #3
  sta OXL,x
  lda OXH,x
  sbc #0
  sta OXH,x
  bmi @fl
  bne @nl
  lda OXL,x
  cmp #36
  bcs @nl
@fl:
  lda #36
  sta OXL,x
  stz OXH,x
@nl:
  lda T0
  and #PADR
  beq @nr
  clc
  lda OXL,x
  adc #3
  sta OXL,x
  lda OXH,x
  adc #0
  sta OXH,x
  cmp #2
  bcs @fr
  cmp #1
  bne @nr
  lda OXL,x
  cmp #13
  bcc @nr
@fr:
  lda #12
  sta OXL,x
  lda #1
  sta OXH,x
@nr:
  lda T0
  and #PADU
  beq @nu
  lda OYI,x
  sec
  sbc #3
  cmp #40
  bcs @su
  lda #40
@su:
  sta OYI,x
@nu:
  lda T0
  and #PADD
  beq @nd
  lda OYI,x
  clc
  adc #3
  cmp #225
  bcc @sd
  lda #224
@sd:
  sta OYI,x
@nd:
  lda PCD,x
  beq @nc
  dec PCD,x
@nc:
  lda T0
  and #PADI
  beq @nf
  lda PCD,x
  bne @nf
  jsr FireShot
@nf:
  lda T1
  and #PADII
  beq @r2
  lda PNV,x
  beq @r2
  jsr Nova
@r2:
  rts

FireShot:                  ; X = player
  stx FPL
  lda OXL,x
  sta KXL
  lda OXH,x
  sta KXH
  lda OYI,x
  sta KY
  ldy PWL,x
  lda.w WpnCd,y
  sta PCD,x
  lda.w WpnStart,y
  sta T2
  lda.w WpnCnt,y
  sta T3
  lda #SFX_SHOOT
  jsr Sfx
@l:
  jsr AllocBul
  bcs @d
  ldy T2
  lda.w WpnData,y
  clc
  adc KXL
  sta OXL,x
  lda KXH
  adc #0
  sta OXH,x
  lda.w WpnData+1,y
  clc
  adc KY
  sta OYI,x
  lda.w WpnData+2,y
  sta VYF,x
  lda.w WpnData+3,y
  sta VYI,x
  stz OXF,x
  stz OYF,x
  stz VXF,x
  lda #6
  sta VXI,x
  lda FPL
  clc
  adc #TY_B1
  sta OT,x
  lda #1
  sta OHP,x
  stz OTM,x
  jsr CenterOf
  clc
  lda T2
  adc #4
  sta T2
  dec T3
  bne @l
@d:
  ldx FPL
  rts

Nova:                      ; X = player: flash, wipe the small and middle rocks, hurt the boss
  dec PNV,x
  stx KOW
  lda #SFX_NOVA
  jsr Sfx
  lda #10
  sta FLN
  lda #1
  sta KNS
  ldx #SLMET
@n:
  lda OT,x
  cmp #TY_ML
  bcc @nx
  cmp #TY_POW
  bcs @nx
  stx LB
  lda #99
  jsr HitMet
  ldx LB
@nx:
  inx
  cpx #SLMETE
  bcc @n
  stz KNS
  lda OT+2
  cmp #TY_BOSS
  bne @nb
  lda #8
  jsr HitBoss
@nb:
  ldx KOW
  rts

; ---------------------------------------------------------------------------------------------- waves
Director:
  lda MSGT
  beq @a
  dec MSGT
@a:
  lda WST
  beq @intro
  cmp #2
  beq @cl
  lda WQ
  beq @chk
  dec WTM
  bne @chk
  jsr SpawnL
  dec WQ
  lda WSP
  sta WTM
@chk:
  lda WQ
  bne @r
  lda MSGT
  bne @r
  ldx #2
@s:
  lda OT,x
  cmp #TY_BOSS
  bcc @sn
  cmp #TY_POW
  bcc @r
@sn:
  inx
  cpx #SLMETE
  bcc @s
  lda #2
  sta WST
  lda #70
  sta WCT
  sta MSGT
  lda #4
  sta MSGI
@r:
  rts
@intro:
  lda MSGT
  bne @r
  lda #1
  sta WST
  lda ISBOSS
  beq @r
  jmp SpawnBoss
@cl:
  dec WCT
  bne @r
  jmp StartWave

StartWave:
  inc WAVE
  sed
  clc
  lda WAVB
  adc #1
  sta WAVB
  cld
  stz WST
  stz ISBOSS
  lda WAVE
  lsr a
  clc
  adc #3
  cmp #10
  bcc @q
  lda #9
@q:
  sta WQ
  lda WAVE
  and #3
  bne @nb
  lda #1
  sta ISBOSS
  lda #2
  sta WQ
@nb:
  lda WAVE
  asl a
  asl a
  cmp #50
  bcc @w
  lda #50
@w:
  sta T0
  lda #84
  sec
  sbc T0
  sta WSP
  lda #40
  sta WTM
  lda #110
  sta MSGT
  lda #1
  ldx ISBOSS
  beq @m
  lda #2
@m:
  sta MSGI
  lda #SFX_WAVE
  ldx ISBOSS
  beq @sf
  lda #SFX_WARN
@sf:
  jmp Sfx

SpawnBoss:
  lda #$2C
  sta NXL
  lda #1
  sta NXH
  lda #104
  sta NY
  stz NVXF
  lda #$FF
  sta NVXI
  stz NVYF
  stz NVYI
  ldx #2
  lda #TY_BOSS
  jsr InitObj
  lda BOSSN
  cmp #4
  bcc @b
  lda #4
@b:
  sta T0
  asl a
  asl a
  asl a
  clc
  adc #32
  sta BMAX
  sta BHP
  lda #60
  sta BTM
  stz BHIT
  stz BSPIT
  rts

; ---------------------------------------------------------------------------------------------- HUD
BuildHud:
  lda PSCH
  ldx #8+HB
  jsr PutBcd
  lda PSCM
  ldx #12+HB
  jsr PutBcd
  lda PSCL
  ldx #16+HB
  jsr PutBcd
  lda PLV
  clc
  adc #16
  sta.w BATSH+68+HB
  lda PNV
  clc
  adc #16
  sta.w BATSH+74+HB
  lda PWL
  clc
  adc #17
  sta.w BATSH+82+HB
  lda PSH
  beq @s1
  lda #T_SHIELD
@s1:
  sta.w BATSH+84+HB
  lda NPL
  cmp #2
  bne @h
  lda PSCH+1
  ldx #50+HB
  jsr PutBcd
  lda PSCM+1
  ldx #54+HB
  jsr PutBcd
  lda PSCL+1
  ldx #58+HB
  jsr PutBcd
  lda PLV+1
  clc
  adc #16
  sta.w BATSH+110+HB
  lda PNV+1
  clc
  adc #16
  sta.w BATSH+116+HB
  lda PWL+1
  clc
  adc #17
  sta.w BATSH+124+HB
  lda PSH+1
  beq @s2
  lda #T_SHIELD
@s2:
  sta.w BATSH+126+HB
@h:
  lda WAVB
  ldx #34+HB
  jsr PutBcd
  lda HIH
  ldx #94+HB
  jsr PutBcd
  lda HIM
  ldx #98+HB
  jsr PutBcd
  lda HIL
  ldx #102+HB
  jsr PutBcd
  ; message row (tile row 2): a message, or the boss health bar
  lda MSGT
  beq @nom
  lda MSGI
  bra @chk
@nom:
  lda OT+2
  cmp #TY_BOSS
  bne @none
  lda #$80
  bra @chk
@none:
  lda #0
@chk:
  cmp MSGD
  beq @same
  sta MSGD
  pha
  ldx #0
@cl:
  stz BATSH+HB+128,x
  lda #$01
  sta.w BATSH+HB+129,x
  inx
  inx
  cpx #64
  bne @cl
  pla
  beq @done
  cmp #$80
  beq @boss
  asl a
  asl a
  tay
  lda.w MsgTab,y
  asl a
  clc
  adc #<(BATSH+HB+128)
  sta QL
  lda #>(BATSH+HB+128)
  adc #0
  sta QH
  lda.w MsgTab+1,y
  sta T0
  lda.w MsgTab+2,y
  sta PL
  lda.w MsgTab+3,y
  sta PH
  jmp PutStr
@boss:
  lda #$41
  sta T0
  SETP StrBoss
  SETQ HB+128+3*2
  jmp PutStr
@same:
  cmp #$80
  bne @done
  lda BHP
  clc
  adc #3
  lsr a
  lsr a
  sta T0
  ldx #0
  ldy #0
@b:
  cpy T0
  bcc @f
  lda #T_BARE
  bra @w
@f:
  lda #T_BARF
@w:
  sta.w BATSH+HB+144,x
  lda #$41
  sta.w BATSH+HB+145,x
  inx
  inx
  iny
  cpy #16
  bne @b
@done:
  rts
