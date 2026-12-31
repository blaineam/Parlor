# Neon Parlor — App Store metadata

<!-- en-US source of truth. Edit, then: rocket meta Parlor --locale all
     ASC name is "Neon Parlor" (the plain name was taken); the app's display name on the home screen stays "Parlor".
     Copy rules (owner, 2026-12-07): the DESCRIPTION may name the supported systems, in the "Supported systems" section only,
     grouped by maker, listing exactly the systems marked shipping in data/systems.json, followed by the trademark and
     no-affiliation line. Name, subtitle, keywords, promotional text, screenshot art and headlines stay free of console and
     game trademarks (guideline 2.3.7); use generic words there (retro, 8-bit, 16-bit, handheld, emulator). Never name other
     emulator apps, other platforms or commercial games. Guideline 4.7 allows emulators; we ship no commercial games or BIOS.
     Category: Games (primary), Entertainment (secondary). See docs/ASC-NOTES.md. -->

## name
Neon Parlor

## subtitle
Retro games, together

## description
Neon Parlor is a retro game player built for playing with friends. Bring the classic handheld and console games you already own, pick up a controller (or two, or eight), and play on iPhone, iPad, Mac and Apple TV.

Your games, your library:

Import game files you legally own, or that are freely distributable, from Files, iCloud Drive or a drag and drop. Neon Parlor keeps them on a tidy shelf or an arcade wall (handhelds are drawn as handhelds), can look up cover art when you ask, and lets you edit any detail or add your own art. Nothing is included except freely licensed homebrew games and the original Parlor Arcade games, so you can start playing the moment you open the app.

Supported systems:

Nintendo: NES, Super Nintendo, Nintendo 64, Game Boy, Game Boy Color, Game Boy Advance, Nintendo DS, Virtual Boy, Pokémon Mini
Sony: PlayStation, PSP
Sega: Master System, Mega Drive / Genesis, Game Gear, SG-1000
Atari: Atari 2600, Atari 5200, Atari 7800, Atari Jaguar, Atari 8-bit, Atari Lynx
NEC: PC Engine / TurboGrafx-16, PC Engine SuperGrafx
SNK: Neo Geo Pocket
Bandai: WonderSwan
Open-source and hobby systems: CHIP-8, Uzebox, Flash movies (.swf, on iPhone, iPad and Mac)

Product names are trademarks of their respective owners and are used only to describe compatibility. Neon Parlor is not affiliated with or endorsed by any of them.

Made for the couch:

Connect up to eight controllers at once. Press a button on a new one and it takes the next seat, with each player's controls remembered per controller. On Apple TV the whole library works from the sofa, and your recent games and favorites show on the Top Shelf of the Home Screen.

Play with friends, anywhere:

Start a game, share an invite link or QR code, and friends join from their own device. There are no accounts to create and no chat. A free relay passes small game messages between players and logs nothing.

Play it your way:

- Touch controls drawn like each system's own pad, with haptics, layouts for foldables, and a skin maker to design your own
- Controller rumble, button remapping and up to four players on one keyboard
- Save states with thumbnails, plus auto-save and auto-resume when you come back
- Cheat codes, with an optional downloadable code database
- Optional RetroAchievements login to earn community achievements in supported games
- Sharp pixels, scanlines and other display filters, smooth on every Apple screen

Built the quiet way:

No ads. No tracking. No accounts needed. Works fully offline once your games are on your device. The few optional online features (cover art, game lookup, cheats, achievements, remote play) only run when you use them, and the free relay logs nothing.

Free and open source:

Neon Parlor is free and open source under the AGPL, and the free app stays free: playing, every system, controls, online play, achievements, iCloud sync, short rewind and every save you have are never locked. Read the code, see exactly which freely licensed games and emulation cores are inside, and send improvements at github.com/blaineam/Parlor.

Optional extras: Neon Club (monthly, yearly or lifetime) adds custom skins and looks, picture options, cheats, capture, long rewind and more save slots, and optional one-time colour packs are available. Paid features are labelled in the app and entirely optional. They fund new features and the fixes each new device and OS update needs; one person maintains Parlor and more than 24 other apps. Prices come from the App Store, and subscriptions renew until cancelled. Neon Club is included with Player Won and Ultimate.

We do not include, host or link to commercial games or BIOS files, and we never will.

Privacy Policy: https://wemiller.com/privacy/
Terms of Use (EULA): https://www.apple.com/legal/internet-services/itunes/dev/stdeula/

## keywords
emulator,retro,arcade,8-bit,16-bit,handheld,controller,multiplayer,co-op,couch,homebrew,classic

## promotional_text
Retro games, together. Bring your own games, pick up a controller, and invite friends with a link. Free and open source, no ads, no accounts, offline. Optional extras.

## whats_new
New: your own RomM server. If you run RomM, the open-source game library manager, add its address in Settings and browse your own collection with its covers. Pick a game and it is copied from your server to this device, then plays like any other. Neon Parlor talks only to the address you type.

New: Start a lobby. Open a room before choosing a game, see which games everyone at the table has, suggest one and let the host pick.

The library wall now gives every console its own set: a small TV showing the cover, the console and its pad. Handhelds are redrawn closer to the real hardware.

Six Parlor Arcade titles are now complete games with a title screen, score, rising difficulty and music.

Friends who join from a browser get a steadier picture: lost video is resent, the stream holds its frame rate better and the touch controls show again when the phone is held sideways.

Fixes: a crash that could happen while a connection was being checked in the background, and Parlor Arcade titles that did nothing when tapped.

## review_notes
GUIDELINE 4.7.0 / 4.7.4 INDEX of games or software offered by the app that are not embedded in the binary: NONE. Neon Parlor has no store, catalog or browser of games that we provide, and we do not offer, host, list, stream or link to any game or software outside the app bundle. (Name, developer and URL columns requested: there are no rows.) (1) Everything we provide is embedded: the original Parlor Arcade games and the freely licensed open-source homebrew in the starter pack (authors and licenses: THIRD_PARTY_NOTICES.md), the emulation cores (frameworks inside the signed bundle) and the Flash runtime (Ruffle, bundled, never downloaded or updated). (2) The only other games are files the user already owns: imported with the system Files picker (including .swf Flash movies on iPhone, iPad and Mac), or, new in 1.1.1, copied from the user's own RomM server (next paragraph). (3) The optional online features below provide no games or software. This updates the index sent in the Resolution Center on 2026-12-09, which said the app downloads no games.

NEW IN 1.1.1, RomM SERVER: Settings > RomM server lets the user connect to a RomM server they run themselves (RomM is an open-source, self-hosted game library manager). The app talks only to the address the user types, shows that server's own list and covers, and copies a file the user picks from their server to the device, like an import from Files. We host, provide and index no games and receive nothing about them. Off until the user adds a server; there is no demo server and nothing else depends on it. The password stays in the device Keychain. NSAllowsLocalNetworking permits http on the user's own network; there is no NSAllowsArbitraryLoads.

HOW TO TEST WITH NO ACCOUNT, NO FILES AND NO SECOND PERSON: open the app, pick a game from the shelf and press Play (keyboard or any controller). Bumper Bash is the original 2-4 player game: with one player in the lobby, Start begins a match against a computer-controlled bot. Save states, rewind, auto-resume and cheats are in the in-game menu. PAID FEATURES (all optional, labelled in the app): (1) Neon Club, an auto-renewing subscription (monthly, yearly) or one-time lifetime purchase, opened from Settings > Neon Club or from any control marked NEON CLUB. It unlocks: custom and imported skins and the skin maker, CRT/LCD looks, picture scaling/filter/crop choices, cheats, capture (screenshots, GIF, recording, streaming), long rewind and the 60 second jump, and save slots 4 to 12 (three per game and the auto-resume slot are free). (2) Optional one-time color packs for the touch controls (iPhone and iPad). (3) Player Won / Ultimate (suite membership) includes Neon Club. Everything else is free. All purchases and Restore Purchases are on the Neon Club screen; Terms of Use is Apple's standard EULA. No account or login is required.

Neon Parlor contains NO commercial games and NO BIOS or firmware and never downloads or runs executable code. System names in the description only say which of the user's own files will run; no affiliation, no console logos.

Optional online features, all off until the user chooses them: (1) RetroAchievements sign-in (free account; token kept in the Keychain); (2) play-with-friends invite links through a free relay that only forwards small game messages and logs nothing; a friend can also join from a web browser; (3) cover art and game-identification lookups (libretro database, ScreenScraper) and the cheat code database (libretro, text), fetched only on the user's tap; (4) for Nintendo DS and PSP games, an optional screen where the player may point the core at community-run multiplayer servers (off by default, after a privacy notice). No user content is uploaded and there is no chat.

Flash (iPhone, iPad, Mac) runs a bundled offline runtime; the user supplies the movies and network access for a movie is off by default. Content policy: ANTI_PIRACY.md. Source (AGPL-3.0-or-later): https://github.com/blaineam/Parlor

## marketing_url
https://wemiller.com/apps/parlor/

## support_url
https://wemiller.com/apps/parlor/

## privacy_policy_url
https://wemiller.com/privacy/

## availability
<!-- Store policy — applied by: rocket territories "Parlor" --apply
     (_shared/rocket/docs/compliance.md)
     Available in the EU as a non-trader (owner policy: free apps stay in the EU, trader status stays undeclared).
     Encryption is exempt (standard HTTPS only), so no ANSSI filing applies and France rides with the EU.
     Mainland China is excluded: emulator and game software needs a local game licence and an ICP filing
     that a free open-source app cannot obtain. -->
exclude: china
new_territories: yes

## price
<!-- Base-territory (USA) customer price — applied by: rocket price "Parlor" --apply -->
free
