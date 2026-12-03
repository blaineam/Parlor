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

## First-party games
**Bumper Bash** (Cores/bumperbash/): original 2-4 player game by the Parlor project, AGPL-3.0-or-later, all art and audio generated in code.

## Data fetched at runtime on the user's request (not bundled)
- Community cheat codes: libretro-database `cht/` (CC BY-SA 4.0), downloaded per game when the user taps "Download codes"; attribution is shown in the cheat manager.
- Achievement data, badges and leaderboards: RetroAchievements.org, only when the user signs in with their own account.
