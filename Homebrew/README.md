# Homebrew/

Original Parlor games and test cartridges (AGPL-3.0-or-later), each with a `build.sh`. Built ROMs are copied into
`Showcase/roms/<system>/` and listed in `Showcase/starter-pack.json`; `scripts/build-starter-pack.py` assembles the
app's StarterPack from that manifest.

| Folder | Game | Toolchain |
|---|---|---|
| `snes`, `sms`, `pce`, `atari2600`, `atari7800`, `lynx` | Orb-family test cartridges | WLA-DX, DASM, cc65, ... (see each `build.sh`) |
| `glimmer` | Glimmer Dash: the shared game (renderer, synth, 5x7 font), cover generator, host preview | none (portable C) |
| `n64` | Glimmer Dash, Nintendo 64 | libdragon in Docker (`anacierdem/libdragon`) |
| `ps1` | Glimmer Dash, PlayStation (HLE BIOS) | PSn00bSDK v0.24 in Docker (downloaded into `.sdk/`) |
| `psp` | Glimmer Dash, PSP | PSPDEV (`PSPDEV=~/pspdev`; needs brew `libmpc mpfr gmp zstd`) |
| `nds` | Glimmer Dash, Nintendo DS (FreeBIOS) | BlocksDS in Docker (`skylyrac/blocksds`) |

Preview the game on the host: `cc -O2 -o /tmp/gd glimmer/host_test.c glimmer/game.c glimmer/synth.c && /tmp/gd` writes PPM frames to /tmp.
Cover art: `python3 glimmer/gen_cover.py out.png 0..3`.
