; Tables, text and music. Bank 3 (at $8000), screen maps in bank 4 (at $A000).

.bank 3 slot 4
.org 0

WaveSel:
  .db 0,0,1,2,0,0
Waves:                     ; 32 five-bit samples each: square, narrow pulse, triangle
  .db $1F,$1F,$1F,$1F,$1F,$1F,$1F,$1F,$1F,$1F,$1F,$1F,$1F,$1F,$1F,$1F
  .db $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
  .db $1F,$1F,$1F,$1F,$1F,$1F,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
  .db $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
  .db $00,$02,$04,$06,$08,$0A,$0C,$0E,$10,$12,$14,$16,$18,$1A,$1C,$1E
  .db $1F,$1D,$1B,$19,$17,$15,$13,$11,$0F,$0D,$0B,$09,$07,$05,$03,$01

VStart: .db 224,240
VFloor: .db 112,160
VDec:   .db 5,4
DrNoise: .db 0,28,10,2
DrVol:   .db 0,240,208,128
DrDec:   .db 0,14,16,32

; chan, freq lo, freq hi, delta (signed, added each frame), volume, frames, noise ($80|freq or 0), pad
SfxTab:
  .db 0,200,0,16,11,9,0,0            ; 0 shoot
  .db 1,$A4,$01,$EC,8,5,0,0          ; 1 hit
  .db 5,0,0,0,12,14,$88,0            ; 2 small blast
  .db 5,0,0,0,15,26,$90,0            ; 3 large blast
  .db 1,$2C,$01,$F6,12,16,0,0        ; 4 power-up
  .db 5,0,0,0,15,44,$98,0            ; 5 ship lost
  .db 1,$F0,$00,$FA,9,6,0,0          ; 6 menu blip
  .db 5,0,0,0,15,36,$82,0            ; 7 nova
  .db 1,$7C,$01,$FC,11,24,0,0        ; 8 wave start
  .db 1,$58,$02,$FD,13,36,0,0        ; 9 boss warning
  .db 5,0,0,0,15,70,$9C,0            ; 10 boss down
  .db 0,$F4,$01,$F4,10,10,0,0        ; 11 boss spit

.include "data/music.inc"

BlinkTab:
  .incbin "data/blink.bin"

BandsPlay:
  .db 4
  .db 0,0,0
  .db 40,$5A,0
  .db 104,$B4,0
  .db 168,$80,1
BandsTitle:
  .db 3
  .db 0,0,0
  .db 192,$99,0
  .db 224,$80,1

ShipY: .db 104,136
; weapons: cooldown per level, first byte offset and number of shots per level, then (dx, dy, vy frac, vy whole) per shot
WpnCd:    .db 10,10,9,7
WpnStart: .db 0,4,12,24
WpnCnt:   .db 1,2,3,4
WpnData:
  .db 9,0,0,0
  .db 9,$FC,0,0
  .db 9,4,0,0
  .db 9,0,0,0
  .db 5,$FA,0,$FF
  .db 5,6,0,1
  .db 9,$FD,0,0
  .db 9,3,0,0
  .db 5,$F8,0,$FF
  .db 5,8,0,1

; per object type: 0 free, 1-2 ships, 3 boss, 4 large, 5 middle, 6 small, 7 capsule, 8-9 bullets, 10 puff
HpTab:   .db 0,0,0,0,3,2,1,0,1,1,0
HalfTab: .db 0,8,8,32,16,8,8,8,8,8,8
RadTab:  .db 0,5,5,24,13,7,5,8,4,4,0
YMaxTab: .db 0,0,0,176,208,224,224,224,0,0,0
TyPat:   .db 0,0,0,64,32,20,12,8,2,2,4
TyAtl:   .db 0,$80,$81,$85,$82,$83,$84,$88,$80,$81,$87
TyAth:   .db 0,0,0,$11,$11,0,0,0,0,0,0
ScoLo:   .db 0,0,0,0,$20,$50,$00,0,0,0,0
ScoMid:  .db 0,0,0,0,0,0,1,0,0,0,0
DropMask: .db 0,0,0,0,7,7,15,0,0,0,0
KindTab: .db 0,0,1,2
SpdTab:  .db 70,82,94,106,118,130,142,154
VyFTab:  .db $80,$B3,$E1,$00,$00,$1F,$4D,$80
VyITab:  .db $FF,$FF,$FF,$00,$00,$00,$00,$00
BpX: .db 0,32,0,32
BpY: .db 0,0,32,32
BpP: .db 64,68,72,76

MsgTab:                    ; per message: column, attribute, text pointer
  .db 0,0,0,0
  .db 11,$31
  .dw MsgReady
  .db 5,$41
  .dw MsgWarn
  .db 7,$31
  .dw MsgPause
  .db 11,$11
  .dw MsgClear
  .db 9,$21
  .dw MsgBoss

MsgReady: .db "GET READY",0
MsgWarn:  .db "WARNING  BOSS INCOMING",0
MsgPause: .db "PAUSED  PRESS RUN",0
MsgClear: .db "WAVE CLEAR",0
MsgBoss:  .db "BOSS DOWN  1UP",0
StrHiScore: .db "HI SCORE",0
Str1P:    .db "1 PLAYER",0
Str2P:    .db "2 PLAYERS",0
StrPress: .db "PRESS RUN",0
StrCredit: .db "ORIGINAL PARLOR HOMEBREW",0
StrP1Score: .db "P1 SCORE",0
StrP2Score: .db "P2 SCORE",0
StrNewHi: .db "NEW HIGH SCORE!",0
StrP1:    .db "P1",0
StrP2:    .db "P2",0
StrWave:  .db "WAVE",0
StrHi:    .db "HI",0
StrBoss:  .db "BOSS",0

.bank 4 slot 5
.org 0
MapPlay:
  .incbin "data/maps.bin" skip 0 read 2048
MapTitle:
  .incbin "data/maps.bin" skip 2048 read 2048
MapOver:
  .incbin "data/maps.bin" skip 4096 read 2048

