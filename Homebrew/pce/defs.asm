; Constants and RAM layout.

.define PADU $01
.define PADR $02
.define PADD $04
.define PADL $08
.define PADI $10
.define PADII $20
.define PADSEL $40
.define PADRUN $80

; object types
.define TY_SHIP1 1
.define TY_SHIP2 2
.define TY_BOSS 3
.define TY_ML 4
.define TY_MM 5
.define TY_MS 6
.define TY_POW 7
.define TY_B1 8
.define TY_B2 9
.define TY_FX 10

.define NOBJ 48
.define SLMET 3
.define SLMETE 17
.define SLBUL 17
.define SLBULE 41
.define SLFX 41
.define SLFXE 48

; sound effects
.define SFX_SHOOT 0
.define SFX_HIT 1
.define SFX_BOOMS 2
.define SFX_BOOML 3
.define SFX_POWER 4
.define SFX_DIE 5
.define SFX_BLIP 6
.define SFX_NOVA 7
.define SFX_WAVE 8
.define SFX_WARN 9
.define SFX_BOSSDIE 10
.define SFX_SPIT 11

.define SATB $2600
.define BATSH $3000
.define HB 64            ; byte offset of the HUD (tile rows 1-3) inside the BAT shadow

; zero page ($2000-$20FF in the CPU map)
.enum $00
VBLF db
FRM db
FRH db
RNL db
RNH db
GST db            ; 0 title, 1 play, 2 pause, 3 game over
NPL db            ; number of players, 1 or 2
PD0 db            ; pad state: dirs in bits 0-3, I b4, II b5, select b6, run b7
PD1 db
PV0 db
PV1 db
PN0 db            ; newly pressed this frame
PN1 db
RD0D db
RD0B db
RD1D db
RD1B db
T0 db
T1 db
T2 db
T3 db
T4 db
T5 db
T6 db
T7 db
PL db
PH db
QL db
QH db
SPP dw
SXL db
SXH db
SYL db
SYH db
SPT db
SAL db
SAH db
STAT db
RK db
NBD db
LA db
LB db
NXL db
NXH db
NY db
NVXF db
NVXI db
NVYF db
NVYI db
KX db
KTY db
KXL db
KXH db
KY db
KOW db
KNS db
KVXF db
KVXI db
KVYF db
KVYI db
FPL db
WAVE db
WAVB db
WQ db
WTM db
WSP db
WST db
WCT db
ISBOSS db
BOSSN db
BHP db
BMAX db
BTM db
BHIT db
BSPIT db
MSGT db
MSGI db
MSGD db
GOT db
NHI db
FLN db
TKC db
TKL db
SONG db
CURS db
TTM db
HIL db
HIM db
HIH db
FLCL db
FLCH db
BCXL db
BCXH db
BCY db
.ende

; absolute RAM
.enum $2200
RCRL ds 8
RCRH ds 8
BXF ds 8
BXP ds 8
BVF ds 8
BVI ds 8
BLK ds 8
PST ds 2          ; 0 out, 1 alive, 2 dead (respawn timer)
PLV ds 2
PWL ds 2
PSH ds 2
PNV ds 2
PCD ds 2
PIN ds 2
PRT ds 2
PSCL ds 2
PSCM ds 2
PSCH ds 2
MPL ds 3
MPH ds 3
MSL ds 3
MSH ds 3
MDU ds 3
MVOL ds 3
MDEC ds 3
MFL ds 3
SFT ds 6
SFL ds 6
SFH ds 6
SFD ds 6
SFV ds 6
SFN ds 6
.ende

.enum $2300
OT ds 48
OXF ds 48
OXL ds 48
OXH ds 48
OYF ds 48
OYI ds 48
VXF ds 48
VXI ds 48
VYF ds 48
VYI ds 48
OHP ds 48
OTM ds 48
OAX ds 48
OCXL ds 48
OCXH ds 48
OCY ds 48
.ende

.macro VDC
  st0 #\1
  st1 #\2
  st2 #\3
.endm

.macro SETQ
  lda #<(BATSH+\1)
  sta QL
  lda #>(BATSH+\1)
  sta QH
.endm

.macro SETP
  lda #<\1
  sta PL
  lda #>\1
  sta PH
.endm
