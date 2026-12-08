; SPDX-License-Identifier: AGPL-3.0-or-later
; Lane Run (Atari 8-bit, .xex) and Comet Lanes (Atari 5200, .a52): one original game for the Parlor project, built from
; this file twice (the 5200 build defines A5200). Slide the ship along the bottom and dodge the rocks that fall
; through the 20x24 text screen; the fall speeds up as the score climbs. Fire starts and restarts.
; ANTIC mode 6 characters with a character set drawn by gen_chars.py; POKEY beeps. No interrupts and no OS calls
; after start-up: the frame is paced by polling VCOUNT. Assembles with ca65 (cc65). Memory layout: lane-xex.cfg / lane-5200.cfg.

.ifdef A5200
GTIA    = $C000
POKEY   = $E800
SCREEN  = $2000             ; 20x24 screen in RAM
.define TITLE_TXT "COMET LANES"
.else
GTIA    = $D000
POKEY   = $D200
SCREEN  = $4000
.define TITLE_TXT "LANE RUN"
.endif
ANTIC   = $D400

COLPF0  = GTIA + $16
COLPF1  = GTIA + $17
COLPF2  = GTIA + $18
COLPF3  = GTIA + $19
COLBK   = GTIA + $1A
TRIG0   = GTIA + $10
DMACTL  = ANTIC + $00
DLISTL  = ANTIC + $02
DLISTH  = ANTIC + $03
CHBASE  = ANTIC + $09
VCOUNT  = ANTIC + $0B
NMIEN   = ANTIC + $0E
AUDF1   = POKEY + $00
AUDC1   = POKEY + $01
POT0    = POKEY + $00
POTGO   = POKEY + $0B
IRQEN   = POKEY + $0E
SKCTL   = POKEY + $0F
PORTA   = $D300

ROCK    = $7C               ; glyph 60, colour register 1
SHIP    = 59                ; colour register 0
STAR    = $FD               ; glyph 61, colour register 3

.zeropage
px:     .res 1
state:  .res 1
tick:   .res 1
speed:  .res 1
steps:  .res 1
rnd:    .res 1
snd:    .res 1
prev:   .res 1
mvt:    .res 1
lock:   .res 1
tmp_pad:  .res 1
tmp_edge: .res 1
dig:    .res 5
src:    .res 2
dst:    .res 2

.macro PRINT row, col, str
        lda #<(SCREEN + (row) * 20 + (col))
        sta dst
        lda #>(SCREEN + (row) * 20 + (col))
        sta dst + 1
        lda #<str
        sta src
        lda #>str
        sta src + 1
        jsr PutText
.endmacro

.export Start
.segment "CODE"
Start:
        sei
        cld
        ldx #$FF
        txs
        lda #0
        sta NMIEN
        sta DMACTL
        sta IRQEN
        lda #3
        sta SKCTL
        lda #0
        sta AUDC1
        jsr ClearAll
        lda #$72
        sta COLBK
        lda #$AA
        sta COLPF0
        lda #$46
        sta COLPF1
        lda #$0E
        sta COLPF2
        lda #$94
        sta COLPF3
        lda #<DList
        sta DLISTL
        lda #>DList
        sta DLISTH
        lda #>CharSet
        sta CHBASE
        lda #$A7
        sta rnd
        lda #0
        sta state
        jsr ShowTitle
        lda #$22
        sta DMACTL

Main:   jsr WaitFrame
        jsr Sound
        jsr ReadPad             ; A = 0 none, bit0 left, bit1 right, bit7 fire
        sta tmp_pad
        and #$80
        tax                     ; X = fire now
        lda prev
        eor #$80
        and tmp_pad             ; fire pressed this frame (bit 7)
        sta tmp_edge
        lda tmp_pad
        sta prev
        lda state
        beq @title
        cmp #2
        beq @over
        jsr Play
        jmp Main
@title: lda tmp_edge
        bpl Main
        jsr NewGame
        jmp Main
@over:  lda lock
        beq @ol
        dec lock
        jmp Main
@ol:    lda tmp_edge
        bpl Main
        jsr NewGame
        jmp Main

WaitFrame:
@a:     lda VCOUNT
        cmp #124
        bcs @a
@b:     lda VCOUNT
        cmp #124
        bcc @b
        rts

; Returns A: bit0 left, bit1 right, bit7 fire.
ReadPad:
.ifdef A5200
        lda POT0                ; analog stick: about 114 centred
        ldx #0
        cmp #60
        bcs @nl
        ldx #1
@nl:    cmp #170
        bcc @nr
        ldx #2
@nr:    sta POTGO               ; start the next scan
        txa
.else
        lda PORTA
        eor #$FF
        lsr
        lsr
        and #$03                ; bit0 = left (PORTA bit 2), bit1 = right (bit 3)
.endif
        ldx TRIG0
        bne @nf
        ora #$80
@nf:    rts

Rand:   lda rnd
        lsr
        bcc @r
        eor #$B8
@r:     sta rnd
        rts

NewGame:
        lda #1
        sta state
        lda #10
        sta px
        lda #0
        sta tick
        sta steps
        sta mvt
        ldx #4
@d:     sta dig,x
        dex
        bpl @d
        lda #14
        sta speed
        jsr ClearAll
        PRINT 0, 0, sScore
        jsr ShowScore
        rts

; Clears the 480-byte screen.
ClearAll:
        lda #<SCREEN
        sta dst
        lda #>SCREEN
        sta dst + 1
        lda #0
        tay
        ldx #2
@p:     sta (dst),y
        iny
        bne @p
        inc dst + 1
        dex
        bne @p
        ldy #0
@q:     sta (dst),y
        iny
        cpy #224
        bne @q
        rts

; Copies the zero-terminated ASCII string at src to the screen at dst as colour-register-2 characters.
PutText:
        ldy #0
@l:     lda (src),y
        beq @d
        sec
        sbc #32
        ora #$80
        sta (dst),y
        iny
        bne @l
@d:     rts

ShowTitle:
        PRINT 6, 4, sTitle
        PRINT 10, 2, sSlide
        PRINT 12, 3, sDodge
        PRINT 17, 3, sPress
        rts

ShowOver:
        PRINT 9, 5, sOver
        PRINT 12, 1, sAgain
        rts

ShowScore:
        ldx #0
@s:     lda dig,x
        clc
        adc #$90
        sta SCREEN + 7,x
        inx
        cpx #5
        bne @s
        rts

AddScore:
        ldx #4
@a:     inc dig,x
        lda dig,x
        cmp #10
        bcc @done
        lda #0
        sta dig,x
        dex
        bpl @a
@done:  rts

Play:
        ; Slide one column every third frame.
        lda mvt
        beq @go
        dec mvt
        jmp @draw
@go:    lda tmp_pad
        and #1
        beq @nl
        lda px
        beq @nl
        dec px
        lda #3
        sta mvt
@nl:    lda tmp_pad
        and #2
        beq @nr
        lda px
        cmp #19
        bcs @nr
        inc px
        lda #3
        sta mvt
@nr:
@draw:  ; the ship row is rewritten every frame
        ldy #19
        lda #0
@c:     sta SCREEN + 23 * 20,y
        dey
        bpl @c
        ldy px
        lda #SHIP
        sta SCREEN + 23 * 20,y
        ; fall one row every `speed` frames
        inc tick
        lda tick
        cmp speed
        bcc @end
        lda #0
        sta tick
        ldy px                  ; a rock in the row just above the ship, in its column, is a hit
        lda SCREEN + 22 * 20,y
        cmp #ROCK
        beq @hit
        jsr Scroll
        jsr AddScore
        jsr ShowScore
        inc steps
        lda steps
        and #15
        bne @nosp
        lda speed
        cmp #5
        beq @nosp
        dec speed
@nosp:  ; a short blip on every step, pitch follows the ship
        lda px
        asl
        asl
        clc
        adc #90
        sta AUDF1
        lda #$A4
        sta AUDC1
        lda #3
        sta snd
@end:   rts
@hit:   lda #2
        sta state
        lda #60
        sta lock
        lda #$30
        sta AUDF1
        lda #$86
        sta AUDC1
        lda #24
        sta snd
        jsr ShowOver
        rts

Sound:  lda snd
        beq @q
        dec snd
        bne @q
        lda #0
        sta AUDC1
@q:     rts

; Moves rows 2..21 down one row (into 3..22) and drops fresh rocks and stars into row 2.
Scroll:
        ldx #21
@row:   lda RowLo,x
        sta src
        lda RowHi,x
        sta src + 1
        lda RowLo + 1,x
        sta dst
        lda RowHi + 1,x
        sta dst + 1
        ldy #19
@cp:    lda (src),y
        sta (dst),y
        dey
        bpl @cp
        dex
        cpx #1
        bne @row
        ldy #19                 ; clear row 2
        lda #0
@cl:    sta SCREEN + 2 * 20,y
        dey
        bpl @cl
        jsr Rand
        and #3
        beq @nor                ; three in four steps drop a rock
        jsr Rand
        jsr Mod20
        tay
        lda #ROCK
        sta SCREEN + 2 * 20,y
@nor:   jsr Rand
        and #7
        bne @nos
        jsr Rand
        jsr Mod20
        tay
        lda SCREEN + 2 * 20,y
        bne @nos
        lda #STAR
        sta SCREEN + 2 * 20,y
@nos:   rts

Mod20:  cmp #20
        bcc @ok
        sbc #20
        bcs Mod20
@ok:    rts

sTitle: .byte TITLE_TXT, 0
sSlide: .byte "SLIDE TO DODGE", 0
sDodge: .byte "THE FALLING ROCKS", 0
sPress: .byte "PRESS FIRE", 0
sOver:  .byte "GAME OVER", 0
sAgain: .byte "FIRE TO PLAY AGAIN", 0
sScore: .byte "SCORE ", 0

RowLo:  .repeat 24, i
        .byte <(SCREEN + i * 20)
        .endrepeat
RowHi:  .repeat 24, i
        .byte >(SCREEN + i * 20)
        .endrepeat

.segment "CHARS"
CharSet: .incbin "chars.bin"

.segment "DLIST"
DList:  .byte $70, $70, $70
        .byte $46
        .word SCREEN
        .repeat 23
        .byte $06
        .endrepeat
        .byte $41
        .word DList

.ifdef A5200
.segment "CARTNAME"
        .byte "  LANE RUN 5200   "
        .byte $40, $40
.segment "CARTYEAR"
        .byte $59, $59          ; BIOS checks this pair; any value accepted by the Altirra and Atari BIOS
.segment "CARTENTRY"
        .word Start
.endif
