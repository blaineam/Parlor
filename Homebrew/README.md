# Homebrew/

Original Parlor games and toys (AGPL-3.0-or-later), each with a `build.sh`. Every system gets its own game: no two share a
title, concept or look, so a library never shows the same game under different system labels (`StarterPackTests` enforces
unique titles). Built ROMs are copied into `Showcase/roms/<system>/` (3D systems) or used from here, listed in
`Showcase/starter-pack.json`; `scripts/build-starter-pack.py` assembles the app's StarterPack from that manifest.

| Folder | Game | What it is | Toolchain |
|---|---|---|---|
| `n64` | **Moonlap** | Lap a shaded moon on three tilted rings; swap rings, reverse spin, collect stardust, dodge meteors | libdragon in Docker (`anacierdem/libdragon`) |
| `ps1` | **Tidebeat** | Four-lane reef rhythm game, dithered 15-bit gradients | PSn00bSDK v0.24 in Docker (downloaded into `.sdk/`) |
| `psp` | **Dimmer** | 5x5 lamp puzzle, solvable boards, levels | PSPDEV (`~/pspdev`, or the `pspdev/pspdev` Docker image) |
| `nds` | **Fizzpop** | Stylus bubble popping on the touch screen, HUD on the top screen | BlocksDS in Docker (`skylyrac/blocksds`) |
| `snes` | **Aurora Veil** | Two ringed planets over an aurora sky, SPC700 chime | WLA-DX (`wla-65816`, `wla-spc700`) |
| `sms` | **Gem Grotto** | Two faceted gems in a jewel cave, minor-key PSG chime | WLA-DX (`wla-z80`) |
| `pce` | **Meteor Parade** | Two comets with tails, raster-split parallax stars | WLA-DX (`wla-huc6280`) |
| `atari2600` | **Ripple Duel** | Diamond and ring through rippling colour bars | DASM |
| `atari7800` | **Prism Chase** | Chase gems and orbs across a rainbow field | DASM, `gen_gfx.py` |
| `sg1000` | **Dewdrop** | Slide a leaf basket under falling dewdrops, dodge red sparks; TMS9918 sprites, PSG beeps | WLA-DX (`wla-z80`) |
| `atari800` / `atari5200` | **Lane Run** / **Comet Lanes** | One source, two builds: dodge across lanes (8-bit executable) and the 32 KB 5200 cartridge version | ca65 (cc65), `gen_chars.py` |
| `uzebox` | **Arkanoid** (Uzebox project demo, GPL-3.0-or-later) | Prebuilt `.uze` from the Uzebox repository; see Homebrew/uzebox/NOTICE | the Uzebox project |
| `chip8` | **Drop Catch** | Slide the tray under a falling bead; keys 4 and 6 | `asm.py` (own assembler, Python 3 only) |
| `lynx` | **Lantern Drift** | Steer a lantern through drifting motes | cc65 |
| `games` | | The portable C games above (`moonlap.c`, `tidebeat.c`, `dimmer.c`, `fizzpop.c`) and their shared kit: `pg.h` (interface), `kit.h` (drawing), `synth.c` (music and effects, per-game `PgScore`), `host_test.c` (host preview) | none |
| `art` | | `orbart.py`: font, sprite shapes, palettes and themes for the SNES, SMS and PCE cartridges | Python |

Preview a 3D-system game on the host (writes PPM frames and a WAV of the music loop):
`cc -O2 -o /tmp/pg games/host_test.c games/moonlap.c games/synth.c && /tmp/pg 320 240 /tmp/ml` (sizes: N64 and PS1 320x240, PSP 480x272, DS 256x192; add `-DPG_TOP` for Fizzpop's top screen).
Boot each ROM in its shipped core with `cargo build --release -p parlor-host --example boot` (see docs/CORE-QA.md).
