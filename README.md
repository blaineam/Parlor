<p align="center">
  <a href="https://wemiller.com/apps/parlor/"><img src="docs/readme/icon.png" width="128" height="128" alt="Parlor's app icon"></a>
</p>

<h1 align="center">Parlor</h1>

<p align="center"><b>Retro games, together.</b></p>

<p align="center">
  <a href="https://apps.apple.com/app/id6842304681"><img src="docs/readme/app-store.png" height="44" alt="Get Neon Parlor on the App Store"></a>&nbsp;
  <a href="https://github.com/blaineam/Parlor/releases"><img src="docs/readme/download.png" height="44" alt="Windows, Linux and Mac downloads"></a>&nbsp;
  <a href="https://wemiller.com/apps/parlor/"><img src="docs/readme/website.png" height="44" alt="See more on the website"></a>
</p>

<p align="center">
  <img src="docs/readme/hero.webp" width="100%" alt="Parlor's library of little arcade cabinets on Apple TV, a round of Bumper Bash, and a room open for friends on an iPhone">
</p>

Somebody hands you a controller and says *"you're player two."* That's the whole idea.

Parlor is a retro game player for iPhone, iPad, Mac and Apple TV, made for the couch instead of the commute. It's free, and nothing in it watches you play. On the App Store it's called **Neon Parlor** (the name Parlor was taken), and on your home screen it's Parlor.

> Parlor ships **no commercial games and no BIOS or firmware**, and never will. You bring games you own or that are freely distributable, and there's a starter pack of free ones so the shelf isn't empty on day one. More in [ANTI_PIRACY.md](ANTI_PIRACY.md).

## What it feels like

- **Your shelf looks like a shelf.** Drop in a folder or a zip. Parlor sorts it by era and gives every game its own little arcade cabinet.
- **Everyone gets a seat.** Up to eight controllers. Press a button on a new one and it takes the next free spot.
- **Friends can be anywhere.** Send a link or a QR code, and they sit down from their own device or just a browser. No accounts.
- **Pick up where you left off.** Games save when you leave, and holding a button rewinds a mistake. With iCloud on, your library follows you from the phone to the TV.
- **28 systems.** From the Atari 2600 to PlayStation and PSP, though the heaviest can run slow on older devices. [Here's the list](docs/HOW-IT-WORKS.md#what-it-plays).

## Something to play right away

There's a starter pack of freely licensed homebrew, plus the **Parlor Arcade**: little original games we made for this, like Bumper Bash (four round bots, one shrinking ice platform, last one standing wins). Every license and credit is in the app and in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## Free, and a bit extra

Every system, online play, achievements, iCloud sync, rewind and three save slots per game are free. No ads.

On Apple devices, an optional **Neon Club** membership adds cheats, recording, a longer rewind, more save slots, CRT and LCD looks, and a skin maker. Color packs for the touch controls are small one-time extras.

## Get it

- [iPhone, iPad, Mac and Apple TV](https://apps.apple.com/app/id6842304681), with iOS or tvOS 17, or macOS 14 on Apple silicon, or later
- [Windows, Linux and Mac downloads](https://github.com/blaineam/Parlor/releases)
- [Android closed beta](https://wemiller.com/apps/parlor/android/)

## Build it yourself

You need a Mac with Xcode, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and Rust.

```sh
git clone https://github.com/blaineam/Parlor.git
cd Parlor
mkdir -p ../Tether/swift && cp -R packaging/macos/TetherKit ../Tether/swift/
rustup target add aarch64-apple-ios-sim
scripts/build-all-cores.sh iphonesimulator
cd Apple/Parlor && xcodegen generate && open Parlor.xcodeproj
```

The third line puts the play-with-friends library where the project looks for it. Building every emulator core takes a while, so put the kettle on. There's more in [how Parlor works](docs/HOW-IT-WORKS.md).

## Come help

Bugs, ideas, new homebrew and pull requests are all welcome. [Open an issue](https://github.com/blaineam/Parlor/issues), or read [how to contribute](CONTRIBUTING.md) first. The one hard rule: no ROMs, no BIOS files, no piracy tooling. We keep things friendly here, and the [code of conduct](CODE_OF_CONDUCT.md) says how. For a security problem, please use **Report a vulnerability** on the Security tab.

## Code signing

Free code signing for the Windows builds is provided by [SignPath.io](https://signpath.io), certificate by the [SignPath Foundation](https://signpath.org). Downloads: see the [download page](https://github.com/blaineam/Parlor/releases).

## License

Parlor's code is free software under the [GNU AGPL, version 3 or later](LICENSE). Read it, learn from it, change it and share it, as long as you pass the same freedoms on.

The name, icon and artwork stay with Parlor, and [TRADEMARKS.md](TRADEMARKS.md) explains what that means for a fork. Emulator cores, games and other parts made by other people keep [their own licenses](THIRD_PARTY_NOTICES.md).

<p align="center"><sub>Made by <a href="https://wemiller.com">Blaine Miller</a>, along with <a href="https://wemiller.com/apps/">a whole family of apps</a>.</sub></p>
