# Release 1.1.0: checklist for the owner

Prepared 2026-12-10 (after #44 and #46 merged). Nothing here has been submitted, uploaded or tagged: every command below is for the owner (or the owner's
say-so) to run. Versions proposed:

| Channel | Version | Tag to push (owner) | Notes |
|---|---|---|---|
| iPhone, iPad, Mac App Store, Apple TV | 1.1.0 (build 15) | none: `rocket build` uploads from the Mac, `rocket submit` sends it | `MARKETING_VERSION` 1.1.0, `CURRENT_PROJECT_VERSION` 15 in `Apple/Parlor/project.yml`. ASC's newest build is 14 (checked read-only 2026-12-10), build numbers are one sequence for the app. |
| Mac direct download (DMG) | 1.1.0 | `macos-v1.1.0` | `release-macos.yml` drafts a GitHub Release with the DMG and `SHA256SUMS`. The existing draft `macos-v1.0.1` was never published: publish or delete it first (decision below). |
| Windows and Linux | 0.3.0 | `desktop-v0.3.0` (use `desktop-v0.3.0-rc.1` first for a prerelease) | Version comes from the tag (`desktop.yml`); the workspace `Cargo.toml` (0.1.1) is only the fallback and is not edited. Latest published is `desktop-v0.2.0`. |
| Android (Google Play, closed testing "alpha") | 0.3.0-rc.1 | `android-v0.3.0-rc.1` | `versionName` is the tag minus `android-v`, `versionCode` is the run number (`android.yml`); no file to bump. A tag without `-rc` goes to production only when `PLAY_ALLOW_PRODUCTION=true`: do not use one. Latest is `android-v0.2.0-rc.4`. |

The Apple versions in the repo are bumped by the last commit of the release PR; the other three come from tags, so no files change for them.

## What is new (user-facing)

See `CHANGELOG.md`, section 1.1.0, for the full list. In one paragraph per platform:

- **iPhone, iPad, Mac, Apple TV**: Flash movies (.swf) on iPhone, iPad and Mac; 12 more systems (28 in all, Atari Jaguar marked experimental);
  console-accurate touch skins; controller rumble, remapping and four-player keyboard; foldable and iPhone Duo layouts; handhelds drawn
  as handhelds on the library wall; Apple TV Top Shelf; invite links open the app; Bumper Bash against a computer player; Mac DMG
  window fixes. Not on Apple TV: Flash (no web view).
- **Android**: looks like the iPhone app, in-app play with friends, invite links, cheats, three save slots and rewind, controllers,
  Classic touch skins, 23 cores (24 systems). Missing: Nintendo 64, Nintendo DS, PSP, Flash, RetroAchievements, skin maker, settings screen.
- **Windows and Linux**: the same library, settings, onboarding, cheats, RetroAchievements, play with friends and remote seats as the
  Apple app (`docs/PARITY-DESKTOP.md`). Missing: Flash, MP4 recording.
- **Browser seat**: pads drawn like each system's own controller, haptics switch, no frozen picture on still screens.

## What is merged and how it was checked

Merged to main since `macos-v1.0.1` and the last Android and desktop tags (PR numbers on github.com/blaineam/Parlor):

| PR | What | How it was verified |
|---|---|---|
| #24 | Flash movies (Ruffle) on iPhone, iPad, Mac | unit tests (`FlashTests`, `FlashRuntimeTests`); first real runs in the Tart guest with `ParlorFlashUITests` (found and fixed the invisible top bar, empty pause sheet, Escape, rule-list compile); `flash-verify.yml` is manual |
| #25, #35 | Mac DMG workflow and DMG window art | dry-run (ad hoc signed) green on a `macos-26` runner; DMG window looked at in the guest. Developer ID signing and notarization have only run for the `macos-v1.0.1` draft |
| #26 | Android emulator QA lane | CI (`android-qa.yml`: phone, tablet, foldable, netplay lanes) |
| #27, #28 | Windows and Linux remote seats, H.264 | CI (`desktop.yml`, seat end-to-end test, golden vectors) |
| #29, #36, #37, #38, #39 | Android: iPhone-app look, invite links, in-app play with friends, HUD, save slots and rewind, cheats | unit tests, emulator lanes `phone-core`, `phone-link`, `netplay`, `phone-slots`, `phone-cheats` |
| #30, #31 | Invite loading screens, Apple universal links | `scripts/check-applinks-entitlements.sh`; needs the relay Worker to serve the association files (Tether branch `claude/relay-app-links`, deploy first) |
| #32 | Windows and Linux parity with the Apple app | CI screenshots (software GL), unit tests |
| #33 | Browser seat: era-accurate pads, haptics, 0 fps fix | seat tests; see the note below |
| #34 | Review notes: 4.7.4 index and per-version checklist | text review against docs/ASC-NOTES.md |
| #44 | Handhelds drawn as handhelds on the library wall (Apple and desktop) | `SystemUITests`, `handheld::tests`, screenshots in `docs/assets/ux/ios-library-wall-*.png` |
| #46 | tvOS Top Shelf extension | `TopShelfTests`; tvOS simulator build with the extension embedded wrote `snapshot.json` into the App Group container; the shelf row itself is not renderable in the simulator |
| #45 (this) | Version bump 1.1.0 (15), CHANGELOG 1.1.0, store copy and 8 translations, Play notes, site, this checklist | `rocket loc lint Parlor` clean; `rocket meta Parlor --dry-run --locale all` parses all 9 locales; site checked at 1280 px and 390 px in headless Chromium |

**Browser-seat 0 fps fix (#33) reaches users only with this build.** The fix is in the Apple host and the seat page; the 1.0.1 builds
still have the freeze on still screens. Before submitting, test a seat from a phone browser with the host launched with
`--seat-telemetry` (Debug builds; it makes the page report `frameMs` and `inputMs`, which read n = 0 before). On a still screen
(a paused game, a menu) the picture must keep updating and the counters must move.

## What is NOT verified (be honest in the store notes and to testers)

- Real-device performance on any phone, tablet or Apple TV (everything heavy was checked on simulators, the Tart guest or CI emulators).
- The Mac DMG on a real Mac: the first Developer ID signed, notarized, stapled run (the `macos-v1.0.1` draft is the only one so far);
  microphone prompt and the Nintendo 64 core under the hardened runtime in the DMG build are not confirmed.
- Top Shelf on real Apple TV hardware (the extension was built and run in the simulator only; see the Top Shelf section).
- Android: QR scan with Google's code scanner on a device, in-app match against another physical phone, foldable hardware.
- Windows and Linux on real GPUs (CI uses software GL), Windows SmartScreen behaviour with a signed MSIX.
- Flash with real-world movies beyond the bundled original test movie; Flash audio latency.

## Top Shelf prerequisites

The App Store listing is shared by iOS, macOS and tvOS, and `rocket meta` writes the same text to each version, so the new copy
mentions Top Shelf (Apple TV) and Flash "on iPhone, iPad and Mac". Run `rocket draft Parlor 1.1.0` first: today the only editable
version in ASC is Mac 1.0.0 (REJECTED), and `rocket meta` would write the 1.1.0 copy onto that record.

The Top Shelf extension (`ParlorTopShelf`, bundle id `com.blainemiller.parlor.TopShelf`) shares a snapshot with the tvOS app through an
App Group. None of this is registered yet; a signed device or App Store build cannot embed the extension until it is (unsigned simulator
builds work). In the developer portal (Certificates, Identifiers and Profiles):

1. Identifiers > App Groups: register **`group.com.blainemiller.parlor`**.
2. Identifiers > `com.blainemiller.parlor` (tvOS): enable **App Groups** and assign that group.
3. Identifiers: register a new explicit App ID **`com.blainemiller.parlor.TopShelf`** (tvOS) with **App Groups** and the same group.
4. Regenerate the tvOS App Store and Development provisioning profiles for both IDs (automatic signing does it once the IDs exist).
   The entitlements already name the group: `Support/Parlor-tvOS.entitlements`, `Support/Parlor-tvOS-prodck.entitlements`,
   `Support/Parlor-TopShelf.entitlements`. Details and privacy notes: `docs/TVOS-TOP-SHELF.md`.

Do this before `rocket build Parlor`, otherwise the tvOS archive fails at signing. After the tvOS build is in TestFlight, look at the
Top Shelf on a real Apple TV (focus the app icon in the top row): Continue playing and Favorites rows, select launches the game.

## Ordered commands

Work from the repo root of the main checkout after the release PR is merged and `git pull`. Nothing below was run by the preparer.

### 1. Apple (iOS, iPadOS, tvOS, macOS)

```
cd Apple/Parlor && xcodegen            # regenerate; do not commit "Parlor 2.xcodeproj" style duplicates
cd ../..
node ../_shared/rocket/rocket.mjs status Parlor                 # read-only: confirm what ASC shows
node ../_shared/rocket/rocket.mjs draft Parlor 1.1.0            # creates the 1.1.0 versions (iOS, macOS, tvOS)
node ../_shared/rocket/rocket.mjs loc lint Parlor               # expect clean
node ../_shared/rocket/rocket.mjs meta Parlor --locale all      # pushes what's new, description, review notes
node ../_shared/rocket/rocket.mjs build Parlor                  # archive + upload (one lane at a time on the Mac)
node ../_shared/rocket/rocket.mjs shots Parlor --upload         # only after the screenshots were previewed and approved
node ../_shared/rocket/rocket.mjs compliance Parlor
node ../_shared/rocket/rocket.mjs submit Parlor 1.1.0 --platform IOS
node ../_shared/rocket/rocket.mjs submit Parlor 1.1.0 --platform TV_OS
node ../_shared/rocket/rocket.mjs submit Parlor 1.1.0 --platform MAC_OS   # only once the Mac 1.0.0 state is resolved (below)
```

Run `rocket meta Parlor --dry-run` first to read the diff. The App Store copy is `appstore-metadata.md` (+ 8 files);
`rocket meta` writes the same description to the Apple TV listing, so the Flash line says "iPhone, iPad and Mac".

### 2. Mac direct download

```
git tag macos-v1.1.0 && git push origin macos-v1.1.0     # builds, signs, notarizes, staples, drafts the release
```
Read the draft (DMG + `SHA256SUMS`), install it on a Mac, then press Publish. After publishing, set `MAC_DMG_LIVE = True` in
`scripts/build-site.py`, run `python3 -I scripts/build-site.py` and commit (the Download page then links the DMG).

### 3. Windows and Linux

```
git tag desktop-v0.3.0-rc.1 && git push origin desktop-v0.3.0-rc.1    # prerelease draft first
git tag desktop-v0.3.0 && git push origin desktop-v0.3.0              # then the release draft (winget manifests only on stable tags)
```
Read the draft, press Publish. Signing needs the SignPath secrets (`docs/WINDOWS-DISTRIBUTION.md`); without them the assets are unsigned.

### 4. Android (Google Play, closed testing)

```
git tag android-v0.3.0-rc.1 && git push origin android-v0.3.0-rc.1    # builds the AAB and uploads to the "alpha" (closed) track
```
`PLAY_RELEASE_STATUS` stays `draft` until the first release was published by hand in the Console. Play copy is `play-metadata.md`
(English only, `rocket meta Parlor --store play` pushes it once the app record has a track). Update the Console release notes with the
"What's new" in that file.

### 5. Site

The site is generated and mirrored; no store step. After the Mac DMG is published flip `MAC_DMG_LIVE` (above). The portfolio mirror
(`blaineam.github.io`, `mirror-app-docs`) runs on pushes to `docs/**` when `PORTFOLIO_DISPATCH_TOKEN` is set, otherwise daily; the
mirrored copy at wemiller.com/apps/parlor/ answered 200 on 2026-12-10.

## Open owner decisions

1. **Mac 1.0.0 is REJECTED in ASC** (the 4.7.4 index request). The version is still editable with build 11. The review notes now carry the
   index. Choose: resubmit 1.0.0 as is with the updated notes, or skip it and submit the Mac in 1.1.0 (recommended: build 15 carries
   everything; remove or ignore the rejected 1.0.0 record).
2. **Screenshots**: the current store images predate the handheld wall and Top Shelf. New Apple TV and library images need to be
   captured in the Tart guest (QA only in the guest, never the host) and previewed before `shots --upload`. Hold submission until approved.
3. **macos-v1.0.1 draft release**: publish it, or delete it and let `macos-v1.1.0` be the first DMG. Recommended: delete it.
4. **Support and marketing URL**: https://wemiller.com/apps/parlor/ is live (200). `appstore-metadata.md` and the 8 translations now point
   there (previously GitHub), as the TODO in docs/ASC-NOTES.md asked. Revert in the 9 files if you prefer GitHub, and note the portfolio
   mirror must keep serving the site. Android: the Play listing's website field in `play-metadata.md` still says GitHub.
5. **Atari 2600 `.bin`**: no pending decision was found in CHANGELOG or docs. `Homebrew/atari2600/ripple.bin` is the committed original
   test game; the untracked `ripple.lst` (and `atari7800/prism.lst`) in the main checkout are assembler listings, not shipped: delete or
   ignore them. If you meant another Atari 2600 question, tell me which.
6. **Licence points already on file**: ProSystem Pokey.c (LGPL-2.0-only) and Mupen64Plus-Next GPL-2.0-only (docs/CORES-LICENSING.md).
7. **Android**: stay in closed testing for 0.3.0 (recommended; the 12-testers gate and production access are separate), and decide when to
   apply for production.
8. **Windows signing**: the download page says Windows builds may be unsigned; the 0.2.0 release says "signed MSIX". Confirm which is true
   and edit the Windows card in `scripts/build-site.py` accordingly.
