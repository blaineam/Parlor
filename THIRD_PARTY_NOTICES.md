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


## Added after launch (2026-12-07)

- Atari800 (GPL-2.0-or-later, libretro-atari800): Atari 8-bit computers and Atari 5200. Includes the AltirraOS and Altirra 5200 replacement ROMs and Altirra BASIC by Avery Lee, "copying and distribution permitted in any medium" (see the notice in the core's `.info`/source). Parlor's build removes the host shell-command call sites.
- jaxe (MIT, Kurt Dahl): CHIP-8, SUPER-CHIP and XO-CHIP. Parlor's build gives `RND` a seeded generator inside the save state.
- Uzem (MIT, libretro-uzem, from Uzebox's Uzem by David Etherton and Uze): Uzebox. Parlor's build completes the save state.
- Gearsystem (GPL-3.0-or-later) now also serves the SG-1000.
- Homebrew used to test them: Dewdrop, Lane Run, Comet Lanes and Drop Catch are original Parlor work (AGPL-3.0-or-later; `Homebrew/`). `Homebrew/uzebox/arkanoid.uze` is "Uzebox Arkanoid" by Alec Bourque (GPL-3.0-or-later) from https://github.com/Uzebox/uzebox, used as a test fixture and not bundled in the app.
