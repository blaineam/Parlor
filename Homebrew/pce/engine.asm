; Engine: boot, interrupts, main loop, pads, random numbers, sprite output and sound. Bank 0 (fixed at $E000).

.bank 0 slot 7
.orga $E000

Reset:
  sei
  csh
  cld
  lda #$FF
  tam #1                   ; MPR0 = I/O
  lda #$F8
  tam #2                   ; MPR1 = work RAM ($2000-$3FFF)
  lda #1
  tam #4                   ; MPR2 = bank 1 (code)
  lda #2
  tam #8                   ; MPR3 = bank 2 (code)
  lda #3
  tam #16                  ; MPR4 = bank 3 (tables, music, text)
  lda #4
  tam #32                  ; MPR5 = bank 4 (screen maps)
  lda #PAL_BANK
  tam #64                  ; MPR6 = graphics window
  ldx #$FF
  txs
  lda #$07
  sta.w $1402              ; mask all interrupts for now
  stz.w $0C01              ; timer off

  cla                      ; clear all work RAM
  clx
@cr:
  .repeat 32 index i
  sta.w $2000+i*256,x
  .endr
  inx
  bne @cr

  stz.w $0400              ; VCE: 256 pixel mode
  VDC 5, 0, 0              ; display off
  VDC 9, 0, 0              ; 32x32 virtual screen
  VDC $0A, $02, $02        ; HSR
  VDC $0B, $1F, $03        ; HDR
  VDC $0C, $02, $0F        ; VPR
  VDC $0D, $EF, $00        ; VDW (240 lines)
  VDC $0E, $04, $00        ; VCR
  VDC 7, 0, 0
  VDC 8, 0, 0
  VDC $0F, $00, $00        ; no automatic SATB DMA; one DMA is queued each vblank instead
  VDC $13, $00, $7F        ; SATB at VRAM $7F00

  stz.w $0402              ; palettes
  stz.w $0403
  tia $C000, $0404, 1024

  VDC 0, 0, 0              ; clear all 32K words of VRAM
  st0 #2
  ldy #128
@vo:
  ldx #0
@vi:
  st1 #0
  st2 #0
  dex
  bne @vi
  dey
  bne @vo

  VDC 0, $00, $10          ; BG tiles at $1000
  st0 #2
  .repeat BG_CHUNKS index k
  lda #GFX_FIRST_BANK+k
  tam #64
  tia $C000, $0002, $2000
  .endr
  VDC 0, $00, $40          ; sprite patterns at $4000
  st0 #2
  .repeat SPR_CHUNKS index k
  lda #GFX_FIRST_BANK+BG_CHUNKS+k
  tam #64
  tia $C000, $0002, $2000
  .endr

  lda #$EE                 ; PSG: main volume, waveforms, panning
  sta.w $0801
  stz T0
@pc:
  lda T0
  sta.w $0800
  stz.w $0804
  lda #$FF
  sta.w $0805
  ldx T0
  lda.w WaveSel,x
  asl a
  asl a
  asl a
  asl a
  asl a
  tay
  ldx #32
@pw:
  lda.w Waves,y
  sta.w $0806
  iny
  dex
  bne @pw
  inc T0
  lda T0
  cmp #6
  bne @pc

  lda #$A5                 ; fixed random seed
  sta RNL
  lda #$3C
  sta RNH
  tii BlinkTab, BLK, 8
  lda #$01                 ; backdrop colour
  sta FLCL
  lda #1
  sta NPL
  lda #$FF
  sta SONG
  jsr ShowTitle

Main:
.ifdef DBG_LATE
  lda VBLF
  beq @nl
  inc $2FF0
@nl:
.endif
@w:
  lda VBLF
  beq @w
  stz VBLF
  inc FRM
  bne @f
  inc FRH
@f:
  jsr ReadPads
  jsr Rand
  lda GST
  beq @t
  cmp #1
  beq @p
  cmp #2
  beq @pa
  jsr OverFrame
  bra @s
@t:
  jsr TitleFrame
  bra @s
@p:
  jsr PlayFrame
  bra @s
@pa:
  jsr PauseFrame
  bra @n
@s:
  jsr SfxTick
  jsr MusicTick
@n:
  bra Main

; ---------------------------------------------------------------------------------------------- interrupts
Irq1:
  pha
  phx
  cld
  lda.w $0000              ; VDC status (acknowledges)
  sta STAT
  and #$20
  bne @vb
  lda STAT
  and #$04
  beq @ex
  ldx RK                   ; raster: next parallax band
  st0 #7
  lda BXP,x
  sta.w $0002
  stz.w $0003
  inx
  st0 #6
  lda RCRL,x
  sta.w $0002
  lda RCRH,x
  sta.w $0003
  stx RK
@ex:
  plx
  pla
  rti
@vb:
  st0 #0                   ; sprite attribute table -> VRAM $7F00, DMA runs at the next vblank
  st1 #0
  st2 #$7F
  st0 #2
  tia SATB, $0002, 512
  st0 #$13
  st1 #0
  st2 #$7F
  st0 #0                   ; HUD rows (top three tile rows)
  st1 #0
  st2 #0
  st0 #2
  tia BATSH, $0002, 256
  stz.w $0402              ; backdrop colour (flashes)
  stz.w $0403
  lda FLCL
  sta.w $0404
  lda FLCH
  sta.w $0405
  lda #81                  ; blinking text palette (BG palette 5, colours 1-4)
  sta.w $0402
  stz.w $0403
  tia BLK, $0404, 8
  st0 #7                   ; band 0 scroll, raster for band 1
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
  sta VBLF
  bra @ex

Dummy:
  rti

; ---------------------------------------------------------------------------------------------- pads
ReadPads:
  lda #$01
  sta.w $1000
  lda #$03
  sta.w $1000
  lda #$01
  sta.w $1000
  nop
  nop
  nop
  nop
  nop
  nop
  lda.w $1000
  and #$0F
  sta RD0D
  lda #$00
  sta.w $1000
  nop
  nop
  nop
  nop
  nop
  nop
  lda.w $1000
  and #$0F
  sta RD0B
  lda #$01
  sta.w $1000
  nop
  nop
  nop
  nop
  nop
  nop
  lda.w $1000
  and #$0F
  sta RD1D
  lda #$00
  sta.w $1000
  nop
  nop
  nop
  nop
  nop
  nop
  lda.w $1000
  and #$0F
  sta RD1B
  lda RD0D                 ; combine (active low) into one byte each
  eor #$0F
  and #$0F
  sta T0
  lda RD0B
  eor #$0F
  and #$0F
  asl a
  asl a
  asl a
  asl a
  ora T0
  sta PD0
  lda RD1D
  eor #$0F
  and #$0F
  sta T0
  lda RD1B
  eor #$0F
  and #$0F
  asl a
  asl a
  asl a
  asl a
  ora T0
  sta PD1
  lda PV0
  eor #$FF
  and PD0
  sta PN0
  lda PD0
  sta PV0
  lda PV1
  eor #$FF
  and PD1
  sta PN1
  lda PD1
  sta PV1
  rts

; ---------------------------------------------------------------------------------------------- random numbers
Rand:                      ; 16-bit Galois LFSR stepped 8 times, returns A; keeps X and Y
  phx
  ldx #8
@r:
  lsr RNH
  ror RNL
  bcc @n
  lda RNH
  eor #$B4
  sta RNH
@n:
  dex
  bne @r
  lda RNL
  eor RNH
  plx
  rts

; ---------------------------------------------------------------------------------------------- sprites
BeginSprites:              ; clear the shadow SATB and reset the write pointer
  cla
  clx
@z:
  sta.w SATB,x
  sta.w SATB+256,x
  inx
  bne @z
  lda #<SATB
  sta SPP
  lda #>SATB
  sta SPP+1
  rts

PutSpr:                    ; SXL/SXH x, SYL/SYH y (register values), SPT pattern number, SAL/SAH attribute
  lda SPP+1
  cmp #>(SATB+512)
  bcs @r
  ldy #0
  lda SYL
  sta (SPP),y
  iny
  lda SYH
  sta (SPP),y
  iny
  lda SXL
  sta (SPP),y
  iny
  lda SXH
  sta (SPP),y
  iny
  lda SPT
  asl a
  sta (SPP),y
  iny
  cla
  adc #2
  sta (SPP),y
  iny
  lda SAL
  sta (SPP),y
  iny
  lda SAH
  sta (SPP),y
  lda SPP
  clc
  adc #8
  sta SPP
  bcc @r
  inc SPP+1
@r:
  rts

; ---------------------------------------------------------------------------------------------- text and numbers
PutStr:                    ; PL/PH -> zero terminated ASCII, QL/QH -> BATSH cell, T0 = attribute byte (palette<<4 | 1)
  ldy #0
@l:
  lda (PL),y
  beq @d
  sec
  sbc #32
  sta (QL)
  inc QL
  bne @a
  inc QH
@a:
  lda T0
  sta (QL)
  inc QL
  bne @b
  inc QH
@b:
  iny
  bra @l
@d:
  rts

PutBcdQ:                   ; A = BCD byte, QL/QH -> BATSH cell, T0 = attribute: two digits, pointer moves on
  pha
  lsr a
  lsr a
  lsr a
  lsr a
  clc
  adc #16
  ldy #0
  sta (QL),y
  iny
  lda T0
  sta (QL),y
  iny
  pla
  and #$0F
  clc
  adc #16
  sta (QL),y
  iny
  lda T0
  sta (QL),y
  clc
  lda QL
  adc #4
  sta QL
  bcc @r
  inc QH
@r:
  rts

PutBcd:                    ; A = BCD byte, X = byte offset into BATSH (below 250): low bytes only
  pha
  lsr a
  lsr a
  lsr a
  lsr a
  clc
  adc #16
  sta.w BATSH,x
  pla
  and #$0F
  clc
  adc #16
  sta.w BATSH+2,x
  rts

; ---------------------------------------------------------------------------------------------- sound
HushAudio:
  ldx #5
@h:
  stx.w $0800
  stz.w $0804
  dex
  bpl @h
  rts

StartSong:                 ; A = song number
  sta SONG
  jsr HushAudio
  lda SONG
  sta T0
  asl a
  asl a
  asl a
  sec
  sbc T0
  tay
  lda.w SongTab,y
  sta TKL
  stz TKC
  iny
  ldx #0
@s:
  lda.w SongTab,y
  sta MPL,x
  sta MSL,x
  iny
  lda.w SongTab,y
  sta MPH,x
  sta MSH,x
  iny
  lda #1
  sta MDU,x
  stz MVOL,x
  inx
  cpx #3
  bne @s
  rts

MusicTick:
  lda SONG
  bmi @x
  lda TKC
  bne @nt
  lda TKL
  sta TKC
  jsr MusicStep
@nt:
  dec TKC
  jsr MusicEnv
@x:
  rts

MusicStep:
  ldx #0
@v:
  dec MDU,x
  bne @nx
  lda MPL,x
  sta PL
  lda MPH,x
  sta PH
  ldy #0
  lda (PL),y
  cmp #$FF
  bne @nl
  lda MSL,x
  sta PL
  sta MPL,x
  lda MSH,x
  sta PH
  sta MPH,x
  lda (PL),y
@nl:
  cmp #$FE
  bne @go
  lda #$FF
  sta MDU,x
  stz MVOL,x
  bra @nx
@go:
  sta T1
  iny
  lda (PL),y
  sta MDU,x
  clc
  lda MPL,x
  adc #2
  sta MPL,x
  bcc @a
  inc MPH,x
@a:
  lda T1
  jsr VoiceNote
@nx:
  inx
  cpx #3
  bne @v
  rts

VoiceNote:                 ; X = voice (0 melody, 1 bass, 2 drums), A = note (0 rest)
  sta T0
  cpx #2
  beq @drum
  lda T0
  beq @rest
  txa
  clc
  adc #2
  sta.w $0800
  ldy T0
  lda.w NoteLo,y
  sta.w $0802
  lda.w NoteHi,y
  sta.w $0803
  lda.w VStart,x
  sta MVOL,x
  lda.w VFloor,x
  sta MFL,x
  lda.w VDec,x
  sta MDEC,x
  rts
@rest:
  stz MVOL,x
  rts
@drum:
  ldy T0
  beq @rest
  lda #4
  sta.w $0800
  lda.w DrNoise,y
  ora #$80
  sta.w $0807
  lda.w DrVol,y
  sta MVOL,x
  lda.w DrDec,y
  sta MDEC,x
  stz MFL,x
  rts

MusicEnv:
  ldx #0
@e:
  lda MVOL,x
  beq @w
  sec
  sbc MDEC,x
  bcs @c
  lda #0
@c:
  cmp MFL,x
  bcs @s
  lda MFL,x
@s:
  sta MVOL,x
@w:
  txa
  clc
  adc #2
  sta.w $0800
  lda MVOL,x
  lsr a
  lsr a
  lsr a
  lsr a
  asl a
  ora #$80
  sta.w $0804
  inx
  cpx #3
  bne @e
  rts

Sfx:                       ; A = effect number (see SfxTab)
  asl a
  asl a
  asl a
  tay
  lda.w SfxTab,y
  tax
  lda.w SfxTab+1,y
  sta SFL,x
  lda.w SfxTab+2,y
  sta SFH,x
  lda.w SfxTab+3,y
  sta SFD,x
  lda.w SfxTab+4,y
  sta SFV,x
  lda.w SfxTab+5,y
  sta SFT,x
  lda.w SfxTab+6,y
  sta SFN,x
  rts

SfxTick:
  ldx #0
  jsr SfxChan
  ldx #1
  jsr SfxChan
  ldx #5
SfxChan:
  lda SFT,x
  beq @r
  dec SFT,x
  clc
  lda SFD,x
  adc SFL,x
  sta SFL,x
  lda SFD,x
  bpl @p
  lda #$FF
  bra @q
@p:
  lda #0
@q:
  adc SFH,x
  and #$0F
  sta SFH,x
  stx.w $0800
  lda SFL,x
  sta.w $0802
  lda SFH,x
  sta.w $0803
  lda SFN,x
  beq @nn
  sta.w $0807
@nn:
  lda SFT,x
  beq @off
  cmp SFV,x
  bcc @v
  lda SFV,x
@v:
  asl a
  ora #$80
  sta.w $0804
  rts
@off:
  stz.w $0804
@r:
  rts

.orga $FFF6
  .dw Dummy, Irq1, Dummy, Dummy, Reset
