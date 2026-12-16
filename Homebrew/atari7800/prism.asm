; SPDX-License-Identifier: AGPL-3.0-or-later
; PRISM CHASE - an original Atari 7800 game for Parlor (1-2 players, co-op).
; All code, lettering, sprites, sound and music are original work by the Parlor project,
; licensed AGPL-3.0-or-later. No third-party art or characters.
;
; Steer your prism over the rainbow field and grab gems while orbs hunt you down. Collect five
; gems to clear a level; every third gem is a power gem that turns the orbs shy for a few
; seconds so you can pop them (points double with every pop). Orbs multiply and speed up each
; level. Three lives (shared by both players), an extra life every third level, a session high
; score. The fire button dashes (short cooldown).
;
; Title: pad 1 fire = solo, pad 2 fire = two-player co-op. Console RESET returns to the title.
; MARIA 160A, zone display lists in RAM, double buffered (built while the other is shown).
; All randomness comes from one 16-bit LFSR with a fixed seed, advanced only by game events
; and by the title/game-over idle loop. NTSC 60 Hz, runs without the 7800 BIOS.

        processor 6502
        include "maria.inc"

XMIN    = 4
XMAX    = 148
YMIN    = 40
YMAX    = 208

; ---- zero page
Mode    = $40           ; 0 title, 1 play, 2 game over
Frame   = $41
Built   = $42           ; display-list buffer finished last frame (shown now)
Back    = $43           ; buffer being built
BufOff  = $44           ; 0 / 9: high-byte offset of the buffer being built
NP      = $45
Lives   = $46
Level   = $47
LvT     = $48
LvO     = $49
GemsLeft = $4A
PowCnt  = $4B
PowerT  = $4C           ; ticks of 2 frames
Combo   = $4D           ; tens of points for the next pop
ReadyT  = $4E
OverT   = $4F
TitleT  = $50
TplDirty = $51
RndLo   = $52
RndHi   = $53
RndC    = $54
NOrbs   = $55
SpdBase = $56
LifeCnt = $57
Gx      = $58
Gy      = $59
Gk      = $5A           ; 0 none, 1 gem, 2 power gem
Gt      = $5B
PX      = $5C           ; 2 bytes each
PY      = $5E
Inv     = $60
Dash    = $62
DCool   = $64
PAct    = $66
Ptr     = $68           ; 2 bytes
Tpl     = $6A           ; 2 bytes
T0      = $6C
T1      = $6D
T2      = $6E
T3      = $6F
T4      = $70
T5      = $71
T6      = $72
T7      = $73
HLo     = $74
HB1     = $75
HPg     = $76
HX      = $77
SaveX   = $78
SaveY   = $79
SvX     = $7A
SvY     = $7B
SvOv    = $7C
OIdx    = $7D
Cnt2    = $7E
DZn     = $7F
DIx     = $80
DXp     = $81
DCnt    = $82
SfxT    = $83
SfxF    = $84
SfxId   = $85
MusOn   = $86
MusStep = $87
MusT    = $88
OX      = $90           ; 6 bytes each
OY      = $96
OAcc    = $9C
OSt     = $A2           ; 0 absent, 1 chasing, 2 popped
OTim    = $A8
Dig     = $B0           ; score digits, most significant first (6)
HDig    = $B6           ; session high score (6)
ZFill   = $C0           ; 31 bytes: current list length per zone
ZBase   = $E0           ; 31 bytes: static list length per zone

        org $8000
        incbin "gfx.bin"

        org $C000
        subroutine
Reset
        sei
        cld
        ldx #$FF
        txs
        lda #$07
        sta INPTCTRL
        lda #$00
        sta CTRL                ; MARIA DMA off while we set up
        ldx #$40                ; clear zero page RAM $40-$FF
.z      sta $00,x
        inx
        bne .z
        ldx #0                  ; clear RAM $1800-$27FF (no subroutine calls: this wipes the stack page)
.c      sta $1800,x
        sta $1900,x
        sta $1A00,x
        sta $1B00,x
        sta $1C00,x
        sta $1D00,x
        sta $1E00,x
        sta $1F00,x
        sta $2000,x
        sta $2100,x
        sta $2200,x
        sta $2300,x
        sta $2400,x
        sta $2500,x
        sta $2600,x
        sta $2700,x
        inx
        bne .c
        ldx #0                  ; the two display-list-lists
.d      lda DllImg,x
        sta $1800,x
        inx
        cpx #186
        bne .d
        lda #$E1                ; fixed seed
        sta RndLo
        lda #$AC
        sta RndHi
        lda #1
        sta Built
        sta NP
        jsr EnterTitle
        lda #$40
        sta CTRL                ; DMA on

        subroutine
Main
.w1     bit MSTAT               ; wait for the picture to start...
        bmi .w1
.w2     bit MSTAT               ; ...then for vertical blank
        bpl .w2
        inc Frame
        jsr ShowBuf
        jsr RotPal
        jsr Sound
        jsr Update
        jsr Build
        lda Back
        sta Built
        jmp Main

; ---- show the buffer finished last frame, pick the other one to build
        subroutine
ShowBuf
        ldx Built
        lda DppLo,x
        sta DPPL
        lda #$18
        sta DPPH
        txa
        eor #1
        sta Back
        tax
        lda BufOffTab,x
        sta BufOff
        rts
DppLo   .byte $00,$60
BufOffTab .byte 0,9

; ---- mode setup
        subroutine
EnterTitle
        lda #0
        sta Mode
        sta SfxT
        sta AUDV0
        sta PowerT
        lda #30
        sta TitleT
        lda #2
        sta TplDirty
        lda #1
        sta MusOn
        sta MusT
        lda #<PalTitle
        sta Ptr
        lda #>PalTitle
        sta Ptr+1
        jsr LoadPal
        ldx #30
.l      lda LenTitle,x
        sta ZBase,x
        dex
        bpl .l
        rts

        subroutine
EnterGameData
        lda #2
        sta TplDirty
        lda #1
        sta MusOn
        sta MusT
        lda #<PalGame
        sta Ptr
        lda #>PalGame
        sta Ptr+1
        jsr LoadPal
        ldx #30
.l      lda LenGame,x
        sta ZBase,x
        dex
        bpl .l
        rts

; ---- Ptr -> (register, value) pairs, 0 ends
        subroutine
LoadPal
        ldy #0
.l      lda (Ptr),y
        beq .d
        tax
        iny
        lda (Ptr),y
        sta $00,x
        iny
        bne .l
.d      rts

; ---- palette rotation (vertical blank)
        subroutine
RotPal
        lda Frame
        lsr
        lsr
        sta T0
        ldy #5
.b      tya
        asl
        sta T1
        tya
        clc
        adc T1                  ; 3 * band
        clc
        adc T0
        and #15
        tax
        lda RainDark,x
        ldx BandReg,y
        sta $00,x
        dey
        bpl .b
        lda Frame
        lsr
        and #15
        tax
        lda RainBright,x
        sta $2D                 ; palette 3 colour 1: flash colour (power gem, shy orbs)
        lda Mode
        bne .r
        lda T0                  ; title lettering shimmer, palettes 0-2
        and #15
        tax
        lda RainBright,x
        sta $21
        txa
        clc
        adc #5
        and #15
        tax
        lda RainBright,x
        sta $25
        txa
        clc
        adc #5
        and #15
        tax
        lda RainBright,x
        sta $29
.r      rts
BandReg .byte $31,$32,$33,$35,$36,$37

; ---- random byte (clobbers A only)
        subroutine
Rand
        lda #8
        sta RndC
.l      lsr RndHi
        ror RndLo
        bcc .n
        lda RndHi
        eor #$B4
        sta RndHi
.n      dec RndC
        bne .l
        lda RndLo
        rts

; ======================================================================= update
        subroutine
Update
        lda SWCHB               ; console RESET returns to the title
        and #1
        bne .nr
        lda Mode
        beq .nr
        jmp EnterTitle
.nr     lda Mode
        bne .m1
        jmp UpdTitle
.m1     cmp #1
        bne .m2
        jmp UpdPlay
.m2     jmp UpdOver

        subroutine
UpdTitle
        jsr Rand
        lda TitleT
        beq CheckFire
        dec TitleT
        rts

        subroutine
UpdOver
        jsr Rand
        lda OverT
        beq CheckFire
        dec OverT
        rts

        subroutine
CheckFire
        lda INPT4
        bmi .n4
        lda #1
        sta NP
        jmp StartGame
.n4     lda INPT5
        bmi .none
        lda #2
        sta NP
        jmp StartGame
.none   rts

        subroutine
StartGame
        ldx #5
        lda #0
.sg     sta Dig,x
        dex
        bpl .sg
        lda #3
        sta Lives
        lda #1
        sta Level
        sta LvO
        sta Mode
        sta PAct
        lda #0
        sta LvT
        sta PowCnt
        sta LifeCnt
        sta PAct+1
        lda NP
        cmp #2
        bne .one
        lda #1
        sta PAct+1
.one    jsr EnterGameData
        jsr LevelInit
        lda #8
        jsr Sfx
        rts

        subroutine
LevelInit
        ldx Level
        cpx #9
        bcc .a
        ldx #8
.a      lda OrbCount-1,x
        sta NOrbs
        ldx Level
        cpx #13
        bcc .b
        ldx #12
.b      lda SpdTab-1,x
        sta SpdBase
        lda #5
        sta GemsLeft
        lda #75
        sta ReadyT
        jsr ResetPos
        jmp SpawnGem

        subroutine
ResetPos
        lda #56
        sta PX
        lda #92
        sta PX+1
        lda #124
        sta PY
        sta PY+1
        lda #0
        sta Dash
        sta Dash+1
        sta DCool
        sta DCool+1
        sta PowerT
        lda #110
        sta Inv
        sta Inv+1
        ldx #5
.o      lda #0
        cpx NOrbs
        bcs .off
        lda #1
.off    sta OSt,x
        lda CornX,x
        sta OX,x
        lda CornY,x
        sta OY,x
        txa
        asl
        asl
        asl
        asl
        asl
        sta OAcc,x
        dex
        bpl .o
        rts

        subroutine
SpawnGem
        inc PowCnt
        lda PowCnt
        cmp #3
        bcc .norm
        lda #0
        sta PowCnt
        lda #2
        sta Gk
        lda #255
        sta Gt
        jmp .pos
.norm   lda #1
        sta Gk
.pos    jsr Rand
        cmp #137
        bcc .x1
        sbc #137
.x1     clc
        adc #XMIN
        sta Gx
        jsr Rand
        cmp #169
        bcc .y1
        sbc #169
.y1     clc
        adc #YMIN
        sta Gy
        rts

; ---- playing
        subroutine
UpdPlay
        lda ReadyT
        beq .nr
        dec ReadyT
.nr     ldx #0
        jsr UpdPlayer
        ldx #1
        jsr UpdPlayer
        lda ReadyT
        bne .noorb
        jsr UpdOrbs
.noorb  jsr GemCollide
        lda Mode
        cmp #1
        bne .out
        jsr OrbCollide
        lda Mode
        cmp #1
        bne .out
        ldx #1
.t      lda Inv,x
        beq .ti
        dec Inv,x
.ti     dex
        bpl .t
        lda Frame
        and #1
        bne .np
        lda PowerT
        beq .np
        dec PowerT
.np     lda Gk
        cmp #2
        bne .out
        dec Gt
        bne .out
        jsr SpawnGem
.out    rts

; ---- X = player
        subroutine
UpdPlayer
        lda PAct,x
        bne .act
        rts
.act
        lda DCool,x
        beq .nc
        dec DCool,x
.nc     lda Dash,x
        beq .nd
        dec Dash,x
.nd     lda INPT4,x
        bmi .nofire
        lda DCool,x
        bne .nofire
        lda #8
        sta Dash,x
        lda #60
        sta DCool,x
        lda #6
        jsr Sfx
.nofire lda #2
        sta T0
        lda #3
        sta T1
        lda Dash,x
        beq .ns
        lda #4
        sta T0
        lda #6
        sta T1
.ns     cpx #0
        bne .p2
        lda SWCHA
        lsr
        lsr
        lsr
        lsr
        jmp .j
.p2     lda SWCHA
        and #$0F
.j      sta T2
        lsr T2                  ; up
        bcs .nu
        lda PY,x
        sec
        sbc T1
        cmp #YMIN
        bcs .u1
        lda #YMIN
.u1     sta PY,x
.nu     lsr T2                  ; down
        bcs .ndn
        lda PY,x
        clc
        adc T1
        cmp #YMAX+1
        bcc .d1
        lda #YMAX
.d1     sta PY,x
.ndn    lsr T2                  ; left
        bcs .nl
        lda PX,x
        sec
        sbc T0
        cmp #XMIN
        bcs .l1
        lda #XMIN
.l1     sta PX,x
.nl     lsr T2                  ; right
        bcs .ret
        lda PX,x
        clc
        adc T0
        cmp #XMAX+1
        bcc .r1
        lda #XMAX
.r1     sta PX,x
.ret    rts

; ---- carry set when the 8x16 sprites at (T0,T1) and (T2,T3) overlap; keeps X and Y
        subroutine
Hit
        lda T0
        sec
        sbc T2
        bcs .h1
        eor #$FF
        adc #1
.h1     cmp #7
        bcs .no
        lda T1
        sec
        sbc T3
        bcs .h2
        eor #$FF
        adc #1
.h2     cmp #13
        bcs .no
        sec
        rts
.no     clc
        rts

        subroutine
GemCollide
        lda Gk
        beq .out
        ldx #1
.p      lda PAct,x
        beq .nx
        lda PX,x
        sta T0
        lda PY,x
        sta T1
        lda Gx
        sta T2
        lda Gy
        sta T3
        jsr Hit
        bcs .got
.nx     dex
        bpl .p
.out    rts
.got    lda Gk
        cmp #2
        beq .pw
        lda #5
        jsr AddScore
        lda #1
        jsr Sfx
        jmp .after
.pw     lda #10
        jsr AddScore
        lda #150
        sta PowerT
        lda #2
        sta Combo
        lda #2
        jsr Sfx
.after  dec GemsLeft
        beq LevelClear
        jmp SpawnGem

        subroutine
LevelClear
        lda Level
        cmp #21
        bcc .b
        lda #20
.b      sta T0
        asl
        asl
        clc
        adc T0
        asl                     ; level * 10 tens
        jsr AddScore
        lda Level
        cmp #99
        bcs .nolv
        inc Level
        inc LvO
        lda LvO
        cmp #10
        bcc .nolv
        lda #0
        sta LvO
        inc LvT
.nolv   inc LifeCnt
        lda LifeCnt
        cmp #3
        bcc .nl
        lda #0
        sta LifeCnt
        lda Lives
        cmp #5
        bcs .nl
        inc Lives
.nl     lda #5
        jsr Sfx
        jmp LevelInit

        subroutine
OrbCollide
        ldy #1
.pl     lda PAct,y
        beq .npl
        ldx #5
.or     lda OSt,x
        cmp #1
        bne .no
        lda PX,y
        sta T0
        lda PY,y
        sta T1
        lda OX,x
        sta T2
        lda OY,x
        sta T3
        jsr Hit
        bcc .no
        lda PowerT
        beq .hurt
        lda #2                  ; pop
        sta OSt,x
        lda #150
        sta OTim,x
        lda Combo
        jsr AddScore
        lda Combo
        cmp #128
        bcs .cb
        asl
        sta Combo
.cb     lda #3
        jsr Sfx
        jmp .no
.hurt   lda Inv,y
        bne .no
        jmp LoseLife
.no     dex
        bpl .or
.npl    dey
        bpl .pl
        rts

        subroutine
LoseLife
        dec Lives
        beq .dead
        lda #4
        jsr Sfx
        lda #75
        sta ReadyT
        jmp ResetPos
.dead   lda #2
        sta Mode
        lda #80
        sta OverT
        lda #0
        sta MusOn
        sta AUDV1
        sta PowerT
        jsr HiUpdate
        lda #7
        jsr Sfx
        rts

        subroutine
HiUpdate
        ldx #0
.c      lda Dig,x
        cmp HDig,x
        bne .d
        inx
        cpx #6
        bne .c
        rts
.d      bcc .no
        ldx #5
.cp     lda Dig,x
        sta HDig,x
        dex
        bpl .cp
.no     rts

; ---- A = tens of points to add (keeps X and Y)
        subroutine
AddScore
        stx SaveX
        sty SaveY
        clc
        adc Dig+4
        sta Dig+4
        ldx #4
.l      lda Dig,x
        cmp #10
        bcc .n
        sbc #10
        sta Dig,x
        cpx #0
        beq .n
        dex
        inc Dig,x
        inx
        jmp .l
.n      dex
        bpl .l
        ldx SaveX
        ldy SaveY
        rts

; ---- orbs
        subroutine
UpdOrbs
        ldx #5
.o      lda OSt,x
        beq .nx
        cmp #2
        beq .dead
        lda OSpdAdd,x
        clc
        adc SpdBase
        bcc .sp
        lda #255
.sp     ldy PowerT
        beq .s2
        lsr                     ; shy orbs are slow
.s2     clc
        adc OAcc,x
        sta OAcc,x
        bcc .nx
        jsr OrbStep
.nx     dex
        bpl .o
        rts
.dead   dec OTim,x
        bne .nx
        jsr Rand
        and #3
        tay
        lda CornX,y
        sta OX,x
        lda CornY,y
        sta OY,x
        lda #1
        sta OSt,x
        jmp .nx

; ---- X = orb: one step toward (or, while shy, away from) the nearest player
        subroutine
OrbStep
        lda PX
        sta T4
        lda PY
        sta T5
        lda PAct+1
        beq .tgt
        lda OX,x
        sec
        sbc PX
        bcs .a1
        eor #$FF
        adc #1
.a1     sta T6
        lda OY,x
        sec
        sbc PY
        bcs .a2
        eor #$FF
        adc #1
.a2     lsr
        clc
        adc T6
        sta T6
        lda OX,x
        sec
        sbc PX+1
        bcs .a3
        eor #$FF
        adc #1
.a3     sta T7
        lda OY,x
        sec
        sbc PY+1
        bcs .a4
        eor #$FF
        adc #1
.a4     lsr
        clc
        adc T7
        cmp T6
        bcs .tgt
        lda PX+1
        sta T4
        lda PY+1
        sta T5
.tgt    lda T4
        sec
        sbc OX,x
        bcs .b1
        eor #$FF
        adc #1
.b1     sta T6                  ; |dx|
        lda T5
        sec
        sbc OY,x
        bcs .b2
        eor #$FF
        adc #1
.b2     sta T7                  ; |dy|
        lda #1
        sta T2                  ; move in x
        sta T3                  ; move in y
        txa
        and #1
        beq .both               ; even orbs chase on both axes
        lda T7                  ; odd orbs take only the longer axis
        lsr
        cmp T6
        bcc .xonly
        lda #0
        sta T2
        jmp .both
.xonly  lda #0
        sta T3
.both   lda #0
        ldy PowerT
        beq .d0
        lda #1
.d0     sta T0                  ; 0 chase, 1 flee
        lda T2
        beq .ydo
        lda OX,x
        cmp T4
        beq .ydo
        bcc .xl
        lda T0
        bne .xi
        dec OX,x
        jmp .ydo
.xi     inc OX,x
        jmp .ydo
.xl     lda T0
        bne .xd
        inc OX,x
        jmp .ydo
.xd     dec OX,x
.ydo    lda T3
        beq .clamp
        lda T0
        bne .yfl
        lda T7
        cmp #2
        bcc .clamp
.yfl    lda OY,x
        cmp T5
        beq .clamp
        bcc .yl
        lda T0
        bne .yi
        dec OY,x
        dec OY,x
        jmp .clamp
.yi     inc OY,x
        inc OY,x
        jmp .clamp
.yl     lda T0
        bne .yd
        inc OY,x
        inc OY,x
        jmp .clamp
.yd     dec OY,x
        dec OY,x
.clamp  lda OX,x
        cmp #XMIN
        bcs .c1
        lda #XMIN
.c1     cmp #XMAX+1
        bcc .c2
        lda #XMAX
.c2     sta OX,x
        lda OY,x
        cmp #YMIN
        bcs .c3
        lda #YMIN
.c3     cmp #YMAX+1
        bcc .c4
        lda #YMAX
.c4     sta OY,x
        rts

; ======================================================================= sound
; channel 0: sound effects, channel 1: the music loop
Sfx
        stx SvX
        sty SvY
        tax
        lda SfxT
        beq .go
        ldy SfxId
        lda SfxPri,y
        cmp SfxPri,x
        beq .go
        bcs .no
.go     stx SfxId
        lda SfxLen,x
        sta SfxT
        lda SfxF0,x
        sta SfxF
.no     ldx SvX
        ldy SvY
        rts

        subroutine
Sound
        lda SfxT
        beq .sq
        dec SfxT
        ldx SfxId
        lda SfxCt,x
        sta AUDC0
        lda SfxF
        and #31
        sta AUDF0
        lda SfxF
        clc
        adc SfxDF,x
        sta SfxF
        lda SfxT
        cmp SfxV,x
        bcc .v
        lda SfxV,x
.v      sta AUDV0
        jmp .music
.sq     lda #0
        sta AUDV0
.music  lda MusOn
        beq .mute
        dec MusT
        bne .done
        lda PowerT
        beq .n1
        lda #6
        jmp .n2
.n1     lda #10
.n2     sta MusT
        ldx MusStep
        inx
        txa
        and #31
        sta MusStep
        tax
        lda MusTab,x
        beq .rest
        ldy PowerT
        beq .np
        lsr                     ; power: an octave up and faster
.np     sta AUDF1
        lda #12
        sta AUDC1
        lda #5
        sta AUDV1
.done   rts
.rest   lda #0
        sta AUDV1
        rts
.mute   lda #0
        sta AUDV1
        rts

; ======================================================================= display lists
; X = zone: Ptr = list address in the buffer being built (keeps X and Y)
        subroutine
ZoneAddr
        lda ZLo,x
        sta Ptr
        lda ZHi,x
        clc
        adc BufOff
        sta Ptr+1
        rts

; append header (HLo,HB1,HPg,HX) to the list of zone X
        subroutine
AddHdr
        lda ZLo,x
        sta Ptr
        lda ZHi,x
        clc
        adc BufOff
        sta Ptr+1
        ldy ZFill,x
        cpy #44
        bcs .full
        lda HLo
        sta (Ptr),y
        iny
        lda HB1
        sta (Ptr),y
        iny
        lda HPg
        sta (Ptr),y
        iny
        lda HX
        sta (Ptr),y
        iny
        lda #0
        sta (Ptr),y
        iny
        sta (Ptr),y
        dey
        tya
        sta ZFill,x
.full   rts

        subroutine
Build
        lda TplDirty
        beq .trunc
        dec TplDirty
        jsr CopyTpl
        jmp .tdone
.trunc  jsr Truncate
.tdone  lda Mode
        bne .g
        jmp BuildTitle
.g      jsr BuildHud
        jsr DrawSprites
        jmp Overlays

; full template copy for zones 2-28 (first frames after a mode change; fills both buffers)
        subroutine
CopyTpl
        lda Mode
        bne .g
        lda #<(TitleDL+32)
        sta Tpl
        lda #>(TitleDL+32)
        sta Tpl+1
        jmp .go
.g      lda #<(GameDL+32)
        sta Tpl
        lda #>(GameDL+32)
        sta Tpl+1
.go     ldx #2
.zone   jsr ZoneAddr
        ldy #9
.cp     lda (Tpl),y
        sta (Ptr),y
        dey
        bpl .cp
        lda ZBase,x
        sta ZFill,x
        lda Tpl
        clc
        adc #16
        sta Tpl
        bcc .nc
        inc Tpl+1
.nc     inx
        cpx #29
        bne .zone
        rts

; every other frame: cut each list back to its static headers
        subroutine
Truncate
        ldx #2
.z      jsr ZoneAddr
        lda ZBase,x
        sta ZFill,x
        tay
        lda #0
        sta (Ptr),y
        iny
        sta (Ptr),y
        inx
        cpx #29
        bne .z
        rts

        subroutine
BuildTitle
        lda Frame
        and #$20
        beq .on
        lda #0
        jmp .set
.on     lda #$E2
.set    sta T0
        ldx #14
        jsr BlinkZone
        ldx #15
        jsr BlinkZone
        ldx #17
        jsr BlinkZone
        ldx #18
        jsr BlinkZone
        lda #20
        sta DZn
        lda #6
        sta DIx
        lda #72
        sta DXp
        jmp AddDigits

        subroutine
BlinkZone
        jsr ZoneAddr
        ldy #1
        lda T0
        sta (Ptr),y
        rts

; one HUD digit: A = digit, DZn = zone, DXp = x
        subroutine
AddDigit
        asl
        clc
        adc #COL_DIG
        sta HLo
        lda #$FE
        sta HB1
        lda #HUDPG
        sta HPg
        lda DXp
        sta HX
        ldx DZn
        jmp AddHdr

; six digits from Dig[DIx...]
        subroutine
AddDigits
        lda #6
        sta DCnt
.l      ldy DIx
        lda Dig,y
        jsr AddDigit
        inc DIx
        lda DXp
        clc
        adc #8
        sta DXp
        dec DCnt
        bne .l
        rts

        subroutine
BuildHud
        lda #3
        sta DZn
        lda #0
        sta DIx
        lda #48
        sta DXp
        jsr AddDigits
        lda #132
        sta DXp
        lda LvT
        jsr AddDigit
        lda #140
        sta DXp
        lda LvO
        jsr AddDigit
        lda #4
        sta DZn
        lda #6
        sta DIx
        lda #24
        sta DXp
        jsr AddDigits
        ldx Lives
        beq .nol
        cpx #6
        bcc .lv
        ldx #5
.lv     lda LiveCol,x
        sta HLo
        lda LiveB1,x
        sta HB1
        lda #HUDPG
        sta HPg
        lda #100
        sta HX
        ldx #4
        jsr AddHdr
.nol    rts

; A = y line; HLo, HB1, HX set. Writes a 16-line sprite header into 2-3 zones.
        subroutine
AddSprite
        sta T4
        lsr
        lsr
        lsr
        sta T5
        lda T4
        and #7
        sta T6
        clc
        adc #HUDPG
        sta HPg
        lda #3
        ldy T6
        bne .z3
        lda #2
.z3     sta T7
.k      ldx T5
        jsr AddHdr
        lda HPg
        sec
        sbc #8
        sta HPg
        inc T5
        dec T7
        bne .k
        rts

        subroutine
DrawSprites
        lda Gk
        beq .noitem
        cmp #2
        bne .gem
        lda Gt
        cmp #60
        bcs .pshow
        lda Frame
        and #4
        beq .noitem
.pshow  lda #COL_POWER
        sta HLo
        lda #$7E
        sta HB1
        jmp .itemgo
.gem    lda #COL_GEM
        sta HLo
        lda #$DE
        sta HB1
.itemgo lda Gx
        sta HX
        lda Gy
        jsr AddSprite
.noitem ldx #0
.ol     lda OSt,x
        beq .onx
        cmp #2
        beq .pop
        lda Frame
        lsr
        lsr
        lsr
        sta T4
        txa
        clc
        adc T4
        and #1
        beq .fa
        lda #COL_ORBB
        jmp .fs
.fa     lda #COL_ORBA
.fs     sta HLo
        lda #$5E
        ldy PowerT
        beq .pal
        lda #$7E
        cpy #36
        bcs .pal
        lda Frame
        and #4
        beq .pal
        lda #$5E
.pal    sta HB1
        jmp .draw
.pop    lda OTim,x
        cmp #138
        bcc .onx
        lda #COL_BURST
        sta HLo
        lda #$7E
        sta HB1
.draw   lda OX,x
        sta HX
        stx OIdx
        lda OY,x
        jsr AddSprite
        ldx OIdx
.onx    inx
        cpx #6
        bne .ol
        ldx #0
.pl     lda PAct,x
        beq .pnx
        lda Inv,x
        beq .pshw
        lda Frame
        and #4
        beq .pnx
.pshw   lda #COL_PRISM
        sta HLo
        lda PalByte,x
        sta HB1
        lda PX,x
        sta HX
        stx OIdx
        lda PY,x
        jsr AddSprite
        ldx OIdx
.pnx    inx
        cpx #2
        bne .pl
        rts

        subroutine
Overlays
        lda Mode
        cmp #2
        beq .over
        lda ReadyT
        beq .none
        ldy #OV_READY
        jmp AddOv2
.none   rts
.over   ldy #OV_OVER
        jsr AddOv2
        lda OverT
        bne .no2
        lda Frame
        and #$20
        bne .no2
        ldy #OV_FIRE
        jmp AddOv2
.no2    rts

; two zone headers from OvTab at Y
        subroutine
AddOv2
        lda #2
        sta Cnt2
.l      lda OvTab,y
        sta DZn
        iny
        lda OvTab,y
        sta HLo
        iny
        lda OvTab,y
        sta HB1
        iny
        lda OvTab,y
        sta HPg
        iny
        lda OvTab,y
        sta HX
        iny
        sty SvOv
        ldx DZn
        jsr AddHdr
        ldy SvOv
        dec Cnt2
        bne .l
        rts

; ======================================================================= tables
        include "tables.inc"
        include "palettes.inc"

PalByte .byte $1E,$3E           ; palette 0 / 1, 2 bytes wide
CornX   .byte 4,148,148,4,76,76
CornY   .byte 40,208,40,208,40,208
OSpdAdd .byte 0,6,12,18,24,30
OrbCount .byte 2,3,3,4,4,5,5,6
SpdTab  .byte 85,96,107,118,129,140,151,162,173,184,195,206

;            id: -  gem  pow  pop  hit  lvl  dash over start
SfxCt   .byte 0,   4,   4,   8,   7,   12,  8,   12,  12
SfxF0   .byte 0,   14,  20,  2,   18,  15,  0,   3,   19
SfxDF   .byte 0,   $FF, $FF, 1,   1,   $FF, 2,   1,   $FF
SfxLen  .byte 0,   8,   14,  12,  24,  10,  6,   28,  10
SfxV    .byte 0,   12,  12,  13,  14,  14,  8,   14,  11
SfxPri  .byte 0,   2,   3,   2,   5,   4,   1,   6,   4

; AUDC 12 frequency is 5240 / (F + 1) Hz (measured in the core): A minor pentatonic riff, 32 steps
MusTab  .byte 23,0,19,15,23,0,19,12,17,0,15,12,17,0,15,11
        .byte 23,19,15,19,12,15,19,15,11,0,12,15,9,0,11,12

DllImg  incbin "dll.bin"
TitleDL incbin "dl_title.bin"
GameDL  incbin "dl_game.bin"

        subroutine
Null    rti

        org $FFFA
        .word Null
        .word Reset
        .word Null
