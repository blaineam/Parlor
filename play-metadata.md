# Neon Parlor — Google Play metadata

<!-- en-US source for the Play listing. Rocket format (same sections as appstore-metadata.md); rocket's
     toPlayListing maps: name -> title (30), subtitle -> shortDescription (80), description -> fullDescription (4000),
     whats_new -> release notes (500). Push with: rocket meta Parlor --play (once the app record has a build/track).
     Derived from appstore-metadata.md (the parlor-asc copy) on 2026-12-02, adapted for Android and Play policy:
       * Play's emulator rules: no ROM/BIOS downloads, no piracy facilitation, no downloaded executable code.
         The copy says "games you own" and never names a commercial game. Console names appear only in the description's
         "Supported systems" section (owner, 2026-12-07), never in the title, short description or graphics. That section
         lists only systems whose core is in Android/cores.txt (no Nintendo 64, Nintendo DS or PSP in this build).
       * Copy rule from the owner: the ASC copy never mentions other platforms. This Play copy keeps the same
         conservative tone: it mentions Android only where it is true (controllers, Files app), and nothing else.
       * Every feature named below must exist in the Android v1 that ships. See docs/ANDROID-LAUNCH.md section 7
         for the keep/cut list; delete a bullet here when its feature is cut.
     The other 8 locales (de-DE, fr-FR, es-ES, it, ja, ko, pt-BR, zh-Hans) are NOT written yet: translate from this file
     (rocket loc) after the feature list is final, so translations are done once. Play locale codes: de-DE, fr-FR,
     es-ES, it-IT, ja-JP, ko-KR, pt-BR, zh-CN. -->

## name
Neon Parlor

## subtitle
Beta: a retro game shelf with controller support. No ads.

## description
This is an early beta: some features are still on the way, and your feedback shapes what comes next.

Neon Parlor is a retro game player built around playing together. Bring the classic handheld and console games you already own, pick up a controller (or two, or eight), and play on your phone or tablet.

Your games, your library:

Import game files you legally own, or that are freely distributable, with the Android file picker: choose several files at once, or a whole folder. Neon Parlor sorts them onto a shelf by system, understands zip files and multi-disc sets, and picks up where you left off. Nothing is included except freely licensed homebrew games, so you can start playing the moment you open the app. The credits screen lists each one with its author and licence.

Supported systems:

Nintendo: NES, Super Nintendo, Game Boy, Game Boy Color, Game Boy Advance, Virtual Boy, Pokemon Mini
Sony: PlayStation
Sega: Master System, Mega Drive / Genesis, Game Gear, SG-1000
Atari: Atari 2600, Atari 5200, Atari 7800, Atari 8-bit, Atari Lynx, Atari Jaguar (experimental)
NEC: PC Engine / TurboGrafx-16, SuperGrafx
SNK: Neo Geo Pocket, Neo Geo Pocket Color
Bandai: WonderSwan, WonderSwan Color
Open-source and hobby systems: CHIP-8, Uzebox

Product names are trademarks of their respective owners and are used only to describe compatibility. Neon Parlor is not affiliated with or endorsed by any of them.

Made for the couch:

Connect up to eight controllers at once. Press a button on a new one and it takes the next seat.

Play with friends:

Host a game or join one inside the app with a code, an invite link or a QR scan. Friends without the app can join from a browser. There are no accounts and no chat.

Play it your way:

- Touch controls drawn like each system's own pad, for phones, tablets and foldables
- Three save slots per game, hold-to-rewind, plus auto-save and auto-resume when you come back
- Battery saves that work like the real thing
- Sharp pixels that stay crisp at any size

Built the quiet way:

No ads. No tracking. No accounts. Your games and saves stay on your device. The internet is used only when you play with friends or ask the app to fetch something, such as a game's details or cover: a free relay passes the button presses between friends and keeps nothing.

Free and open source:

Neon Parlor is free, forever, and open source under the AGPL. Read the code, see exactly which freely licensed games and emulation cores are inside, and send improvements at github.com/blaineam/Parlor. We do not include, host or link to commercial games or BIOS files, and we never will.

<!-- Play with friends (invite link / QR, free relay, logs nothing) shipped with the INTERNET permission; docs/PLAY-DATA-SAFETY.md has the Data safety answers.
  RESTORE when the matching feature ships in the AAB (docs/ANDROID-LAUNCH.md section 0 beta bar):
  * Custom skins, optional RetroAchievements login, cover art lookup: still deferred on Android, do not list until built.
  * 0.3.0: in-app play with friends, invite links, three save slots and rewind are now in the build and listed above.
  * Cheat codes are not in the Google Play build (scripts/check-android-play-purity.sh fails if they are): never list them here. -->

## whats_new
Beta update: play with friends inside the app (host or join with a code, a link or a QR), three save slots and hold-to-rewind, and a library that looks like the iPhone app with era shelves and console-shaped touch pads.

## category
Games > Arcade   <!-- Play has no "emulator" category. Games > Arcade is where the established open-source emulators sit; Tools is the fallback if Google recategorises. Tags (max 5): Emulator, Retro, Controller support, Multiplayer (netplay has shipped; drop Offline). Pick from Play's fixed tag list in Console > Store settings; use only the ones it offers. -->

## contact
email: the support address already used for the other apps (owner picks in Console)
website: https://github.com/blaineam/Parlor   <!-- switch to https://wemiller.com/apps/parlor/ when live, same as ASC -->
privacy_policy_url: https://wemiller.com/privacy/
phone: (leave empty, optional)

## graphics
<!-- See docs/ANDROID-LAUNCH.md section 5 for the capture plan. Nothing is fabricated here.
     icon 512x512 PNG (32-bit, <=1024 KB): export from docs/assets/icon (export/)
     feature graphic 1024x500 JPG/PNG (no alpha): neon-on-indigo, original art only
     phone screenshots: 2-8, 16:9 or 9:16, 320-3840 px per side, 9:16 recommended
     7-inch and 10-inch tablet screenshots: optional but needed for tablet featuring -->
