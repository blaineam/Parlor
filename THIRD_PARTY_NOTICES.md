# Third-party notices

Parlor's own code is AGPL-3.0-or-later (see LICENSE). Everything below keeps its own license. Cores are separate libraries shipped inside the app bundle; their source is available from the upstream URLs and pinned commits listed here. Full evidence for each license is in docs/CORES-LICENSING.md.

| Component | Used for | License | Upstream | Pinned commit |
|---|---|---|---|---|
| mGBA (libretro build) | Game Boy / GBC / GBA core | MPL-2.0 | https://github.com/libretro/mgba | 1cf9aba08f86ce07e855cb255bfc254c56e24cd8 |
| libretro.h | core API header | MIT | https://github.com/libretro/RetroArch (libretro-common) | copied from the mGBA tree above |
| rcheevos v11.6.0 | RetroAchievements client (vendored in crates/parlor-host/vendor/rcheevos) | MIT | https://github.com/RetroAchievements/rcheevos | tag v11.6.0 |
| libretro.h (vendored copy) | compiling rcheevos' libretro helper | MIT | https://github.com/libretro/RetroArch (libretro-common) | master, fetched 2026-12-02 |
| Tobu Tobu Girl (homebrew, bundled demo) | demo content | MIT code, CC BY 4.0 assets (Simon Larsen) | https://github.com/SimonLarsen/tobutobugirl | ROM SHA-256 in Apple/Parlor/Resources/Homebrew/ATTRIBUTION.md |

Planned cores are listed with licenses in docs/CORES-LICENSING.md and are added here when they ship. Cores with non-commercial licenses (Snes9x, Genesis Plus GX, PicoDrive, DuckStation, FBNeo) and GPL-2.0-only cores (Gambatte) are never included.

Parlor is not affiliated with, endorsed by, or sponsored by Apple, Nintendo, Sony, Sega, Atari, Microsoft, Libretro, or any console maker or game publisher. All trademarks belong to their owners.

## First-party games (the Parlor Arcade collection)
Original work by the Parlor project, AGPL-3.0-or-later. All art is drawn in code and all audio is synthesised in code; no third-party assets.
- **Bumper Bash** (Cores/bumperbash/), 2-4 players.
- **Slice Showdown** (Cores/sliceshowdown/), reaction duel, 1-4 players.
- **Pizza Puck** (Cores/pizzapuck/), table hockey, 1-4 players (2v2 with four).
- **Topping Panic** (Cores/toppingpanic/), dodge-and-survive, 1-4 players.
- Shared C kit for the three newer games: Cores/kit/ (rasteriser, 5x7 font, chip synth, libretro glue), extracted from Bumper Bash.
- Original homebrew for real systems (Homebrew/): Aurora Veil (SNES), Gem Grotto (Master System), Meteor Parade (PC Engine), Ripple Duel (Atari 2600), Prism Chase (Atari 7800), Lantern Drift (Lynx), Moonlap (Nintendo 64), Tidebeat (PlayStation), Dimmer (PSP), Fizzpop (Nintendo DS; the four 3D-system games are `Homebrew/games`). Toolchains linked into those builds: libdragon (Unlicense), PSn00bSDK v0.24 libraries (MPL-2.0, https://github.com/Lameguy64/PSn00bSDK), PSPSDK/PSPDEV (BSD-style, https://pspdev.github.io), BlocksDS libnds (zlib, https://blocksds.skylyrac.net).

## Starter pack (optional, bundled in the app, installed only when the player taps Add)
Every third-party game is listed with its license, credit and source in Showcase/CATALOG.md; the license text read for each is stored beside its ROM under Showcase/roms/. The in-app starter pack shows the credit and license for each game before it is added. Source for GPL titles is at the upstream URLs listed there.

## Data fetched at runtime on the user's request (not bundled)
- Community cheat codes: libretro-database `cht/` (CC BY-SA 4.0), downloaded per game when the user taps "Download codes"; attribution is shown in the cheat manager.
- Game identification (Android, as on Apple): libretro-database `metadat/no-intro` and `metadat/redump` DATs (CC BY-SA 4.0, the No-Intro and Redump catalogues), downloaded per system when the user taps Identify or imports games, cached on the device, never bundled; credited on the Android Credits screen.
- Achievement data, badges and leaderboards: RetroAchievements.org, only when the user signs in with their own account.

## Test ROMs for the N64, DS and PSP cores (`Showcase/roms/{n64,nds,psp}`)

Details, hashes and licence files: `Showcase/roms/SOURCE-3d-systems.md`.

- JoypadTest-N64 by Christopher Bonhage, Unlicense.
- Quina (DS) by Coimbrice, MIT. Includes "Gem Waltz" by Haley Halcyon (CC BY 4.0, https://opengameart.org/content/gem-waltz-free-music-loop, converted to mono 16 kHz), Kenney Interface Sounds (CC0 1.0), the Mitr font (SIL Open Font License 1.1, copyright 2015 The Mitr Project Authors) and Maxmod (ISC). Full text in `Showcase/roms/nds/quina-THIRD_PARTY.txt` and `quina-OFL.txt`.
- Mazethingie (PSP) by Willems Davy, MIT.
- `rdpfill.z64` is original Parlor work (AGPL-3.0-or-later).

## 3D cores (bundled as separate frameworks)

Mupen64Plus-Next (GPL-2.0-only as built: GLideN64 is "GPL version 2"; mupen64plus-core and the libretro glue are GPL-2.0-or-later; CXD4 RSP is CC0), PPSSPP (GPL-2.0-or-later, FFmpeg LGPL-2.1-or-later, PSPSDK BSD notice), melonDS DS (JesseTG/melonds-ds 1.4.0, GPL-3.0-or-later, copyright Jesse Talavera-Greenberg; built on JesseTG's melonDS fork, copyright the melonDS team, GPL-3.0-or-later, with code from Dolphin, GPL-2.0-or-later, Teakra, MIT, FatFs, its own permissive licence, and tiny-AES-c, Unlicense; FreeBIOS BSD-2-Clause, copyright 2013 Gilead Kutnick; statically linked libslirp BSD-3-Clause, zlib, fmt MIT, GLM MIT, pntr zlib, yamc BSD-3-Clause, span-lite BSL-1.0, date MIT, libretro-common MIT; Open Sans, used for the core's own error screens, Apache-2.0 / OFL; the core generates its full attribution file at build time, `melondsds-LICENSE.txt`), melonDS 0.9.3 (libretro, GPL-3.0-or-later, same FreeBIOS; built but not bundled). Source for the exact revisions is in `scripts/core-recipes.sh`; see `docs/CORES-LICENSING.md` section 8 for the licensing decision record.

## Remote seat (browser guests), Rust crates in `crates/parlor-remote`

str0m (WebRTC, sans-IO), str0m-proto, str0m-apple-crypto, str0m-rust-crypto, dimpl (DTLS), sctp-proto and `is` (ICE): each MIT OR Apache-2.0, used under the MIT terms. No OpenSSL or BoringSSL is linked on Apple platforms (str0m's `apple-crypto` backend uses the system Security framework). The browser page (`crates/parlor-remote/web/index.html`) is original Parlor work (AGPL-3.0-or-later) and loads no third-party scripts. See `docs/REMOTE-SEAT.md`.

Windows and Linux remote seats (`crates/parlor-desktop`): libopus (BSD-3-Clause, Xiph.Org, Skype, Broadcom and others) through the `opus` and `opusic-sys` crates (MIT OR Apache-2.0 and BSD-3-Clause), built from source and statically linked; their copyright notices and licence texts are in each crate's source and reproduced in the source tree of the build. H.264 is not part of what Parlor ships: Windows uses the Media Foundation encoder that comes with the OS (the `windows` crate, MIT OR Apache-2.0), and on Linux the `openh264` crate (BSD-2-Clause, MIT OR Apache-2.0) only loads Cisco's own prebuilt libopenh264 binary (BSD-2-Clause, Cisco Systems) when the user has installed it; that binary is never built from source, bundled or downloaded by Parlor.


## Added after launch (2026-12-07)

- Atari800 (GPL-2.0-or-later, libretro-atari800): Atari 8-bit computers and Atari 5200. Includes the AltirraOS and Altirra 5200 replacement ROMs and Altirra BASIC by Avery Lee, "copying and distribution permitted in any medium" (see the notice in the core's `.info`/source). Parlor's build removes the host shell-command call sites.
- jaxe (MIT, kurtjd): CHIP-8, SUPER-CHIP and XO-CHIP. Parlor's build gives `RND` a seeded generator inside the save state.
- Uzem (MIT, libretro-uzem, from the Uzebox project's Uzem emulator): Uzebox. Parlor's build completes the save state.
- Gearsystem (GPL-3.0-or-later) now also serves the SG-1000.
- Homebrew used to test them: Dewdrop, Lane Run, Comet Lanes and Drop Catch are original Parlor work (AGPL-3.0-or-later; `Homebrew/`). `Homebrew/uzebox/zombienator.uze` is "Zombienator" by Peter Hedman, Copyright (C) 2009, GPL-3.0-or-later ("either version 3 of the License, or (at your option) any later version", header of demos/Zombienator/Zombienator.c), built unchanged from https://github.com/Uzebox/uzebox at commit 3e720fcce13f413d9114eed332ab54a0f5382d08 (`Homebrew/uzebox/build.sh`); it is a test fixture and is not bundled in the app.

## Added after launch, second round (2026-12-07)

Cores (all compiled into the app, each with its own licence; the source of each is the pinned commit in `scripts/core-recipes.sh`):

- Beetle SuperGrafx, Beetle NeoPop (Neo Geo Pocket), Beetle WonderSwan and Beetle VB (GPL-2.0-or-later, Mednafen by the Mednafen Team, libretro ports): PC Engine SuperGrafx, Neo Geo Pocket and Color, WonderSwan and Color, Virtual Boy.
- PokeMini (GPL-3.0-or-later, Copyright (C) 2009-2014 JustBurn and contributors): Pokemon Mini, with its free replacement BIOS.
- Virtual Jaguar (GPL-3.0, from the Virtual Jaguar project, libretro port): Atari Jaguar.

Homebrew used to test them (none is bundled in the app; each is kept in `Homebrew/` with its licence reproduced here):

- Twin Layers (`Homebrew/sgx/`): original Parlor work, AGPL-3.0-or-later.
- PENGU (`Homebrew/ngpc/pengu.ngp`), from https://github.com/underscore42/pengu (`releases/pengu.ngp`). MIT License, Copyright (c) 2026 Steven MacDonald / gandalf @ studioNOTsnk. Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, subject to the above copyright notice and this permission notice being included in all copies or substantial portions of the Software. THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND.
- wsc-parallax (`Homebrew/wswan/parallax.wsc`), from https://github.com/joffb/wsc-parallax (release 1). MIT License, Copyright (c) 2024 Joe Kennedy; the same permission notice as above applies.
- VUEngine Platformer Demo (`Homebrew/vb/vuengine-platformer-demo.vb`), from https://github.com/VUEngine/VUEngine-Platformer-Demo (release v20180905, "Release" build). MIT License, Copyright Jorge Eremiev and Christian Radke: "Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions: The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software."
- mapview and sound_tst (`Homebrew/pokemini/`), the example programs of https://github.com/pokemon-mini/pokemini (`dev-misc/examples/`), distributed in a repository licensed GNU GPL version 3 or later ("PokeMini - Pokemon-Mini Emulator, Copyright (C) 2014 JustBurn": "either version 3 of the License, or (at your option) any later version").
- snake128 (`Homebrew/jaguar/snake128.j64`), by 42Bastian, from https://github.com/42Bastian/JaguarDemos (`128/snake128`). The repository LICENSE reads: "This is free and unencumbered software released into the public domain. Anyone is free to copy, modify, publish, use, compile, sell, or distribute this software, either in source code form or as a compiled binary, for any purpose, commercial or non-commercial, and by any means. Any use of the source in whole or in part shall be credited." It is credited here.
- Arduboy3D (MIT, James Howard) was fetched, run and removed again, because the Arduboy core cannot restore a save state (docs/CORES-LICENSING.md section 9).

## Flash movies (2026-12-07)

- Ruffle 0.6.0 web build ("selfhosted", `Apple/Parlor/Resources/Flash/ruffle/`): Flash Player emulator, dual licensed MIT OR Apache-2.0, used under the MIT terms. Copyright (c) 2018 Ruffle LLC and Ruffle contributors. It runs inside the app's own web view from files bundled in the app (nothing is downloaded; App Review 2.5.2). The MIT text below is also shown in the app (Systems, Flash Games, Licences), together with the Apache-2.0 text (`LICENSE_APACHE`, kept beside the runtime). Files: `ruffle.js`, `core.ruffle.c80159b526e567babaf5.js`, `826bb0938097485a2c9d.wasm`. Source: https://github.com/ruffle-rs/ruffle (release v0.6.0 web package).
- Ruffle 0.6.0 web build on Android: the same files, read from `Apple/Parlor/Resources/Flash/ruffle/` at build time and packaged in the APK under `assets/flash/ruffle/` (SHA-256 pinned in `scripts/ruffle-web-pin.txt`); it runs in a sealed web view with no network, nothing is downloaded at run time. The MIT and Apache-2.0 texts ship beside it in the same folder and the Credits screen lists Ruffle with the other cores.
- Ruffle 0.8.0 desktop player (Windows and Linux, `ruffle/ruffle.exe` or `ruffle/ruffle` beside the program, fetched by `scripts/fetch-ruffle-desktop.sh` and pinned by SHA-256 in `scripts/ruffle-pin.txt`): the same project, MIT OR Apache-2.0, used under the MIT terms and unmodified. It runs as its own program with the network switched off; nothing is downloaded at run time. Its own `LICENSE.md` (the licences of the libraries inside it), `LICENSE_MIT` and `LICENSE_APACHE` sit beside it in every package, and the MIT and Apache-2.0 texts are shown in the app (Settings, About, Flash games). Source: https://github.com/ruffle-rs/ruffle (release v0.8.0, https://github.com/ruffle-rs/ruffle/releases/tag/v0.8.0).
- Burrow Pop (`Homebrew/flash/burrowpop.swf`): original Parlor work (AGPL-3.0-or-later), written with the project's own SWF writer and ActionScript compiler (`Homebrew/flash/makeswf.py`, `burrowpop.py`; Python 3 only). No Adobe or Macromedia tool, font or asset is used; it is a test fixture and is not bundled in the app.

Ruffle MIT licence text:

Copyright (c) 2018 Ruffle LLC <ruffle@ruffle.rs> and Ruffle contributors

Permission is hereby granted, free of charge, to any
person obtaining a copy of this software and associated
documentation files (the "Software"), to deal in the
Software without restriction, including without
limitation the rights to use, copy, modify, merge,
publish, distribute, sublicense, and/or sell copies of
the Software, and to permit persons to whom the Software
is furnished to do so, subject to the following
conditions:

The above copyright notice and this permission notice
shall be included in all copies or substantial portions
of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF
ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED
TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A
PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT
SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY
CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION
OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR
IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
DEALINGS IN THE SOFTWARE.
