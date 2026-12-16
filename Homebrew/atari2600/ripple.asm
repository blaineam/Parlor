; SPDX-License-Identifier: AGPL-3.0-or-later
; RIPPLE DUEL - an original 2-player Atari 2600 game for Parlor.
; All code, sprites, lettering and sound are original work by the Parlor
; project, licensed AGPL-3.0-or-later. No third-party art or characters.
;
; A head-to-head arena duel. The diamond (left joystick) and the ring (right joystick) each
; fire a ripple that crosses the rippling colour bars in a wave; a ripple that touches the
; other shape scores a point. First to 7 wins. Ripples cancel when they meet.
;
; Title: FIRE on the left joystick = 1 player (the ring is the CPU); FIRE on the right
; joystick = 2 players; console SELECT cycles the ripple speed (1 to 3 blocks). Ripples
; get faster as the points pile up. Win screen, then FIRE returns to the title.
; Console RESET returns to the title at any time. NTSC, 262 lines, 60 Hz.
; RAM is cleared at boot; all randomness is one fixed-seed LFSR stepped once a frame, so a
; given input history always plays out identically (netplay and rewind rely on that).

        processor 6502
        include "tia.inc"

; ---- arena limits (pixel x for players, unit y = 2 scanlines, unit 0 is the bottom)
P0MIN   = 40
P0MAX   = 84
P1MIN   = 92
P1MAX   = 132
YMIN    = 2
YMAX    = 78
WINSCORE = 7
P0COL   = $AE
P1COL   = $5E

        seg.u vars
        org $80
Mode    ds 1            ; 0 title, 1 play, 2 winner screen
Frame   ds 1
Scroll  ds 1
Idx     ds 1
Speed   ds 1            ; 0..2 chosen with SELECT
NPl     ds 1            ; 1 or 2 players
SelHeld ds 1
HeldF   ds 2            ; fire button held, per joystick
Edge    ds 2            ; fire button newly pressed this frame
Pause   ds 1            ; frames of freeze after a point
Flash   ds 1
OverT   ds 1
WinWho  ds 1            ; 0 P1, 1 P2, 2 CPU
Rnd     ds 1
Score   ds 2
PX      ds 2
PY      ds 2
MX      ds 2            ; ripple x (0 = no ripple)
MB      ds 2            ; ripple launch y
MD      ds 2            ; ripple distance travelled
MYc     ds 2            ; ripple current y
RSpd    ds 1
CpuBlind ds 1
CpuFire ds 1
SndT    ds 1
SndC    ds 1
SndF    ds 1
SndD    ds 1
MStep   ds 1
MTim    ds 1
S0      ds 2
S1      ds 2
MP0     ds 2
MP1     ds 2
WP      ds 12           ; six word-row pointers
HL      ds 1
HR      ds 1
HC0     ds 1
HC1     ds 1
CC      ds 1
WallC   ds 1
Rep     ds 1
Tmp     ds 1
Tmp2    ds 1
Tmp3    ds 1

        MAC SFX         ; {1}=frames {2}=AUDC {3}=AUDF {4}=pitch step per frame
        lda #{1}
        sta SndT
        lda #{2}
        sta SndC
        lda #{3}
        sta SndF
        lda #{4}
        sta SndD
        ENDM

        MAC SETPTR      ; {1}=pointer {2}=table {3}=y var : pointer = table + 88 - y
        sec
        lda #<({2}+88)
        sbc {3}
        sta {1}
        lda #>({2}+88)
        sbc #0
        sta {1}+1
        ENDM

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
        cmp #1
        beq .arena

        ; ---- title and winner screens: no objects, set the HUD blocks
        lda #0
        sta CTRLPF
        sta PF0
        sta PF1
        sta PF2
        sta GRP0
        sta GRP1
        sta ENAM0
        sta ENAM1
        lda #P0COL
        sta HC0
        lda #P1COL
        sta HC1
        lda Mode
        beq .thud
        ldx Score
        lda BlkT,x
        sta HL
        ldx Score+1
        lda BlkT,x
        sta HR
        jmp .vbdone
.thud   ldx Speed
        inx
        lda BlkT,x
        sta HL
        sta HR
        jmp .vbdone

.arena  jsr ArenaSetup
.vbdone
.vbwait lda INTIM
        bne .vbwait
        sta WSYNC
        lda #0
        sta VBLANK

        lda Mode
        beq .tk
        cmp #1
        beq .pk
        jmp OverKernel
.tk     jmp TitleKernel
.pk     jmp ArenaKernel

        ; ================= overscan and game logic
Overscan
        lda #2
        sta VBLANK
        lda #35
        sta TIM64T
        lda #0
        sta GRP0
        sta GRP1
        sta ENAM0
        sta ENAM1
        lda Rnd                 ; LFSR step, once a frame
        lsr
        bcc .rn
        eor #$B8
.rn     sta Rnd
        jsr ReadFire
        lda SWCHB               ; console RESET returns to the title
        lsr
        bcs .noreset
        jsr InitGame
        jmp .snd
.noreset
        lda Mode
        beq .t
        cmp #2
        beq .o
        jsr DoPlay
        jmp .snd
.t      jsr DoTitle
        jmp .snd
.o      jsr DoOver
.snd    jsr DoSound
        jsr DoMusic
.ovwait lda INTIM
        bne .ovwait
        jmp MainLoop

        ; ================= subroutines
InitGame                        ; back to the title; keeps the speed setting
        lda #0
        sta Mode
        sta Score
        sta Score+1
        sta MX
        sta MX+1
        sta Pause
        sta Flash
        sta OverT
        sta WinWho
        sta SndT
        sta CpuBlind
        sta CpuFire
        lda #$A7
        sta Rnd
        lda #52
        sta PX
        lda #128
        sta PX+1
        lda #40
        sta PY
        sta PY+1
        rts

ReadFire                        ; HeldF = held, Edge = newly pressed (per joystick)
        ldx #1
.fe     lda INPT4,x
        bmi .rel
        lda #0
        ldy HeldF,x
        bne .hh
        lda #1
.hh     sta Edge,x
        lda #1
        sta HeldF,x
        bne .nx
.rel    lda #0
        sta HeldF,x
        sta Edge,x
.nx     dex
        bpl .fe
        rts

DoTitle
        lda SWCHB               ; SELECT cycles the speed
        and #2
        bne .selrel
        lda SelHeld
        bne .selend
        lda #1
        sta SelHeld
        ldx Speed
        inx
        cpx #3
        bcc .sp
        ldx #0
.sp     stx Speed
        SFX 6,4,10,0
        jmp .selend
.selrel lda #0
        sta SelHeld
.selend
        ldx #1                  ; left fire = 1 player, right fire = 2 players
.ts     lda Edge,x
        beq .tn
        txa
        clc
        adc #1
        sta NPl
        jmp StartGame
.tn     dex
        bpl .ts
        rts

StartGame
        lda #1
        sta Mode
        lda #0
        sta Score
        sta Score+1
        sta MX
        sta MX+1
        sta OverT
        sta Flash
        sta CpuBlind
        lda #52
        sta PX
        lda #128
        sta PX+1
        lda #40
        sta PY
        sta PY+1
        lda #60
        sta Pause
        SFX 18,12,6,$FF
        rts

DoOver
        lda OverT
        cmp #250
        bcs .o1
        inc OverT
.o1     lda OverT
        cmp #90
        bcc .o2
        lda Edge
        ora Edge+1
        beq .o2
        jsr InitGame
.o2     rts

DoPlay
        lda Flash
        beq .nof
        dec Flash
.nof    lda Pause
        beq .go
        dec Pause
        rts
.go     ; ---- hits from the frame just drawn
        lda CXPPMM
        and #$40                ; ripple meets ripple
        beq .nocl
        lda #0
        sta MX
        sta MX+1
        SFX 10,8,3,0
.nocl   lda CXM0P
        bpl .nh0
        ldx #0
        jsr Hit
.nh0    lda CXM1P
        bpl .nh1
        ldx #1
        jsr Hit
.nh1    lda Mode
        cmp #1
        bne .out
        lda Pause
        beq .mv
.out    rts
.mv     ; ---- movement
        lda SWCHA
        lsr
        lsr
        lsr
        lsr
        ldx #0
        jsr Move
        lda NPl
        cmp #2
        beq .h2
        jsr CpuMove
        jmp .m1
.h2     lda SWCHA
        and #$0F
.m1     ldx #1
        jsr Move
        ; ---- launch ripples
        lda HeldF
        beq .nf0
        lda MX
        bne .nf0
        lda PX
        clc
        adc #8
        sta MX
        lda PY
        clc
        adc #3
        sta MB
        lda #0
        sta MD
        sta CpuBlind
        lda Rnd
        and #3
        bne .nb
        inc CpuBlind
.nb     SFX 8,4,3,2
.nf0    lda NPl
        cmp #2
        bne .cf
        lda HeldF+1
        jmp .f1
.cf     lda CpuFire
.f1     beq .nf1
        lda MX+1
        bne .nf1
        lda PX+1
        sec
        sbc #4
        sta MX+1
        lda PY+1
        clc
        adc #3
        sta MB+1
        lda #0
        sta MD+1
        SFX 8,4,5,2
.nf1    ; ---- ripple speed grows with the points scored
        lda Speed
        clc
        adc #2
        sta RSpd
        lda Score
        clc
        adc Score+1
        cmp #5
        bcc .cs
        inc RSpd
        cmp #10
        bcc .cs
        inc RSpd
.cs     ; ---- move the ripples
        ldx #1
.ur     lda MX,x
        beq .urn
        txa
        bne .left
        lda MX
        clc
        adc RSpd
        cmp #152
        bcs .kill
        sta MX
        jmp .upd
.left   lda MX+1
        sec
        sbc RSpd
        cmp #24
        bcc .kill
        sta MX+1
.upd    lda MD,x
        clc
        adc RSpd
        sta MD,x
        lsr
        lsr
        and #31
        tay
        lda MB,x
        clc
        adc SinT,y
        cmp #3
        bcs .c1
        lda #3
.c1     cmp #85
        bcc .c2
        lda #84
.c2     sta MYc,x
        jmp .urn
.kill   lda #0
        sta MX,x
.urn    dex
        bpl .ur
        rts

Hit                             ; X = the player who scored
        inc Score,x
        lda #0
        sta MX
        sta MX+1
        lda #45
        sta Pause
        lda #20
        sta Flash
        lda Score,x
        cmp #WINSCORE
        bcc .hs
        lda #2
        sta Mode
        lda #0
        sta OverT
        sta WinWho
        txa
        beq .w
        lda NPl
        cmp #2
        beq .w2
        lda #2
        sta WinWho
        bne .w
.w2     lda #1
        sta WinWho
.w      SFX 45,12,12,$FF
        rts
.hs     SFX 28,8,6,1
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
        sec
        sbc XMinT,x
        cmp #2
        bcc .nl
        dec PX,x
        dec PX,x
.nl     lsr Tmp
        bcs .nr
        lda XMaxT,x
        sec
        sbc PX,x
        cmp #2
        bcc .nr
        inc PX,x
        inc PX,x
.nr     rts

; CPU ring: dodge an incoming ripple when it is close and in line (unless blind this shot),
; otherwise line up with the diamond and fire. Returns a joystick nibble in A.
CpuMove
        lda #0
        sta CpuFire
        lda #$0F
        sta Tmp2
        lda MX
        beq .aim
        lda CpuBlind
        bne .aim
        lda RSpd                ; danger distance = 7 * ripple speed
        asl
        asl
        asl
        sec
        sbc RSpd
        sta Tmp3
        lda PX+1
        sec
        sbc MX
        bcc .aim
        cmp Tmp3
        bcs .aim
        lda MYc                 ; ripple height relative to the ring
        clc
        adc #3
        sec
        sbc PY+1
        cmp #14
        bcs .aim
        cmp #7
        bcs .rdn
        lda PY+1                ; ripple is low: go up
        cmp #YMAX
        bcs .dodn
.doup   lda #$0E
        sta Tmp2
        jmp .done
.rdn    lda PY+1
        cmp #YMIN+4
        bcc .doup
.dodn   lda #$0D
        sta Tmp2
        jmp .done
.aim    lda PY+1
        clc
        adc #2
        cmp PY
        bcc .aup
        lda PY
        clc
        adc #2
        cmp PY+1
        bcc .adn
        lda MX+1                ; lined up: shoot
        bne .done
        lda Rnd
        and #3
        beq .done
        lda #1
        sta CpuFire
        jmp .done
.aup    lda #$0E
        sta Tmp2
        jmp .done
.adn    lda #$0D
        sta Tmp2
.done   lda Tmp2
        rts

DoSound
        lda SndT
        beq .off
        dec SndT
        cmp #16
        bcc .v
        lda #15
.v      sta AUDV0
        lda SndC
        sta AUDC0
        lda SndF
        and #31
        sta AUDF0
        clc
        adc SndD
        sta SndF
        rts
.off    lda #0
        sta AUDV0
        rts

DoMusic
        dec MTim
        bpl .mdone
        lda #7
        sec
        sbc Speed
        sta MTim
        lda MStep
        clc
        adc #1
        and #31
        sta MStep
        tax
        lda Mode
        cmp #2
        bne .nrm
        txa
        clc
        adc #32
        tax
.nrm    lda Tune,x
        beq .rest
        sta AUDF1
        lda #12
        sta AUDC1
        lda #5
        sta AUDV1
        rts
.rest   lda #0
        sta AUDV1
.mdone  rts

ArenaSetup                      ; vblank work for the play screen
        lda #0
        sta CTRLPF
        sta PF0
        sta PF1
        sta PF2
        lda #$20                ; 4-pixel ripples
        sta NUSIZ0
        sta NUSIZ1
        lda #P0COL
        sta COLUP0
        sta HC0
        lda #P1COL
        sta COLUP1
        sta HC1
        lda #$76
        ldx Flash
        beq .wc
        lda #$0E
.wc     sta WallC
        ldx Score
        lda BlkT,x
        sta HL
        ldx Score+1
        lda BlkT,x
        sta HR
        lda #87                 ; colour of the first bar
        lsr
        lsr
        clc
        adc Scroll
        and #15
        tax
        lda PalD,x
        sta CC
        SETPTR S0,SprT0,PY
        SETPTR S1,SprT1,PY+1
        lda MX
        beq .m0
        SETPTR MP0,MisT,MYc
        jmp .m0d
.m0     lda #<MisT
        sta MP0
        lda #>MisT
        sta MP0+1
.m0d    lda MX+1
        beq .q1
        SETPTR MP1,MisT,MYc+1
        jmp .q1d
.q1     lda #<MisT
        sta MP1
        lda #>MisT
        sta MP1+1
.q1d    lda PX
        ldx #0
        jsr PosObj
        lda PX+1
        ldx #1
        jsr PosObj
        lda MX
        ldx #2
        jsr PosObj
        lda MX+1
        ldx #3
        jsr PosObj
        sta WSYNC
        sta HMOVE
        sta CXCLR
        rts

; A = x pixel, X = object (0/1 players, 2/3 missiles). Divide-by-15 coarse+fine positioning.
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

; Score blocks: HL on the left half (PF1), HR on the right half (PF2), colour HC0 on the left
; and HC1 on the right, switched mid-line. Two thin dim track lines (seven slots) come first,
; then six block lines. Each line is cycle-timed: PF1 and PF2 are rewritten between the halves.
        MAC HLINE       ; {1} left pattern {2} right pattern {3} left colour {4} right colour
        sta WSYNC
        ldx #0
        stx PF2
        lda {1}
        sta PF1
        lda {3}
        sta COLUPF
        ldy {2}
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        stx PF1
        lda {4}
        sta COLUPF
        sty PF2
        ENDM

DrawScore
        HLINE #$FE,#$FE,#$76,#$76
        HLINE #$FE,#$FE,#$76,#$76
        lda #6
        sta Tmp
.l      HLINE HL,HR,HC0,HC1
        dec Tmp
        bne .l
        rts

        MAC GAP         ; {1} blank lines, clears the playfield first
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

; A = word index. Six blank lines in which the six word-row pointers are built.
; GapWord starts at a line boundary after bars; GapWordB follows DrawWord, whose own
; closing WSYNC already started the first blank line (so five WSYNCs remain).
GapWord
        tax
        sta WSYNC
        lda #0
        sta PF0
        sta PF1
        sta PF2
        lda #$72
        sta COLUBK
        jmp GapTail
GapWordB
        tax
GapTail
        lda WLo,x
        sta WP
        lda WHi,x
        sta WP+1
        ldx #0
.g      sta WSYNC
        lda WP,x
        clc
        adc #7
        sta WP+2,x
        lda WP+1,x
        adc #0
        sta WP+3,x
        inx
        inx
        cpx #10
        bne .g
        rts

        MAC TLINE
        sta WSYNC
        lda TCol,y
        sta COLUPF
        lda (WP),y
        sta PF0
        lda (WP+2),y
        sta PF1
        lda (WP+4),y
        sta PF2
        lda (WP+6),y
        sta PF0
        lda (WP+8),y
        sta PF1
        lda (WP+10),y
        sta PF2
        ENDM

; A = scanlines per row; 7 rows through the pointers in WP.
DrawWord
        sta Rep
        ldy #0
.row    TLINE
        TLINE
        lda Rep
        cmp #4
        bne .nxt
        TLINE
        TLINE
.nxt    iny
        cpy #7
        beq .wd
        jmp .row
.wd     sta WSYNC               ; ends the last text line, then clear the playfield
        lda #0
        sta PF0
        sta PF1
        sta PF2
        rts

        ; ================= title kernel (192 WSYNCs)
TitleKernel
        lda Scroll
        sta Idx
        ldx #10
        jsr Bars                ; 20
        lda #0
        jsr GapWord             ; 6
        lda #4
        jsr DrawWord            ; 29  RIPPLE (incl. closing WSYNC)
        lda #1
        jsr GapWordB            ; 5
        lda #4
        jsr DrawWord            ; 29  DUEL
        lda #2
        jsr GapWordB            ; 5
        lda #2
        jsr DrawWord            ; 15  1P  2P
        GAP 5                   ; 5
        jsr DrawScore             ; 8   speed blocks
        GAP 2                   ; 2
        lda Scroll
        eor #$FF
        sta Idx
        ldx #34
        jsr Bars                ; 68
        jmp Overscan

        ; ================= winner kernel (192 WSYNCs)
OverKernel
        lda Scroll
        sta Idx
        ldx #12
        jsr Bars                ; 24
        lda WinWho
        clc
        adc #3
        jsr GapWord             ; 6
        lda #4
        jsr DrawWord            ; 29  P1 / P2 / CPU
        lda #6
        jsr GapWordB            ; 5
        lda #4
        jsr DrawWord            ; 29  WINS
        GAP 5                   ; 5
        jsr DrawScore             ; 8   final score blocks
        GAP 2                   ; 2
        lda Scroll
        eor #$FF
        sta Idx
        ldx #42
        jsr Bars                ; 84
        jmp Overscan

        ; ================= arena kernel (192 WSYNCs)
ArenaKernel
        lda #$00
        sta COLUBK
        ldx #4
.top    sta WSYNC
        dex
        bne .top                ; 4
        jsr DrawScore             ; 8  score blocks
        sta WSYNC               ; 4  walls begin
        lda #0
        sta PF1
        sta PF2
        lda #1
        sta CTRLPF
        lda #$F0
        sta PF0
        lda WallC
        sta COLUPF
        sta WSYNC
        sta WSYNC
        sta WSYNC
        ldy #87
.k      sta WSYNC               ; line A: bar colour, ripples, shapes
        lda CC
        sta COLUBK
        lda (MP1),y
        sta ENAM1
        lda (MP0),y
        sta ENAM0
        lda (S0),y
        sta GRP0
        lda (S1),y
        sta GRP1
        sta WSYNC               ; line B: next bar colour
        tya
        lsr
        lsr
        clc
        adc Scroll
        and #15
        tax
        lda PalD,x
        sta CC
        dey
        bpl .k                  ; 88 units = 176 lines
        jmp Overscan

        ; ================= data
        if . > $F800
        err
        endif
        org $F800
; 176-byte padded tables: the shape/ripple rows sit at 88..95 so a pointer of table+88-y
; reads zeros everywhere except in the shape's own rows.
SprT0   ds 88,0
        .byte %00011000,%00111100,%01111110,%11111111,%11111111,%01111110,%00111100,%00011000
        ds 80,0
SprT1   ds 88,0
        .byte %00111100,%01000010,%10000001,%10011001,%10011001,%10000001,%01000010,%00111100
        ds 80,0
MisT    ds 88,0
        .byte 2,2
        ds 86,0

BlkT    .byte $00,$80,$C0,$E0,$F0,$F8,$FC,$FE
XMinT   .byte P0MIN,P1MIN
XMaxT   .byte P0MAX,P1MAX
; ripple wobble, one period every 128 pixels of travel
SinT    .byte 0,1,2,3,4,4,5,5,5,5,5,4,4,3,2,1
        .byte 0,-1,-2,-3,-4,-4,-5,-5,-5,-5,-5,-4,-4,-3,-2,-1
; Rainbow bar palette: magenta, violet, blue, cyan, green and back (no yellow, gold or amber)
Pal     .byte $5A,$6A,$7A,$8A,$9A,$AA,$BA,$BA,$AA,$9A,$8A,$7A,$6A,$5A,$5A,$6A
PalD    .byte $54,$64,$74,$84,$94,$A4,$B4,$B4,$A4,$94,$84,$74,$64,$54,$54,$64
; music: AUDF values (pure tone), 0 = rest. 32 steps of game music, 32 of winner jingle.
Tune    .byte 22,0,18,22,16,0,18,16,14,0,16,14,12,14,16,18
        .byte 22,18,14,18,22,18,12,18,16,14,12,14,10,12,14,18
        .byte 10,0,12,0,14,0,10,12,14,16,10,0,8,8,0,0
        .byte 8,0,10,0,12,0,8,10,12,14,8,0,10,10,0,0
        if . > $FB00
        err
        endif

        org $FB00
        include "title.inc"
TCol    .byte $5E,$6E,$7E,$8E,$9E,$AE,$BE
        if . > $FFF0
        err
        endif

        org $FFFC
        .word Reset
        .word Reset
