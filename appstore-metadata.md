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

Import game files you legally own, or that are freely distributable, from Files, iCloud Drive or a drag and drop. Neon Parlor keeps them in a tidy shelf, can look up cover art when you ask, and lets you edit any detail or add your own art. Nothing is included except freely licensed homebrew games and the original Parlor Arcade games, so you can start playing the moment you open the app.

Supported systems:

Nintendo: NES, Super Nintendo, Nintendo 64, Game Boy, Game Boy Color, Game Boy Advance, Nintendo DS, Virtual Boy, Pokémon Mini
Sony: PlayStation, PSP
Sega: Master System, Mega Drive / Genesis, Game Gear, SG-1000
Atari: Atari 2600, Atari 5200, Atari 7800, Atari Jaguar, Atari 8-bit, Atari Lynx
NEC: PC Engine / TurboGrafx-16, PC Engine SuperGrafx
SNK: Neo Geo Pocket
Bandai: WonderSwan
Open-source and hobby systems: CHIP-8, Uzebox, .swf movies

Product names are trademarks of their respective owners and are used only to describe compatibility. Neon Parlor is not affiliated with or endorsed by any of them.

Made for the couch:

Connect up to eight controllers at once. Press a button on a new one and it takes the next seat, with each player's controls remembered per controller. On Apple TV the whole library works from the sofa.

Play with friends, anywhere:

Start a game, share an invite link or QR code, and friends join from their own device. There are no accounts to create and no chat. A free relay passes small game messages between players and logs nothing.

Play it your way:

- Clean touch controls with haptics, and a skin maker to design your own layout and look
- Save states with thumbnails, plus auto-save and auto-resume when you come back
- Cheat codes, with an optional downloadable code database
- Optional RetroAchievements login to earn community achievements in supported games
- Sharp pixels, scanlines and other display filters, smooth on every Apple screen

Built the quiet way:

No ads. No tracking. No accounts needed. Works fully offline once your games are on your device. The few optional online features (cover art, game lookup, cheats, achievements, remote play) only run when you use them, and the free relay logs nothing.

Free and open source:

Neon Parlor is free, forever, and open source under the AGPL. Read the code, see exactly which freely licensed games and emulation cores are inside, and send improvements at github.com/blaineam/Parlor. We do not include, host or link to commercial games or BIOS files, and we never will.

## keywords
emulator,retro,arcade,8-bit,16-bit,handheld,controller,multiplayer,co-op,couch,homebrew,classic

## promotional_text
Retro games, together. Bring your own games, pick up a controller, and invite friends with a link. Free and open source, no ads, no accounts, works offline.

## whats_new
Playing with friends by link is much better: smoother video on long-distance connections, on-screen controls that match each system, a shared game list so you can pick together, and friends who have Parlor can join inside the app. Achievement pop-ups no longer cover the game. A resumed game is no longer lost if you leave right after returning to it.

Cover art no longer overlaps in your library, and the grid now shows each box in full. On Apple TV, moving down from a shelf’s info button goes to that shelf’s games, and “About” a system is also in a game’s press-and-hold menu.

## review_notes
Neon Parlor is a free, open-source retro game player (App Review Guideline 4.7). It contains NO commercial games and NO BIOS or firmware, and it never downloads or runs executable code: the emulation cores are frameworks that ship inside the app bundle and are covered by the app's code signature. The same is true of the Flash movie runtime (Ruffle, MIT or Apache-2.0): it ships as bundled files and is never downloaded or updated.

HOW TO TEST WITHOUT ANY OF YOUR OWN FILES: the app includes a starter pack of freely licensed homebrew and original games (the original Parlor Arcade games plus open-source homebrew, each with its license listed in THIRD_PARTY_NOTICES.md in the repository). Open the app, choose a game from the shelf and tap Play. Touch controls appear on screen; on Mac and Apple TV any game controller or the keyboard works. Save states, auto-resume and cheats can be tried from the in-game menu.

No account or login is required for anything.

GUIDELINE 4.7.4 INDEX of games or software available in the app that are not embedded in the binary: NONE. Neon Parlor has no store, catalog or browser of external games, and it does not offer, list, download, stream or link to any game or software outside the app bundle. (1) Everything we provide is embedded in the app: the original Parlor Arcade games and the freely licensed open-source homebrew in the starter pack (author and license of each in THIRD_PARTY_NOTICES.md and Homebrew/README.md at https://github.com/blaineam/Parlor), and the emulation cores, which are frameworks inside the signed bundle. (2) The only other games in the app are files the user already owns and imports with the system Files picker (on iPhone, iPad and Mac this includes Flash movies, .swf files, which the user supplies; none is included). (3) The optional online features listed below provide no games or software: cover art and game-identification lookups are metadata, the cheat database is text data, RetroAchievements is achievement data, and the play-with-friends relay only forwards small game messages. We attach this same index to the review notes of every version.

The description lists the supported systems only to tell players which of their own files will run. The names are trademarks of their owners; the app is not affiliated with or endorsed by any of them and uses no console logos.

Optional online features, all off until the user chooses them: (1) RetroAchievements login for community achievements (the user creates a free account at retroachievements.org; the password is sent once to obtain a token that is kept in the Keychain); (2) play-with-friends invite links through a free relay that only forwards small game messages and logs nothing; (3) cover art and game-identification lookups and the cheat code database, fetched from public libretro community servers only when the user taps the matching button. No user content is uploaded, and there is no chat.

The user can import game files they own through the system Files picker. We do not provide, search for or link to any ROM or BIOS download, and there is no browser. Flash movie support (iPhone, iPad and Mac, not Apple TV) runs a bundled, offline runtime inside the app: no web content is loaded, no code is downloaded, and the user supplies the movies. The runtime is served from a private in-app scheme and its network access is blocked by default (a per-game "Allow network" switch in the pause menu, off by default, lets a movie the user imported reach its own data; it does not open pages or links). Content policy: ANTI_PIRACY.md. Source code and license (AGPL-3.0-or-later): https://github.com/blaineam/Parlor

## marketing_url
https://github.com/blaineam/Parlor

## support_url
https://github.com/blaineam/Parlor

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
