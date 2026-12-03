; SPDX-License-Identifier: AGPL-3.0-or-later
; PRISM CHASE - an original 2-player Atari 7800 test cartridge for Parlor.
; All code, lettering, sprites and sound are original work by the Parlor project,
; licensed AGPL-3.0-or-later. No third-party art or characters.
;
; Title: shimmering rainbow bars and the words PRISM / CHASE (MARIA 160A, 3-colour
; palettes). Press either fire button. In play joystick 1 steers the gem and joystick
; 2 the orb (16x16 MARIA sprites, 2 px per frame); each fire button plays its own
; tone and flashes its sprite. Console RESET returns to the title.
; NTSC 60 Hz, runs without the 7800 BIOS. RAM is cleared at boot.

        processor 6502
        include "maria.inc"

XMIN    = 4
XMAX    = 144
YMIN    = 24
YMAX    = 192

Mode    = $40
Frame   = $41
PX      = $42           ; 2 bytes
PY      = $44           ; 2 bytes
Snd     = $46           ; 2 bytes
OZ      = $48           ; 2 bytes: old top zone per sprite
Flash   = $4A           ; 2 bytes
Ptr     = $4C           ; 2 bytes
Z       = $4E
Cnt     = $4F
Off     = $50
Spr     = $51
Tmp     = $52
HV      = $53
BlinkT  = $54

        org $8000
        incbin "gfx.bin"

        org $C000
Reset
        sei
        cld
        ldx #$FF
        txs
        lda #$07
        sta INPTCTRL
        lda #$00
        sta CTRL                ; MARIA DMA off while we set up
        ldx #$40                ; clear zero-page RAM $40-$FF and the stack page copy
        lda #0
.z      sta $00,x
        sta $0100,x
        inx
        bne .z
        ldx #0                  ; clear $1800-$1FFF
.c      sta $1800,x
        sta $1900,x
        sta $1A00,x
        sta $1B00,x
        sta $1C00,x
        sta $1D00,x
        sta $1E00,x
        sta $1F00,x
        inx
        bne .c
        lda #$18
        sta DPPH
        lda #$00
        sta DPPL
        sta CHARBASE
        jsr EnterTitle

Main
.w1     bit MSTAT               ; wait for the picture to start...
        bmi .w1
.w2     bit MSTAT               ; ...then for vertical blank
        bpl .w2
        inc Frame
        jsr RotPal
        lda Mode
        bne .play

        ; ---- title: blink the PRESS FIRE words, wait for fire
        lda Frame
        and #$20
        beq .on
        lda #0
        sta $19E1
        sta $19F1
        jmp .tf
.on     lda BlinkOn
        sta $19E1
        lda BlinkOn+1
        sta $19F1
.tf     lda INPT4
        and INPT5
        bmi .snd
        jsr EnterGame
        lda #14
        sta Snd
        jmp .snd

.play   ; ---- play: sticks, fire, sprites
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
        lda SWCHB               ; console RESET returns to the title
        lsr
        bcs .nores
        jsr EnterTitle
        jmp .snd
.nores  ldx #1
.fl     lda Flash,x
        beq .nf
        dec Flash,x
.nf     lda INPT4,x
        bmi .nofire
        lda Snd,x
        bne .nofire
        lda #14
        sta Snd,x
        lda #14
        sta Flash,x
.nofire dex
        bpl .fl
        ldx #0
        jsr PutSprite
        ldx #1
        jsr PutSprite

.snd    ldx #1                  ; tone fades and slides down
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
        jmp Main

; ---- mode setup: copy the display-list image into RAM with DMA off
EnterTitle
        lda #0
        sta CTRL
        sta Mode
        sta Snd
        sta Snd+1
        sta AUDV0
        sta AUDV1
        ldx #0
.d      lda DllImg,x
        sta $1800,x
        inx
        cpx #93
        bne .d
        ldx #0
.t1     lda TitleDL,x
        sta $1900,x
        inx
        bne .t1
.t2     lda TitleDL+256,x
        sta $1A00,x
        inx
        cpx #240
        bne .t2
        jsr SetTitlePal
        jmp DmaOn

EnterGame
        lda #0
        sta CTRL
        lda #1
        sta Mode
        lda #40
        sta PX
        lda #112
        sta PX+1
        lda #96
        sta PY
        sta PY+1
        lda #3
        sta OZ
        sta OZ+1
        lda #0
        sta Flash
        sta Flash+1
        ldx #0
.g1     lda GameDL,x
        sta $1900,x
        inx
        bne .g1
.g2     lda GameDL+256,x
        sta $1A00,x
        inx
        cpx #240
        bne .g2
        jsr SetGamePal
DmaOn   lda #$40
        sta CTRL
        rts

; ---- rotate the colour-1 entry of palettes 4-7 (and 0-3 on the title)
RotPal
        lda Frame
        lsr
        lsr
        sta Tmp
        ldx #16
        lda Mode
        bne .rp
        ldx #0
.rp     txa
        lsr
        clc
        adc Tmp
        and #15
        tay
        lda Rain,y
        sta $21,x
        inx
        inx
        inx
        inx
        cpx #32
        bne .rp
        rts

; ---- A = low nibble of SWCHA (0 = pressed), X = player
Move
        sta Tmp
        lsr Tmp                 ; up
        bcs .nu
        lda PY,x
        cmp #YMIN+1
        bcc .nu
        dec PY,x
        dec PY,x
.nu     lsr Tmp                 ; down
        bcs .nd
        lda PY,x
        cmp #YMAX
        bcs .nd
        inc PY,x
        inc PY,x
.nd     lsr Tmp                 ; left
        bcs .nl
        lda PX,x
        cmp #XMIN+2
        bcc .nl
        dec PX,x
        dec PX,x
.nl     lsr Tmp                 ; right
        bcs .nr
        lda PX,x
        cmp #XMAX
        bcs .nr
        inc PX,x
        inc PX,x
.nr     rts

; ---- Ptr = display list of zone A
ZonePtr
        tay
        lda ZL,y
        sta Ptr
        lda ZH,y
        sta Ptr+1
        rts

; ---- X = sprite: replace its header in the 3 old zones by blanks, write 3 new ones
PutSprite
        stx Spr
        txa
        asl
        asl
        sta Off
        lda OZ,x
        sta Z
        lda #4
        sta Cnt
.er     lda Z
        jsr ZonePtr
        ldy Off
        ldx #0
.e1     lda DummyHdr,x
        sta (Ptr),y
        iny
        inx
        cpx #4
        bne .e1
        inc Z
        dec Cnt
        bne .er
        ldx Spr
        lda PY,x
        lsr
        lsr
        lsr
        sta Z
        sta OZ,x
        lda PY,x
        and #7
        clc
        adc #T_PAGE-7
        sta HV                  ; page for the first zone; each next zone is 8 lower
        lda #4
        sta Cnt
.nw     lda Z
        jsr ZonePtr
        ldx Spr
        lda SprLo,x
        ldy Off
        sta (Ptr),y
        iny
        ldx Spr
        lda Flash,x
        beq .pn
        lda PalByteF,x
        jmp .pw
.pn     lda PalByte,x
.pw     sta (Ptr),y
        iny
        lda HV
        sta (Ptr),y
        iny
        lda PX,x
        sta (Ptr),y
        lda HV
        sec
        sbc #8
        sta HV
        inc Z
        dec Cnt
        bne .nw
        rts

        include "tables.inc"
        include "palettes.inc"

SprLo   .byte $A0,$A4
PalByte  .byte $1D,$3D          ; palette 0 / 1, 4-byte header, 3 bytes wide
PalByteF .byte $5D,$7D          ; flash palettes 2 / 3
ChanTab .byte 4,12
Rain    .byte $4A,$5A,$6A,$7A,$8A,$9A,$AA,$BA,$AA,$9A,$8A,$7A,$6A,$5A,$4A,$5A
DllImg  incbin "dll.bin"
TitleDL incbin "dl_title.bin"
GameDL  incbin "dl_game.bin"

Null    rti

        org $FFFA
        .word Null
        .word Reset
        .word Null
