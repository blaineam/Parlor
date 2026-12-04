# Parlor showcase catalog

Research date: 2026-12-02. Extends `docs/research/homebrew-and-review.md`. Not legal advice. "Read" means I read the repo README/LICENSE or the author's itch page directly (not only the Homebrew Hub database field). The license text I read for each ROM is saved next to it as `roms/<system>/<name>-LICENSE.txt`, with the ROM's SHA-256. ROMs were downloaded from raw.githubusercontent.com (Homebrew Hub database mirrors or the author's repo) and checked for size and header.

## 0. The starter pack (what the app ships, opt-in)

Built by `scripts/build-starter-pack.py` from `Showcase/starter-pack.json` into `Apple/Parlor/Resources/StarterPack/` (ROMs, covers, `catalog.json`). The app shows each game's cover, real system, credit and license before the player taps Add; nothing is installed until then. 37 games, 7.8 MB of ROMs (budget 15 MB), 0.8 MB of covers. Excluded on purpose: The Purple Night (8 MB padded ROM, over budget; stays in `roms/gba/`), Balloon Master (kaiju-style character, not yet reviewed; stays in `roms/sms/`), and the duplicate Master System/Game Gear/Game Boy builds of The Royal Game of Ur and Waternet SMS (kept in `roms/`).

Every game appears under its real system. Parlor's own games carry the **Parlor Arcade** collection tag (a shelf, not a system): Bumper Bash, Slice Showdown, Pizza Puck and Topping Panic (original no-content cores in `Cores/`), plus ten original homebrew titles for real systems in `Homebrew/`, each with its own name, concept and look: Aurora Veil (SNES), Gem Grotto (Master System), Meteor Parade (PC Engine), Ripple Duel (Atari 2600), Prism Chase (Atari 7800), Lantern Drift (Lynx), Moonlap (N64), Tidebeat (PlayStation), Dimmer (PSP) and Fizzpop (DS) (`Homebrew/games`). All AGPL-3.0-or-later, original art and audio.

### Added 2026-12-02 (second pass; license text read from each upstream repo, saved as `roms/<system>/<name>-LICENSE.txt`)

| Title | System | Players | Author | Code/asset license | Source | ROM |
|---|---|---|---|---|---|---|
| **The Royal Game of Ur** | nes | 1-2 | slaapliedje | GPL-3.0-or-later | https://github.com/slaapliedje/ur | `nes/royal-game-of-ur.nes` |
| **The Royal Game of Ur (Mega Drive)** | genesis | 1-2 | slaapliedje | GPL-3.0-or-later | https://github.com/slaapliedje/ur | `genesis/royal-game-of-ur.md` |
| **robotfindskitten** | nes | 1-2 | Damian Yerrick | zlib | https://github.com/pinobatch/rfk-nes | `nes/robotfindskitten.nes` |
| **ZorchenRunner** | nes | 1 | Zorchenhimer | MIT | https://github.com/zorchenhimer/nes-runner | `nes/zorchen-runner.nes` |
| **Libbet and the Magic Floor** | gb | 1 | Damian Yerrick, Martin Korth | zlib | https://github.com/pinobatch/libbet | `gb/libbet.gb` |
| **Big2Small** | gb | 1 | Matthew Steele | GPL-3.0-or-later | https://github.com/mdsteele/big2small | `gb/big2small.gb` |
| **Waternet** | gbc | 1 | Willems Davy | MIT | https://github.com/joyrider3774/waternet | `gbc/waternet.gbc` |
| **Waternet (Game Gear)** | gg | 1 | Willems Davy | MIT | https://github.com/joyrider3774/waternet | `gg/waternet.gg` |
| **Geometrix** | gbc | 1 | Antonio Nino Diaz | GPL-3.0-or-later | https://github.com/AntonioND/geometrix | `gbc/geometrix.gbc` |
| **uCity** | gbc | 1 | Antonio Nino Diaz | GPL-3.0-or-later code; CC BY-SA 4.0 graphics and music | https://github.com/AntonioND/ucity | `gbc/ucity.gbc` |
| **GRIMLIGHT: The Hollow Bell** | gba | 1 | retroromrunner | MIT | https://github.com/retroromrunner/grimlight | `gba/grimlight.gba` |
| **KleleAtoms MD** | genesis | 1-4 | Nightwolf-47 | MIT | https://github.com/Nightwolf-47/KleleAtoms-MD | `genesis/kleleatoms.md` |
| **Pong for the Atari 2600** | atari2600 | 1-2 | miertink | MIT | https://github.com/miertink/atari-pong | `atari2600/pong.a26` |
| **Cyloid** | atari2600 | 1 | Keith Adler | MIT | https://github.com/keithadler/cyloid | `atari2600/cyloid.a26` |
| **Legendary Spear** | atari2600 | 1 | DChristianson | MIT | https://github.com/DChristianson/legendary-spear | `atari2600/legendary-spear.a26` |
| **Berta and Butterflies** | atari2600 | 1-2 | vandalton | MIT | https://github.com/vandalton/BertaAndButterflies | `atari2600/berta-and-butterflies.a26` |
| **Gothicvania** | snes | 1 | donth77 | MIT code; CC0 art (ansimuz) | https://github.com/donth77/snes-homebrew | `snes/gothicvania.sfc` |

Boot verification (headless, `tools/capture` with the core in brackets; screenshots inspected): every new ROM reached a real title, menu or game frame. Royal Game of Ur [fceumm, clownmdemu], robotfindskitten [fceumm], ZorchenRunner [fceumm], Libbet [mgba], Big2Small [mgba], Waternet GBC [mgba] and GG [gearsystem] (menus only), Geometrix [mgba], uCity [mgba] (splash, menu and map generator only), GRIMLIGHT [mgba], KleleAtoms [clownmdemu], the four 2600 ROMs [stella], Gothicvania [bsnes]. The six `Homebrew/` cartridges booted in bsnes, gearsystem, pce_fast, stella (title only), prosystem and handy. Two-player input was not exercised headlessly; player counts come from each README. Not simulator-verified: see the report for the simulator checks.

Caveats: blanket-license-only items (assets not itemised): Libbet, KleleAtoms (title art by GreffMASTER), ZorchenRunner, GRIMLIGHT, Cyloid, Legendary Spear, Berta and Butterflies, Pong. Several 2026 repos are AI-assisted (Royal Game of Ur ships a CLAUDE.md); their licenses are clear grants. GPL titles: the source link is shown in the app. uCity has CC BY-SA media: the ROM must stay unmodified.

### Second-pass rejections
TreeJumper (Lynx; no named copyright holder, unattributed sprites), Town Patrol (Lynx; no prebuilt ROM), Spacewar 7800 (needs an FPGA math unit), Atari Gamma Force (derived music/maps, no ROM), Dragon Blaster (SMS; third-party art packs not individually read), Batrachomyomachia (rights disclaimer), Lunch Break, battle-4tris and tank-battle (no asset statement, name/IP risk), RoboRun-NES (PAL only), Zap Ruder (light gun), 240p Test Suite (not a game), uCity Advance (NC assets), GBAtris (copyrighted music), Attack on Voxelburg (asset repo unlicensed), Galactic Quest, Solar Guard, Minicraft GBA, Trogdor GBA, Kaz's Knickers (ripped graphics), TurboSnake (CD image), Madpew's Battlegrounds (no license file), Pink Wall (third-party music), Kibalchish. No prebuilt ROM with a clear license was found for N64, NDS or PSP (and Parlor has no core for them yet), nor for a cartridge PC Engine title: the PC Engine, Atari 7800 and Lynx entries in the pack are our own cartridges.

## 1. Verified and downloaded (first pass)

| Title | System | Players | Author | Code license | Asset license (art, music) | License read at | ROM (size, SHA-256 prefix) |
|---|---|---|---|---|---|---|---|
| **FIREBRAWL** | Mega Drive/Genesis | 1-2 (versus, fireball fighter) | Safety Stoat Studios (Jerell Sworth) | Apache-2.0 | Third-party, each checked on its source page: Cleric sprite CC BY 3.0, fireball CC0, two sounds CC0, two sounds CC BY 4.0, title font "Crackling Fire" 1001Fonts free-for-commercial, Maslowski painting public domain by age | https://github.com/jerellsworth/FIREBRAWL (LICENSE, ASSETS.md); OGA and Freesound pages listed in the license file | `genesis/FIREBRAWL.bin` 786432 B, 08e09ba3 |
| **RHDE: Furniture Fight** | NES | 2 (breaking-and-entering strategy, local versus) | Damian Yerrick (Pino P.) with NovaSquirrel (graphics, concept); music The Eighth Bit | GNU All-Permissive (FSFAP) | Same blanket statement covers "the manual and the associated program"; credited contributors have no separate terms (caveat) | https://github.com/pinobatch/rhde-nes (README Legal, LICENSE.txt, USAGE.html credits) | `nes/rhde.nes` 32784 B, b2c4748a |
| **Concentration Room** | NES | 1-2 (card-matching, 2P turns, or vs CPU) | Damian Yerrick | GPL-3.0-or-later, plus an exception allowing exact iNES copies without source | Same statement ("the accompanying program") | https://github.com/pinobatch/croom-nes (README Legal) | `nes/croom.nes` 24592 B, 9b0b1e9b |
| **Thwaite** | NES | 1 (Missile Command-style, very polished) | Damian Yerrick | GPL-3.0-or-later (some generic files zlib-like) | Graphics and music by the author; extra music Beethoven (public domain) | https://github.com/pinobatch/thwaite-nes (README Credits, Legal) | `nes/thwaite128.nes` 24592 B, 80e0918e |
| **Annalog** | NES | 1 (programming Metroidvania, 393 KB, best-looking NES pick) | Matthew Steele; music Jon Moran | GPL-3.0-or-later for the whole project (no separate asset license) | Project-wide GPL (caveat: assets not separately stated) | https://github.com/mdsteele/annalog (README License); DB `gameLicense: GPL-3.0-or-later` | `nes/annalog.nes` 393232 B, 4f485e65 |
| **Tobu Tobu Girl** | GB | 1 | Simon Larsen (Tangram Games) | MIT | CC BY 4.0 (images, text, sound, music) | https://github.com/SimonLarsen/tobutobugirl (README, LICENSE) | `gb/tobu.gb` 262144 B, 5d3871ca |
| **Tobu Tobu Girl Deluxe** | GBC | 1 (colour, extra modes) | Simon Larsen | MIT | CC BY 4.0 (all assets) | https://github.com/SimonLarsen/tobutobugirl-dx (README, LICENSE) | `gb/tobudx.gb` 262144 B, 0a0e8018 |
| **Dawn Will Come** | GB | 1 (atmospheric top-down/platform adventure, GB Studio) | eishiya (art with H0lyhandgrenade; music Kezia Salmon) | MIT (GB Studio engine code by Chris Maltby also MIT) | CC BY 4.0 (art and music) | https://github.com/eishiya/DawnWillCome (README "Licenses"); itch page lists the same | `gb/DawnWillCome.gb` 2097152 B, 3a3b9881 |
| **The Purple Night** | GBA | 1 (run-and-sword platformer) | Corwin and Gwilym Kuiper; music Sam Williams | MPL-2.0 | CC BY-SA 4.0 ("Asset license" field on the author's page) | https://lostimmortal.itch.io/the-purple-night; agb repo https://github.com/agbrs/agb | `gba/the-purple-night.gba` 8388608 B (8 MB padded), 646c2a5d |
| **The Hat Chooses the Wizard** | GBA | 1 (catch-your-hat platformer) | Corwin and Gwilym Kuiper | MPL-2.0 | CC BY-SA 4.0 for graphics; music "Sylvan Waltz" by Otto Halmen, CC BY 3.0 | https://lostimmortal.itch.io/the-hat-chooses-the-wizard | `gba/the-hat-chooses-the-wizard.gba` 2097152 B, 77d180e4 |
| **2048 for the Atari 2600** | Atari 2600 | 1-2 (two players alternate on one board) | Carlos Duarte do Nascimento (Chester); cartridge art Jenn Harrison (not in ROM) | MIT | No art/music assets in the ROM; based on 2048 by Gabriele Cirulli (MIT) | https://github.com/chesterbr/2048-2600 (README, LICENSE) | `atari2600/2048.bin` 2048 B, c85dc220 |

Full SHA-256 values are in each license file. Source URLs for the ROMs are in the same files.

Why each is fun to show off:
- FIREBRAWL: instant two-player fireball duel with big sprites and a lively look, the best Genesis couch demo found.
- RHDE: two players build furniture forts and then raid each other, an unusual local versus NES game.
- Concentration Room: friendly two-player card-flip game; also a safe test ROM.
- Thwaite: crisp, colourful defence game with flickering transparency effects.
- Annalog: a large, handsome NES adventure that shows the emulator handling a 384 KB MMC3-class ROM.
- Tobu Tobu Girl and Deluxe: bouncy, colourful GB/GBC platformer with great music.
- Dawn Will Come: moody GBC-style art, a good dark-mode screenshot.
- Purple Night and Hat: smooth GBA sprites and parallax, with real attribution-friendly art.
- 2048-2600: a tiny 2 KB ROM that proves 2600 support.

Required attribution (put in the app's Licenses screen and review notes):
- FIREBRAWL: "FIREBRAWL by Safety Stoat Studios, Apache-2.0. Cleric sprite by Calciumtrice, CC BY 3.0 (opengameart.org/content/animated-cleric). Sound effects by juskiddink and InspectorJ, CC BY 4.0 (freesound.org). Fireball art and two sounds CC0."
- Tobu Tobu Girl and Deluxe: "Tobu Tobu Girl (c) Simon Larsen / Tangram Games. Code MIT. Assets (images, text, sound, music) CC BY 4.0."
- Dawn Will Come: "Dawn Will Come (c) eishiya. Art (c) H0lyhandgrenade and eishiya, music (c) Kezia Salmon, CC BY 4.0. Code MIT, engine (c) 2020 Chris Maltby."
- The Purple Night and The Hat Chooses the Wizard: "by Corwin and Gwilym Kuiper (agb project). Code MPL-2.0, assets CC BY-SA 4.0. Purple Night music by Sam Williams. Hat music 'Sylvan Waltz' by Otto Halmen, CC BY 3.0." CC BY-SA is share-alike: do not alter the ROMs and ship them under another license.
- RHDE: "(c) 2011-2016 Damian Yerrick. Copying and distribution permitted in any medium without royalty provided the copyright notice and this notice are preserved." Keep the notice.
- Concentration Room and Thwaite: "(c) Damian Yerrick, GPL-3.0-or-later." Offer corresponding source (https://github.com/pinobatch/croom-nes, https://github.com/pinobatch/thwaite-nes). Concentration Room's exception allows the exact iNES file without source.
- Annalog: "(c) Matthew Steele, GPL-3.0-or-later, https://github.com/mdsteele/annalog". Offer source. Music by Jon Moran is credited by the DB.
- 2048-2600: "(c) 2014 Carlos Duarte do Nascimento, MIT. Based on 2048 by Gabriele Cirulli."

Caveats on the GPL titles: GPL-3 is not a restriction on running a ROM in a user's app, but if Parlor distributes the ROM it should offer the source link. The app license question is already covered in Part 3 of the earlier research.

## 2. Verified, but no ROM to download (libretro-native cores, built from source)

| Title | Players | Author | License read | Notes |
|---|---|---|---|---|
| **Mr.Boom** (Bomberman-style) | up to 8 on one screen with controllers, plus netplay and AI bots | Remdy Software | MIT, "Copyright (c) 2017 Remdy Software" (https://github.com/libretro/mrboom-libretro, LICENSE). Debian main's copyright file for mrboom 5.5+ds-1 lists the whole tree as MIT, Copyright 1999-2024 Remdy Software, with only the SDL2 xBRZ filter (GPL-3+, not in the libretro core) and libretro-common as exceptions (https://sources.debian.org/data/main/m/mrboom/5.5+ds-1/debian/copyright). | This is the strongest multiplayer item. Graphics and music are embedded in the core and covered by the same MIT statement, and Debian main only ships DFSG-free assets. The authors do not publish a separate asset statement, so the Debian file is corroboration, not primary proof. Attribution: keep "Copyright (c) 2017 Remdy Software, MIT". Saved in `roms/libretro/mrboom-LICENSE.txt`. |
| **Anarch** | 1 | Miloslav Ciz (drummyfish) | CC0 for code and all art ("All art is original work and licensed CC0 (as well as code)"), https://gitlab.com/drummyfish/anarch (README, LICENSE). | Cool-looking retro raycast shooter (robots, no gore). No attribution required. Saved in `roms/libretro/anarch-LICENSE.txt`. |
| **2048** libretro core | 1 | Gabriele Cirulli | Public Domain per libretro info; repo Unlicense (from the earlier research) | Already in the earlier doc. Not re-read. |

## 3. Probable, not downloaded (asset provenance stated only at repo level)

| Title | System | Players | License evidence | Why held back |
|---|---|---|---|---|
| Sushi Nights | GB | 1 | MIT, Copyright 2021 Zalo (https://github.com/Zal0/SushiNights LICENSE). Art by Kirblue, Maikel Ortega and Sergio de Prado is credited, with no separate asset terms. | Blanket MIT only. Very good looking, so worth one author email. |
| Squishy the Turtle | GB | 1 | MIT repo LICENSE (https://github.com/potatolain/SquishyTheTurtle). | Asset terms not stated. |
| 2048gb | GB | 1 | zlib, Copyright 2014 Sanqui. | README says tile graphics were made by "beware of bgb fame", so third-party. |
| Libbet and the Magic Floor | GB | 1 | zlib, Copyright 2002, 2012 Martin Korth, 2018, 2024 Damian Yerrick (https://github.com/pinobatch/libbet README Legal). | Assets not itemised. |
| Skyland | GBA | 1 | README: "The software and source code are provided under the terms of the MPL2.0 license" (https://github.com/evanbowman/skyland). | Art and music not stated separately. |
| Super Tilt Bro. | NES | 1-2 platform fighter, a Smash clone, the best NES versus game found | The author wrote on the itch page that the game "is licensed under the WTFPL" and may be freely redistributed; repo LICENSE is WTFPL v2 (https://github.com/sgadrat/super-tilt-bro). Soundtrack is "mostly CC-BY" per the author. | Not downloaded because the itch ROM `super_tilt_bro_(E).nes` (1 MB) uses the Rainbow mapper and does not run on standard cores. The author's own README says only the network-free UNROM build (`tilt_no_network_unrom_(E).nes`) works in any emulator, and it must be built from source. No prebuilt UNROM ROM is published. Credits (David Revoy art, composers) are in the in-game credits screen. Revisit if Parlor adds a Rainbow core, or build the UNROM variant. |

## 4. Rejected, with reason

| Title | Reason |
|---|---|
| Nova the Squirrel, Big City Sliding Blaster and other NovaSquirrel art | Assets CC BY-NC-SA 4.0. |
| MeteoRain (GBA) | In-game music "Overmode" by Warlord is CC BY-NC-SA. |
| Rebound GB (DevEd) and Potion Panic (DevEd) | Author page: asset license CC BY-NC-SA 4.0, although code is MIT. |
| Knurps Egg Rescue (NES), Book of Awakenings | Assets under NC licenses on the author's itch page. |
| Beat Beast (GBA, afska) | Code MIT, but music CC BY-NC 4.0 and CC BY-NC-SA 3.0 (`#licenses/assets/music.txt` in the repo). |
| Tuff (GB) | README: all graphics, characters, sounds and maps "All rights reserved". Only code is MIT. |
| Petris, Pluto's Corner, Superconnard (GB) | CC BY-NC-SA per DB. |
| Dinothawr, Cannonball (libretro) | Non-commercial per libretro info files. |
| Spacegulls, Micro Mages, Lizard and other free itch NES ROMs | Spacegulls (1-2 players): page read, free download but no license stated, so all rights reserved. Micro Mages and Lizard: itch license fields were empty in my scrape; pages not read in full. UNVERIFIED, excluded. |
| Princess Rescue (2600) | AtariAge thread: source shared "for people to learn from"; permission is NOT granted for physical cartridges. No license grant. |
| FlameBall (Genesis, 2P dragon tennis) | No license on the repo or itch page. |
| GBC Spelunky, Syobon Action, Xrick, Porklike GB, Cave Story ports | Fan games, clones of, or ports using others' IP or assets. |
| GB Corp. (GB) | Code MIT, but a commercial release with physical edition; 2P is link-cable only; assets not licensed. |
| Max Pirate, Renegade Rush, Shock Lobster, Wyrmhole (GB) | Built from third-party itch/OGA asset packs and fonts whose own licenses I could not verify (e.g. GB Oracles by GibbonGL, Spy Fighter pack, Mumu shooter set, Lucky Bestiary). Renegade Rush's itch page does say CC BY 4.0 for assets, but that overrides packs the author does not own. |
| Apotris (GBA) | The repo LICENSE.txt is AGPL-3.0 (the DB says GPL-3.0). The tracker music is bundled as `.mod/.it` files with no per-track licenses I could find. Its multiplayer is link-cable only. UNVERIFIED for music. |
| Cybercoaster (NES) | UNVERIFIED. Only the Homebrew Hub database says CC-BY-4.0. The zip's readme.txt states no license and I could not find the author's own statement. Do not bundle until Fizzer confirms. |
| Open Twin Dragons (NES) | Built from another studio's freely available assets with only "some" CC art, so provenance is unclear. |
| Gong (libretro Pong clone, 2 players) | libretro info says GPL v3; I did not read the source repo. UNVERIFIED. |
| retrobrews/* collections | Their READMEs say ROMs are "approved for free distribution on this site/project only". That is not a license. |

## 5. Gaps by system

- **SNES, Master System, PC Engine, Atari 7800, Atari Lynx:** I found no title with a license I could read covering both code and assets. Leads that were not verifiable in this pass: Super Boss Gaiden, Skipp and Friends and Horizontal Shooter (SNES); Space Ava 201 (TurboGrafx-CD, Nicole Express, code on GitHub, license not read); Blasting Robots (Lynx Jam 2024, devlog says open source, page 404 from this fetcher). The earlier research's SDK-sample route (PVSnesLib, SGDK, devkitSMS, cc65 examples, built from source) remains the practical option for these systems.
- **2-4 player local on one screen:** Only Mr.Boom (up to 8), FIREBRAWL (2), RHDE (2), Concentration Room (2) and 2048-2600 (2, turn-based) were verified. Super Tilt Bro. would be the best fifth but needs the Rainbow mapper or a source build.
- **Homebrew Hub metadata caveat:** newer database entries use the keys `gameLicense` and `assetsLicense` instead of `license`, so the earlier research's parse of the `license` field missed entries such as Annalog, Thwaite, RHDE, Concentration Room and Beat Beast.
- **Size note:** The Purple Night ROM is 8 MB (padded); the whole `roms/` folder is about 14 MB.
