# How Parlor works

This is the long tour: every feature, every system and the emulator behind it, and a map of the code. If you only want to play, the [readme](../README.md) is the friendlier place to start.

Somebody hands you a controller and says *"you're player two."* That's the whole idea.

Parlor is a retro game player for iPhone, iPad, Mac and Apple TV, made for the couch instead of the commute. Plug in a controller, or four, or eight, and everyone just joins. Friends who aren't in the room tap a link and sit down in the next seat. No accounts, no lobby screens, no ads, nothing watching you play.

On the App Store it's called **Neon Parlor** (the name Parlor was taken), and on your home screen it's Parlor. It's free, it's open source, and an Android beta runs on the same engine.

> Parlor ships **no commercial games and no BIOS or firmware**, and never will. You bring games you own or that are freely distributable, and there's a starter pack of free ones so the shelf isn't empty on day one. More in [ANTI_PIRACY.md](../ANTI_PIRACY.md).

## What it feels like

**Your shelf looks like a shelf.** Drop in a folder, a zip, a pile of disc images, whatever you've got. Parlor sorts it out, finds the covers, and puts every game in its own little arcade cabinet, sorted by era. Cartridges and discs get a printed label made from the cover, so they look like the real thing. Fix any title or swap any picture; it's your library.

**Everyone gets a seat.** Press a button on a new controller and it takes the next free player slot. Parlor remembers each controller's layout, so nobody fiddles with a menu when a friend shows up. Games that rumbled still do, buttons carry the names your pad gives them, and you can remap one by just pressing it. On Apple TV the Siri Remote works as a controller too, so you can start a round with nothing else in the house.

**Friends can be anywhere.** Start a game, share the link or the QR code, and they join from their own device, or just a browser. Where the game allows it, Parlor uses rollback netplay, the trick fighting-game people swear by, so it feels like one room. The little relay in the middle forwards tiny game messages and logs nothing. DS and PSP games can use the community online servers for their own multiplayer.

**Pick up where you left off.** Games save themselves when you leave and come back where you were. Hold a button to rewind a mistake, or jump back 10, 30 or 60 seconds. With iCloud on, your library, saves and settings follow you from the phone on the train to the TV at home. It's optional, and everything works offline once your games are on the device.

**Make it yours.** Cheat codes, RetroAchievements, CRT and LCD looks, sharp pixels, touch controls with haptics, and a skin maker if you want to draw your own layout. Take screenshots, record a clip, stream the game.

The long version of all of it lives in [docs/](./): [sync](SYNC.md), [rewind](REWIND.md), [netplay](NETPLAY.md), [remote seats](REMOTE-SEAT.md), [skins](SKINS.md), [cheats](CHEATS.md), [achievements](ACHIEVEMENTS.md), [capture](CAPTURE.md), and [one library per Apple TV profile](TVOS-USERS.md).

## What it plays

| Family | Systems | Core |
|---|---|---|
| Nintendo | NES / Famicom, SNES, Game Boy, Game Boy Color, Game Boy Advance, Nintendo 64, Nintendo DS, Virtual Boy, Pokemon Mini | FCEUmm, bsnes, mGBA, Mupen64Plus-Next, melonDS DS, Beetle VB, PokeMini |
| Sony | PlayStation, PSP | PCSX-ReARMed, PPSSPP |
| Sega | Master System, Game Gear, SG-1000, Mega Drive / Genesis | Gearsystem, ClownMDEmu |
| Atari | 2600, 5200, 7800, Jaguar (experimental), 8-bit computers (400/800/XL/XE), Lynx | Stella, Atari800, ProSystem, Virtual Jaguar, Handy |
| NEC | PC Engine / TurboGrafx-16, SuperGrafx | PCE-Fast, Beetle SuperGrafx |
| SNK | Neo Geo Pocket, Neo Geo Pocket Color | Beetle NeoPop |
| Bandai | WonderSwan, WonderSwan Color | Beetle WonderSwan |
| Open source and hobby | CHIP-8 (and SUPER-CHIP, XO-CHIP), Uzebox | jaxe, Uzem |

Each core is its own open-source emulator with its own license, and they all ship inside the app (nothing is downloaded and run later). Only GPLv3-compatible cores make the cut, which is why a system sometimes waits for a clean option: [docs/CORES-LICENSING.md](CORES-LICENSING.md). How each one was tested: [docs/CORE-QA.md](CORE-QA.md).

## Something to play right away

There's a starter pack of freely licensed homebrew, plus the **Parlor Arcade**: little original games we made for this, like Bumper Bash (four round bots, one shrinking ice platform, last one standing wins). Every license and credit is in the app and in [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md).

## Where it runs

| Platform | |
|---|---|
| iPhone and iPad | [App Store](https://apps.apple.com/us/app/neon-parlor/id6842304681) |
| Mac (Apple silicon) | [App Store](https://apps.apple.com/us/app/neon-parlor/id6842304681) |
| Apple TV | [App Store](https://apps.apple.com/us/app/neon-parlor/id6842304681) |
| Android | Closed beta on Google Play: [join the testers](https://wemiller.com/apps/parlor/android/). Code: [Android/README.md](../Android/README.md), [docs/ANDROID.md](ANDROID.md) |
| Windows, Linux | [GitHub Releases](https://github.com/blaineam/Parlor/releases) (direct download: Windows MSIX and portable zip, Linux tarball) or `winget install BlaineMiller.Parlor` once the first stable release is in the winget repository. The same library, importer, player and controllers as Apple ([docs/DESKTOP.md](DESKTOP.md), [docs/WINDOWS-DISTRIBUTION.md](WINDOWS-DISTRIBUTION.md)). Not on the Microsoft Store: its policy bans game-system emulators. |
| Linux, Quest | Planned: [docs/DESKTOP.md](DESKTOP.md), [docs/QUEST.md](QUEST.md) |

Apple doesn't let App Store apps use JIT, so the very heaviest systems (Nintendo 64, PSP) can run below full speed on older devices. The app tells you rather than pretending.

## Building it yourself

You'll need a Mac with Xcode, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and a Rust toolchain.

```bash
cd Apple/Parlor
xcodegen generate            # writes Parlor.xcodeproj from project.yml
open Parlor.xcodeproj        # schemes: Parlor (iOS), ParlorMac, ParlorTV
```

Two scripts run as part of the build: **Build Rust host** (`scripts/build-host.sh`) and **Embed libretro cores** (`scripts/embed-cores.sh`). Cores are built from upstream source by `scripts/build-core.sh` and `scripts/build-all-cores.sh` (recipes in `scripts/core-recipes.sh`, patches in `scripts/patches/`), and only the ones in `scripts/shippable-cores.txt` are allowed into the app.

Run the tests from the command line:

```bash
xcodebuild -project Apple/Parlor/Parlor.xcodeproj -scheme Parlor \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test
```

To run on your own device, set your team and an iCloud container in `Apple/Parlor/project.yml`. Sync needs CloudKit and a container you own.

## Finding your way around

| Path | What's there |
|---|---|
| `Apple/Parlor/` | The SwiftUI app for iOS, iPadOS, macOS and tvOS, and its tests |
| `crates/parlor-host/` | The Rust libretro host with a C ABI (`include/parlor_host.h`), shared by every platform |
| `crates/parlor-netplay*`, `parlor-remote` | Rollback netplay and browser remote seats |
| `crates/parlor-desktop`, `parlor-mirror` | The desktop shell and the library mirror |
| `Android/` | Kotlin and Compose on the same host |
| `Cores/`, `Homebrew/`, `Showcase/` | Our original arcade cores and the freely licensed starter games |
| `data/` | Shared system definitions |
| `docs/` | Design notes, the UX language, feature docs, and the website |

Start with [docs/DESIGN.md](DESIGN.md) for how it fits together and [docs/UX.md](UX.md) for how it should feel.

## Optional extras

Parlor is free and stays free. On iPhone and iPad there are three optional colour packs for the touch controls (one free pack of your choice, the rest $1.99 each, or all of them with a Player Won subscription). Nothing that was free is behind them. Details: [docs/PACKS.md](PACKS.md).

## Privacy, plainly

Parlor collects nothing. The things that do touch the internet (cover art lookup, the cheat database, RetroAchievements, playing with friends, iCloud sync, and the opt-in cartridge scans in [docs/MEDIA-SCANS.md](MEDIA-SCANS.md)) only run when you use them. When you add a game, Parlor downloads the list of names for that system from GitHub, and covers for games that synced from another of your devices load by themselves. When you play with a friend, a small relay that keeps nothing passes the game messages on. When Parlor streams your game to a friend, it asks Google and Cloudflare for your internet address so that picture and sound can go straight to your friend. Privacy policy: https://wemiller.com/privacy/

## Come help

Fixes, ports, new homebrew, better docs: all welcome. Contributions are AGPL-3.0-or-later with a Developer Certificate of Origin sign-off (`git commit -s`), and [CONTRIBUTING.md](../CONTRIBUTING.md) has the rest. The one hard rule: no ROMs, no BIOS files, no piracy tooling, and no code from incompatible licenses. Found a security problem? [SECURITY.md](../SECURITY.md).

## License

AGPL-3.0-or-later ([LICENSE](../LICENSE)). Third-party code, cores and games, with their licenses, are in [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md).

## Code signing

Free code signing for the Windows builds is provided by [SignPath.io](https://signpath.io), certificate by the [SignPath Foundation](https://signpath.org). Downloads: see the [download page](https://github.com/blaineam/Parlor/releases).
