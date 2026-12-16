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
| `snes` | **Aurora Veil** | Co-op (1-2 players) sky defence: glide a ringed planet along the veil, catch falling aurora shards (streak multiplier), pulse your ring to bounce debris; a shared shield drains on misses, a wave every eight shards, game over then restart. Parallax stars and aurora curtain, SPC700 looping song and effects | WLA-DX (`wla-65816`, `wla-spc700`), `gen_data.py` |
| `sms` | **Gem Grotto** | Falling-gem match puzzle (1-2 players): three-gem columns, match 3+ across, down or diagonally, chains, speed ramp, top-out ends the game; two-player sends junk rows; title, score, best, pause, minor-key PSG music loop | WLA-DX (`wla-z80`), `gen_data.py` |
| `pce` | **Meteor Parade** | Side-scrolling shooter: split the meteor parade, grab power-ups, beat a boss every 4th wave, 2P co-op, raster-split parallax stars | WLA-DX (`wla-huc6280`) |
| `atari2600` | **Ripple Duel** | Complete 2-player arena duel: a diamond and a ring fire wobbling ripples across rippling colour bars; first to 7 wins, CPU ring in 1P, SELECT sets ripple speed, ripples speed up as points pile up, title, win screen, restart, music loop and effects (4K) | DASM, `gen_title.py` |
| `atari7800` | **Prism Chase** | A real game, 1-2 players co-op: steer a prism over a rainbow field, grab five gems to clear a level while orbs hunt you (more orbs, faster, every level); every third gem is a power gem that makes the orbs shy so you can pop them for doubling points; fire dashes; 3 shared lives, extra life every third level, session high score, title and game-over screens, sound effects and a music loop. Pad 1 fire starts solo, pad 2 fire starts two-player; RESET returns to the title. MARIA 160A with double-buffered zone display lists in RAM, fixed-seed LFSR | DASM, `gen_gfx.py` |
| `sg1000` | **Dewdrop** | Slide a leaf basket under falling dewdrops, dodge red sparks; TMS9918 sprites, PSG beeps | WLA-DX (`wla-z80`) |
| `atari800` / `atari5200` | **Lane Run** / **Comet Lanes** | One source, two builds: dodge across lanes (8-bit executable) and the 32 KB 5200 cartridge version | ca65 (cc65), `gen_chars.py` |
| `uzebox` | **Zombienator** (Uzebox project demo by Peter Hedman, GPL-3.0-or-later) | `.uze` rebuilt unchanged from the project's source with `build.sh`; see Homebrew/uzebox/NOTICE | avr-gcc and the project's packrom |
| `sgx` | **Twin Layers** | Original SuperGrafx program: one scrolling layer on each video chip, priority controller on; left and right set the speed, I stops, II reverses | ca65 (cc65), `build.sh` |
| `ngpc` | **PENGU** (Steven MacDonald, MIT) | Prebuilt release from the project's repository; see THIRD_PARTY_NOTICES.md | the project's own |
| `wswan` | **wsc-parallax** (Joe Kennedy, MIT) | Colour parallax demo, no pad input; prebuilt release | Wonderful Toolchain (the project's) |
| `vb` | **VUEngine Platformer Demo** (MIT) | Prebuilt "Release" build from the project | VUEngine (the project's) |
| `pokemini` | **mapview**, **sound_tst** (PokeMini project examples, GPL-3.0-or-later) | Prebuilt from `dev-misc/examples` in the project's repository | the project's assembler |
| `jaguar` | **snake128** (42Bastian, public domain with credit) | 128-byte GPU boot intro game; ROM from the project's repository | the project's |
| `chip8` | **Drop Catch** | Slide the tray under a falling bead; keys 4 and 6 | `asm.py` (own assembler, Python 3 only) |
| `flash` | **Burrow Pop** | Whack the mole in nine burrows for 30 seconds; best score kept in a Flash SharedObject (tests Parlor's Flash saves) | `makeswf.py` + `burrowpop.py` (own SWF writer and AVM1 compiler, Python 3 only) |
| `lynx` | **Lantern Drift** | Full endless cave game: carry a lantern down a scrolling cavern, gather motes to keep the fuel up, dodge hunting wisps, A = light burst; chain scoring, 9 levels, game over + restart, music and effects | cc65 |
| `games` | | The portable C games above (`moonlap.c`, `tidebeat.c`, `dimmer.c`, `fizzpop.c`) and their shared kit: `pg.h` (interface), `kit.h` (drawing), `synth.c` (music and effects, per-game `PgScore`), `host_test.c` (host preview) | none |
| `art` | | `orbart.py`: font, sprite shapes, palettes and themes for the SNES, SMS and PCE cartridges | Python |

Preview a 3D-system game on the host (writes PPM frames and a WAV of the music loop):
`cc -O2 -o /tmp/pg games/host_test.c games/moonlap.c games/synth.c && /tmp/pg 320 240 /tmp/ml` (sizes: N64 and PS1 320x240, PSP 480x272, DS 256x192; add `-DPG_TOP` for Fizzpop's top screen).
Boot each ROM in its shipped core with `cargo build --release -p parlor-host --example boot` (see docs/CORE-QA.md).
