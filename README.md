# Parlor

**Retro games, together.** A free, open-source retro game player for iPhone, iPad, Mac and Apple TV, built for the couch: pick up a controller (or two, or eight), invite friends with a link, and play. On the App Store it is called **Neon Parlor**; on your home screen it is Parlor. An Android beta shares the same engine.

No ads. No tracking. No accounts. Works fully offline once your games are on the device.

> Parlor ships **no commercial games and no BIOS or firmware**, and never will. You bring games you own or that are freely distributable. See [ANTI_PIRACY.md](ANTI_PIRACY.md).

## What it does

**Your library**
- Import from Files, iCloud Drive, drag and drop, whole folders and zips. Disc games (cue/bin, m3u multi-disc sets, CHD, PSP images) become one game.
- Cover art on request from the libretro community thumbnails; cartridges, cards and discs on the shelves wear a printed label made from each game's cover. Edit any detail or choose your own art.
- Optional iCloud sync: library, covers, saves, save states, settings and game files follow you between iPhone, iPad, Mac and Apple TV ([docs/SYNC.md](docs/SYNC.md)). Each Apple TV profile gets its own library ([docs/TVOS-USERS.md](docs/TVOS-USERS.md)).
- A starter pack of freely licensed homebrew and the original Parlor Arcade games, so there is something to play on first launch. Licenses are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

**Playing**
- Up to eight controllers at once; a new controller takes the next seat and each player's mapping is remembered per controller. The Siri Remote works as a basic controller on Apple TV.
- Touch controls with haptics, and a skin maker to design your own layout and look ([docs/SKINS.md](docs/SKINS.md)).
- Save states with thumbnails, auto-save and auto-resume, **rewind** (hold to scrub back) and a **jump back 10/30/60 seconds** ([docs/REWIND.md](docs/REWIND.md)). Resume a game on another device from where you left off.
- Cheat codes ([docs/CHEATS.md](docs/CHEATS.md)), RetroAchievements ([docs/ACHIEVEMENTS.md](docs/ACHIEVEMENTS.md)), CRT and LCD looks, sharp pixels, scaling modes.
- Screenshots, recording and streaming ([docs/CAPTURE.md](docs/CAPTURE.md)).

**Together**
- Start a game, share a link or QR code, and friends join from their own device or just a browser. No accounts, no chat. Netplay uses rollback where the core allows it ([docs/NETPLAY.md](docs/NETPLAY.md)); remote seats stream a player into your game ([docs/REMOTE-SEAT.md](docs/REMOTE-SEAT.md)). The relay forwards small game messages and logs nothing.
- Community online servers for DS and PSP multiplayer ([docs/ONLINE.md](docs/ONLINE.md)).

## Systems

| Family | Systems | Core |
|---|---|---|
| Nintendo | NES / Famicom, SNES, Game Boy, Game Boy Color, Game Boy Advance, Nintendo 64, Nintendo DS | FCEUmm, bsnes, mGBA, Mupen64Plus-Next, melonDS DS |
| Sony | PlayStation, PSP | PCSX-ReARMed, PPSSPP |
| Sega | Master System, Game Gear, Mega Drive / Genesis | Gearsystem, ClownMDEmu |
| Atari | 2600, 7800, Lynx | Stella, ProSystem, Handy |
| NEC | PC Engine / TurboGrafx-16 | PCE-Fast |

Cores are separate open-source emulators, each with its own license, and they ship inside the app bundle (no downloaded code). Only GPLv3-compatible cores are allowed: [docs/CORES-LICENSING.md](docs/CORES-LICENSING.md). Per-core test notes: [docs/CORE-QA.md](docs/CORE-QA.md).

## Platforms

| Platform | State |
|---|---|
| iOS / iPadOS | 1.0, as Neon Parlor on the [App Store](https://apps.apple.com/us/app/neon-parlor/id6842304681) |
| macOS (Apple silicon) | 1.0, as Neon Parlor on the [App Store](https://apps.apple.com/us/app/neon-parlor/id6842304681) |
| tvOS | 1.0, as Neon Parlor on the [App Store](https://apps.apple.com/us/app/neon-parlor/id6842304681) |
| Android | Beta ([Android/README.md](Android/README.md), [docs/ANDROID.md](docs/ANDROID.md)) |
| Windows / Linux, Quest | Planned ([docs/DESKTOP.md](docs/DESKTOP.md), [docs/QUEST.md](docs/QUEST.md)) |

## Building

You need a Mac with Xcode, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and a Rust toolchain.

```bash
cd Apple/Parlor
xcodegen generate            # writes Parlor.xcodeproj from project.yml
open Parlor.xcodeproj        # schemes: Parlor (iOS), ParlorMac, ParlorTV
```

The build runs two scripts for you: **Build Rust host** (`scripts/build-host.sh`) and **Embed libretro cores** (`scripts/embed-cores.sh`). Cores are built from upstream source by `scripts/build-core.sh` / `scripts/build-all-cores.sh` (recipes in `scripts/core-recipes.sh`, patches in `scripts/patches/`); only the cores listed in `scripts/shippable-cores.txt` may be embedded.

Command-line check:

```bash
xcodebuild -project Apple/Parlor/Parlor.xcodeproj -scheme Parlor \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test
```

To run on your own device, set your team and an iCloud container in `Apple/Parlor/project.yml`; sync needs CloudKit and an iCloud container you own.

## Layout

| Path | What |
|---|---|
| `Apple/Parlor/` | SwiftUI app for iOS, iPadOS, macOS and tvOS, plus tests |
| `crates/parlor-host/` | Rust libretro host with a C ABI (`include/parlor_host.h`), shared by every platform |
| `crates/parlor-netplay*`, `parlor-remote` | Rollback netplay and browser remote seats |
| `crates/parlor-desktop`, `parlor-mirror` | Desktop shell and library mirror |
| `Android/` | Kotlin + Compose shell on the same host |
| `Cores/`, `Homebrew/`, `Showcase/` | Original arcade cores and the freely licensed starter games |
| `data/` | Shared system definitions |
| `docs/` | Design, UX and feature docs, and the project website |

Start with [docs/DESIGN.md](docs/DESIGN.md) for the architecture, [docs/UX.md](docs/UX.md) for the design language, and [CHANGELOG.md](CHANGELOG.md) for what changed.

## Privacy

Parlor collects no data. The optional online features (cover art and game lookup, cheat database, RetroAchievements, play with friends, iCloud sync, and opt-in cartridge scans in [docs/MEDIA-SCANS.md](docs/MEDIA-SCANS.md)) only run when you use them. Privacy policy: https://wemiller.com/privacy/

## Contributing

Contributions are welcome under AGPL-3.0-or-later with a Developer Certificate of Origin sign-off (`git commit -s`); read [CONTRIBUTING.md](CONTRIBUTING.md) first. Never add ROMs, BIOS files, piracy tooling or code from incompatible licenses.

## License

AGPL-3.0-or-later ([LICENSE](LICENSE)). Third-party code, cores and games, with their licenses: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
