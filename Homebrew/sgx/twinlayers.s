; Twin Layers -- an original SuperGrafx program for Parlor (AGPL-3.0-or-later).
; Two background layers, one on each of the SuperGrafx's two video chips (VDC1 and VDC2), scroll in opposite
; directions and show through each other: it only looks right on a SuperGrafx (a plain PC Engine has no second
; chip). Left / Right on the pad change the direction, button I stops both layers, button II reverses them.
        .setcpu "huc6280"

VDC1_A  = $0000          ; VDC1 address / status register
VDC1_L  = $0002
VDC1_H  = $0003
VCE_CR  = $0400
VCE_AL  = $0402
VCE_AH  = $0403
VCE_DL  = $0404
VCE_DH  = $0405
VPC_1   = $0008          ; SuperGrafx priority controller
VPC_2   = $0009
VPC_ST  = $000E          ; which VDC the ST0/ST1/ST2 shortcuts talk to
VDC2_A  = $0010
VDC2_L  = $0012
VDC2_H  = $0013
JOY     = $1000

; RAM page at $2000 (mapped below)
speed   = $2000          ; signed layer speed, one byte
scr1    = $2002          ; 16-bit scroll of layer 1
scr2    = $2004          ; 16-bit scroll of layer 2
pad_old = $2006
tmp     = $2007

        .segment "CODE"
reset:
        sei
        csh
        cld
        ldx #$FF
        txs
        lda #$FF
        tam #$01         ; $0000-$1FFF: hardware page
        lda #$F8
        tam #$02         ; $2000-$3FFF: RAM
        ldx #$00
        txa
clr:    sta $2000,x
        sta $2100,x
        inx
        bne clr
        lda #$01
        sta speed

        ; palette: 0 = deep blue, $11 = magenta, $22 = cyan (9-bit GRB)
        stz VCE_CR
        stz VCE_AL
        stz VCE_AH
        lda #$02         ; colour 0: B=2
        sta VCE_DL
        stz VCE_DH
        lda #$11
        sta VCE_AL
        lda #<$003C      ; R=7 B=4
        sta VCE_DL
        stz VCE_DH
        lda #$22
        sta VCE_AL
        lda #<$0187      ; G=6 B=7
        sta VCE_DL
        lda #>$0187
        sta VCE_DH

        lda #$21
        sta VCE_AL
        lda #<$01C0
        sta VCE_DL
        lda #>$01C0
        sta VCE_DH
        lda #$12
        sta VCE_AL
        lda #<$01FF
        sta VCE_DL
        lda #>$01FF
        sta VCE_DH
        ; both video chips visible, VDC1 on top of VDC2
        lda #$33
        sta a:VPC_1
        sta a:VPC_2

        ; ---- VDC1 setup through ST0-ST2 (a:VPC_ST = 0 selects VDC1)
        stz a:VPC_ST
        jsr vdc_timing_1
        ; tile 0x100 (word 0x1000): 16 words
        st0 #0
        st1 #<$1000
        st2 #>$1000
        st0 #2
        ldx #0
t1:     lda tile1,x
        sta a:VDC1_L
        lda tile1+1,x
        sta a:VDC1_H
        inx
        inx
        cpx #32
        bne t1
        ; BAT: 1024 entries of $1100
        st0 #0
        st1 #0
        st2 #0
        st0 #2
        ldy #4
        ldx #0
b1:     lda #$00
        sta a:VDC1_L
        lda #$11
        sta a:VDC1_H
        inx
        bne b1
        dey
        bne b1
        ; display on, background only
        st0 #5
        st1 #$88
        st2 #$00

        ; ---- VDC2 (explicit stores to its own ports)
        lda #10
        sta a:VDC2_A
        lda #$02
        sta a:VDC2_L
        lda #$02
        sta a:VDC2_H       ; R10 HSR = $0202
        lda #11
        sta a:VDC2_A
        lda #$1F
        sta a:VDC2_L
        lda #$03
        sta a:VDC2_H       ; R11 HDR = $031F
        lda #12
        sta a:VDC2_A
        lda #$02
        sta a:VDC2_L
        lda #$0F
        sta a:VDC2_H       ; R12 VPR = $0F02
        lda #13
        sta a:VDC2_A
        lda #$EF
        sta a:VDC2_L
        stz a:VDC2_H       ; R13 VDW = $00EF
        lda #14
        sta a:VDC2_A
        lda #$04
        sta a:VDC2_L
        stz a:VDC2_H       ; R14 VCR = $0004
        lda #9
        sta a:VDC2_A
        stz a:VDC2_L
        stz a:VDC2_H       ; R9 MWR: 32x32 map
        lda #0
        sta a:VDC2_A
        lda #<$1000
        sta a:VDC2_L
        lda #>$1000
        sta a:VDC2_H
        lda #2
        sta a:VDC2_A
        ldx #0
t2:     lda tile2,x
        sta a:VDC2_L
        lda tile2+1,x
        sta a:VDC2_H
        inx
        inx
        cpx #32
        bne t2
        lda #0
        sta a:VDC2_A
        stz a:VDC2_L
        stz a:VDC2_H
        lda #2
        sta a:VDC2_A
        ldy #4
        ldx #0
b2:     lda #$00
        sta a:VDC2_L
        lda #$21
        sta a:VDC2_H       ; palette 2, tile 0x100 (each chip has its own video RAM)
        inx
        bne b2
        dey
        bne b2
        lda #5
        sta a:VDC2_A
        lda #$88
        sta a:VDC2_L
        stz a:VDC2_H

main:
        ; wait for the vertical blank on VDC1 (status bit 5); interrupts stay off
w:      lda a:VDC1_A
        and #$20
        beq w
        jsr read_pad
        ; speed: left -1, right +1, I stops, II reverses
        lda tmp
        bit #$08         ; left (active low)
        bne :+
        lda #$FF
        sta speed
:       lda tmp
        bit #$02         ; right
        bne :+
        lda #$01
        sta speed
:       lda tmp+1
        bit #$01         ; button I
        bne :+
        stz speed
:       lda tmp+1
        bit #$02         ; button II (edge)
        bne :+
        lda pad_old
        bne :++
        lda speed
        eor #$FF
        inc a
        sta speed
        lda #1
        sta pad_old
        bra :++
:       stz pad_old
:
        ; layer 1 scrolls by +speed, layer 2 by -speed
        lda speed
        clc
        adc scr1
        sta scr1
        lda speed
        bpl :+
        lda #$FF
        bra :++
:       lda #0
:       adc scr1+1
        and #$03
        sta scr1+1
        sec
        lda scr2
        sbc speed
        sta scr2
        lda speed
        bpl :+
        lda #$FF
        bra :++
:       lda #0
:       sta tmp+2
        lda scr2+1
        sbc tmp+2
        and #$03
        sta scr2+1
        st0 #7
        lda scr1
        sta a:VDC1_L
        lda scr1+1
        sta a:VDC1_H
        lda #7
        sta a:VDC2_A
        lda scr2
        sta a:VDC2_L
        lda scr2+1
        sta a:VDC2_H
        jmp main

; tmp = direction nibble, tmp+1 = button nibble (both active low, low 4 bits)
read_pad:
        lda #$01
        sta JOY
        lda #$03
        sta JOY
        lda #$01
        sta JOY
        nop
        nop
        nop
        nop
        lda JOY
        and #$0F
        sta tmp
        lda #$00
        sta JOY
        nop
        nop
        nop
        nop
        lda JOY
        and #$0F
        sta tmp+1
        rts

vdc_timing_1:
        st0 #10
        st1 #$02
        st2 #$02
        st0 #11
        st1 #$1F
        st2 #$03
        st0 #12
        st1 #$02
        st2 #$0F
        st0 #13
        st1 #$EF
        st2 #$00
        st0 #14
        st1 #$04
        st2 #$00
        st0 #9
        st1 #$00
        st2 #$00
        rts

; 8x8 4-bit tiles, 16 words each: eight rows of (plane0, plane1), then eight rows of (plane2, plane3)
tile1:  .byte $F0,$00, $F0,$00, $F0,$00, $F0,$00, $0F,$00, $0F,$00, $0F,$00, $0F,$00
        .byte $00,$00, $00,$00, $00,$00, $00,$00, $00,$00, $00,$00, $00,$00, $00,$00
tile2:  .byte $00,$AA, $00,$55, $00,$AA, $00,$55, $00,$AA, $00,$55, $00,$AA, $00,$55
        .byte $00,$00, $00,$00, $00,$00, $00,$00, $00,$00, $00,$00, $00,$00, $00,$00

irq_stub:
        rti

        .segment "VECTORS"
        .word irq_stub   ; IRQ2 / BRK
        .word irq_stub   ; IRQ1 (video)
        .word irq_stub   ; timer
        .word irq_stub   ; NMI
        .word reset
