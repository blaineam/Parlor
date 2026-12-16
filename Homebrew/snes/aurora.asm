; SPDX-License-Identifier: AGPL-3.0-or-later
; Aurora Veil: an original Super Nintendo game for the Parlor project (1-2 players, co-op).
;
; Two ringed planets glide along the bottom of an aurora sky. Aurora shards fall: catch them for score (a streak
; of catches raises the multiplier). Debris falls too: press B/Y/A/X to pulse your ring and bounce it away; debris
; that touches a planet unpulsed, and any shard or debris that reaches the veil, drains the SHARED shield. Every
; eight shards starts a faster wave. When the shield is gone the game ends; START restarts.
;
; Hardware use: mode 1 (BG1 text + HUD from a WRAM tile map copied by DMA every frame, BG2 parallax stars,
; BG3 2bpp drifting aurora curtain), 14 sprites, SPC700 music + effects (sound.asm). Everything is deterministic:
; all of WRAM is cleared at boot and the only randomness is a 16-bit LFSR advanced by game logic and menu frames.
; 128 KB LoROM, internal header and checksum by WLA-DX (wla-65816). All art is original (gen_data.py).

.include "data/defs.inc"

.memorymap
defaultslot 0
slotsize $8000
slot 0 $8000
.endme
.rombankmap
bankstotal 4
banksize $8000
banks 4
.endro
.emptyfill $00

.snesheader
  id "PRLR"
  name "AURORA VEIL"
  lorom
  slowrom
  cartridgetype $00
  romsize $07
  sramsize $00
  country $01
  licenseecode $33
  version $01
.endsnes

.snesnativevector
  cop Dummy
  brk Dummy
  abort Dummy
  nmi VBlank
  unused $0000
  irq Dummy
.endnativevector

.snesemuvector
  cop Dummy
  unused $0000
  abort Dummy
  nmi Dummy
  reset Start
  irqbrk Dummy
.endemuvector

; ---- WRAM map (all cleared at boot)
.define STATE $0100       ; 0 title, 1 playing, 2 game over
.define NPLAY $0101       ; 1 or 2 players
.define PAUSE $0102
.define JOY1 $0104        ; words
.define JOY2 $0106
.define OLD1 $0108
.define OLD2 $010A
.define NEW1 $010C
.define NEW2 $010E
.define FRM $0110
.define FLAG $0112
.define SCRX $0114        ; BG2 scroll
.define SCRY $0116
.define SCR3 $0118        ; BG3 scroll
.define RNG $011A         ; 16-bit LFSR
.define SNDCNT $011C
.define SFXREQ $011D
.define TEMPO $011E
.define SHIELD $0120      ; 0..32
.define COMBO $0121       ; 1..4
.define CATCHES $0122
.define WAVE $0123        ; 0..9
.define SPAWNT $0124
.define MSGT $0125
.define GOTIMER $0126
.define HURT $0127
.define CAUGHT $0128
.define NEWBEST $0129
.define TXTATTR $012A
.define PADT $0130        ; word: pad of the player being stepped
.define PNEW $0132        ; word: newly pressed buttons of that player
.define MPT $0134         ; word scratch
.define HIT $0136
.define DX $0137
.define T5 $0138
.define T6 $0139
.define W8 $013A          ; word scratch
.define SCLO $0140        ; score, packed BCD, low 4 digits
.define SCHI $0142        ; high digits
.define BESTLO $0144
.define BESTHI $0146
.define P1 $0150          ; player: +0 x, +1 pulse frames left, +2 cooldown, +3 active
.define P2 $0158
.define OBJ $0200         ; 8 objects x 8 bytes: +0 type (0 off, 1 shard, 2 debris, 3 bounced debris), +1 x, +2/+3 y (8.8), +4/+5 speed
.define OBJEND $0240
.define OAMBUF $0300      ; 544 bytes
.define MAPBUF $0600      ; 2048 bytes: BG1 map

.macro VRAMDMA
  ldx.w #\1
  stx.w $2116
  lda.b #$01
  sta.w $4300
  lda.b #$18
  sta.w $4301
  ldx.w #\2
  stx.w $4302
  lda.b #:\2
  sta.w $4304
  ldx.w #\3
  stx.w $4305
  lda.b #$01
  sta.w $420B
.endm

.macro CGDMA
  lda.b #\1
  sta.w $2121
  lda.b #$02
  sta.w $4300
  lda.b #$22
  sta.w $4301
  ldx.w #\2
  stx.w $4302
  lda.b #:Palette
  sta.w $4304
  ldx.w #\3
  stx.w $4305
  lda.b #$01
  sta.w $420B
.endm

.bank 0 slot 0
.org 0

Dummy:
  rti

Start:
  sei
  clc
  xce
  rep #$10
  sep #$20
  lda.b #$8F
  sta.w $2100                 ; forced blank
  stz.w $4200
  stz.w $420B
  stz.w $420C
  stz.w $2181                 ; clear all 128 KB of WRAM with two fixed-source DMAs
  stz.w $2182
  stz.w $2183
  lda.b #$08
  sta.w $4300
  lda.b #$80
  sta.w $4301
  ldx.w #ZeroByte
  stx.w $4302
  lda.b #:ZeroByte
  sta.w $4304
  ldx.w #0
  stx.w $4305
  lda.b #$01
  sta.w $420B
  ldx.w #0
  stx.w $4305
  lda.b #$01
  sta.w $420B
  rep #$20
  lda.w #$0000
  tcd
  ldx.w #$1FFF
  txs
  sep #$30
  ldx.b #$33                  ; zero PPU registers $2101-$2133
_z:
  stz.w $2100,x
  dex
  bne _z
  rep #$10
  sep #$20

  lda.b #$02
  sta.w $2101                 ; sprites 8x8/16x16, tiles at word $4000
  lda.b #$01
  sta.w $2105                 ; mode 1
  lda.b #$00
  sta.w $2107                 ; BG1 map $0000
  lda.b #$04
  sta.w $2108                 ; BG2 map $0400
  lda.b #$08
  sta.w $2109                 ; BG3 map $0800
  lda.b #$22
  sta.w $210B                 ; BG1/BG2 tiles at word $2000
  lda.b #$03
  sta.w $210C                 ; BG3 tiles at word $3000
  lda.b #$80
  sta.w $2115
  lda.b #$17
  sta.w $212C                 ; BG1, BG2, BG3, sprites on main screen
  ldx.w #$0D                  ; scroll registers $210D-$2112 (write twice each)
_sc:
  stz.w $2100,x
  stz.w $2100,x
  inx
  cpx.w #$13
  bne _sc

  VRAMDMA $2000 BgTiles BgTilesEnd-BgTiles
  VRAMDMA $3000 Bg3Tiles 64
  VRAMDMA $0400 Map2 2048
  VRAMDMA $0800 Map3 2048
  VRAMDMA $4000 SpriteSheet 896
  CGDMA 0 Palette 128
  CGDMA 128 Palette+128 64

  ldx.w #0                    ; hide all sprites
_o:
  lda.b #$F0
  sta.w OAMBUF+1,x
  inx
  inx
  inx
  inx
  cpx.w #512
  bne _o
  ldx.w #0
_oh:
  lda.b #$AA                  ; every sprite uses the large (16x16) size
  sta.w OAMBUF+512,x
  inx
  cpx.w #32
  bne _oh

  ; ---- upload the sound program (2 KB) to SPC700 RAM $0200 through the IPL protocol
  ldx.w #$BBAA
_wi:
  cpx.w $2140
  bne _wi
  ldx.w #$0200
  stx.w $2142
  lda.b #$01
  sta.w $2141
  lda.b #$CC
  sta.w $2140
_we:
  cmp.w $2140
  bne _we
  ldx.w #0
_ul:
  lda.l SpcData,x
  sta.w $2141
  txa
  sta.w $2140
_wa:
  cmp.w $2140
  bne _wa
  inx
  cpx.w #2048
  bne _ul
  ldx.w #$0200
  stx.w $2142
  stz.w $2141
  txa
  inc a
  bne _go
  inc a
_go:
  sta.w $2140
  sta.w SNDCNT

  rep #$20
  lda.w #$ACE1
  sta.w RNG
  sep #$20
  lda.b #1
  sta.w NPLAY
  lda.b #24
  sta.w TEMPO
  jsr EnterTitle

  lda.b #$81                  ; NMI + automatic joypad read
  sta.w $4200
  lda.b #$0F
  sta.w $2100                 ; screen on

MainLoop:
  sep #$20
_wf:
  lda.w FLAG
  beq _wf
  stz.w FLAG
_aj:
  lda.w $4212
  and.b #$01
  bne _aj
  rep #$20
  lda.w JOY1
  sta.w OLD1
  lda.w $4218
  sta.w JOY1
  eor.w OLD1
  and.w JOY1
  sta.w NEW1
  lda.w JOY2
  sta.w OLD2
  lda.w $421A
  sta.w JOY2
  eor.w OLD2
  and.w JOY2
  sta.w NEW2
  lda.w SCRX                  ; parallax: stars drift diagonally, the curtain drifts slowly
  dec a
  sta.w SCRX
  lda.w FRM
  inc a
  sta.w FRM
  and.w #1
  bne _ns
  lda.w SCRY
  inc a
  sta.w SCRY
_ns:
  lda.w FRM
  and.w #3
  bne _n3
  lda.w SCR3
  inc a
  sta.w SCR3
_n3:
  sep #$20
  lda.w STATE
  beq _title
  cmp.b #1
  beq _play
  jsr DoOver
  bra _draw
_title:
  jsr DoTitle
  bra _draw
_play:
  jsr DoPlay
_draw:
  sep #$20
  lda.w HURT                  ; backdrop flash timer runs in every state
  beq _nh
  dec a
  sta.w HURT
_nh:
  jsr BuildOam
  jsr SendSfx
  jmp MainLoop

; ------------------------------------------------------------------------------------------------ title
EnterTitle:
  sep #$20
  stz.w STATE
  jsr ClearMap
  rep #$20
  ldx.w #0
_tc:
  lda.l TitleMap,x
  sta.w MAPBUF,x
  inx
  inx
  cpx.w #TITLEBYTES
  bne _tc
  sep #$20
  stz.w TXTATTR
  ldx.w #S_HELP1
  jsr DrawStr
  ldx.w #S_HELP2
  jsr DrawStr
  ldx.w #S_HELP3
  jsr DrawStr
  ldx.w #S_HELP4
  jsr DrawStr
  lda.b #$0C
  sta.w TXTATTR
  ldx.w #S_PRESS
  jsr DrawStr
  jsr DrawMenu
  stz.w TXTATTR
  ldx.w #S_BEST
  jsr DrawStr
  lda.b #$04
  sta.w TXTATTR
  jsr PutBest
  jsr SetupPlayers
  lda.b #1
  sta.w P2+3
  rts

DrawMenu:
  sep #$20
  lda.b #$04
  sta.w TXTATTR
  ldx.w #S_P1
  jsr DrawStr
  ldx.w #S_P2
  jsr DrawStr
  rep #$20
  lda.w #0
  sta.w MAPBUF+530
  sta.w MAPBUF+658
  sep #$20
  lda.w NPLAY
  cmp.b #1
  bne _m2
  lda.b #FONTBASE+30
  sta.w MAPBUF+530
  lda.b #$0C
  sta.w MAPBUF+531
  rts
_m2:
  lda.b #FONTBASE+30
  sta.w MAPBUF+658
  lda.b #$0C
  sta.w MAPBUF+659
  rts

DoTitle:
  sep #$20
  jsr Rand
  rep #$20
  lda.w NEW1
  ora.w NEW2
  sta.w PADT
  and.w #$2C00                ; up, down, select
  beq _nt
  sep #$20
  lda.w NPLAY
  eor.b #3
  sta.w NPLAY
  jsr DrawMenu
  lda.b #9
  jsr ReqSfx
  rep #$20
_nt:
  lda.w PADT
  and.w #$1000                ; start
  beq _tx
  sep #$20
  jmp InitGame
_tx:
  sep #$20
  rts

SetupPlayers:
  sep #$20
  lda.b #96
  sta.w P1
  lda.b #160
  sta.w P2
  lda.b #1
  sta.w P1+3
  lda.w NPLAY
  cmp.b #2
  bne _sp1
  lda.b #1
  sta.w P2+3
  bra _spx
_sp1:
  stz.w P2+3
_spx:
  stz.w P1+1
  stz.w P1+2
  stz.w P2+1
  stz.w P2+2
  rts

; ------------------------------------------------------------------------------------------------ new game
InitGame:
  sep #$20
  lda.b #1
  sta.w STATE
  stz.w PAUSE
  lda.b #32
  sta.w SHIELD
  lda.b #1
  sta.w COMBO
  stz.w CATCHES
  stz.w WAVE
  stz.w MSGT
  stz.w HURT
  stz.w CAUGHT
  stz.w NEWBEST
  lda.b #40
  sta.w SPAWNT
  lda.b #24
  sta.w TEMPO
  rep #$20
  stz.w SCLO
  stz.w SCHI
  sep #$20
  ldx.w #0
_ic:
  stz.w OBJ,x
  inx
  cpx.w #64
  bne _ic
  jsr SetupPlayers
  lda.w NPLAY
  cmp.b #2
  beq _i2
  lda.b #120
  sta.w P1
_i2:
  jsr ClearMap
  rep #$20                    ; the veil along the bottom of the sky
  ldx.w #0
_iv:
  lda.w #VEIL
  sta.w MAPBUF+1664,x
  inx
  inx
  cpx.w #64
  bne _iv
  sep #$20
  lda.b #8
  jsr ReqSfx
  rts

; ------------------------------------------------------------------------------------------------ playing
DoPlay:
  sep #$20
  rep #$20
  lda.w NEW1
  ora.w NEW2
  and.w #$1000
  sep #$20
  beq _nopause
  lda.w PAUSE
  eor.b #1
  sta.w PAUSE
  beq _unpause
  ldx.w #S_PAUSED
  lda.b #$0C
  sta.w TXTATTR
  jsr DrawStr
  bra _paused
_unpause:
  ldy.w #12
  jsr ClearRow
_paused:
  lda.w PAUSE
  beq _nopause
  rts
_nopause:
  lda.w PAUSE
  beq _run
  rts
_run:
  rep #$20
  lda.w NEW1
  sta.w PNEW
  lda.w JOY1
  ldx.w #P1
  jsr PlayerStep
  rep #$20
  lda.w NEW2
  sta.w PNEW
  lda.w JOY2
  ldx.w #P2
  jsr PlayerStep
  sep #$20
  jsr ObjectsStep
  jsr Spawner
  jsr CheckWave
  jsr DrawHud
  lda.w MSGT
  beq _nm
  dec a
  sta.w MSGT
  bne _msg
  ldy.w #10
  jsr ClearRow
  bra _nm
_msg:
  lda.b #$0C
  sta.w TXTATTR
  ldx.w #S_WAVEMSG
  jsr DrawStr
  jsr PutWaveNum
_nm:
  lda.w SHIELD
  bne _alive
  jmp GameOver
_alive:
  rts

PlayerStep:                   ; A16 = pad, X = player struct, PNEW = newly pressed
  sta.w PADT
  sep #$20
  lda.w $0003,x
  bne _ps
  rts
_ps:
  lda.w PADT+1
  and.b #$02                  ; left
  beq _pl
  lda.w $0000,x
  cmp.b #11
  bcc _pl
  sec
  sbc.b #3
  sta.w $0000,x
_pl:
  lda.w PADT+1
  and.b #$01                  ; right
  beq _pr
  lda.w $0000,x
  cmp.b #229
  bcs _pr
  clc
  adc.b #3
  sta.w $0000,x
_pr:
  lda.w $0001,x               ; pulse timer
  beq _pt
  dec a
  sta.w $0001,x
_pt:
  lda.w $0002,x               ; cooldown
  beq _pc
  dec a
  sta.w $0002,x
_pc:
  lda.w PNEW+1                ; B, Y newly pressed
  and.b #$C0
  bne _pf
  lda.w PNEW                  ; A, X newly pressed
  and.b #$C0
  beq _pn
_pf:
  lda.w $0002,x
  bne _pn
  lda.b #12
  sta.w $0001,x
  lda.b #34
  sta.w $0002,x
  lda.b #1
  jsr ReqSfx
_pn:
  rts

ObjectsStep:
  sep #$20
  ldx.w #OBJ
_ol:
  sep #$20
  lda.w $0000,x
  beq _on
  cmp.b #3
  bne _of
  rep #$20                    ; bounced debris climbs away
  lda.w $0002,x
  sec
  sbc.w #$0400
  bcc _ok
  cmp.w #$1800
  bcc _ok
  sta.w $0002,x
  bra _on
_ok:
  sep #$20
  stz.w $0000,x
  bra _on
_of:
  rep #$20
  lda.w $0002,x
  clc
  adc.w $0004,x
  sta.w $0002,x
  sep #$20
  jsr ObjCollide
_on:
  rep #$20
  txa
  clc
  adc.w #8
  tax
  sep #$20
  cpx.w #OBJEND
  bne _ol
  rts

HitTest:                      ; X = object, Y = player: HIT = 0 none, 1 touch, 2 pulse zone
  stz.w HIT
  lda.w $0001,x
  sec
  sbc.w $0000,y
  bcs _hp1
  eor.b #$FF
  inc a
_hp1:
  sta.w DX
  lda.w $0003,x
  cmp.b #152
  bcc _hn
  cmp.b #198
  bcs _hn
  lda.w $0001,y               ; pulse active?
  beq _hq
  lda.w DX
  cmp.b #28
  bcs _hq
  lda.b #2
  sta.w HIT
  rts
_hq:
  lda.w $0003,x
  cmp.b #170
  bcc _hn
  lda.w DX
  cmp.b #14
  bcs _hn
  lda.b #1
  sta.w HIT
_hn:
  rts

ObjCollide:                   ; X = object
  sep #$20
  ldy.w #P1
  jsr HitTest
  lda.w HIT
  bne _oc
  lda.w P2+3
  beq _no
  ldy.w #P2
  jsr HitTest
  lda.w HIT
  bne _oc
_no:
  lda.w $0003,x               ; reached the veil without a touch
  cmp.b #198
  bcs _miss
  rts
_miss:
  lda.w $0000,x
  stz.w $0000,x
  cmp.b #1
  bne _md
  lda.b #3
  jsr DrainShield
  lda.b #5
  sta.w HURT
  bra _mc
_md:
  lda.b #2
  jsr DrainShield
  lda.b #3
  sta.w HURT
_mc:
  lda.b #1
  sta.w COMBO
  lda.b #4
  jsr ReqSfx
  rts
_oc:
  lda.w $0000,x
  cmp.b #1
  bne _debris
  stz.w $0000,x               ; caught a shard
  lda.w COMBO
  asl a
  asl a
  asl a
  asl a
  rep #$20
  and.w #$00FF
  jsr AddScore
  sep #$20
  lda.w COMBO
  inc a
  cmp.b #5
  bcc _cb
  lda.b #4
_cb:
  sta.w COMBO
  inc.w CATCHES
  inc.w CAUGHT
  lda.w CAUGHT
  cmp.b #4
  bcc _cs
  stz.w CAUGHT
  lda.b #1
  jsr HealShield
_cs:
  lda.b #2
  jsr ReqSfx
  rts
_debris:
  lda.w HIT
  cmp.b #2
  bne _dh
  lda.b #3                    ; pulse bounces it back up
  sta.w $0000,x
  rep #$20
  lda.w #$0005
  jsr AddScore
  sep #$20
  lda.b #3
  jsr ReqSfx
  rts
_dh:
  stz.w $0000,x               ; debris struck a planet
  lda.b #4
  jsr DrainShield
  lda.b #1
  sta.w COMBO
  lda.b #8
  sta.w HURT
  lda.b #5
  jsr ReqSfx
  rts

AddScore:                     ; A16 = packed BCD amount (preserves X)
  sed
  clc
  adc.w SCLO
  sta.w SCLO
  lda.w SCHI
  adc.w #0
  sta.w SCHI
  cld
  sep #$20
  rts

DrainShield:                  ; A8 = amount
  sta.w T5
  lda.w SHIELD
  sec
  sbc.w T5
  bcs _ds
  lda.b #0
_ds:
  sta.w SHIELD
  rts

HealShield:                   ; A8 = amount
  clc
  adc.w SHIELD
  cmp.b #33
  bcc _hs
  lda.b #32
_hs:
  sta.w SHIELD
  rts

Spawner:
  sep #$20
  lda.w SPAWNT
  beq _sp
  dec a
  sta.w SPAWNT
  rts
_sp:
  ldx.w #OBJ
_sf:
  lda.w $0000,x
  beq _sfree
  rep #$20
  txa
  clc
  adc.w #8
  tax
  sep #$20
  cpx.w #OBJEND
  bne _sf
  lda.b #6                    ; no free slot: try again shortly
  sta.w SPAWNT
  rts
_sfree:
  lda.w WAVE                  ; debris share grows with the wave
  asl a
  clc
  adc.b #5
  cmp.b #16
  bcc _st
  lda.b #15
_st:
  sta.w T5
  jsr Rand
  and.b #31
  cmp.w T5
  bcc _sdeb
  lda.b #1
  bra _sty
_sdeb:
  lda.b #2
_sty:
  sta.w $0000,x
  jsr Rand
  cmp.b #224
  bcc _sx1
  sec
  sbc.b #224
_sx1:
  clc
  adc.b #8
  sta.w $0001,x
  stz.w $0002,x
  lda.b #24
  sta.w $0003,x
  jsr Rand
  and.b #$1F
  sta.w T5
  stz.w T6
  rep #$20
  lda.w WAVE
  and.w #$000F
  asl a
  asl a
  asl a
  asl a
  asl a
  clc
  adc.w #$00A0
  clc
  adc.w T5
  sta.w $0004,x
  sep #$20
  lda.w WAVE                  ; next spawn: interval shrinks with the wave
  asl a
  asl a
  clc
  adc.w WAVE
  sta.w T5
  lda.b #62
  sec
  sbc.w T5
  cmp.b #20
  bcs _si
  lda.b #20
_si:
  sta.w T5
  jsr Rand
  and.b #7
  clc
  adc.w T5
  sta.w SPAWNT
  rts

CheckWave:
  sep #$20
  lda.w CATCHES
  cmp.b #8
  bcs _cw
  rts
_cw:
  stz.w CATCHES
  lda.w WAVE
  cmp.b #9
  bcs _cx
  inc a
  sta.w WAVE
_cx:
  lda.b #24
  sec
  sbc.w WAVE
  sta.w TEMPO
  lda.b #100
  sta.w MSGT
  lda.b #4
  jsr HealShield
  rep #$20
  lda.w #$0050
  jsr AddScore
  sep #$20
  lda.b #6
  jsr ReqSfx
  rts

; ------------------------------------------------------------------------------------------------ game over
GameOver:
  sep #$20
  lda.b #2
  sta.w STATE
  lda.b #90
  sta.w GOTIMER
  stz.w PAUSE
  ldx.w #0
_gc:
  stz.w OBJ,x
  inx
  cpx.w #64
  bne _gc
  rep #$20                    ; new best?
  lda.w SCHI
  cmp.w BESTHI
  bcc _gn
  bne _gy
  lda.w SCLO
  cmp.w BESTLO
  bcc _gn
  beq _gn
_gy:
  lda.w SCHI
  sta.w BESTHI
  lda.w SCLO
  sta.w BESTLO
  sep #$20
  lda.b #1
  sta.w NEWBEST
  bra _gd
_gn:
  sep #$20
_gd:
  jsr ClearMap
  lda.b #$08
  sta.w TXTATTR
  ldx.w #S_GO
  jsr DrawStr
  stz.w TXTATTR
  ldx.w #S_SC
  jsr DrawStr
  lda.b #$04
  sta.w TXTATTR
  lda.w SCHI
  jsr PutBCD8
  rep #$20
  lda.w SCLO
  jsr DrawBCD4
  stz.w TXTATTR
  ldx.w #S_BS
  jsr DrawStr
  lda.b #$04
  sta.w TXTATTR
  jsr PutBest
  lda.w NEWBEST
  beq _gp
  lda.b #$0C
  sta.w TXTATTR
  ldx.w #S_NB
  jsr DrawStr
_gp:
  lda.b #$0C
  sta.w TXTATTR
  ldx.w #S_PRESS2
  jsr DrawStr
  lda.b #7
  jsr ReqSfx
  rts

DoOver:
  sep #$20
  jsr Rand
  lda.w GOTIMER
  beq _dr
  dec a
  sta.w GOTIMER
  rts
_dr:
  rep #$20
  lda.w NEW1
  ora.w NEW2
  and.w #$1000
  sep #$20
  beq _dx
  jmp InitGame
_dx:
  rts

PutBest:                      ; draws the best score at Y
  sep #$20
  lda.w BESTHI
  jsr PutBCD8
  rep #$20
  lda.w BESTLO
  jmp DrawBCD4

; ------------------------------------------------------------------------------------------------ HUD and text
DrawHud:
  sep #$20
  stz.w TXTATTR
  ldx.w #S_SCORE
  jsr DrawStr
  lda.b #$04
  sta.w TXTATTR
  lda.w SCHI
  jsr PutBCD8
  rep #$20
  lda.w SCLO
  jsr DrawBCD4
  stz.w TXTATTR
  ldx.w #S_WAVE
  jsr DrawStrHere
  lda.b #$0C
  sta.w TXTATTR
  jsr PutWaveNum
  stz.w TXTATTR
  ldx.w #S_COMBO
  jsr DrawStrHere
  lda.b #$04
  sta.w TXTATTR
  lda.w COMBO
  jsr PutDigit
  stz.w TXTATTR
  ldx.w #S_SHIELD
  jsr DrawStr
  lda.w SHIELD
  inc a
  lsr a
  sta.w T5                    ; lit segments
  lda.w SHIELD
  cmp.b #9
  bcs _hb
  lda.b #$08                  ; low shield: magenta
  bra _hc
_hb:
  lda.b #$00
_hc:
  sta.w TXTATTR
  ldx.w #0
_hl:
  txa
  cmp.w T5
  bcc _hf
  lda.b #BAREMPTY
  bra _hp2
_hf:
  lda.b #BARFULL
_hp2:
  sta.w $0000,y
  iny
  lda.w TXTATTR
  sta.w $0000,y
  iny
  inx
  cpx.w #16
  bne _hl
  rts

PutWaveNum:                   ; two digits of WAVE+1 at Y
  sep #$20
  lda.w WAVE
  inc a
  sta.w T5
  stz.w T6
_wn:
  lda.w T5
  cmp.b #10
  bcc _wd
  sbc.b #10
  sta.w T5
  inc.w T6
  bra _wn
_wd:
  lda.w T6
  jsr PutDigit
  lda.w T5
  jmp PutDigit

PutDigit:                     ; A8 = 0..9, writes the tile at Y
  clc
  adc.b #FONTBASE+$10
  sta.w $0000,y
  iny
  lda.w TXTATTR
  sta.w $0000,y
  iny
  rts

PutBCD8:                      ; A8 = two packed digits
  pha
  lsr a
  lsr a
  lsr a
  lsr a
  jsr PutDigit
  pla
  and.b #$0F
  jmp PutDigit

DrawBCD4:                     ; A16 = four packed digits, Y = destination
  sta.w W8
  sep #$20
  lda.w W8+1
  jsr PutBCD8
  lda.w W8
  jmp PutBCD8

MapPtr:                       ; A8 = column, Y = row  ->  Y = address in MAPBUF
  rep #$20
  and.w #$00FF
  asl a
  sta.w MPT
  tya
  asl a
  asl a
  asl a
  asl a
  asl a
  asl a
  clc
  adc.w #MAPBUF
  clc
  adc.w MPT
  tay
  sep #$20
  rts

DrawStr:                      ; X = string: column, row, text..., 0. Leaves Y after the last tile, X after the string
  sep #$20
  lda.w $0000,x
  inx
  pha
  lda.w $0000,x
  inx
  rep #$20
  and.w #$00FF
  tay
  sep #$20
  pla
  phx
  jsr MapPtr
  plx
DrawStrHere:
  sep #$20
_dl:
  lda.w $0000,x
  beq _de
  inx
  sec
  sbc.b #$20
  clc
  adc.b #FONTBASE
  sta.w $0000,y
  iny
  lda.w TXTATTR
  sta.w $0000,y
  iny
  bra _dl
_de:
  inx
  rts

ClearRow:                     ; Y = row
  rep #$20
  tya
  asl a
  asl a
  asl a
  asl a
  asl a
  asl a
  clc
  adc.w #MAPBUF
  tax
  ldy.w #32
  lda.w #0
_cr:
  sta.w $0000,x
  inx
  inx
  dey
  bne _cr
  sep #$20
  rts

ClearMap:
  rep #$20
  ldx.w #0
  lda.w #0
_cm:
  sta.w MAPBUF,x
  inx
  inx
  cpx.w #2048
  bne _cm
  sep #$20
  rts

; ------------------------------------------------------------------------------------------------ random and sound requests
Rand:                         ; 16-bit Galois LFSR, 8 steps per call; returns A8 = low byte (preserves X, Y)
  phy
  rep #$20
  lda.w RNG
  ldy.w #8
_rl:
  lsr a
  bcc _rn
  eor.w #$B400
_rn:
  dey
  bne _rl
  sta.w RNG
  sep #$20
  ply
  lda.w RNG
  rts

ReqSfx:                       ; A8 = effect id; the highest id requested in a frame wins
  cmp.w SFXREQ
  bcc _rq
  sta.w SFXREQ
_rq:
  rts

SendSfx:
  sep #$20
  lda.w SFXREQ
  beq _sx2
  sta.w $2141
  lda.w TEMPO
  sta.w $2142
  lda.w SNDCNT
  inc a
  sta.w SNDCNT
  sta.w $2140
  stz.w SFXREQ
_sx2:
  rts

; ------------------------------------------------------------------------------------------------ sprites
BuildOam:
  sep #$20
  lda.w P1+3                  ; planet 1
  beq _h1
  lda.w P1
  sta.w OAMBUF
  lda.b #183
  sta.w OAMBUF+1
  stz.w OAMBUF+2
  lda.b #$30
  sta.w OAMBUF+3
  bra _bp2
_h1:
  lda.b #$F0
  sta.w OAMBUF+1
_bp2:
  lda.w P2+3                  ; planet 2
  beq _h2
  lda.w P2
  sta.w OAMBUF+4
  lda.b #183
  sta.w OAMBUF+5
  lda.b #2
  sta.w OAMBUF+6
  lda.b #$30
  sta.w OAMBUF+7
  bra _bw1
_h2:
  lda.b #$F0
  sta.w OAMBUF+5
_bw1:
  lda.b #8                    ; pulse arcs: sprites 2,3 (player 1) and 4,5 (player 2)
  sta.w T6
  ldx.w #P1
  ldy.w #8
  jsr PutWings
  lda.b #10
  sta.w T6
  ldx.w #P2
  ldy.w #16
  jsr PutWings
  ldx.w #OBJ                  ; falling objects: sprites 6..13
  ldy.w #24
_bo:
  lda.w $0000,x
  bne _bn
  lda.b #$F0
  sta.w OAMBUF+1,y
  bra _bx
_bn:
  lda.w $0001,x
  sta.w OAMBUF,y
  lda.w $0003,x
  dec a
  sta.w OAMBUF+1,y
  lda.w $0000,x
  cmp.b #1
  bne _bd
  lda.b #4
  bra _bs
_bd:
  lda.b #6
_bs:
  sta.w OAMBUF+2,y
  lda.b #$32
  sta.w OAMBUF+3,y
_bx:
  iny
  iny
  iny
  iny
  rep #$20
  txa
  clc
  adc.w #8
  tax
  sep #$20
  cpx.w #OBJEND
  bne _bo
  rts

PutWings:                     ; X = player, Y = OAM offset of its two arc sprites, T6 = sprite name
  sep #$20
  lda.w $0003,x
  beq _wh
  lda.w $0001,x
  beq _wh
  lda.w $0000,x
  cmp.b #16
  bcc _wr
  sec
  sbc.b #16
  sta.w OAMBUF,y              ; left arc
  lda.b #183
  sta.w OAMBUF+1,y
  lda.w T6
  sta.w OAMBUF+2,y
  lda.b #$30
  sta.w OAMBUF+3,y
  bra _wrr
_wr:
  lda.b #$F0
  sta.w OAMBUF+1,y
_wrr:
  lda.w $0000,x
  cmp.b #225
  bcs _wr2
  clc
  adc.b #16
  sta.w OAMBUF+4,y            ; right arc, mirrored
  lda.b #183
  sta.w OAMBUF+5,y
  lda.w T6
  sta.w OAMBUF+6,y
  lda.b #$70
  sta.w OAMBUF+7,y
  rts
_wr2:
  lda.b #$F0
  sta.w OAMBUF+5,y
  rts
_wh:
  lda.b #$F0
  sta.w OAMBUF+1,y
  sta.w OAMBUF+5,y
  rts

; ------------------------------------------------------------------------------------------------ vertical blank
VBlank:
  rep #$30
  pha
  phx
  phy
  sep #$20
  lda.w $4210
  stz.w $2102                 ; OAM <- WRAM buffer
  stz.w $2103
  stz.w $4300
  lda.b #$04
  sta.w $4301
  ldx.w #OAMBUF
  stx.w $4302
  stz.w $4304
  ldx.w #544
  stx.w $4305
  lda.b #$01
  sta.w $420B
  lda.b #$80                  ; BG1 map <- WRAM buffer
  sta.w $2115
  ldx.w #$0000
  stx.w $2116
  lda.b #$01
  sta.w $4300
  lda.b #$18
  sta.w $4301
  ldx.w #MAPBUF
  stx.w $4302
  stz.w $4304
  ldx.w #2048
  stx.w $4305
  lda.b #$01
  sta.w $420B
  stz.w $2121                 ; backdrop colour, flashing when the shield is hit
  lda.w HURT
  beq _vn
  lda.b #$28
  sta.w $2122
  lda.b #$2C
  sta.w $2122
  bra _vs
_vn:
  lda.b #$40
  sta.w $2122
  lda.b #$10
  sta.w $2122
_vs:
  lda.w SCRX
  sta.w $210F
  lda.w SCRX+1
  sta.w $210F
  lda.w SCRY
  sta.w $2110
  lda.w SCRY+1
  sta.w $2110
  lda.w SCR3
  sta.w $2111
  lda.w SCR3+1
  sta.w $2111
  lda.b #1
  sta.w FLAG
  rep #$30
  ply
  plx
  pla
  rti

ZeroByte:
  .db 0

; ------------------------------------------------------------------------------------------------ text
S_SCORE:   .db 1,1,"SCORE ",0
S_WAVE:    .db " WAVE ",0
S_COMBO:   .db "  COMBO X",0
S_SHIELD:  .db 1,2,"SHIELD ",0
S_WAVEMSG: .db 12,10,"WAVE ",0
S_PAUSED:  .db 13,12,"PAUSED",0
S_HELP1:   .db 2,14,"D-PAD MOVES   B Y A X PULSE",0
S_HELP2:   .db 2,16,"CATCH SHARDS  BOUNCE DEBRIS",0
S_HELP3:   .db 3,18,"MISSES DRAIN SHARED SHIELD",0
S_HELP4:   .db 1,20,"EVERY EIGHT SHARDS A NEW WAVE",0
S_PRESS:   .db 10,12,"PRESS START",0
S_P1:      .db 11,8,"1 PLAYER",0
S_P2:      .db 11,10,"2 PLAYERS",0
S_BEST:    .db 10,22,"BEST ",0
S_GO:      .db 11,7,"GAME OVER",0
S_SC:      .db 9,10,"SCORE ",0
S_BS:      .db 9,12,"BEST  ",0
S_NB:      .db 11,14,"NEW BEST!",0
S_PRESS2:  .db 10,17,"PRESS START",0

.bank 1 slot 0
.org 0
BgTiles:
  .incbin "data/bgtiles.bin"
BgTilesEnd:
Bg3Tiles:
  .incbin "data/bg3tiles.bin"
Map2:
  .incbin "data/map2.bin"
Map3:
  .incbin "data/map3.bin"
TitleMap:
  .incbin "data/titlemap.bin"
SpriteSheet:
  .incbin "data/sprites.bin"
Palette:
  .incbin "data/pal.bin"
SpcData:
  .incbin "sound.bin"
