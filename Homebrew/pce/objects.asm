; Objects: slots 0-1 ships, 2 boss, 3-16 rocks and capsules, 17-40 bullets, 41-47 effects. Bank 2 (at $6000).

.bank 2 slot 3
.org 0

AllocMet:
  ldx #SLMET
@l:
  lda OT,x
  beq @ok
  inx
  cpx #SLMETE
  bcc @l
  sec
  rts
@ok:
  clc
  rts

AllocBul:
  ldx #SLBUL
@l:
  lda OT,x
  beq @ok
  inx
  cpx #SLBULE
  bcc @l
  sec
  rts
@ok:
  clc
  rts

AllocFx:
  ldx #SLFX
@l:
  lda OT,x
  beq @ok
  inx
  cpx #SLFXE
  bcc @l
  sec
  rts
@ok:
  clc
  rts

InitObj:                   ; X = slot, A = type; NXL/NXH/NY position, NVXF/NVXI/NVYF/NVYI velocity
  sta OT,x
  tay
  lda NXL
  sta OXL,x
  lda NXH
  sta OXH,x
  lda NY
  sta OYI,x
  stz OXF,x
  stz OYF,x
  lda NVXF
  sta VXF,x
  lda NVXI
  sta VXI,x
  lda NVYF
  sta VYF,x
  lda NVYI
  sta VYI,x
  lda.w HpTab,y
  sta OHP,x
  stz OTM,x
  stz OAX,x
CenterOf:                  ; X = slot: centre point = position + half the sprite size (uses T7, Y)
  ldy OT,x
  lda.w HalfTab,y
  sta T7
  clc
  adc OXL,x
  sta OCXL,x
  lda OXH,x
  adc #0
  sta OCXH,x
  lda T7
  clc
  adc OYI,x
  sta OCY,x
  rts

CalcCenters:
  ldx #0
@c:
  lda OT,x
  beq @n
  jsr CenterOf
@n:
  inx
  cpx #NOBJ
  bne @c
  rts

; ---------------------------------------------------------------------------------------------- movement
UpdObjs:
  ldx #2
@o:
  lda OT,x
  beq @nx
  clc
  lda OXF,x
  adc VXF,x
  sta OXF,x
  lda OXL,x
  adc VXI,x
  sta OXL,x
  lda VXI,x
  bmi @ng
  lda #0
  bra @ex
@ng:
  lda #$FF
@ex:
  adc OXH,x
  sta OXH,x
  clc
  lda OYF,x
  adc VYF,x
  sta OYF,x
  lda OYI,x
  adc VYI,x
  sta OYI,x
  lda OT,x
  cmp #TY_BOSS
  beq @boss
  cmp #TY_POW+1
  bcc @met
  cmp #TY_FX
  beq @fx
  jsr UBul
  bra @nx
@boss:
  jsr UBoss
  bra @nx
@met:
  jsr UMet
  bra @nx
@fx:
  jsr UFx
@nx:
  inx
  cpx #NOBJ
  bne @o
  rts

UMet:                      ; rocks and capsules: spin, leave on the left, bounce off the field edges
  inc OTM,x
  lda OXH,x
  bmi @k
  bne @b
  lda OXL,x
  cmp #2
  bcs @b
@k:
  stz OT,x
  rts
@b:
  lda OYI,x
  cmp #40
  bcc @fl
  ldy OT,x
  cmp.w YMaxTab,y
  bcc @r
  lda.w YMaxTab,y
  dea
  sta OYI,x
  bra @neg
@fl:
  lda #40
  sta OYI,x
@neg:
  sec
  lda #0
  sbc VYF,x
  sta VYF,x
  lda #0
  sbc VYI,x
  sta VYI,x
@r:
  rts

UBul:
  lda OXH,x
  cmp #2
  bcs @k
  cmp #1
  bne @y
  lda OXL,x
  cmp #$20
  bcs @k
@y:
  lda OYI,x
  cmp #30
  bcc @k
  cmp #232
  bcc @r
@k:
  stz OT,x
@r:
  rts

UFx:
  inc OTM,x
  lda OTM,x
  cmp #16
  bcc @r
  stz OT,x
@r:
  rts

UBoss:
  lda OAX,x
  bne @hover
  lda OXH,x
  bne @r
  lda OXL,x
  cmp #193
  bcs @r
  lda #1
  sta OAX,x
  stz VXI,x
  stz VXF,x
  stz VYI,x
  lda #$CD
  sta VYF,x
@r:
  rts
@hover:
  lda OYI,x
  cmp #40
  bcc @lo
  cmp #176
  bcc @ok
  lda #175
  sta OYI,x
  bra @neg
@lo:
  lda #40
  sta OYI,x
@neg:
  sec
  lda #0
  sbc VYF,x
  sta VYF,x
  lda #0
  sbc VYI,x
  sta VYI,x
@ok:
  lda BHIT
  beq @nh
  dec BHIT
@nh:
  dec BTM
  bne @r
  phx
  jsr BossSpit
  plx
  lda BOSSN
  cmp #4
  bcc @b
  lda #4
@b:
  asl a
  sta T0
  asl a
  asl a
  clc
  adc T0
  sta T0
  lda #90
  sec
  sbc T0
  sta BTM
  rts

; ---------------------------------------------------------------------------------------------- spawning
SpawnL:                    ; a large rock enters from the right
  jsr AllocMet
  bcs @r
  lda #$24
  sta NXL
  lda #1
  sta NXH
  jsr Rand
  and #$7F
  clc
  adc #48
  sta NY
  jsr Rand
  and #7
  tay
  lda.w SpdTab,y
  sta T0
  lda WAVE
  cmp #13
  bcc @w
  lda #12
@w:
  sta T2
  asl a
  clc
  adc T2
  asl a
  clc
  adc T0
  sta T0
  cla
  adc #0
  sta T1
  sec
  lda #0
  sbc T0
  sta NVXF
  lda #0
  sbc T1
  sta NVXI
  jsr Rand
  and #7
  tay
  lda.w VyFTab,y
  sta NVYF
  lda.w VyITab,y
  sta NVYI
  lda #TY_ML
  jsr InitObj
  jsr Rand
  sta OTM,x
  jsr Rand
  and #1
  sta OAX,x
@r:
  rts

SpawnRock:                 ; title screen: a rock drifts along the bottom
  jsr AllocMet
  bcs @r
  lda #$24
  sta NXL
  lda #1
  sta NXH
  jsr Rand
  and #15
  clc
  adc #192
  sta NY
  jsr Rand
  and #7
  tay
  lda.w SpdTab,y
  clc
  adc #40
  sta T0
  cla
  adc #0
  sta T1
  sec
  lda #0
  sbc T0
  sta NVXF
  lda #0
  sbc T1
  sta NVXI
  stz NVYF
  stz NVYI
  jsr Rand
  and #3
  cmp #3
  bcc @t
  lda #0
@t:
  clc
  adc #TY_ML
  jsr InitObj
  jsr Rand
  sta OTM,x
  jsr Rand
  and #1
  sta OAX,x
@r:
  rts

FxAt:                      ; explosion puff at the centre KXL/KXH/KY with velocity T5/T6 (whole pixels)
  jsr AllocFx
  bcs @r
  sec
  lda KXL
  sbc #8
  sta NXL
  lda KXH
  sbc #0
  sta NXH
  lda KY
  sec
  sbc #8
  sta NY
  stz NVXF
  stz NVYF
  lda T5
  sta NVXI
  lda T6
  sta NVYI
  lda #TY_FX
  jsr InitObj
@r:
  rts

FxBurst3:
  stz T5
  stz T6
  jsr FxAt
  lda #1
  sta T5
  lda #$FF
  sta T6
  jsr FxAt
  lda #$FF
  sta T5
  lda #1
  sta T6
  jmp FxAt

DropPow:                   ; a capsule at the centre KXL/KXH/KY
  jsr AllocMet
  bcs @r
  sec
  lda KXL
  sbc #8
  sta NXL
  lda KXH
  sbc #0
  sta NXH
  lda KY
  sec
  sbc #8
  sta NY
  lda #$80
  sta NVXF
  lda #$FF
  sta NVXI
  jsr Rand
  and #1
  beq @up
  lda #$4D
  sta NVYF
  stz NVYI
  bra @g
@up:
  lda #$B3
  sta NVYF
  lda #$FF
  sta NVYI
@g:
  lda #TY_POW
  jsr InitObj
  jsr Rand
  and #3
  tay
  lda.w KindTab,y
  sta OHP,x
@r:
  rts

SplitKids:                 ; two smaller rocks leave the centre KXL/KXH/KY with the parent's drift
  stz T4
@k:
  jsr AllocMet
  bcs @r
  sec
  lda KXL
  sbc #8
  sta NXL
  lda KXH
  sbc #0
  sta NXH
  lda KY
  sec
  sbc #8
  sta NY
  jsr Rand
  and #$3F
  clc
  adc #$18
  sta T0
  sec
  lda KVXF
  sbc T0
  sta NVXF
  lda KVXI
  sbc #0
  sta NVXI
  lda T4
  bne @plus
  sec
  lda KVYF
  sbc #$B3
  sta NVYF
  lda KVYI
  sbc #0
  sta NVYI
  bra @g
@plus:
  clc
  lda KVYF
  adc #$B3
  sta NVYF
  lda KVYI
  adc #0
  sta NVYI
@g:
  lda KTY
  clc
  adc #1
  jsr InitObj
  jsr Rand
  sta OTM,x
  jsr Rand
  and #1
  sta OAX,x
  inc T4
  lda T4
  cmp #2
  bne @k
@r:
  rts

BossSpit:                  ; the boss throws a rock toward the player
  jsr AllocMet
  bcs @r
  sec
  lda OXL+2
  sbc #8
  sta NXL
  lda OXH+2
  sbc #0
  sta NXH
  lda OYI+2
  clc
  adc #24
  sta NY
  lda #$33
  sta NVXF
  lda #$FE
  sta NVXI
  lda OYI
  ldy PST
  cpy #1
  beq @t
  lda OYI+1
@t:
  cmp NY
  bcs @dn
  lda #$80
  sta NVYF
  lda #$FF
  sta NVYI
  bra @g
@dn:
  lda #$80
  sta NVYF
  stz NVYI
@g:
  inc BSPIT
  lda BSPIT
  and #1
  beq @s
  lda #TY_MM
  bra @i
@s:
  lda #TY_MS
@i:
  jsr InitObj
  jsr Rand
  sta OTM,x
  lda #SFX_SPIT
  jsr Sfx
@r:
  rts

; ---------------------------------------------------------------------------------------------- scoring and damage
AddScore:                  ; A = BCD low pair, Y = BCD middle pair, X = player
  sta T0
  sty T1
  sed
  clc
  lda PSCL,x
  adc T0
  sta PSCL,x
  lda PSCM,x
  adc T1
  sta PSCM,x
  lda PSCH,x
  adc #0
  sta PSCH,x
  cld
  lda PSCH,x
  cmp HIH
  bcc @r
  bne @gt
  lda PSCM,x
  cmp HIM
  bcc @r
  bne @gt
  lda PSCL,x
  cmp HIL
  bcc @r
  beq @r
@gt:
  lda PSCH,x
  sta HIH
  lda PSCM,x
  sta HIM
  lda PSCL,x
  sta HIL
  lda #1
  sta NHI
@r:
  rts

HitMet:                    ; X = rock, A = damage, KOW = scoring player, KNS = no splitting
  sta T0
  lda OHP,x
  sec
  sbc T0
  beq @d
  bcc @d
  sta OHP,x
  lda #SFX_HIT
  jmp Sfx
@d:
  jmp KillMet

KillMet:
  stx KX
  lda OT,x
  sta KTY
  lda OCXL,x
  sta KXL
  lda OCXH,x
  sta KXH
  lda OCY,x
  sta KY
  lda VXF,x
  sta KVXF
  lda VXI,x
  sta KVXI
  lda VYF,x
  sta KVYF
  lda VYI,x
  sta KVYI
  stz OT,x
  ldy KTY
  lda.w ScoMid,y
  sta T1
  lda.w ScoLo,y
  ldy T1
  ldx KOW
  jsr AddScore
  lda KTY
  cmp #TY_ML
  bne @sm
  lda #SFX_BOOML
  jsr Sfx
  jsr FxBurst3
  bra @sp
@sm:
  lda #SFX_BOOMS
  jsr Sfx
  stz T5
  stz T6
  jsr FxAt
@sp:
  lda KNS
  bne @dr
  lda KTY
  cmp #TY_MS
  beq @dr
  jsr SplitKids
@dr:
  jsr Rand
  ldy KTY
  and.w DropMask,y
  bne @r
  jsr DropPow
@r:
  ldx KX
  rts

HitBoss:                   ; A = damage
  sta T0
  lda BHP
  sec
  sbc T0
  beq @d
  bcc @d
  sta BHP
  lda #3
  sta BHIT
  lda #SFX_HIT
  jmp Sfx
@d:
  stz BHP
  jmp BossDie

BossDie:
  lda OCXL+2
  sta BCXL
  lda OCXH+2
  sta BCXH
  lda OCY+2
  sta BCY
  stz OT+2
  lda #0
  ldy #$20
  ldx KOW
  jsr AddScore
  lda #SFX_BOSSDIE
  jsr Sfx
  lda #6
  sta T3
@e:
  jsr Rand
  and #63
  sec
  sbc #32
  sta T0
  jsr Rand
  and #63
  sec
  sbc #32
  sta T1
  lda T0
  bmi @n
  clc
  adc BCXL
  sta KXL
  lda BCXH
  adc #0
  sta KXH
  bra @d
@n:
  clc
  adc BCXL
  sta KXL
  lda BCXH
  adc #$FF
  sta KXH
@d:
  lda BCY
  clc
  adc T1
  sta KY
  jsr Rand
  and #3
  sec
  sbc #1
  sta T5
  jsr Rand
  and #3
  sec
  sbc #1
  sta T6
  jsr FxAt
  dec T3
  bne @e
  lda BCXL
  sta KXL
  lda BCXH
  sta KXH
  lda BCY
  sta KY
  jsr DropPow
  lda KY
  clc
  adc #20
  sta KY
  jsr DropPow
  ldx #1
@l:
  lda PST,x
  cmp #1
  bne @nl
  lda PLV,x
  cmp #5
  bcs @nl
  inc PLV,x
@nl:
  dex
  bpl @l
  inc BOSSN
  lda #5
  sta MSGI
  lda #120
  sta MSGT
  ldx KOW
  rts

; ---------------------------------------------------------------------------------------------- collisions
Hit:                       ; X, Y = object slots; carry set when their centres are close enough
  sec
  lda OCXL,x
  sbc OCXL,y
  sta T0
  lda OCXH,x
  sbc OCXH,y
  sta T1
  bpl @p
  sec
  lda #0
  sbc T0
  sta T0
  lda #0
  sbc T1
  sta T1
@p:
  lda T1
  bne @no
  lda OT,x
  sta T2
  lda OT,y
  sta T3
  phx
  ldx T2
  lda.w RadTab,x
  ldx T3
  clc
  adc.w RadTab,x
  sta T4
  plx
  lda T0
  cmp T4
  bcs @no
  sec
  lda OCY,x
  sbc OCY,y
  bcs @q
  eor #$FF
  clc
  adc #1
@q:
  cmp T4
  bcs @no
  sec
  rts
@no:
  clc
  rts

Collide:                   ; player bullets against the boss and the rocks
  ldx #SLBUL
@b:
  lda OT,x
  cmp #TY_B1
  bcc @nb
  cmp #TY_FX
  bcs @nb
  stx LA
  sec
  sbc #TY_B1
  sta KOW
  stz KNS
  lda OT+2
  cmp #TY_BOSS
  bne @m
  ldy #2
  jsr Hit
  bcc @m
  ldx LA
  stz OT,x
  lda #1
  jsr HitBoss
  bra @nb2
@m:
  ldy #SLMET
@my:
  lda OT,y
  cmp #TY_ML
  bcc @mn
  cmp #TY_POW
  bcs @mn
  sty LB
  ldx LA
  jsr Hit
  bcc @mn2
  ldx LA
  stz OT,x
  ldx LB
  lda #1
  jsr HitMet
  bra @nb2
@mn2:
  ldy LB
@mn:
  iny
  cpy #SLMETE
  bcc @my
@nb2:
  ldx LA
@nb:
  inx
  cpx #SLBULE
  bcc @b
  rts

CollidePlayers:
  ldx #0
@p:
  lda PST,x
  cmp #1
  bne @np
  stx LA
  ldy #2
@t:
  lda OT,y
  cmp #TY_BOSS
  bcc @nt
  cmp #TY_POW+1
  bcs @nt
  sty LB
  ldx LA
  jsr Hit
  bcc @nt2
  ldy LB
  lda OT,y
  cmp #TY_POW
  beq @pow
  ldx LA
  lda PIN,x
  bne @nt2
  jsr HurtPlayer
  bra @np2
@pow:
  ldx LA
  jsr Collect
@nt2:
  ldy LB
@nt:
  iny
  cpy #SLMETE
  bcc @t
@np2:
  ldx LA
@np:
  inx
  cpx #2
  bcc @p
  rts

HurtPlayer:                ; X = player, LB = the object that touched it
  stx KOW
  stz KNS
  ldy LB
  lda OT,y
  cmp #TY_BOSS
  beq @kp
  ldx LB
  lda #99
  jsr HitMet
  ldx KOW
@kp:
  lda PSH,x
  beq @k
  stz PSH,x
  lda #60
  sta PIN,x
  lda #SFX_HIT
  jmp Sfx
@k:
  jmp KillPlayer

KillPlayer:
.ifdef DBG_GOD
  rts
.endif
  stx KOW
  lda OCXL,x
  sta KXL
  lda OCXH,x
  sta KXH
  lda OCY,x
  sta KY
  stz OT,x
  lda #2
  sta PST,x
  lda #70
  sta PRT,x
  stz PWL,x
  stz PCD,x
  dec PLV,x
  bne @l
  stz PST,x
@l:
  lda #SFX_DIE
  jsr Sfx
  jsr FxBurst3
  ldx KOW
  rts

Collect:                   ; X = player, Y = capsule slot
  lda OHP,y
  pha
  lda #0
  sta OT,y
  pla
  beq @p
  cmp #1
  beq @s
  lda PNV,x
  cmp #5
  bcs @d
  inc PNV,x
  bra @d
@p:
  lda PWL,x
  cmp #3
  bcs @d
  inc PWL,x
  bra @d
@s:
  lda #1
  sta PSH,x
@d:
  stx KOW
  lda #$50
  ldy #0
  jsr AddScore
  lda #SFX_POWER
  jsr Sfx
  ldx KOW
  rts

; ---------------------------------------------------------------------------------------------- drawing
DrawObjs:
  ldx #0
@o:
  lda OT,x
  beq @nx
  lda OXL,x
  sta SXL
  lda OXH,x
  sta SXH
  lda OYI,x
  clc
  adc #64
  sta SYL
  cla
  adc #0
  sta SYH
  lda SXH
  cmp #2
  bcs @nx
  cmp #1
  bne @vis
  lda SXL
  cmp #$22
  bcs @nx
@vis:
  lda OT,x
  cmp #TY_BOSS
  bcc @ship
  beq @boss
  cmp #TY_POW
  bcc @met
  beq @pow
  cmp #TY_FX
  bcc @bul
  jsr DrawFx
  bra @nx
@ship:
  jsr DrawShip
  bra @nx
@boss:
  jsr DrawBoss
  bra @nx
@met:
  jsr DrawMet
  bra @nx
@pow:
  jsr DrawPow
  bra @nx
@bul:
  jsr DrawBul
@nx:
  inx
  cpx #NOBJ
  bne @o
  rts

DrawShip:
  lda PIN,x
  beq @v
  lda FRM
  and #4
  bne @r
@v:
  lda FRM
  lsr a
  and #1
  sta SPT
  txa
  ora #$80
  sta SAL
  stz SAH
  jsr PutSpr
  lda PSH,x
  beq @r
  lda #11
  sta SPT
  lda #$89
  sta SAL
  jsr PutSpr
@r:
  rts

DrawBul:
  lda OT,x
  sec
  sbc #TY_B1
  ora #$80
  sta SAL
  lda #2
  sta SPT
  stz SAH
  jmp PutSpr

DrawFx:
  lda OTM,x
  lsr a
  lsr a
  clc
  adc #4
  sta SPT
  lda #$87
  sta SAL
  stz SAH
  jmp PutSpr

DrawPow:
  lda OHP,x
  sta T0
  clc
  adc #8
  sta SPT
  lda T0
  clc
  adc #$88
  sta SAL
  stz SAH
  jmp PutSpr

DrawMet:
  ldy OT,x
  lda.w TyPat,y
  sta SPT
  lda.w TyAtl,y
  sta SAL
  lda.w TyAth,y
  sta SAH
  lda OTM,x
  cpy #TY_ML
  bne @s
  lsr a
  lsr a
  lsr a
  bra @f
@s:
  lsr a
  lsr a
@f:
  and #7
  sta T0
  lda OAX,x
  and #1
  beq @nr
  lda T0
  eor #7
  sta T0
@nr:
  lda T0
  cpy #TY_ML
  bne @st
  asl a
  asl a
@st:
  clc
  adc SPT
  sta SPT
  jmp PutSpr

DrawBoss:
  lda SXL
  sta T4
  lda SXH
  sta T5
  lda SYL
  sta T6
  lda SYH
  sta T7
  ldy #0
@p:
  lda T4
  clc
  adc.w BpX,y
  sta SXL
  lda T5
  adc #0
  sta SXH
  lda T6
  clc
  adc.w BpY,y
  sta SYL
  lda T7
  adc #0
  sta SYH
  lda.w BpP,y
  sta SPT
  lda #$11
  sta SAH
  lda BHIT
  beq @n
  lda #$86
  bra @w
@n:
  lda #$85
@w:
  sta SAL
  phy
  jsr PutSpr
  ply
  iny
  cpy #4
  bne @p
  rts
