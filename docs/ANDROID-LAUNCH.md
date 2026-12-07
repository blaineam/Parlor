# Parlor on Google Play: launch plan (written 2026-12-02)

Owner goal: submit to Google Play the same day the Apple apps go to App Review. This file is the Play-side checklist, the gap analysis from the Phase 0 spike ([ANDROID.md](ANDROID.md)) to a credible v1, and the split into parallel sessions. Nothing here was uploaded to Play, nothing was sent for review, and no secret was read or printed.

## 0. Scope update (owner, 2026-12-02): BETA on both stores, same day

"Parlor will be a beta only but still I'd like it submitted to both." Target: a **beta live on Play and on TestFlight external (Beta App Review) the same day**; no public production release on either. This supersedes the production framing below (sections 1 and 7 keep the production path for later).

**Earliest honest date the Play beta is live: about 2026-12-04 to 12-09**, i.e. as soon as the app record exists, one signed AAB is on a testing track and Google has approved that first closed release (review "hours to a few days"; the first release on a new app is the slow one). It is gated by the owner creating the app (section 2), the upload key, the declarations below and a build that installs, not by the 14 days. Production, if ever wanted, is still about 2026-12-20 or later because of the 12-testers/14-days rule.

**How the owner starts the 12-testers/14-days clock the same day** (it is only needed for production, but the closed track is the beta track too, so it costs nothing extra):
1. Create a **Google Group** (or a plain email list in Console > Closed testing > Testers) with **at least 12, ideally 20, friends** each using a Google account tied to an Android phone. Friends are the right pool: Google wants real, engaged testers. Do not buy testers.
2. Release the first AAB to **Closed testing (alpha)**, add that list, copy the **opt-in link** and send it. Each friend must open the link, **accept**, and ideally install and open the app. Opt-in must stay continuous for 14 days after the 12th has joined.
3. Ask friends for feedback; the production-access form asks what you learned and changed. Ship updates to the same track by tag (`android-v0.x.y-rc.N`).

**Open testing:** allowed on a personal account, publicly joinable from the Play listing, and **reviewed like a production release** (full listing, all declarations). It does **not** count toward the 12 testers/14 days. Use it only if the owner wants anyone (not just invited friends) to be able to join the beta; start with closed.

**What Google requires before a testing track is publishable (verify in the Console, it shows the checklist on the dashboard):**

| Track | Review | Needs before release |
|---|---|---|
| Internal testing (up to 100 testers by email) | Light or none; fastest | app record, an AAB, privacy policy URL set; the full declarations are generally **not** blocking. Good for the very first smoke test today. |
| Closed testing | Yes, Google reviews the release | **all App content declarations** (privacy policy, App access, Ads, Content rating, Target audience, Data safety, government/financial/health/news and the rest), **store listing** (name, short and full description, icon, feature graphic, at least 2 phone screenshots), contact email, category, **Play App Signing** enrolment with the first AAB, targetSdk 36. |
| Open testing | Yes, as production | same as closed, listing is publicly visible |
| What can wait | translations beyond en-US, tablet screenshots, promo video, the 8 other locales, Store settings tags polish, Apple parity items | |

Answers for every declaration are in section 2. The listing says beta honestly: see `play-metadata.md` (short description and the first line of the full description now say "Beta"; the listing title stays "Neon Parlor").

### Beta feature bar (replaces the v1 bar in sections 5 and 7)

Must run in the beta: **import (SAF multi-file and folder) + shelf, hash-based detection, wave-1 launch systems for which a core builds and passes the 16 KB and load checks (target: NES, SNES, Genesis, GB/GBC/GBA, Atari 2600/7800, SMS/GG, PCE, Lynx via the cheap software cores; PSX via pcsx_rearmed dynarec if it passes), touch + gamepad (8 pads), built-in skins, save states and auto-save/auto-resume, SRAM, the bundled homebrew and Parlor Arcade starter pack, netplay through the relay with invite links** (it is the headline of the listing; if it slips, say so in the copy), TalkBack labels on the core controls.
Deferred (beta says "coming later"): **capture/streaming, skin maker UI and skin import, RetroAchievements (login/overlay polish; keep the Rust code), cheats UI, mirror sync UI (export/import bundle is enough), N64 / PSP / NDS (HW-render path), CRT/LCD shader presets (sharp-bilinear + integer + scanlines stay), Oboe, non-English locales.** Remove the matching bullets from `play-metadata.md` before the first review: Play may reject a listing that describes features the build lacks.
Beta labelling: versionName `0.x.y`, tags `android-v0.x.y-rc.N`, in-app "Beta" badge on the About screen.

**Revised milestones:** M0 (2026-12-03/04): app created, internal smoke build, upload key, declarations filled. M0b (2026-12-04/05): first AAB to closed testing, testers invited, listing submitted; **beta live when Google approves (est. 12-04 to 12-09)**. M1 (about 12-10): all software cores, controllers, saves. M2 (about 12-16): netplay, redesigned UI; apply for production only if the owner later wants it.

### Status of session A (shell, library, release), 2026-12-03

Done and verified on this branch: `assembleDebug`, `bundleRelease`, `assembleRelease` and `testDebugUnitTest` pass; a throwaway-key signed build verified with apksigner/jarsigner (versionCode/Name flow through; targetSdk 36, arm64-v8a only, no declared permissions); `scripts/check-android-16k.sh` passes on the 8 cores present (mgba, fceumm, stella, prosystem, gearsystem, clownmdemu, handy, pce_fast), on the CMake output, and now on APK/AAB files. On an arm64 API 35 emulator: shelf with the 33-game starter pack, system chips, Continue row, game launch (2600, 0 underruns), zip import of a renamed GBA ROM (added; an identical ROM was reported as already in the library), About with Beta badge, tablet-size layout. Screenshots in `docs/assets/android/` (real captures; the picker screens are not kept because the emulator holds unrelated files). Not done: the workflow was linted as YAML only and never ran (no GitHub repo yet); folder (tree) import and cue/m3u/CHD paths are implemented but not exercised on a device; bsnes (SNES), pcsx_rearmed and the Parlor Arcade cores are not packaged, so those cards say "Core not in this beta"; Data safety sheet is `PLAY-DATA-SAFETY.md`. The prebuilt `libparlor_host.a` came from the earlier spike worktree, not a fresh cargo build.

## 1. Verdict first

| Question | Answer |
|---|---|
| Developer account type | **Personal** ("Apps By Blaine", seen in the Play Console home page). |
| Does a new app need a closed test before production? | **Yes.** Google's rule for personal accounts created after 13 Nov 2023: a closed test with **at least 12 testers, all opted in continuously for 14 days**, then you *apply* for production access and Google reviews the application ([Google's page](https://support.google.com/googleplay/android-developer/answer/14151465)). Open testing does not count. Evidence this account is subject to it: Blip (this account's newest shipped app) is still listed as **Closed testing** on the Console home page; Haven's own docs (`Haven/docs/STORE-AUTOPUBLISH.md`) say the same. I could not read the account-creation date, so I assume the rule applies. |
| Earliest honest production date | The 14 days start when the **12th tester has opted in to a closed-test release of this app**, which needs: the app record, a signed AAB on the closed (alpha) track, the store listing and App content declarations minimal-complete, and Google's review of that first closed release (hours to ~3 days). Best case: record + first AAB + testers opted in on **2026-12-03/04** gives eligibility to apply on **2026-12-17/18**, Google's decision "typically within 7 days" (third-party reports; the page does not promise a number) then production review of the app itself: **realistic first production availability 2026-12-20 to 2026-12-28**. A rejected application restarts the clock (third-party reports). |
| So can Play go the same day as the Apple submission? | Only if the Apple submission waits until about **2026-12-18**. Android *production* cannot happen today or this week. What *can* be same-day: Android's **closed-test** release (and the production-access application itself). Owner choice: submit Apple when ready and let Android follow ~2 weeks later (recommended), or hold Apple. |
| What must start TODAY | (1) Create the app (owner, 2 clicks, see section 2). (2) Upload a first signed AAB to **closed testing (alpha)** with a complete-enough listing. (3) Recruit **at least 12 (aim for 20) real testers**, each opting in with a Google account (a Google Group is the usual list), and keep every one of them opted in for 14 days. Without these the clock cannot start. Everything else in this file can overlap with the 14 days. |

The 14 days are the long pole, not the code. The closed-test build only has to install, run and not be broken; testers keep receiving updates, so the real v1 can land during the 14 days. Google also checks that testers are *engaged* (the production-access form asks what feedback you got and how you changed the app), so the tester build should actually be usable.

## 2. Play Console record: what was done and what is left

Tooling facts: the Play Developer API cannot create apps, so the Console web UI was used (built-in browser, signed in as the owner). The Console renders very slowly while the browser pane is hidden. I could **not** call the Developer API: I did not have an authorised path to the service-account JSON (rocket's `~/.rocket/config.json` has no `play` entries and `PLAY_SERVICE_ACCOUNT_JSON` is not set; the only JSON key files found sit in `~/Keys` and I was not allowed to open them), so account facts above come from the Console UI and Haven's docs.

Existing apps on the account (for conventions): Haven (production, `com.blaineam.haven`), Scripture Alone Bible (production), Blip System Monitor (closed testing), SnapEye Studio (draft).

**Create-app form, state when I stopped** (`Play Console > Create app`):

| Field | Value | State |
|---|---|---|
| App name | Neon Parlor (11/30) | typed; no name error shown |
| Package name | `com.blainemiller.parlor` | typed; Console said **"Package name available"** |
| Default language | English (United States) en-US | default |
| App or game | Game | selected (matches the ASC category Games; can be changed in Store settings) |
| Free or paid | Free | selected (a free app can never become paid) |
| Developer Program Policies attestation | | **NOT ticked.** My click was blocked by the permission system: it is a legal attestation on the owner's behalf. |
| US export laws attestation | | click was sent (may or may not have registered) |
| **Create app** | | **NOT clicked. The app record does not exist yet.** |

Owner, 2 minutes: open `https://play.google.com/console/u/0/developers/7916600850212860000/create-new-app` (the form may have been reset), fill the table above, tick both attestations (encryption is HTTPS only, exempt, see `docs/ASC-NOTES.md`), click Create app. The remaining declarations below were therefore **not** touched. Answers to give (all consistent with the Apple answers):

| Console section | Answer | Why |
|---|---|---|
| Privacy policy | https://wemiller.com/privacy/ | same as ASC |
| App access | "All functionality available without special access" is true, but Haven's reviewers once misread this: use "restricted" + an instruction entry as in `Haven/docs/play-app-access.md`: "No accounts, no sign-in. Tap Play on any bundled game on the shelf." | avoids a login-wall rejection |
| Ads | No ads | none in code |
| Content rating (IARC) | Category: Game (or "all other app types" if Play offers it). Violence: cartoon/fantasy violence **yes** (bundled fighting game and user-supplied games), realistic violence mild; sexual, language, drugs, gambling, horror: no; **users can interact: yes** (invite-link netplay, controller input only, no chat); users can share info/location: no; digital purchases: no; unrestricted web: no. Expect Teen / PEGI 12 / ESRB T, matching the Apple 12+. | rate what a player can reach, like ASC |
| Target audience | **13+ (13-15, 16-17, 18+), not under 13.** | keeps the app out of the Families policy, which an emulator cannot meet; an unrestricted game runner is not a children's app |
| Data safety | Collects: **User IDs** (RetroAchievements username) and **App activity / in-app gameplay content** (unlocks, leaderboard), both **shared with a third party** (retroachievements.org) only if the user logs in, purpose **App functionality**, optional, not for ads or analytics; **encrypted in transit: yes** (HTTPS/WSS only); deletion: via the RA account. Everything else **not collected**: no analytics, ads, crash reporting, location, contacts, device IDs. Relay (display name, game id, inputs) is real-time pass-through, nothing stored or logged. IP addresses seen by third-party hosts: not declared (same as ASC; tick "Other" if the owner wants the cautious form). **Re-read the final Android code before ticking**: Android adds `INTERNET` only. | mirrors `docs/ASC-NOTES.md` |
| News, government, health, financial features, COVID, social/dating, gambling, AI-generated content, advertising ID | none / no. Advertising ID: **no**, and do not use the AD_ID permission (the manifest has none) | |
| Trader status (DSA) | **Not a trader**: free app, no IAP, per the owner's EU policy (`Haven/docs/DECISIONS.md` D20). | |
| Address privacy | A personal account must still give Google an address privately. For a non-trader the address is **not shown on the store page**; only a contact email is shown. I could not open Store settings to confirm Google's current display rule: **check Console > Store settings > Contact details and Manage account > Trader status before submitting**; show the email and the website only, leave phone and address-like fields empty where optional. | owner: no public home address |
| Category / tags | Game > Arcade; tags from Play's fixed list: Emulator, Retro, Multiplayer, Controller support. Fallback: Tools. | |
| Store listing | [`play-metadata.md`](../play-metadata.md) (en-US, derived from the ASC copy, limits checked: title 11/30, short 36/80, full 2002/4000, what's new 193/500) | |
| Government-ID / developer verification | the owner is already verified as a Play developer (account in use); Android developer verification for sideloaded APKs is a separate decision (ANDROID.md A2) | |

**Policy review (what keeps an emulator on Play).** I could not read Google's current policy pages in full (search only); the rules below are the standing ones, confirm against the live text. Google Play does allow emulators. It does not allow: apps that infringe or encourage infringement of IP (ROM/BIOS downloads, links to them, "find ROMs" screens); using trademarks in the title, icon or screenshots; loading executable code from outside the APK/AAB (our cores ship inside, ANDROID.md section 3, and are loaded from `nativeLibraryDir`); and misleading metadata. Practical rules for us: keep the copy generic (console names only in the description's "Supported systems" list with the trademark line, never in the title, icon or graphics; no game trademarks, no commercial box art, no "play your favourite X games"), say "games you own", keep the `ANTI_PIRACY.md` contact and takedown address linked from the privacy page, never mention BIOS locations in screenshots, show only the bundled homebrew and Parlor Arcade games in all graphics, and put the same statement as the Apple review notes in Play's "App access" instruction and the release notes. Games > Arcade is where the established emulators live; expect a manual review, so keep the first release boring.

## 3. Publishing pipeline (what exists after this session)

Owner conventions found (Haven, Blip): `.github/workflows/android.yml`, secrets `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`, `PLAY_SERVICE_ACCOUNT_JSON`; upload with `r0adkll/upload-google-play@v1`; Play App Signing with an *upload* key; local keys under `~/.android-keys/<app>/<app>-release.jks` (+ `password.txt`, mode 600); track words in Haven: `internal`, **`alpha` = closed testing**, `beta` = open testing, `production`; an `-rc.N` tag goes to internal (+alpha) and never to production; a plain tag goes to production; `versionCode = github.run_number`; the very first AAB of a new app is uploaded **by hand** in the Console (Play App Signing enrolment) and until a release has been published the API only accepts `status: draft`. A new service account needs *Release* permission on the new app (Console > Users and permissions > the existing CI service-account email > add app Neon Parlor).

Added in this branch (unverified, see "not run"):

* `.github/workflows/android.yml`: builds host + cores + `bundleRelease` + APK + `lintRelease`, runs `scripts/check-android-16k.sh`, keeps AAB/APK/`mapping.txt` as artifacts, uploads to Play. Tags are **`android-v*`** (so they never fire the Apple `v*` workflows). `-rc.N` -> internal; plain tag -> production *only if* repo variable `PLAY_ALLOW_PRODUCTION=true` (else downgraded to internal); manual dispatch picks track/status/rollout (default internal, draft). No secrets = a debug APK artifact only. Clean tags also attach the APK to the GitHub Release (primary free channel).
* `Android/Parlor/app/build.gradle.kts`: `targetSdk`/`compileSdk` **36** (Google: new apps and updates must target API 36 from 31 Aug 2026, [source](https://developer.android.com/google/play/requirements/target-sdk)); `versionCode`/`versionName` from `-PparlorVersionCode/-PparlorVersionName` (CI: run number and tag); release signing from `PARLOR_KEYSTORE_FILE/PASSWORD`, `PARLOR_KEY_ALIAS/PASSWORD` env; R8 + resource shrinking on, JNI keep rules in `proguard-rules.pro`; ABI split on the bundle; dependency-info blob removed. `android.suppressUnsupportedCompileSdk=36` because AGP 8.7.3 predates API 36 (bump AGP to 8.9+ in the Build session).
* `scripts/build-core-android.sh` now passes `-DANDROID_SUPPORT_FLEXIBLE_PAGE_SIZES=ON` (NDK r27 does not 16 KB-align by default; r28 does); `scripts/check-android-16k.sh` fails the build if any `.so` has a LOAD segment aligned below 0x4000. The JNI lib already links with `max-page-size=16384`. The Rust static lib is linked into it, so it inherits that. **Every new core `.so` must pass this check before it ships**; Play rejects non-aligned uploads for targetSdk 35+.
* Keystore: create a **dedicated Parlor upload key** (ANDROID.md A3: never reuse Scripture Alone's): `keytool -genkeypair -v -keystore ~/.android-keys/parlor/parlor-upload.jks -alias parlor -keyalg RSA -keysize 4096 -validity 9125` with a generated password stored in `~/.android-keys/parlor/password.txt` (mode 600), then base64 into the four GitHub secrets. I did not create it (it needs the owner's password and secret placement).
* Size budget: current debug APK about 10 MB with one core. Wave-1 cores add roughly 25-30 MB per ABI (ANDROID.md); Play's AAB size limits (verify current numbers in Console) are far above this, so budget is not a blocker; target under 80 MB download. arm64-v8a only. `x86_64` only in CI emulator runs, never uploaded (Play will then not offer the app to x86 Chromebooks; accept).
* Not run: **`./gradlew bundleRelease` was not run.** Machine load average was above 600 (limit 60, other sessions' builds), the tree has no host/core artefacts yet (`jniLibs` empty), and the rule was one heavy lane at a time. Run `Android/build-apk.sh` then, with the upload key env vars set, `cd Android/Parlor && ./gradlew bundleRelease -PparlorVersionCode=1`. Expect to fix small things (AGP bump, API 36 lint, R8 keep rules) on the first run.

## 4. Store assets: capture plan (nothing fabricated)

| Asset | Spec | Source |
|---|---|---|
| App icon | 512x512 PNG, 32-bit, <=1 MB | export from `docs/assets/icon/Parlor.icon` (the Gather mark, no yellow); Play applies its own mask |
| Feature graphic | 1024x500 PNG/JPG, no alpha, text kept in the centre 60% | original neon artwork from `docs/BRAND.md`, bundled games only; make after `parlor-design` lands |
| Phone screenshots | 2-8, 16:9 or 9:16, 320-3840 px, 9:16 recommended | capture from an arm64 emulator or a real phone with `adb exec-out screencap`, after the redesign merges |
| 7-inch and 10-inch tablet | 1-8 each (needed for tablet featuring) | emulator tablet profiles |
| Order | shelf with starter pack; a bundled game with touch controls; invite link/QR lobby; skins; save states; controllers (pads) | same as the ASC plan; only bundled homebrew and Parlor Arcade on screen; no console names, no other platforms in frames |

Locales: en-US now; de-DE, fr-FR, es-ES, it-IT, ja-JP, ko-KR, pt-BR, zh-CN translated from `play-metadata.md` once the Android feature list is frozen (the 8 ASC translations name Apple platforms and Files/iCloud, so they cannot be copied verbatim).

## 5. Gap analysis: spike -> credible v1

Status of the spike (see ANDROID.md): one core (mGBA), GLES3 sharp-bilinear, AudioTrack, Slate skin touch overlay, gamepad code unexercised, SAF open of a single ROM, SRAM + auto-state, no INTERNET. Estimates are focused engineer-days (agent-sessions in parallel compress these).

| # | Area | Apple app on main | Android now | Gap | Days | Cut if late? |
|---|---|---|---|---|---|---|
| 1 | Library + import | shelf, folders, covers, edit metadata | open one file | SAF multi-import and tree scan with persisted grants, Room/JSON store, grid UI, generated covers, copy-in | 6 | no |
| 2 | System detection | hash/RDB identification | none | call shared Rust detection through JNI; extension + header fallback | 2 | no |
| 3 | Cores as `.so` | NES, SNES, N64, PSX, PSP, Genesis, 7800, GB/GBC/GBA, NDS, 2600, SMS/GG, Lynx, PCE, plus SG-1000, Atari 5200 and 8-bit, CHIP-8 and Uzebox, whose cores (gearsystem, atari800, jaxe, uzem) build with `build-core-android.sh` but have not been run on a device (`parlor-systems` `data/systems.json`, 27 systems, 20-odd cores; the second round (SuperGrafx, Neo Geo Pocket, WonderSwan, Virtual Boy, Pokemon Mini, Jaguar) has only its pins recorded in `scripts/android-core-pins.txt`, the cores were not built for Android) | **GB/GBA (mGBA) only** | per core: NDK recipe, `playform=android`, bionic fixes, 16 KB check, load test with a bundled homebrew. Cheap software cores first: fceumm (NES), stella (2600), prosystem (7800), gearsystem (SMS/GG), clownmdemu (Genesis), handy, pce_fast; then bsnes (balanced profile) and pcsx_rearmed (dynarec). **HW-render cores need an EGL/GLES hand-off: mupen64plus-next (N64), PPSSPP, melonDS-GL.** | 1-2 per software core; 10 for the HW path | N64, PSP, NDS HW out of v1 |
| 4 | Renderer / shaders | Metal passes (CRT, scanlines, LCD, upscaling) | sharp-bilinear only | GLSL ES 3.0 port of the pass chain, same preset JSON, safe-renderer switch | 6 | CRT/LCD presets, keep integer + sharp-bilinear + scanlines |
| 5 | Audio | resampler, dynamic rate | AudioTrack, 0 underruns on emulator | Oboe/AAudio, latency measured on a real phone, Bluetooth offset | 4 | keep AudioTrack for v1 |
| 6 | Input | skins, 8 pads, hotkeys | touch + pads coded, unexercised | physical-pad testing (Xbox/PS/8BitDo), per-port assignment UI, remembered mapping, rumble, hotkeys, TV d-pad focus | 5 | no (controllers are the product) |
| 7 | Skins | `.parlorskin` | v1 subset parser/renderer | full SKINS.md: asset layers (PDF unsupported on Android, PNG/SVG only), sticks, hitExtend, dual-screen, haptics, import by SAF | 5 | skin import; ship built-in skins only |
| 8 | Saves, states, resume | slots, thumbnails, auto-resume | SRAM + auto-state | slots UI + thumbnails, state header with core version, rewind optional | 3 | rewind |
| 9 | Cheats | libretro cheat DB, UI | none | UI + HTTP fetch, shared Rust `cheats.rs` | 3 | yes (listing copy then drops the bullet) |
| 10 | RetroAchievements | rcheevos, Keychain | rcheevos in host, no UI | OkHttp `ra_http`, Keystore token, login + overlay UI | 5 | yes |
| 11 | Netplay | Tether relay, invite links, QR | none | Kotlin `RelayClient` (OkHttp WS), lobby UI, App Links `assetlinks.json` on the relay Worker, `INTERNET` permission, cross-platform allow-list gating | 8 | no: headline feature of the listing. Cut = rewrite the listing |
| 12 | Sync | CloudKit | none | v1: export/import bundle through SAF (ANDROID.md section 12). **Mirror** (`docs/MIRROR.md` on `parlor-mirror`, Rust crate exists, Android backend and UI do not) as v1.1 | bundle 4, mirror 6 | mirror |
| 13 | Capture / streaming | `parlor-capture` branch | none | MediaProjection + MediaCodec | 6 | yes, post-v1 |
| 14 | Design system | `parlor-design` neon UI | stock-ish Compose | port tokens, components, empty states from BRAND.md/DESIGN.md; wait for the redesign to freeze | 8 | polish |
| 15 | Accessibility | VoiceOver audit | none | TalkBack labels per control, font scale, reduce motion | 3 | no |
| 16 | Localization | 9 languages | English | string resources from the shared catalog for 9 languages | 3 | ship English first, add locales in 1.0.1 |
| 17 | Performance | | emulator only | real mid-range phone pass: thermals, frame pacing at 90/120 Hz, big-core hints | 4 | no |
| 18 | Release hygiene | | | privacy/Data safety review against the final manifest, lint, instrumented smoke test on arm64 emulator, crash-free closed-test run | 3 | no |

Total about 95-110 engineer-days of work; fully parallelised across six lanes about 20 calendar days of wall-clock with real-device testing in the critical path. That is **longer than the 14-day closed-test window**, which is why the plan below ships a smaller v1.

## 6. Proposed split: six parallel sessions with disjoint ownership

Rule for all: one heavy lane at a time per machine (Gradle, cargo, NDK builds queue behind each other); each session commits only to its own paths; shared files (`build.gradle.kts`, `AndroidManifest.xml`, `MainActivity.kt`) are touched only by session A, others hand over a patch note.

| Session | Owns (paths) | Deliverable |
|---|---|---|
| **A. Shell, library, release** | `Android/Parlor/app/build.gradle.kts`, manifest, `MainActivity.kt`, library/import Kotlin, `.github/`, `play-metadata*.md`, store assets | #1, #2, #15, #16, #18, AGP bump, first AAB to closed testing, listing, Data safety/IARC declarations |
| **B. Cores** | `scripts/build-core-android.sh`, `scripts/core-recipes*`, `Android/Parlor/app/src/main/jniLibs/`, `docs/CORE-QA*.md` | #3 software cores in order: fceumm, stella, prosystem, gearsystem, clownmdemu, handy, pce_fast, bsnes, pcsx_rearmed; 16 KB gate; per-core smoke test |
| **C. Video + audio** | `GameRenderer.kt`, new `shaders/`, Oboe wrapper under `cpp/audio*` | #4, #5, #17; HW-render hand-off design for N64/PSP/NDS (later) |
| **D. Input + skins** | `Controllers.kt`, `Skin.kt`, overlay Compose files, `assets/skins/` | #6, #7, real-pad tests, TV focus |
| **E. Online** | new `net/` Kotlin package (`RelayClient`, RA client, cheat fetch), `parlor_jni.c` additions for `pn_*`/`ra_*`, relay `assetlinks.json` | #11, #10, #9 (+ the `INTERNET` permission patch note for A) |
| **F. State, sync, design** | `SaveStore`/state Kotlin, sync bundle, mirror adapter, design-system Compose theme | #8, #12 (bundle first), #14 |

Dependencies: B and C have no UI dependency and can start now; A must land the app record and first AAB **first** (it starts the 14-day clock); E needs the Tether relay unchanged; F's design port waits for `parlor-design` to freeze.

## 7. Milestones, realistic and cut list

* **M0, today/tomorrow (starts the clock):** owner creates the app; session A uploads a closed-test AAB (spike hardened: INTERNET absent, release signing, 16 KB check passing, 3-4 cheap cores, shelf import); 12-20 testers opted in. Listing minimal-complete (en-US, icon, feature graphic, 2 phone shots of the real build, declarations).
* **M1, ~2026-12-10:** library + 8 cores (all software ones), controllers, skins, saves; closed-test updates ship from CI by tag.
* **M2, ~2026-12-16:** netplay through the relay, RetroAchievements, cheats, export/import bundle, English + redesigned UI; apply for production access on 12-17/18 with real tester feedback.
* **M3, production:** staged rollout 20% -> 100% from the `android-vX.Y.Z` tag with `PLAY_ALLOW_PRODUCTION=true`.
* **Cut order if M2 slips (v1.0 stays honest, listing bullets removed from `play-metadata.md`):** capture/streaming; mirror sync; N64, PSP, NDS and every HW-render core; CRT/LCD presets; RetroAchievements; cheats; skin import; non-English locales; Oboe. **Do not cut:** library import, controllers, save/resume, TalkBack basics, netplay (the listing leads with it, so cutting it means rewriting the copy and the Apple/Android parity story).

## 8. Owner checklist (exact, in order)

1. Create the app in the Console (section 2 values), tick both attestations, **Create app**.
2. Create `~/.android-keys/parlor/parlor-upload.jks` (dedicated key), set the five secrets on the GitHub repo, grant the CI service account *Release* on Neon Parlor.
3. Decide testers: a Google Group of 20 people (the Blip closed-test list is not carried over automatically). Each must opt in via the closed-test link and stay opted in 14 days.
4. Upload the first AAB by hand to **Closed testing** once the build session produces it (Play App Signing enrolment); CI takes over after.
5. Fill the Console declarations with the answers in section 2 (they apply to the app as shipped; re-check Data safety against the final manifest). Confirm Trader = not a trader and that the store page shows email only.
6. Day 14: apply for production access in the Console; then promote with `android-v1.0.0` and `PLAY_ALLOW_PRODUCTION=true`, staged rollout.
7. Decide whether Apple waits for the Android date (section 1).

## 9. Risks specific to Play

* An emulator listing can be rejected on IP grounds even when compliant; keep graphics and copy clean (section 2) and keep the ANTI_PIRACY contact working. Have the F-Droid and GitHub Releases channels (ANDROID.md section 14) as the fallback; they do not need the closed test.
* Production-access applications are reviewed by humans and can be rejected for low tester engagement; a rejection restarts the 14 days.
* `targetSdk 36` and 16 KB alignment are hard upload gates; the CI check exists for exactly this.
* The first closed-test release is itself reviewed; submit it early in the day.
