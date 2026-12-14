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

Neon Parlor is free and open source under the AGPL, and the free app stays free. Playing, every system, controls and remapping, online play with friends, achievements, iCloud sync, short rewind and every save you already have are never locked.

Optional Neon Club (monthly, yearly or lifetime): extras for people who want them, such as custom and imported skins and colour looks, picture scaling and filter choices, cheats, screenshots and recording, long rewind, and more than three save slots per game. Optional one-time colour packs for the touch controls are also available. Paid features are labelled in the app and completely optional. They fund new features and the fixes each new device and software update requires; Parlor is one of more than 24 apps maintained by one person in their spare time. Prices are shown in the app by the App Store. Subscriptions renew until cancelled in your Apple Account settings, and Neon Club is also included with Player Won and Ultimate.

The source code stays open: see exactly which freely licensed games and emulation cores are inside, and send improvements at github.com/blaineam/Parlor.

We do not include, host or link to commercial games or BIOS files, and we never will.

## keywords
emulator,retro,arcade,8-bit,16-bit,handheld,controller,multiplayer,co-op,couch,homebrew,classic

## promotional_text
Retro games, together. Bring your own games, pick up a controller, and invite friends with a link. Free and open source, no ads, no accounts, works offline. Optional extras are available in the app.

## whats_new
New: Flash movies. Import .swf files you own and play them offline on iPhone, iPad and Mac, with touch, controller, keyboard or mouse.

New on Apple TV: the Top Shelf shows the games you played last and your favorites on the Home Screen; select one to jump straight in.

Handheld systems now look like handhelds on the library wall. Eleven more systems are supported (see the description for the full list), including Atari Jaguar as an experiment.

New and optional: Neon Club, with extras such as custom skins and looks, picture options, cheats, capture, long rewind and more save slots, plus optional colour packs. Playing, controls, online play, achievements, iCloud sync and your existing saves stay free.

Controllers: rumble, button remapping, dead zones and four players on one keyboard. Touch controls are drawn like each system's own pad and fit foldables and iPhone Duo. Friends who join from a browser get a pad that matches the game, and tapping an invite link opens the app. Bumper Bash can be played alone against a computer player.

## review_notes
GUIDELINE 4.7.0 / 4.7.4 INDEX of games or software available in the app that are not embedded in the binary: NONE. Neon Parlor has no store, catalog or browser of external games, and it does not offer, list, download, stream or link to any game or software outside the app bundle. (Name, developer and URL columns requested: there are no rows.) (1) Everything we provide is embedded: the original Parlor Arcade games and the freely licensed open-source homebrew in the starter pack (author and license of each: THIRD_PARTY_NOTICES.md and Homebrew/README.md at https://github.com/blaineam/Parlor), the emulation cores (frameworks inside the signed bundle) and the Flash runtime (Ruffle, bundled files, never downloaded or updated). (2) The only other games are files the user already owns and imports with the system Files picker (on iPhone, iPad and Mac this includes .swf Flash movies the user supplies; none is included). (3) The optional online features below provide no games or software. This is the same index we sent in the Resolution Center on 2026-12-09, and we attach it to the review notes of every version. No version adds downloaded games.

HOW TO TEST WITH NO ACCOUNT, NO FILES AND NO SECOND PERSON: open the app, pick a game from the shelf and press Play (keyboard or any controller). Bumper Bash is the original 2-4 player game: with one player in the lobby, Start begins a match against a computer-controlled bot. Save states, rewind, auto-resume and cheats are in the in-game menu. PAID FEATURES (all optional, labelled in the app): (1) Neon Club, an auto-renewing subscription (monthly, yearly) or one-time lifetime purchase, opened from Settings > Neon Club or from any control marked NEON CLUB. It unlocks: custom and imported skins and the skin maker, CRT/LCD looks, picture scaling/filter/crop choices, cheats, capture (screenshots, GIF, recording, streaming), long rewind and the 60 second jump, and save slots 4 to 12 (three per game and the auto-resume slot are free). (2) Optional one-time colour packs for the touch controls (iPhone and iPad). (3) Player Won / Ultimate, a separate suite membership, includes Neon Club. Everything else is free: playing, every system, controls, online play, achievements, iCloud sync, short rewind and all existing saves. Nothing already saved is ever deleted or locked. Restore Purchases is on the Neon Club screen. Prices come from the App Store. Terms of Use link: Apple standard EULA; Privacy: https://wemiller.com/privacy/. To test the purchases use the sandbox Apple Account in the review information; the free app needs no account. No account or login is required for anything.

Neon Parlor contains NO commercial games and NO BIOS or firmware and never downloads or runs executable code. The description lists supported systems only to tell players which of their own files will run; names are trademarks of their owners, no affiliation, no console logos.

Optional online features, all off until the user chooses them: (1) RetroAchievements sign-in (free account at retroachievements.org; password sent once for a token kept in the Keychain); (2) play-with-friends invite links through a free relay that only forwards small game messages and logs nothing; a friend can also join from a web browser; (3) cover art and game-identification lookups (libretro database, ScreenScraper) and the cheat code database (libretro, text), fetched only when the user taps the matching button; (4) for Nintendo DS and PSP games, an optional online-play screen where the player may point the emulator core at community-run multiplayer servers (off by default, after a one-time privacy notice). These are servers, not games or software. No user content is uploaded and there is no chat.

Flash movie support (iPhone, iPad, Mac) runs a bundled offline runtime: no web content or code is downloaded and the user supplies the movies. Network access for a movie is off by default (per-game "Allow network" switch). Content policy: ANTI_PIRACY.md. Source code and license (AGPL-3.0-or-later): https://github.com/blaineam/Parlor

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
