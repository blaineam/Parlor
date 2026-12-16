# App Store Connect notes: Neon Parlor

ASC app id `6842304681`, bundle `com.blainemiller.parlor`, SKU `parlor`, iOS + macOS + tvOS, version 1.0 (Prepare for Submission).
Listing name in ASC is **Neon Parlor** (the plain name was taken); the app's home-screen display name stays **Parlor**.
Copy lives in `appstore-metadata.md` (+ 8 translations). Push: `rocket meta Parlor --locale all`.
Updated 2026-12-04. Nothing here has been submitted for review. iOS and tvOS screenshots are uploaded (see Screenshots); no build has been added. In-app purchases (Neon Club, packs): see "In-app purchases" below.

## Decisions

### Category: Games (primary), Entertainment (secondary)
Emulator-style players that run games belong where players look for games. Apple's category guidance is "the main purpose of the app", and the main purpose is playing games. Utilities would hide it from game browsing and Entertainment alone would under-sell it. Games has no extra obligations here: no gambling, no IAP. Applied through the API.

### Copy rules (Guidelines 4.7, 2.3.7)
- **Supported systems are named in the description** (owner, 2026-12-07): one section, grouped by maker, exactly the systems marked `shipping` in `data/systems.json`, followed by the line that names are trademarks of their owners, used only to describe compatibility, with no affiliation or endorsement. Update all 9 languages when a system is added or removed. The Play description follows the same rule, limited to the Android build's cores.
- No console names, game titles or other trademarks in name, subtitle, keywords, promotional text, screenshot art or headlines (2.3.7). No other emulator apps or platforms anywhere. Only generic words: retro, 8-bit, 16-bit, handheld, emulator, homebrew, arcade, co-op. "Emulator" is a plain description that App Review accepts under 4.7 (emulators are allowed; the app must not offer pirated content or run downloaded code).
- Nothing is promised beyond what the code does. The description says "up to eight controllers" (matches the couch-play doc); netplay is described as invite link and QR only, no player count promised.
- No other platforms are named in the copy.

### URLs
- Privacy policy: https://wemiller.com/privacy/ (responds 200).
- Support and marketing URL: **https://github.com/blaineam/Parlor**. `https://wemiller.com/apps/parlor/` returned 404 on 2026-12-03 because the portfolio mirror has not shipped. It answered 200 on 2026-12-10, so for 1.1.0 `marketing_url` and `support_url` in `appstore-metadata.md` and the 8 translations point there; `rocket meta Parlor --locale all` pushes them with the 1.1.0 version.

### Pricing and availability
- Free (`rocket price Parlor free --apply`, applied and read back).
- Territories: 174 of 175 on. All 27 EU members are on as a non-trader (owner decision 2026-12-13: non-trader, matching the portfolio store policy, even with the optional Neon Club and pack in-app purchases; no trader declaration). France is on because encryption is exempt.
- **Mainland China (CHN) excluded** (policy in the `## availability` section, applied with `rocket territories Parlor --apply`). Reason: games in China need a local game licence and an ICP filing, which a free open-source emulator cannot obtain. Hong Kong, Macao and Taiwan stay on.
- "Automatically make available in new territories" is currently **No** on the record; the API cannot change it. Flip it in ASC > Pricing and Availability if you want yes (the policy says yes).

### Export compliance
No custom cryptography anywhere (no CryptoKit/CommonCrypto/AES in the sources or crates; only HTTPS/WSS via URLSession, zlib and non-security hashes). `INFOPLIST_KEY_ITSAppUsesNonExemptEncryption: NO` was added to `Apple/Parlor/project.yml` (applies to all three targets). **Run `xcodegen` in `Apple/Parlor` before the first build** so the committed `.xcodeproj` picks it up. `rocket compliance Parlor` reads it as exempt and reports "compliant".

### Content rights
Set to **Uses third-party content** (the more disclosing answer). The app bundles third-party homebrew under their own free licences (listed in THIRD_PARTY_NOTICES.md), fetches community cover art when the user asks, and plays files the user imports. Owner: confirm you are comfortable stating that you hold the rights to the bundled items (each licence permits redistribution) before submission.

### Age rating (answered 2026-12-03, computes to 12+)
Questionnaire answers, with reasoning:

| Question | Answer | Why |
|---|---|---|
| Cartoon or fantasy violence | **Frequent/intense** | The app runs user-supplied games, which are typically stylised fighting, shooting and action games, and the bundled set includes a fantasy fighting game. Rated for what a player can reach, not only what we ship. |
| Realistic violence | Infrequent/mild | User-supplied games from the 16-bit era onward can include it. |
| Prolonged graphic or sadistic realistic violence | None | Nothing bundled; not expected from the supported systems. |
| Sexual content or nudity, graphic nudity | None | Nothing bundled. |
| Profanity or crude humor | None | Nothing bundled. |
| Horror or fear themes | None | Nothing bundled. |
| Mature or suggestive themes | None | Nothing bundled. |
| Alcohol, tobacco, drugs | None | |
| Simulated gambling, contests | None | |
| Guns or other weapons (realistic) | None | |
| Medical or treatment information, health or wellness topics | None / No | |
| Messaging and chat | **No** | Netplay has no chat. Players only exchange controller input and game state. |
| User-generated content | **No** | Skins and covers are local to the device. Nothing is published to other people. |
| Social media | No | |
| Advertising | No | |
| Loot boxes, gambling | No | |
| Unrestricted web access | **No** | There is no browser and no way to open a web page. From 1.1.0 Flash movies (iPhone, iPad, Mac) play in a sealed web view from a private in-app scheme with the network blocked by default, so this answer stays No; answer honestly if ASC asks about web views. |
| Parental controls, age assurance | No | |

Owner: a stricter reading (since players can load any game they own) could justify 16+ or 17+; a looser one (rating only what we ship) would give 9+. 12+ is the middle path. Change it in ASC > App Information > Age Rating if you disagree.

### App Review details
Contact name, phone and email were copied from Kern's review detail through the API (not stored in this repo). Sign-in not required. Review notes (in `appstore-metadata.md`, `## review_notes`) explain Guideline 4.7: no commercial games or BIOS, cores ship in the signed bundle (no downloaded code), the starter pack of homebrew and Parlor Arcade games for testing, optional netplay and RetroAchievements, link to the source and to `ANTI_PIRACY.md`.

### Online play (DS and PSP) in review notes and the privacy questionnaire
Add to the review notes when this ships (docs/ONLINE.md has the full design): "Online play for the PSP and the Nintendo DS (melonDS DS, Wi-Fi in userspace Indirect mode) is **off by default** and starts only when the user turns it on in Settings > Systems > Online play and accepts a privacy notice. It lets a game connect to community servers the user picks (for example PPSSPP's public Ad Hoc server list); the app does not run, host or log any server, does not contact one at launch, and sends no data when the switch is off. **No code is downloaded**: every core is in the signed bundle and the server list is data inside the app. The app opens no listening socket and needs no entitlement beyond outbound networking; the local-network permission text appears only if the user types an address on their own network." Test path for the reviewer: leave it off (default); nothing in the app needs it.
App Privacy questionnaire: when the user turns online play on, their IP address and a nickname they typed go to the third-party server they chose, from the game's own networking. Parlor itself collects nothing; declare it as "data the user sends to a third-party service they select", not linked to identity, not used for tracking, and say it in the review notes. The questionnaire is still the owner's to answer.
Guideline notes: 4.7 (no downloaded executable code, satisfied), 5.1.1 (consent before any data leaves the device: the switch plus the notice), 5.1.2 (no data shared without permission). Android parity (Play data safety) is in docs/ONLINE.md.

### Copyright
`2026 Blaine Miller` set on all three versions (the API only; `rocket meta` does not push it).

### Cartridge and disc art (optional, screenscraper.fr)

Only when the player turns on Settings > Cartridge and disc art (off by default; hidden in builds without ScreenScraper credentials), Parlor sends a game's database title or file name, CRC-32 or SHA-1, byte size and system to screenscraper.fr to find a picture of the real cartridge or disc. No name, account, library list, device identifier or saves. Parlor itself still collects nothing: with the owner's "Data Not Collected" answer, describe this like online play and RetroAchievements, as data the user sends to a third-party service they choose to use, in the review notes and the privacy page. ScreenScraper's own terms apply to the credentials the owner registers.

### RomM library source (review notes and the privacy questionnaire)
Add to the review notes when this ships (docs/ROMM.md): "Settings > RomM server lets the user connect to a RomM server **they run themselves** (RomM is an open-source, self-hosted game library manager). The app talks only to the address the user types, straight from the device, and shows that server's list and covers; the user downloads games from their own server. Parlor hosts, provides and indexes no games, and sends nothing about them to us. The password is kept in the device Keychain (this device only, not iCloud Keychain). App Transport Security: `NSAllowsLocalNetworking` is set so a server on the user's home network can use plain http, and there is one named exception domain, `ts.net` (with subdomains), for Tailscale MagicDNS names, whose traffic WireGuard already encrypts end to end. There is no `NSAllowsArbitraryLoads`, and no other domain is excepted; any other server must use https." No demo server is needed: the feature is off until the user adds one, and nothing else in the app depends on it.
App Privacy questionnaire: unchanged, **Data Not Collected**. The credentials and the game list go only from the device to the server the user typed; Parlor (the developer) receives nothing. Describe it like online play: data the user sends to a server they choose.

## App Privacy questionnaire: NOT DONE (needs the owner)

The built-in browser was not signed in to App Store Connect (redirected to the login page), so this form was not filled out. The API cannot do it. Open https://appstoreconnect.apple.com/apps/6842304681/distribution/privacy and enter the answers below.

What the code actually sends (read from `Apple/Parlor/Sources/**`, 2026-12-03):

| Feature | Where it goes | What is sent | Our collection? |
|---|---|---|---|
| Cover art (`Library/ArtworkService.swift`), user taps to fetch | thumbnails.libretro.com | The system and the matched game title in the URL | No. Public static host, no account, nothing stored by us. |
| Game identification (`Library/GameDatabase.swift`), user taps Identify | raw.githubusercontent.com (libretro-database) | A file name for the system; the game's CRC is matched on device | No. |
| Cheat database (`Cheats/CheatDatabase.swift`), user taps download | raw.githubusercontent.com and api.github.com | A file name for the system or game | No. |
| RetroAchievements (`Achievements/RANetwork.swift`, `RAKeychain.swift`), optional | retroachievements.org | Username, password once (token is kept in the Keychain and the password is forgotten), game hash, unlock and leaderboard events | **Yes, collected by a third party for the app's feature.** Linked to the user's RetroAchievements account. |
| Netplay via Tether relay (`Netplay/*`), optional | Free relay Worker | Small JSON messages: a player-chosen display name, game title, core id and CRC, controller inputs and state hashes | Not collected: real-time pass-through, the relay stores and logs nothing (docs/NETPLAY.md). |
| CloudKit | not present in this build (only a code comment about a future sync) | - | n/a |
| Analytics, ads, crash reporting, tracking SDKs | none found | - | n/a |

**Owner decision 2026-12-13: Data Not Collected.** Answer "Do you or your third-party partners collect data from this app?" with **No** (label: Data Not Collected). Reasons on the record: Parlor has no account, no analytics, no ads, no crash reporting, no tracking and no telemetry of any kind (the club and packs add none); optional features talk to services the player chooses and signs in to themselves (RetroAchievements, an online-play server, ScreenScraper), and Parlor itself keeps nothing; the relay is real-time pass-through that stores and logs nothing. **Neon Club and pack purchases are processed by Apple; Parlor receives no receipt, no Apple Account identifier and no purchase history** (StoreKit verification happens on the device), so purchases are not "collected" either. Do not tick Purchases. Tracking: **No** (no tracking domains, no ATT prompt). The code and copy must stay consistent with this: adding analytics, a purchase log or any club telemetry would change the label and needs a new owner decision.

## In-app purchases (2026-12-13)

Neon Club (group "Neon Club": `com.blainemiller.parlor.club.monthly` $4.99, `.yearly` $39.99, `.lifetime` $79.99, Family Sharing off, China excluded) and the game packs (`com.blainemiller.parlor.pack.*`) exist in App Store Connect as unsubmitted drafts. What each unlocks, and what stays free, is defined in docs/NEON-CLUB.md and docs/PACKS.md, which are the source of truth. Review-note wording for every purchase: "Optional. Funds new features and the fixes each OS update needs. The player, every emulator core, iCloud sync and netplay stay free. No game content is hosted, sold or served by us." Nothing is submitted for review.

## Other forms still to check in the ASC web UI

- **App Accessibility** (Accessibility Nutrition Labels, if the form is shown for this app): not touched. Declare only what the redesigned app actually supports; leave everything unset until `parlor-design` merges, then verify VoiceOver, Larger Text, Reduce Motion, controller-only navigation and captions per screen before ticking.
- **China-mainland compliance banners**: the app is excluded from mainland China, so nothing is required for that storefront. Honest assessment for the record: AIGC does not apply (no generative AI); the Security Assessment is for apps with user-generated content or real-time interaction, and netplay is real-time but has no chat or published content. With the app excluded, no declaration should be needed. If ASC still shows a banner, read it and do not tick anything that is not true.
- DSA trader status: left undeclared (owner decision 2026-12-13: non-trader, also with the in-app purchases).

## Screenshots (uploaded 2026-12-04 to iOS and tvOS 1.0.0, all 9 locales; macOS still empty)

Made by `tools/capture_screenshots.sh [iphone|ipad|tv|mac]` (simulator captures, caption-free so one set serves every locale, scratch data root, Debug build behind the shared build lock). Read back with `node tools/asc_readback.mjs`. Upload per locale and device class with `_shared/screenshots/asc-screenshots.mjs --bundle-id com.blainemiller.parlor --display-type <type> [--platform TV_OS] --images <dir> --locale <loc>`.

The cartridge shot (`covers`) is the Media shelf layout: `--layout shelf --short-system-names`, so shelf headers read NES / SNES / MD / GB rather than full console names, with no title that spells one out. `ONLY=covers tools/capture_screenshots.sh <device>` re-takes just that shot. Frame with `node tools/frame_screenshots.mjs` (headlines are sized to fit each language).

Content rules (owner, 2026-12-04): short system names (NES, SNES, N64, PSP, Game Boy ...) are fine on cabinet marquees, system chips and cover titles. Never in a frame: other storefronts or platforms (Android, Google Play, Windows), personal names (the demo user is "Alex"; the **List layout is not captured because it prints the homebrew authors' real names**), commercial game art or titles. The shelf is the 33 bundled Parlor Arcade and homebrew games (`IDS` in the script; `pong-2600` is left out because it is a famous commercial title name). Every image was viewed before upload.

| Class | Count | Images |
|---|---|---|
| iPhone 6.9" (1320 x 2868) | 7 | cabinet wall (all 33 games), cover grid, Play with friends (OPEN sign, QR, booth seats), Controllers, NES-only cabinets, Game Boy Color covers, Settings sheet |
| iPad 13" (2064 x 2752) | 5 | cabinet wall, cover grid, Play with friends, Controllers, Settings sheet over the wall |
| Apple TV (3840 x 2160) | 4 | cabinet wall with system chips, cover grid, NES-only cabinets, Game Boy Color covers |

tvOS Top Shelf (not in 1.0.1 review notes yet): a Top Shelf extension (`com.blainemiller.parlor.TopShelf`) shows the player's own recent and favorite games from a shared App Group and opens them through `neonparlor://play`. It needs the App Group and the extension App ID registered first (docs/TVOS-TOP-SHELF.md); nothing in it touches the network, so App Privacy answers do not change.

Not captured, on purpose:
- **Game running and pause menu on iPhone/iPad/Apple TV.** Re-tried with a shut-down simulator fleet and a 45 s wait: the Parlor Arcade cores are not available in the simulator builds ("Can't start this game"), so the frame is a black error card. Never upload that. The Mac script captures the game and the pause menu with the real frame (needs the owner's unlocked desktop).
- Systems and cores screen: shows full console names and "SOON / No core in this build" rows.
- tvOS Play with friends: the Leave button truncates to "Lea..." and the layout is clipped. tvOS Settings and Controllers are not store-ready.
- Achievements: empty state ("No achievements yet").
- The iPad filtered-system pages (title spells out the full console name, mostly empty page).
- The iPadOS window-resize grabber that the simulator draws in the bottom-right corner of every iPad capture (it can look like a grey spinner) is painted out by `fix_ipad_corner` in the script.

## Checklist

DONE
- [x] Name, subtitle, description, keywords, promo text, what's new, URLs, privacy URL in 9 locales (pushed; lint clean)
- [x] Copyright, category, content rights, age rating, price (free), territories (China excluded), review contact and notes
- [x] Export compliance answer (`ITSAppUsesNonExemptEncryption = NO`) in `project.yml`; `rocket compliance Parlor` compliant

STILL NEEDED before submission
- [ ] App Privacy questionnaire in the ASC web UI (answers above); also App Accessibility if offered
- [ ] Regenerate the Xcode project (`xcodegen` in `Apple/Parlor`) so the encryption key is in the build
- [ ] Builds for iOS, macOS and tvOS uploaded (`rocket build Parlor`); the repo MARKETING_VERSION is still 0.1.0 and must become 1.0
- [ ] macOS screenshots (run `tools/capture_screenshots.sh mac` on an unlocked desktop, then upload with `asc-screenshots.mjs`); optional previews
- [ ] Support and marketing URLs: switch from GitHub to https://wemiller.com/apps/parlor/ when the site is live
- [ ] "New territories" toggle in ASC if you want it on
- [ ] Re-check the review notes against the final app (starter pack names, where skins and cheats live) and the bundled games' licences in THIRD_PARTY_NOTICES.md
- [ ] Final `rocket compliance Parlor` and `rocket status Parlor`, then submit

Commands left:
```
cd Apple/Parlor && xcodegen
node ../_shared/rocket/rocket.mjs build Parlor
node ../_shared/rocket/rocket.mjs shots Parlor --upload
node ../_shared/rocket/rocket.mjs meta Parlor --locale all     # after any copy or URL change
node ../_shared/rocket/rocket.mjs compliance Parlor
node ../_shared/rocket/rocket.mjs submit Parlor 1.0
```

## Beta-only plan (TestFlight external + Google Play testing track)

Parlor ships as a beta first. The listing copy above stays valid for a later public release; beta text must say "beta" honestly.

### TestFlight records: WRITTEN 2026-12-03 (owner approved)
Written via the ASC API: 9 `betaAppLocalizations` (beta description in 9 languages, feedback email = the contact on the review detail, marketing URL = GitHub, privacy URL https://wemiller.com/privacy/ incl. tvOS), `betaAppReviewDetail` (contact, no login, notes) and the external beta group **Friends** (id afe01e43-7a83-48b3-8311-180cc407e5c1, public link off, feedback on). The note below is the original plan, kept for reference; step 3 of the steps is done.
Writing `betaAppLocalizations`, `betaAppReviewDetails` and a `betaGroups` record to App Store Connect was blocked by this session's permission classifier, so none of it exists yet (checked 2026-12-03: all three are empty). The script was not saved (the command was blocked before the file was written), so it will be recreated on approval. It would:
- create 9 `betaAppLocalizations` (en-US, de-DE, fr-FR, es-ES, it, pt-BR, ja, ko, zh-Hans): beta description that says BETA, feedback email (the contact email Kern uses), marketing URL (GitHub), privacy URL https://wemiller.com/privacy/ (also for tvOS);
- fill `betaAppReviewDetail` with contact, no-login, and notes (no commercial games or BIOS, no downloaded code, test with the starter pack);
- create the external group **Friends**, public link disabled, feedback on.
It needs the owner's go-ahead because the feedback email and beta text become visible to testers. "What to test" text (`betaBuildLocalizations.whatsNew`) is per build, so it can only be set after a build exists; the 9 texts will be written with the script

### Required for the first external TestFlight build vs later
| Item | External TestFlight beta | Public App Store release |
|---|---|---|
| Processed build, export compliance (`ITSAppUsesNonExemptEncryption = NO` already in `project.yml`, so no prompt) | Required | Required |
| Test Information: beta description, feedback email, privacy policy URL, contact (name, phone, email) | Required | n/a |
| Beta App Review notes, sign-in info (none needed) | Required (notes advisable) | n/a (App Review notes instead, already written) |
| "What to test" per build | Recommended | n/a |
| At least one external group with the build added | Required | n/a |
| Beta App Review approval (first build of each version; later builds of the same version usually skip it) | Required | n/a |
| Screenshots, previews | Not needed | Required |
| Age rating | Not needed for TestFlight as far as I know (answered anyway, 12+) | Required |
| App Privacy questionnaire | Believed not required for TestFlight external; I could not confirm in the UI (not signed in), so check on the first submit | Required |
| Content rights, pricing, availability, category, copyright | Not needed (already set) | Required |
| Full description, keywords, support URL | Not needed (already set) | Required |

### Exact steps left for the first external build (do not run until the redesign merges)
1. `cd Apple/Parlor && xcodegen`, set `MARKETING_VERSION` to 1.0 (the repo says 0.1.0), then `node ../_shared/rocket/rocket.mjs build Parlor` (local archive and upload; the owner cuts it).
2. Wait for the build to show Processing complete in App Store Connect > TestFlight (export compliance should not prompt).
3. Have the owner approve the TestFlight setup (API writes of the records above) so Test Information, review details and the "Friends" group exist.
4. TestFlight > Parlor > the build > What to Test: paste the text for each language.
5. TestFlight > External Groups > Friends > add the build, tick Beta App Review, then **Submit for Review** (or `POST /v1/betaAppReviewSubmissions` with the build id).
6. After approval, add testers by email or switch on Friends > Public Link (off by default) and share it.

### Review notes checklist for every version (Guideline 4.7.4)
- The review notes (`appstore-metadata.md`, `## review_notes`) carry the 4.7.4 index of games or software not embedded in the binary. Today it is NONE: everything we provide is embedded, the rest is the user's own imported files, and the online features carry metadata, cheat text and messages only. Re-read it for every version: if a version ever offers or links to anything outside the bundle, the index must list each item with title, developer and URL.
- Flash movies (.swf) run a bundled Ruffle runtime in a web view served offline from a private scheme, with the network blocked by default. The line "there is no web view" in the review notes is only true for builds without Flash. When a build that includes Flash is submitted, replace that sentence with: "Flash movie support runs a bundled, offline runtime inside the app: no web content is loaded, no code is downloaded, and the user supplies the movies."
- **Applied for 1.1.0** (the first version with Flash): the review notes now say "there is no browser" and carry the Flash sentence above, plus the Ruffle-is-bundled line in the first paragraph and a Flash mention in index item (2). Flash is not on Apple TV, so the Apple TV listing, which shares the description, names it only with "iPhone, iPad and Mac".
- Re-check for every version: the 4.7.4 index paragraph is still present and still says NONE; the web-view/Flash sentence matches what the build contains; the systems line in the description equals the `shipping` systems in `data/systems.json` (28 entries in 1.1.0: 27 shipping and Atari Jaguar marked experimental).
