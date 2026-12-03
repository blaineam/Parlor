# Neon Parlor — Google Play metadata

<!-- en-US source for the Play listing. Rocket format (same sections as appstore-metadata.md); rocket's
     toPlayListing maps: name -> title (30), subtitle -> shortDescription (80), description -> fullDescription (4000),
     whats_new -> release notes (500). Push with: rocket meta Parlor --play (once the app record has a build/track).
     Derived from appstore-metadata.md (the parlor-asc copy) on 2026-12-02, adapted for Android and Play policy:
       * Play's emulator rules: no ROM/BIOS downloads, no piracy facilitation, no downloaded executable code.
         The copy says "games you own" and never names a console, a commercial game or a trademark.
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
Beta: retro games, together. Free, no ads.

## description
This is an early beta: some features are still on the way, and your feedback shapes what comes next.

Neon Parlor is a retro game player built for playing with friends. Bring the classic handheld and console games you already own, pick up a controller (or two, or eight), and play on your phone or tablet.

Your games, your library:

Import game files you legally own, or that are freely distributable, from your Files app or any storage provider you use. Neon Parlor keeps them in a tidy shelf, can look up cover art when you ask, and lets you edit any detail or add your own art. Nothing is included except freely licensed homebrew games and the original Parlor Arcade games, so you can start playing the moment you open the app.

Made for the couch:

Connect up to eight controllers at once. Press a button on a new one and it takes the next seat, with each player's controls remembered per controller.

Play with friends, anywhere:

Start a game, share an invite link or QR code, and friends join from their own device. There are no accounts to create and no chat. A free relay passes small game messages between players and logs nothing.

Play it your way:

- Clean touch controls with haptics, and custom skins for your layout and look
- Save states with thumbnails, plus auto-save and auto-resume when you come back
- Cheat codes, with an optional downloadable code database
- Optional RetroAchievements login to earn community achievements in supported games
- Sharp pixels, scanlines and other display filters

Built the quiet way:

No ads. No tracking. No accounts needed. Works fully offline once your games are on your device. The few optional online features (cover art, game lookup, cheats, achievements, remote play) only run when you use them, and the free relay logs nothing.

Free and open source:

Neon Parlor is free, forever, and open source under the AGPL. Read the code, see exactly which freely licensed games and emulation cores are inside, and send improvements at github.com/blaineam/Parlor. We do not include, host or link to commercial games or BIOS files, and we never will.

## whats_new
Beta: welcome to Neon Parlor. Import games you own, play the included homebrew and original Parlor Arcade games, connect controllers, save and resume anywhere, and invite friends to play with a link.

## category
Games > Arcade   <!-- Play has no "emulator" category. Games > Arcade is where the established open-source emulators sit; Tools is the fallback if Google recategorises. Tags (max 5): Emulator, Retro, Multiplayer, Controller support, Offline. Pick from Play's fixed tag list in Console > Store settings; use only the ones it offers. -->

## contact
email: the support address already used for the other apps (owner picks in Console)
website: https://github.com/blaineam/Parlor   <!-- switch to https://wemiller.com/apps/parlor/ when live, same as ASC -->
privacy_policy_url: https://wemiller.com/privacy/
phone: (leave empty, optional)

## graphics
<!-- See docs/ANDROID-LAUNCH.md section 5 for the capture plan. Nothing is fabricated here.
     icon 512x512 PNG (32-bit, <=1024 KB): export from docs/assets/icon (Parlor.icon / export/)
     feature graphic 1024x500 JPG/PNG (no alpha): neon-on-indigo, original art only
     phone screenshots: 2-8, 16:9 or 9:16, 320-3840 px per side, 9:16 recommended
     7-inch and 10-inch tablet screenshots: optional but needed for tablet featuring -->
