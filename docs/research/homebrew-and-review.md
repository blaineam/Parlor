# Emulator app: redistributable homebrew, App Review, and open-source licensing

Research date: 2026-12-02. This is research, not legal advice. Items marked UNVERIFIED could not be confirmed from a primary source. Every claim has a URL. "DB metadata" means the license value in a Homebrew Hub database JSON file that I read directly. That is a community-entered field, so the developer's own repo or page should be re-checked before shipping.

---

## PART 1. Freely redistributable homebrew and test ROMs

### 1.0 Sources that carry license metadata
- Homebrew Hub says its entries are "free software, published under different licenses," and that each entry's own license governs reuse. https://hh.gbdev.io/disclaimer
- Homebrew Hub aggregates three databases:
  - GB/GBC, about 1300 entries: https://github.com/gbdev/database
  - GBA, about 200 entries: https://github.com/gbadev-org/games
  - NES, about 23 entries: https://github.com/nesdev-org/homebrew-db
  - Source: https://github.com/gbdev/homebrewhub/blob/main/DATABASES.md
- I cloned all three and parsed every game.json.
  - GB/GBC: of about 1377 entries, about 80 carry a license value.
  - GBA: about 12 carry one.
  - NES: only 1 does (Cybercoaster).
  - Most entries have NO license field, so treat them as all rights reserved.
- Binaries are in each entry folder, e.g. https://github.com/gbdev/database/tree/master/entries/tobutobugirl

### 1.1 Recommended bundle-candidates (strongest evidence)

| System | Title | Author | License and proof | Bundle in-app? |
|---|---|---|---|---|
| GB | **Tobu Tobu Girl** | Simon Larsen (Tangram Games) | Code is MIT. All assets (images, text, sound, music) are CC BY 4.0. Quoted from the repo README: https://raw.githubusercontent.com/SimonLarsen/tobutobugirl/master/README.md. The ROM is in the DB at https://github.com/gbdev/database/tree/master/entries/tobutobugirl (DB license: MIT). | YES. Best candidate: the license covers both code and assets. Include attribution. |
| GB | **Tobu Tobu Girl Deluxe** | Simon Larsen | DB metadata: MIT (https://github.com/SimonLarsen/tobutobugirl-dx). Asset license not separately read. | Likely yes. Re-check the README for assets. |
| GB | **2048gb** | Sanqui | DB metadata: Zlib (https://github.com/Sanqui/2048-gb) | Yes. The game concept is public domain, and zlib is permissive. Confirm the repo LICENSE. |
| GB | **Shock Lobster** | Dave VanEe (tbsp) | DB metadata: ZLib. The README (https://github.com/tbsp/shock-lobster) says "Copyright 2021 Dave VanEe" and credits third-party music (e.g. FridgeMusic by Tomas Danko, CC BY 4.0). The music credits need attribution. | Probably. Read the repo LICENSE and music credits first. |
| GB/GBC | **uCity** | Antonio Niño Díaz | DB metadata: GPL-3.0-or-later (https://github.com/AntonioND/ucity). | OK only if the app ships under GPL-compatible terms and offers source. Asset license not verified. |
| GBC | Aevilia | ISSOtm | DB metadata: Apache-2.0 (https://github.com/ISSOtm/Aevilia-GB) | Probable. Check assets. |
| GB | Plus many others: Rex Runner GB (MIT), Squishy the Turtle (MIT), PlantBoy (MIT), Max Pirate (MIT), Porklike GB (MIT, a port of a game by Lazy Devs), Sushi Nights (MIT), Tuff (MIT) | various | DB metadata only. Full list is in the DB JSON. | Per title. Some are ports or fan works (Porklike). |
| NES | **Cybercoaster** | Fizzer & noby | DB metadata: CC-BY-4.0, https://github.com/nesdev-org/homebrew-db/tree/main/entries/cybercoaster. Only the DB field was read. The author's own page was not checked. | Probable. Verify on the author's page, then attribute. |
| NES | **Nova the Squirrel** | Nova Squirrel | The repo README (https://code.novasquirrel.com/Maffi/NovaTheSquirrel) says code is GPL v3+. Graphics and levels are CC BY-NC-SA 4.0. It says Nova's character and design cannot be used in other works, and asks that the game not be used in AI-assisted projects or to promote anything not made entirely by humans. | NO to bundle. NC assets plus a restrictive request. Fine to give App Review as a user-import test file only if the author is OK with it (it is publicly downloadable). |
| GBA | **The Purple Night** | Corwin and Gwilym Kuiper (agb project) | DB metadata: MPL-2.0. Source: https://github.com/agbrs/agb/tree/master/examples/the-purple-night. The author page is https://lostimmortal.itch.io/the-purple-night. | Probable. MPL-2.0 is file-level copyleft. Check the asset license in the agb repo. |
| GBA | **The Hat Chooses the Wizard** | same authors | DB metadata: MPL-2.0 | Probable. Same caveat. |
| GBA | **Skyland** | Evan Bowman | DB metadata: MPL-2.0. Source: https://github.com/evanbowman/skyland | Probable. Check assets. |
| GBA | **Apotris** | akouzoukos | DB metadata: GPL-3.0. Source: https://gitea.com/akouzoukos/apotris | Only if the app is GPL-compatible. Assets and music not verified. |
| GBA | **uCity Advance** | Antonio Niño Díaz | DB metadata: GPL-3.0-or-later. Source: https://github.com/AntonioND/ucity-advance | Same GPL caveat. |
| GBA | **MeteoRain (GBA Jam 2021)** | Dr. Ludos | DB metadata: MIT. Source: https://github.com/drludos/meteorain-gba | Probable. |
| GBA | **piuGBA demo** | Afska (r-labs) | DB metadata: MIT, and the entry folder includes license.txt: https://github.com/gbadev-org/games/tree/main/entries/piugba. The game imitates a commercial dance-game genre; its music rights are not verified. | UNVERIFIED for audio. Do not bundle without checking. |
| GBA | Also MIT or GPL per DB: Minicraft GBA (GPL-3.0+), Attack on Voxelburg (GPL-3.0+) | various | DB metadata only | Per title. |

### 1.2 Systems with SDK-sample ROMs (build yourself from source)
These are properly licensed sources, not prebuilt ROMs. The SDK license covers the example code, and you must build the ROM.

| System | Source | License evidence | Notes |
|---|---|---|---|
| N64 | libdragon `examples/` (helloworld, rdpqdemo, spriteanim, fontdemo, and others) | Repo license is The Unlicense, via the GitHub API at https://api.github.com/repos/DragonMinded/libdragon and the LICENSE.md text ("released into the public domain"): https://github.com/DragonMinded/libdragon | Unlicense covers the repo. Individual example assets were not audited. The SDK needs a MIPS toolchain to build. Good for review-notes test ROMs and demos. |
| DS | BlocksDS `examples/demos/invaders` by Antonio Niño Díaz | The source files carry `SPDX-License-Identifier: CC0-1.0` (e.g. https://raw.githubusercontent.com/blocksds/sdk/master/examples/demos/invaders/source/main.c). The SDK has a `licenses/` dir with CC0, MIT and zlib texts. | Source only. Graphics files were not individually checked. See https://github.com/blocksds/sdk/tree/master/examples. |
| PS1 | PSn00bSDK examples | Per https://raw.githubusercontent.com/Lameguy64/PSn00bSDK/master/LICENSE.md: the core is MPL-2.0. Examples and template are also MPL, and you may copy and modify their code and build scripts without sharing changes. | Source only. Needs the PS1 toolchain and mkpsxiso (GPLv2+). |
| PSP | PSPSDK samples | BSD-style license: https://raw.githubusercontent.com/pspdev/pspsdk/master/LICENSE (adresd, Marcus R. Brown, James Forshaw, John Kelley, Jesper Svennevid). Sample directory: https://github.com/pspdev/pspsdk/tree/master/src/samples. | Source only. I did not verify that every sample file carries the same header. PPSSPP's own built-in Homebrew Store (see 2.4) is a different thing. |
| SNES | PVSnesLib examples | Repo license is MIT via the GitHub API: https://github.com/alekmaul/pvsneslib. Examples live in `snes-examples/`. | Source only. Asset licenses not audited. Prebuilt ROMs are not in the repo (I did not find any). |
| Genesis/MD | SGDK samples (`sample/`) | SGDK is MIT via the GitHub API: https://github.com/Stephane-D/SGDK | Source only. Per-sample asset licenses UNVERIFIED. |
| Atari 2600 | **2048-2600** by unwiredben | MIT via the GitHub API: https://github.com/unwiredben/2048-2600 | Best 2600 candidate. Needs building, or check the repo releases. UNVERIFIED whether a prebuilt ROM is published. |
| Atari Lynx | SpriteTestLynx (BrianPeek) is MIT. It is a performance test, not a game. https://github.com/BrianPeek/SpriteTestLynx | MIT via GitHub search. | geekychris/lynx_games is MIT but its games are "ports of Amiga games" (https://github.com/geekychris/lynx_games). Underlying IP unclear, so UNVERIFIED and not recommended. |

### 1.3 Non-console libretro-native content (no ROM needed)
These are the cleanest review-safe items because they are not console games. Licenses come from the libretro `info` files at https://github.com/libretro/libretro-super/tree/master/dist/info.

| Content | Author | License | Evidence | Bundle? |
|---|---|---|---|---|
| **2048** libretro core | Gabriele Cirulli (original) | "Public Domain" per info file | https://raw.githubusercontent.com/libretro/libretro-super/master/dist/info/2048_libretro.info. The libretro-2048 repo shows an Unlicense (https://github.com/libretro/libretro-2048). | Yes. |
| **Mr.Boom** (Bomberman clone) | Remdy | MIT per info file | https://raw.githubusercontent.com/libretro/libretro-super/master/dist/info/mrboom_libretro.info | Likely yes. Asset origin was not checked. It was converted from DOS by asm2c. |
| **Lutro** (Lua engine) | Higor Euripedes / Jean-Andre Santoni | MIT per info file | https://raw.githubusercontent.com/libretro/libretro-super/master/dist/info/lutro_libretro.info | Yes, as an engine. Bundled games need their own license. |
| **Dinothawr** | Agnes Heyer, Hans-Kristian Arntzen | Code license: "may not be sold, nor ... used in a commercial product or activity" (non-commercial). The info file says "Non-commercial." | https://raw.githubusercontent.com/libretro/Dinothawr/master/LICENSE | NO for a commercial or IAP app. Even a free app is risky. The user's description "CC BY-SA?" was wrong. |

Not verified: Tyrquake, Cave Story (NXEngine), Anarch, and the rest of the libretro-native list. Check their info files before use. RetroArch's own App Store listing names 2048, Anarch, Cave Story and others as supported content: https://apps.apple.com/us/app/retroarch/id6499539433

### 1.4 Test-ROM suites

| Suite | License | Proof | Notes |
|---|---|---|---|
| **mooneye-test-suite** (GB) | MIT, Joonas Javanainen | https://github.com/Gekkio/mooneye-test-suite/blob/main/LICENSE | Good for review notes. Source only. The ROMs must be built with WLA-DX, unless releases are published. |
| **blargg gb-tests / nes tests** | UNVERIFIED. The retrio mirror (https://github.com/retrio/gb-test-roms) has no license file. | n/a | Widely circulated, but do not bundle without confirming a license. |
| **240p Test Suite (NES)** | UNVERIFIED. The DB lists no license. https://github.com/nesdev-org/homebrew-db/tree/main/entries/240p-test-suite | n/a | Author Damian Yerrick. |
| **gbdev hello-world** | UNVERIFIED. The GitHub API returned no license. | n/a | Check the repo. |

### 1.5 Systems where I found NO verified freely-licensed ROM
- **PC Engine / TurboGrafx-16, Atari 7800, Sega Genesis (prebuilt ROMs), SMS/GG, SNES prebuilt ROMs, PS1 prebuilt, Atari 2600 prebuilt.** My searches found titles but no license text.
- itch.io and mirror sites (cdromance, retrogametalk) do not state licenses.
- Cave Story MD is explicitly mixed: MIT code, but art and story are not licensed and music covers are CC-BY-NC. https://github.com/andwn/cave-story-md
- Use the SDK-sample route (1.2) for these.
- Suggested practical set for App Review notes: Tobu Tobu Girl (GB), Cybercoaster (NES, after verifying), The Purple Night (GBA), libdragon helloworld (N64, built), BlocksDS invaders (DS, built), and 2048-2600 (Atari 2600, built).

### 1.6 Bundle vs supply-to-review
- **Bundle in-app only if you want a "try it" demo.** That adds bundle IP risk (Guideline 5.2.1 requires that you own or license all included content). If you do, use permissive items only: Tobu Tobu Girl, 2048, and the MIT, CC-BY and MPL entries. Add an in-app Licenses screen and offer source for GPL items.
- **Supplying files to App Review in the review notes is the lowest-risk route.** The user-import-only model stays intact.
- Avoid bundling NC items (Dinothawr, Nova assets, Petris, Pluto's Corner and other CC BY-NC entries in the GB DB).

---

## PART 2. App Store review for emulators

### 2.1 Guideline text (current page read 2026-12-02)
Source: https://developer.apple.com/app-store/review/guidelines/

- **4.7 (Mini apps, mini games, streaming games, chatbots, plug-ins, and game emulators)**, quoted:
  - "retro game console and PC emulator apps can offer to download games."
  - "You are responsible for all such software offered in your app, including ensuring that such software complies with these Guidelines and all applicable laws."
  - Non-compliant software "will lead to the rejection of your app."
- **4.7.1** The offered software must follow privacy rules (5.1). It must include a method for filtering objectionable material, a mechanism to report content with timely responses, and the ability to block abusive users. It must follow 3.1 for digital goods.
- **4.7.2** The app may not extend or expose native platform APIs to the software without Apple's prior permission.
- **4.7.3** The app may not share data or privacy permissions with individual software without explicit user consent each time.
- **4.7.4** "You must provide an index of software and metadata available in your app. It must include universal links that lead to all of the software offered in your app."
- **4.7.5** "Your app must provide a way for users to identify software that exceeds the app's age rating, and use an age restriction mechanism based on verified or declared age."
  - I did not verify whether 4.7.4 and 4.7.5 apply to a purely user-imported library. They are written about "software offered in" the app. Apple's own text is ambiguous here. Treat as likely applicable and confirm with App Review (see 2.6).
- **2.5.2** Apps must be self-contained. They may not "download, install, or execute code which introduces or changes features or functionality of the app." This is how 4.7 reaches emulators: ROMs are treated as software the app runs, and 4.7 allows it.
- **5.2.1** "Don't use protected third-party material such as trademarks, copyrighted works ... without permission, and don't include misleading, false, or copycat representations, names, or metadata in your app bundle or developer name."
- **5.2.2** For content from a third-party service, "Authorization must be provided upon request."
  - 5.2.2 is where "legal documentation upon request" lives, but it is written about third-party services. 5.2.3 (audio/video) repeats it.
  - The real-world rejections cite 5.2.2 anyway (see 2.4).
- **Legal responsibility:** 4.7 itself says you are responsible for all software offered. There is no separate sentence in the guidelines requiring legal documentation for emulators. In practice Apple asks for "written affirmation of the rights" (see PPSSPP, 2.4).
- Apple's April 2024 statement, as reported: emulators that can load ROMs are allowed so long as they emulate "retro console games" only. Apple also said developers are "responsible for all such software." MacRumors summary: https://www.macrumors.com/2024/04/15/apple-further-explains-igba-removal/. Apple's guideline update date was April 5, 2024 per https://www.macrumors.com/2024/04/17/what-to-know-about-iphone-app-store-emulators.
- Not verified: what counts as "retro" (no definition in the text). Manic EMU's listing includes Wii, GameCube, 3DS, Dreamcast (https://apps.apple.com/us/app/manic-emu-game-emulator/id6743335790), so Apple has tolerated a broad reading in practice.

### 2.2 Real-world cases

| App | Outcome | Source |
|---|---|---|
| **Delta** (Riley Testut) | Approved April 17, 2024. Lists systems by official names in the description, rated 4+. Seller on the listing: "Yvette Testut." | https://www.macrumors.com/2024/04/17/delta-game-emulator-iphone/. Listing: https://apps.apple.com/us/app/delta-game-emulator/id1048524688 |
| **Delta 1.6** | An update was rejected as "spam" and later approved on July 15, 2024. | https://mjtsai.com/blog/?p=44062 |
| **iGBA** | Removed from the App Store. Apple's stated reason: a "knockoff app that copied another developer's work." Guidelines cited were spam (4.3) and copyright (5.2). | https://www.macrumors.com/2024/04/15/apple-further-explains-igba-removal/ |
| **Bimmy** | NES emulator approved and listed April 2024. The developer pulled it himself "out of fear," not under pressure from Apple or Nintendo. | https://www.macrumors.com/2024/04/16/nes-emulator-bimmy-for-iphone-in-app-store, https://techradar.com/phones/iphone/a-nes-emulator-just-landed-on-ios-but-its-already-disappeared-heres-why |
| **PPSSPP** | Approved May 2024 (free), with a paid Gold version at $4.99. The listing says "PSP is a trademark of Sony. The PPSSPP project is in no way affiliated with Sony." and "No games are included." https://apps.apple.com/us/app/ppsspp-psp-emulator/id6496972903 | https://ppsspp.org/news/live-on-app-store/ |
| **RetroArch** | Approved May 2024. Rated 9+. The listing enumerates many systems and content cores. https://apps.apple.com/us/app/retroarch/id6499539433 | https://toucharcade.com/2024/05/15/retroarch-download-iphone-ipad-apple-tv-support-achievements-list-consoles/ |
| **Manic EMU** | Listed. Description states "The app does not include games, BIOS, or game data. Use only legally owned backups, homebrew, or public-domain software." | https://apps.apple.com/us/app/manic-emu-game-emulator/id6743335790 |
| **Gamma - PS1 emulator** | Listed. Its description uses "PlayStation(tm)" and "PS 1" in the title. | https://apps.apple.com/us/app/gamma-ps-1-game-emulator/id6499106870 |
| **Folium** | Listed. Lists systems by name. | https://apps.apple.com/us/app/folium/id6498623389 |
| **Provenance** | A multi-core emulator. I did not verify its current App Store status. Its repo says it bundles 60+ cores. | https://github.com/Provenance-Emu/Provenance |
| **iNES** | I could not find this app in the App Store search. UNVERIFIED. | n/a |

### 2.3 Rejections and problems that actually happened
- **PPSSPP Homebrew Store complaint, May 30, 2024.** Apple told the developer that "some games in the built-in Homebrew Store were violating someone's copyright somehow, no details." He believes all of them are free to distribute and removed most of them "for now." No game names were given. The app was temporarily pulled. https://ppsspp.org/news/temporarily-down-ios
  - Press speculated that Cave Story was the trigger. That is only speculation.
  - Lesson: even "free to distribute" homebrew can trigger a complaint, so keep paper proof of each license.
- **PPSSPP Gold, Nov 2024** (https://ppsspp.org/blog/stuck-in-app-store-review). Rejected under:
  - 4.1 Copycats: "metadata contains content that is similar to third-party content, which may create a misleading association."
  - 4.3(a) Spam: similar binary or metadata to other developers' apps.
  - 5.2.2: "The app appears to contain copyrighted video game files."
  - Apple asked for either removal of the copyrighted content "or provide written affirmation that you have the appropriate rights or license," and for removal of the term "PSP" from name and metadata ("non-referential use of copyrighted terminology").
  - The free sibling named "PPSSPP - PSP Emulator" was approved within minutes. Appeal failed. The Gold app was later folded into an IAP. There is no consistent rule.
- **Unnamed NES/GB/GBA emulator, developer forum.** Rejected for "The app appears to contain copyrighted video game files," even though no ROMs were bundled and nothing was downloaded. Apple's only answer was to book a one-on-one App Review consultation. https://developer.apple.com/forums/thread/812910
- **RPGPlayer (RPG Maker runtime), 2026.** Nine or more rejections under 4.7 ("HTML5-based games appear to be an incidental feature") and 2.5.2 ("installed or launched executable code"), with copy-pasted rejection text. An Apple staff member replied in April 2026 that they were investigating. https://developer.apple.com/forums/thread/823129
- **Metadata rejection (4.1).** A developer reported a near-identical app with the same metadata approved minutes later, so outcomes vary by reviewer. Via the PPSSPP blog above.
- I did not find confirmed rejections of Gamma, iNES or Manic EMU. Bimmy was a voluntary withdrawal, not a rejection.

### 2.4 Nintendo's position
- **Yuzu / Tropic Haze, March 2024.** Settled for $2.4M. Nintendo alleged DMCA anti-circumvention and anti-trafficking violations. The settlement included a permanent injunction and deletion of tools and Nintendo cryptographic keys. Tropic Haze also dropped Citra. It was a quick settlement, so no precedent was set. https://www.engadget.com/makers-of-switch-emulator-yuzu-quickly-settle-with-nintendo-for-24-million-203204698.html, https://www.gamedeveloper.com/business/switch-emulator-yuzu-reaches-2-4-million-settlement-with-nintendo
  - The theory was circumvention of Switch encryption (keys), not emulation as such. A DS, GBA or NES emulator that does not use keys differs in kind. Not legal advice.
- **Nintendo on iOS emulators:** I found no official Nintendo statement and no filed action or reported DMCA against Delta, RetroArch or other iOS emulators. A trade article describes the risk path as speculative: https://www.pocketgamer.biz/are-apple-and-nintendos-delta-blues-a-legal-timebomb-or-just-the-new-normal/. Engadget says Nintendo was "none too happy," but cites no statement.
- **Bimmy** was withdrawn out of fear of legal action, without any contact from Nintendo.
- Not verified: whether Nintendo has sent DMCA notices to any iOS emulator developers after 2024. The search found no reports, but I only ran standard searches.

### 2.5 tvOS review specifics
- The tvOS rule history, from 2015 and 2016 sources only: games originally had to work with the Siri Remote. At WWDC 2016 Apple allowed games to require an MFi controller ("you may require the use of an MFi game controller, but where possible you should also support the Siri Remote"). https://macrumors.com/2016/06/14/apple-drops-siri-remote-game-controller-demand
- I could not find 2025-2026 tvOS-specific text. UNVERIFIED that this still holds. Check the current tvOS section of the review guidelines and the Game Controller documentation.
- RetroArch is on Apple TV (TouchArcade link above), so a controller-driven emulator for tvOS is accepted in practice.
- Touch overlays do not exist on tvOS, so give App Review a controller or say the Siri Remote path works.

### 2.6 Mitigation checklist
Combine what the approved listings do with the rejection reasons above.

**Naming and metadata**
- Pick an original app name with no console names or trademarks. Delta, Folium, Provenance, RetroArch, Gamma and Manic EMU all avoid console names in the app name. Only PPSSPP and Gamma put "PSP"/"PS 1" in the title, and Apple demanded removal of "PSP" for the Gold version of PPSSPP.
- Delta and Folium list system names in the description. Delta uses official names ("Nintendo Entertainment System," "Nintendo 64"). The lowest-risk wording is a short factual "compatible with" list in the description only. Keep trademark names out of the title, subtitle, keywords and screenshots.
- Add the PPSSPP-style disclaimer: "[Brand] is a trademark of [owner]. This app is in no way affiliated with it." Apple's own 5.2.1 requires no misleading association.
- Do not use console logos, cartridge art, box art, or game titles in screenshots. Use original skins and the licensed homebrew above.
- Avoid copycat metadata (4.1 and 4.3). PPSSPP's own Gold app was flagged for similarity to other emulators' metadata.
- Do not use the word "emulator" in marketing copy only if you want to be extra safe. The approved listings do use it (PPSSPP, Manic EMU, Gamma), so it is not forbidden.
- Developer name should match the legal entity (5.2.1).

**Content**
- No bundled commercial ROMs, BIOS or firmware. Manic EMU states this in the listing.
- User-import-only through the Files picker. No ROM download links, no ROM search, no web view pointing to ROM sites.
- If you ever add in-app downloading, 4.7.1 and 4.7.4 apply in full: filter, report and block mechanisms, a software index with universal links, and age gating. This is a lot more work. User import avoids most of it.
- Do not offer a "Homebrew Store" unless every title has recorded proof of its license. PPSSPP lost time over exactly this.
- Do not bundle emulator cores or BIOS replacements with restrictive licenses (see Part 3, core licenses).
- Age rating: Delta shows 4+, RetroArch 9+, Manic EMU 4+. Rate on what the app does. If users can load arbitrary content, answer the questionnaire honestly (the 4.7.5 age mechanism points to this). The exact questionnaire wording was not fetched.

**Legal paperwork**
- Provide a takedown/DMCA contact on the support page and in-app, and respond promptly.
- Keep a license file for every bundled work. Apple's follow-up asks for "written affirmation that you have the appropriate rights or license."
- Have a one-page "IP rights statement" ready: you do not distribute copyrighted games, you use only user-supplied files, the bundled works and their licenses (table from Part 1), and your contact.

**Review notes template (adapt)**
> This app is a retro game emulator under Guideline 4.7. It ships no commercial games, BIOS or firmware, and it has no ROM download or search feature. Users import their own files with the Files picker. For review, we supply these freely redistributable test files with licenses: Tobu Tobu Girl (MIT code, CC BY 4.0 assets, https://github.com/SimonLarsen/tobutobugirl), The Purple Night (MPL-2.0), and [others]. A legal contact for rights holders is [email]. We will provide any licensing documentation on request.

- Attach the actual test files in the review attachment, or host them at a direct link. State which system each is for.
- tvOS: say how to navigate without a controller if supported, or state the controller requirement.
- No demo account is needed unless you add accounts or sync.

**Process**
- Expect inconsistent reviewers and copy-pasted rejections. Use App Store Connect "Meet with Apple" for a one-on-one App Review consultation, which Apple itself offered in the forum thread above.
- The free and paid variants of the same emulator have received different outcomes (PPSSPP). Keep one binary with an IAP rather than two apps.

---

## PART 3. App Store plus open-source licensing

### 3.1 What others ship under

| App | License of the app code | Source |
|---|---|---|
| **Delta** | AGPL-3.0. The README says "The Delta codebase is distributed under the AGPLv3 license." The README mentions no App Store exception and no special terms. It says Delta was originally built "under the impression Apple would allow it into the App Store." | https://github.com/rileytestut/Delta (README, "Licensing" section) |
| **RetroArch** | GPL-3.0 (COPYING is the GPLv3 text). Its Apple listing is under the publisher "Libretro." | https://github.com/libretro/RetroArch, https://apps.apple.com/us/app/retroarch/id6499539433 |
| **PPSSPP** | "Originally released under the GPL 2.0 (and later) in November 2012." The repo's LICENSE.TXT also carries the PSPSDK BSD notice. | https://github.com/hrydgard/ppsspp (README line 8) |
| **Provenance** | Own BSD-style license (LICENSE.md): redistribution allowed with notices, name and logo not usable commercially. It bundles 60+ cores under GPL, LGPL, MPL, MIT and custom licenses. I could not fetch LICENSE.md directly (404 at the guessed path), so the summary comes from the README footer. | https://github.com/Provenance-Emu/Provenance/blob/develop/README.md |
| **VLC for iOS** | MPL-2.0 (see below). | Wikipedia summary below |
| **mGBA** (a core) | MPL-2.0. | https://github.com/mgba-emu/mgba |
| **melonDS** (a core) | GPL-3.0. | https://github.com/melonDS-emu/melonDS |

Per-core licenses in Provenance's table (https://raw.githubusercontent.com/Provenance-Emu/Provenance/develop/LICENSES.md):
- GPL-2.0-only: Beetle PSX, Flycast, 4DO.
- GPL-2.0-or-later: Gambatte, Mupen64Plus, PPSSPP, Stella, VBA, FCEUX, and others.
- GPL-3.0-or-later: bsnes variants, melonDS, Mesen.
- LGPL-2.1+: PCSX ReARMed, QuickNES.
- MPL-2.0: mGBA.
- MIT: SameBoy.
- Zlib: Handy.
- Custom or non-commercial:
  - Genesis Plus GX and PicoDrive have their own license texts.
  - Snes9x has its own.
  - FBNeo has its own.
  - MAME 2003 Plus is "MAME-NC."
  - FBAlpha 2012 and fMSX are "NonCommercial."
- Provenance's own table marks "App Store Safe" as "TBD" for every entry, so there is no authoritative list. Provenance did not verify it.

### 3.2 The GPL / App Store conflict
- **FSF position (May 26, 2010, about GPLv2).** The App Store terms' "Usage Rules" (e.g. accepting Apple's terms, limits on devices) are "further restrictions" barred by GPLv2 section 6. A separate developer license does not cure it, since the Usage Rules apply "in addition to" other terms. The FSF says its analysis applies to all versions of the GPL and AGPL. Apple removed GNU Go. https://www.fsf.org/blogs/licensing/more-about-the-app-store-gpl-enforcement
  - Note the Usage Rules were from 2010. Apple's current terms were not compared here. UNVERIFIED whether the FSF's reasoning still holds on today's Apple terms.
- **VLC.** Apple removed VLC in January 2011 after Remi Denis-Courmont (a VLC contributor) complained about the GPLv2 versus App Store conflict. In October 2011 the authors relicensed the engine from GPL-2.0+ to LGPL-2.1+, and VLC returned in July 2013 under MPL-2.0. https://en.wikipedia.org/wiki/VLC_media_player
  - The lesson: the complaint came from a copyright holder of the code, not from Apple. Apple removed the app on that complaint.
- **Why the apps above ship anyway.** The App Store has carried Delta (AGPL), RetroArch (GPLv3) and PPSSPP (GPL) since 2024. Whether this is lawful depends on the copyright holders. I did not find an explicit "App Store exception" clause in the Delta, RetroArch or Provenance repos I read. UNVERIFIED whether any app uses one. I did not search the contributors' agreements.
  - A plausible explanation: the principal author owns the copyright to most of the app and can permit or tolerate App Store distribution. Delta's author owns the Delta code. Third-party cores in it are a separate matter.

### 3.3 Recommendation for your app's license (needs a lawyer)
Facts to weigh:
1. **If you are the sole copyright holder of the app code,** you can distribute your own code on the App Store whatever open license you offer. The problem arises only where third-party GPL code is combined in. The copyright holders of those parts can object (the VLC pattern).
2. **Pick cores whose licenses are compatible with App Store terms.** Safest: MIT (SameBoy, Play!), zlib (Handy), MPL-2.0 (mGBA, and note MPL is what VLC chose), LGPL (dynamically linked, which is harder on iOS because of static linking).
3. **Cores that are GPL-only (v2-only or v3)** raise the issue. GPL-2.0-only code cannot be combined with GPL-3.0 code in one program, so a single GPLv3 app cannot include GPLv2-only cores (Beetle PSX, Flycast, 4DO).
4. **Non-commercial cores** (MAME 2003 Plus, FBAlpha 2012, fMSX, and Genesis Plus GX per its own license) conflict with a store app that has any commercial component or IAP. Check each license before bundling. I did not read those license texts.
5. **A recommendation, with caveats.**
   - Release your own code under MPL-2.0, or under a permissive license (MIT or zlib), if you want the lowest friction with the App Store. This matches VLC's resolution.
   - If you want a strong copyleft, GPLv3 or AGPLv3 with an "additional permission" under GPLv3 section 7 for App Store distribution is possible if you hold all copyright, or have contributor agreements (CLA) that let you grant it. Nothing I read shows a project doing this, so I cannot cite precedent.
   - Keep copyleft cores separate where possible. If a core is GPL, offer corresponding source (a "Licenses" screen with source links) and keep the combined work consistent.
   - Use a CLA or DCO policy if you accept outside contributions, so you can keep relicensing options.
6. **Consult a lawyer on:**
   - whether combining GPL/AGPL cores into one iOS binary under Apple's current Standard EULA is acceptable (the FSF says it conflicts; Apple has tolerated it);
   - the non-commercial core licenses;
   - an App Store additional-permission clause;
   - trademark use of console names;
   - how DMCA anti-circumvention affects BIOS or key handling, which is the Yuzu theory.

---

## Things I could not verify
- Whether Apple's current Standard EULA still triggers the FSF's 2010 objection.
- tvOS controller requirement as of 2026 (only 2015-2016 sources found).
- Licenses of: blargg tests, 240p Test Suite, gbdev hello-world, Tyrquake, Cave Story (NXEngine), and any prebuilt PCE, Genesis, SNES, PS1, 7800 or 2600 ROMs.
- Asset licenses (art, music) for the GPL and MPL homebrew listed in Part 1.1. Only Tobu Tobu Girl was checked at the repo.
- Cybercoaster's license on the author's own page. Only the DB field was read.
- Provenance's own LICENSE.md text, and whether Provenance is currently live on the App Store.
- Any post-2024 Nintendo action against iOS emulators. None found, but searches were limited.
