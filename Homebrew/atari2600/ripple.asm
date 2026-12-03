; SPDX-License-Identifier: AGPL-3.0-or-later
; RIPPLE DUEL - an original 2-player Atari 2600 test cartridge for Parlor.
; All code, sprites, lettering and sound are original work by the Parlor
; project, licensed AGPL-3.0-or-later. No third-party art or characters.
;
; Title screen: scrolling colour bars and the words RIPPLE / DUEL drawn with an
; asymmetric playfield. Press either fire button to start. In play, joystick 1
; steers the diamond, joystick 2 steers the ring; each fire button plays its own
; tone; touching flashes the walls. Console RESET returns to the title.
; NTSC, 262 lines, 60 Hz. RAM is cleared at boot; nothing is read uninitialised.

        processor 6502
        include "tia.inc"

        ifnconst STARTMODE
STARTMODE = 0
        endif
XMIN    = 20
XMAX    = 130
YMIN    = 4
YMAX    = 84

        seg.u vars
        org $80
Mode    ds 1            ; 0 title, 1 play
Frame   ds 1
Idx     ds 1
Scroll  ds 1
PX      ds 2
PY      ds 2
Snd     ds 2
Flash   ds 1
G0      ds 1
G1      ds 1
CC      ds 1
Tmp     ds 1

        seg code
        org $F000

Reset
        sei
        cld
        ldx #0
        txa
        tay
.clr    dex
        txs
        pha
        bne .clr
        jsr InitGame

MainLoop
        sta WSYNC
        lda #2
        sta VBLANK
        sta VSYNC
        sta WSYNC
        sta WSYNC
        sta WSYNC
        lda #0
        sta VSYNC
        lda #43
        sta TIM64T
        inc Frame
        lda Frame
        and #1
        bne .noscr
        inc Scroll
.noscr
        lda Mode
        bne .playvb

        ; ---- title vblank
        lda #0
        sta CTRLPF
        sta PF0
        sta PF1
        sta PF2
        jmp .vbdone

.playvb ; ---- play vblank: colours, playfield, sprite positions
        lda #1
        sta CTRLPF
        lda #$F0
        sta PF0
        lda #0
        sta PF1
        sta PF2
        sta NUSIZ0
        sta NUSIZ1
        lda #$AE
        sta COLUP0
        lda #$4E
        sta COLUP1
        lda #$0A
        ldx Flash
        beq .nf
        lda #$0E
.nf     sta COLUPF
        lda PX
        ldx #0
        jsr PosObj
        lda PX+1
        ldx #1
        jsr PosObj
        sta WSYNC
        sta HMOVE
        sta CXCLR
.vbdone
.vbwait lda INTIM
        bne .vbwait
        sta WSYNC
        lda #0
        sta VBLANK

        lda Mode
        bne .pk
        jmp TitleKernel
.pk     jmp PlayKernel

        ; ================= overscan and game logic
Overscan
        lda #2
        sta VBLANK
        lda #35
        sta TIM64T
        lda Mode
        beq .titlein

        ; ---- play: movement
        lda SWCHA
        lsr
        lsr
        lsr
        lsr
        ldx #0
        jsr Move
        lda SWCHA
        and #$0F
        ldx #1
        jsr Move
        lda CXPPMM
        bpl .nocol
        lda #8
        sta Flash
.nocol  lda Flash
        beq .noflash
        dec Flash
.noflash
        lda SWCHB               ; console RESET returns to the title
        lsr
        bcs .noreset
        jsr InitGame
.noreset
        jmp .fire

.titlein
        lda INPT4
        and INPT5
        bmi .fire
        lda #1
        sta Mode
        lda #14
        sta Snd

.fire   ldx #1
.fl     lda INPT4,x
        bmi .nofire
        lda Snd,x
        bne .nofire
        lda #14
        sta Snd,x
.nofire dex
        bpl .fl

        ldx #1                  ; sound: volume fades, pitch slides
.sl     lda Snd,x
        beq .off
        dec Snd,x
        sta AUDV0,x
        asl
        clc
        adc #4
        sta AUDF0,x
        lda ChanTab,x
        sta AUDC0,x
        jmp .snx
.off    lda #0
        sta AUDV0,x
.snx    dex
        bpl .sl

.ovwait lda INTIM
        bne .ovwait
        jmp MainLoop

        ; ================= subroutines
InitGame
        lda #STARTMODE
        sta Mode
        sta Flash
        lda #44
        sta PX
        lda #108
        sta PX+1
        lda #44
        sta PY
        sta PY+1
        rts

; A = low nibble of SWCHA (0 = pressed: bit3 right, 2 left, 1 down, 0 up), X = player
Move
        sta Tmp
        lsr Tmp
        bcs .nu
        lda PY,x
        cmp #YMAX
        bcs .nu
        inc PY,x
.nu     lsr Tmp
        bcs .nd
        lda PY,x
        cmp #YMIN+1
        bcc .nd
        dec PY,x
.nd     lsr Tmp
        bcs .nl
        lda PX,x
        cmp #XMIN+2
        bcc .nl
        dec PX,x
        dec PX,x
.nl     lsr Tmp
        bcs .nr
        lda PX,x
        cmp #XMAX
        bcs .nr
        inc PX,x
        inc PX,x
.nr     rts

; A = x pixel, X = object (0/1). Classic divide-by-15 coarse+fine positioning.
PosObj
        sec
        sta WSYNC
.d15    sbc #15
        bcs .d15
        eor #7
        asl
        asl
        asl
        asl
        sta HMP0,x
        sta RESP0,x
        rts

; X = 2-line units; Idx = first palette index. Consumes 2 WSYNCs per unit.
Bars
.b      lda Idx
        and #15
        tay
        lda Pal,y
        sta WSYNC
        sta COLUBK
        sta WSYNC
        inc Idx
        dex
        bne .b
        rts

        ; ================= title kernel (192 WSYNCs)
        MAC TLINE
        sta WSYNC
        lda TCol,y
        sta COLUPF
        lda {1}L0,y
        sta PF0
        lda {1}L1,y
        sta PF1
        lda {1}L2,y
        sta PF2
        ldx {1}R0,y
        stx PF0
        lda {1}R1,y
        sta PF1
        lda {1}R2,y
        nop
        nop
        sta PF2
        ENDM

        MAC GAP         ; {1} lines, clears the playfield first
        sta WSYNC
        lda #0
        sta PF0
        sta PF1
        sta PF2
        lda #$72
        sta COLUBK
        ldx #{1}-1
.g      sta WSYNC
        dex
        bne .g
        ENDM

TitleKernel
        lda Scroll
        sta Idx
        ldx #12
        jsr Bars                ; 24 lines
        GAP 8
        ldy #0
.rrow   TLINE R
        TLINE R
        TLINE R
        TLINE R
        iny
        cpy #7
        beq .rdone
        jmp .rrow
.rdone                          ; 28 lines
        GAP 12
        ldy #0
.drow   TLINE D
        TLINE D
        TLINE D
        TLINE D
        iny
        cpy #7
        beq .ddone
        jmp .drow
.ddone                          ; 28 lines
        GAP 8
        lda Scroll
        eor #$FF
        sta Idx
        ldx #42
        jsr Bars                ; 84 lines
        jmp Overscan

        ; ================= play kernel (192 WSYNCs)
PlayKernel
        ldx #94
.k      sta WSYNC               ; line A: build this unit's graphics
        txa
        sec
        sbc PY
        cmp #8
        bcs .n0
        tay
        lda Spr0,y
        jmp .w0
.n0     lda #0
.w0     sta G0
        txa
        sec
        sbc PY+1
        cmp #8
        bcs .n1
        tay
        lda Spr1,y
        jmp .w1
.n1     lda #0
.w1     sta G1
        sta WSYNC               ; line B: show it, compute the next band colour
        lda G0
        sta GRP0
        lda G1
        sta GRP1
        lda CC
        sta COLUBK
        txa
        lsr
        lsr
        clc
        adc Scroll
        and #15
        tay
        lda PalD,y
        sta CC
        dex
        bpl .k
        sta WSYNC
        sta WSYNC
        jmp Overscan

        ; ================= data
        include "title.inc"

TCol    .byte $4E,$5E,$6E,$8E,$AE,$BE,$CE
ChanTab .byte 4,12
Spr0    .byte %00011000,%00111100,%01111110,%11111111,%11111111,%01111110,%00111100,%00011000
Spr1    .byte %00111100,%01000010,%10000001,%10011001,%10011001,%10000001,%01000010,%00111100
; Rainbow bar palette: magenta, violet, blue, cyan, green and back (no yellow, gold or amber)
Pal     .byte $4A,$5A,$6A,$7A,$8A,$9A,$AA,$BA,$CA,$BA,$AA,$9A,$8A,$7A,$6A,$5A
PalD    .byte $44,$54,$64,$74,$84,$94,$A4,$B4,$C4,$B4,$A4,$94,$84,$74,$64,$54

        org $FFFC
        .word Reset
        .word Reset
