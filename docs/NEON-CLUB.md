# Neon Club

Neon Club is Parlor's **optional** paid membership. The free app is a complete player; the club adds the features in the table below. The same
split holds on every platform that has the club, and nothing that is paid on Apple is free anywhere else.

| | Free | Neon Club |
|---|---|---|
| Playing, every system and core, controls and remapping, online play and remote seats, achievements, sync | all of it | |
| Save slots per game | 3, plus the automatic resume state | 12 |
| Rewind | Off or Short, go back 10 or 30 seconds | Long, and a 60 second jump |
| Cheats | | enter, manage and apply codes |
| Capture | | screenshots, GIF, recording, streaming, sharing |
| Picture | the whole picture as large as fits, sharp pixels | scaling, filter and crop choices |
| Looks | the built-in look | skin maker, imported skins, colour packs, CRT and LCD looks, themes |

The canonical list is `Apple/Parlor/Sources/Store/Core/ClubPolicy.swift`. `crates/parlor-desktop/src/club_policy.rs` and
`Android/Parlor/app/src/main/kotlin/com/blainemiller/parlor/club/ClubPolicy.kt` hold the same limits, and a test on each side reads the Swift file.

**Existing saves are never locked.** A slot past the third that already holds a save (an older version, or a membership that ended) can always be
loaded and saved over. A saved choice that needs the club (long rewind, 60 seconds, a CRT look, a cheat list) is kept and not used until there is
a membership.

### Editions

| Edition | What it has |
|---|---|
| Apple | free limits; locked features open the club page (StoreKit) |
| Windows, Linux | free limits **in every build**. While `licence::RELEASE_OPEN` is false the club's features are simply not there; when it is true they are shown with a lock that opens the club sheet, and a licence opens them |
| Android, direct (`-Psideload`; GitHub Releases, the owner's F-Droid repository) | the same, behind `ClubRuntime.OPEN` |
| Android, Google Play | the free limits only. No cheats, no long rewind, no 60 second jump, three slots, and nothing in the app or its listing says that anything else exists |

So the two switches never decide whether something is given away, only whether it can be bought. A direct or desktop release with its switch off is a
free, limited app that cannot be upgraded: turn the switch on in the release that is meant to sell the club.

> Status: the Apple app has the club. Windows, Linux and direct Android are built and tested with the switches off (see "What must exist before the
> switches go on"). The "cloud library" and `club.` cosmetics further down are the first design of December 12 and are not part of any shipped build.

## Owner rules (these bind every change to this feature)

1. **Nothing that is paid on Apple may be free on another platform, and nothing that is free on Apple may be paid elsewhere.** The free limits are Apple's. (This replaces the rule of December 12 that nothing already free would move into the club: cheats, long rewind, the 60 second jump, screenshots, CRT and LCD looks and more slots are club features everywhere now.)
2. **The free app is complete on every platform, tvOS included.** The Apple TV app is a dedicated standalone app. It works fully, forever, without Neon Club: library, saves, save states, **and game and disc files arriving from iPhone or Mac through the owner's own iCloud** ([SYNC.md](SYNC.md)) are free. The club never gates the file sync.
3. **Absolute: we never host, store, serve, mirror or index anyone's games.** Nothing about a game or ROM file (its bytes, name, hash, size, cover or save) ever sits on a server of ours or in any shared catalog, and no club feature needs a backend of ours for game content. The "cloud library" is only (a) the user's own private iCloud (their account, their quota) and (b) on-device features. The cross-platform "mirror" is a folder the *user* picks in their own storage; Parlor writes to it, we never receive it. There is no "Parlor cloud", no Parlor account, no catalog, no database of games, no content-matching service. The only network services Parlor touches for games are the ones that already exist and are user-initiated (libretro-thumbnails and ScreenScraper lookups for artwork, which carry a title or checksum for a picture and never a file), and the club adds none.
4. **Copy rule.** Every paywall carries the support note (below) word for word, with no pressure (no countdowns, no "only today", no guilt). No text promises that what was free stays free. Restore (Apple) or the licence key box (Windows, Linux, direct Android) is always on the screen. The Google Play edition never mentions a paid version, paid features or limits, in the app or on Play.
5. Family Sharing is **off** (the three ASC products were created with `familySharable: false`; turning it on later is irreversible per product, so it stays off).
6. Original art only. No console logos or trade dress. No yellow, gold or amber as accents (the existing colour test already enforces this for skins; step 3 extends it to every club asset).

## What is free, what is club

See the table at the top. The next two parts are the first design (December 12); `FreeCapability` in `Sources/Club/Core/ClubModel.swift` still guards that the sync core never asks about the club.

### First design: cosmetics and cloud library (not shipped)

**Cosmetic extras** (step 3). Everything new, original, id-prefixed `club.` (the gate is "id starts with `club.`", so a free item can never be gated by accident and a club item can never be forgotten):

- new skin families (a new look per system family), new wall themes for the library wall, new cabinet and handheld colourways, neon accent colours for the interface, alternate app icons (iOS/iPadOS; macOS icon is a Dock-tile style where supported).
- If membership lapses, club cosmetics are **not removed from the device or the user's choices**; they simply stop being *applied* and the item falls back to the free default (a skin falls back to the system's Classic skin). Renewing re-applies the saved choice. Nothing the user made themselves (imported or self-made skins) is ever gated.

**Cloud library** (step 4). See the next section: convenience on top of the free sync, never the sync itself.

### What the cloud library is (and is not)

The free sync already moves library rows, saves, states and **game and disc files** between the user's own devices, and Apple TV gets its games that way. That does not change and does not need the club. The club's cloud library is the *management layer* over that same storage, built only from things that do not exist yet:

| Club feature | What it does | Why it is genuinely new |
|---|---|---|
| **Free up space (offload)** | Remove the local copy of a game file whose full copy is verified in the user's iCloud (manifest present, SHA-256 matches, all parts present), keeping the tile, cover, saves and states. The tile shows "In iCloud"; opening it downloads it again through the existing free `ensureROM`. | Today a synced file lives on every device forever; there is no way to reclaim space. |
| **Automatic offload rules** | Optional, per device: offload games not played for N days when free space is below a threshold; never offload a game that is in Continue playing, in an open session, or whose upload status is not ready. Off by default. | New policy engine; pure logic, unit-tested. |
| **Keep on this device (pin) and download controls** | Per game and per device: "Keep on this device" (never auto-offloaded), "Download all on this device now" (prefetch over Wi-Fi), cellular/Low Data Mode choice per device. | The free path downloads only on demand. |
| **Cloud library browser** | One screen listing every game in the library with where it lives (this device, iCloud only, on another device, upload in progress or failed) and its size, with bulk actions (offload selected, download selected, free-space summary per device). | New view over existing status data (`RomSync` entry metadata, ledger). |
| **Available elsewhere from other platforms** | Library rows that arrive through the **mirror** from Android, Windows, Linux or another folder user are shown as "Available elsewhere" tiles (today the mirror only counts them). Tapping one explains which device has it; the file is imported locally by the user as always. | Today remote mirror rows are counted, not shown ([PARITY-DESKTOP.md](PARITY-DESKTOP.md)). |
| **Shared collections** | Named collections ("Road trip", "Co-op night") of games, synced as a small record in the user's own CloudKit database and mirror (titles and ids only). | No collections exist today. |
| **Cloud cover art** | Chosen and generated covers and last-frame thumbnails kept in the user's own iCloud as assets for every device, so a game offloaded or not yet downloaded still shows its picture and cover choices are not lost with a device. | Fetched covers only sync as a file name today; this stores the picture in the user's private DB. |

Rules for the cloud library:

- It reads and writes **only** the user's own CloudKit private database (Apple; their account, their quota) or the folder the user chose for the mirror (cross-platform). Both are the user's storage; the club adds no server, no account, no proxy, no index, no shared catalog, and needs no backend of ours for game content. Offload, pins, rules, the browser and "Available elsewhere" are on-device logic over the user's own records. Collections hold only ids and titles the user already has, inside their own private database.
- **Never destructive on lapse.** If membership ends, offloaded games stay in iCloud and stay downloadable through the free on-demand path; pins and collections are kept (and shown read-only until renewal); automatic offload stops; nothing is deleted anywhere.
- **Never required.** A non-member sees none of this UI beyond a quiet mention on the Neon Club screen; every game opens as before.
- Capacity is the user's iCloud quota, not ours. The club does not sell storage. The existing "iCloud storage is full" handling stays.
- Offload is never silent: it asks once per batch, names the number of games and bytes, and refuses unless the cloud copy is verified.

## Entitlement model

One abstraction for every platform (`Sources/Club/Core/`, pure Swift, compiled by `swift test` and by the app):

- `ClubFeature` (`cosmeticExtras`, `cloudLibrary`): what a membership unlocks.
- `FreeCapability`: what must never be gated (see above).
- `ClubPlan` (`monthly`, `yearly`, `lifetime`) with the product ids `com.blainemiller.parlor.club.monthly|yearly|lifetime` (Apple). The licensing Worker's `neon-club` catalog entry maps the same three plans to Stripe prices and carries these ids as `appleProductIds`.
- `ClubTransaction`: a platform-neutral, already-verified purchase record (product id, dates, revocation).
- `ClubResolver.resolve(transactions, now)`: turns records into a `ClubState` (`none` or `member(plan, expires)`). Lifetime beats any subscription and never expires; the member with the latest expiry wins among subscriptions; revoked and expired records are ignored.
- `ClubEntitlement { state, source, verifiedAt }`: what the UI and gates read. `source` is `appStore`, `playBilling`, `license` or `none`.
- `ClubCache`: the last verified entitlement is stored on the device so the app works offline; a subscription honours its own expiry date only (no invented grace period; the store reports billing retry itself), a lifetime unlock is honoured offline indefinitely.
- `ClubGate.allows(feature, entitlement)`; `ClubGate.allows(capability, entitlement)` is always `true`.
- `EntitlementProvider`: the platform seam. Apple implements it with StoreKit 2 (`ClubStore`); Android (sideload build) with the licence module and Windows and Linux with `licence.rs` (both below).

Unverified StoreKit transactions are ignored. No receipts or account identifiers leave the device; there is no Parlor account and no entitlement server.

### Cross-device on Apple

StoreKit entitlements follow the Apple Account on every device, so iPhone, iPad, Mac and Apple TV are all members after one purchase and one Restore. tvOS shows the same club screen (compact, one screen of focusable rows); it works with the Siri Remote, never appears as a banner or prompt, and the app has no "upgrade" nags anywhere.

### Platform plan

| Platform | Billing | Step |
|---|---|---|
| iOS, iPadOS, macOS (App Store), tvOS | StoreKit 2: one subscription group (monthly, yearly) plus a non-consumable lifetime | 2 |
| Android (sideloaded APK) | **No Google Play Billing.** The licensed Neon Club is a separate sideload build that sells through the shared licensing Cloudflare Worker (Stripe-managed checkout, Stripe is merchant of record) and verifies a signed licence offline. The Google Play build has no licence code, no purchase link and no steering to an outside payment (enforced by CI, see "Android: sideload and licensing Worker"). | 5 |
| macOS direct download (DMG), Windows, Linux | Stripe (Managed Payments, Stripe is merchant of record) through the owner's shared licensing Worker, exactly as Blade does; no Paddle, no Play Billing. The desktop app only *reads* a signed license (`crates/parlor-desktop/src/licence.rs`, step 5 desktop half, built, hidden behind a release flag). Checkout and the page that shows the license key are the owner's steps below. | 5 |

An Apple subscription does not unlock Android or desktop and vice versa unless the owner later builds the multiplatform-service path (Apple guideline 3.1.3(b)); the design leaves room for it (`ClubSource.license`).

## Android: sideload and licensing Worker (step 5, Android half)

Decision (owner, 2026-12-14): there is no Google Play Billing. Android sells Neon Club the way Blade does: a **sideloaded APK** and the shared licensing Worker (`licensed.wemiller.com`, Stripe-managed products, Stripe is merchant of record). Format and API are the Licensing repo's `docs/LICENCE-FORMAT.md` and `docs/API.md`; the Kotlin verifier is copied from its `clients/kotlin` so the token format matches exactly (`NCL1.<claims>.<signature>`, Ed25519, claims `p` = `parlor-android`, feature `neon-club`).

**Two builds from one source tree.** The default Gradle build is the Google Play build (what `android.yml` uploads to the Play tracks; version code scheme and upload path are unchanged). It compiles the empty stubs in `Android/Parlor/app/src/play`. The direct (sideload) build is `./gradlew assembleRelease -Psideload`: it adds `src/sideload` (the licence module, the Neon Club screen, the cheats, and their strings in all nine languages) and the BouncyCastle Ed25519 dependency. **Play policy:** the Play build contains no licence code, no purchase link, no steering to an outside payment, no licence strings, and none of the club's features. CI proves it four ways: `PlayBuildPurityTest` and `PlayEditionTest` (source guards over `src/main` and `src/play`; the licence and cheat classes do not exist in the build; every feature answers "absent"), `scripts/check-android-play-purity.sh` (greps the built Play APK and AAB for the licence package, `NCL1`, the Worker hosts, the buy URL, any club text, and the word cheat; runs in `android.yml` and `android-qa.yml`), the direct job in `android.yml` (its own unit tests and APKs), and the `editions` lane of `android-qa.yml` (a real game on an emulator in all three states: Play, direct without a licence, member).

**What it does.** `ClubLicence` verifies the stored token offline against the pinned live public key (debug builds also trust the test key and the test Worker). States: none, member (with end date, or no end date), grace (past its end but still honoured), ended, revoked (signed revocation list), rejected (bad signature, wrong app, malformed). Time only moves forward (the highest clock reading is kept, so setting the clock back does not revive an ended licence); a clock up to 5 minutes ahead of the signer is tolerated; the offline grace is 30 days because refreshing is manual (the Worker's own default of 7 days assumes a background refresh). Screens ask `ClubAccess.access(feature)`: ABSENT, LOCKED or OPEN (the six `ClubFeature` names match the Apple app; Android has cheats, long rewind with the 60 second jump, and more slots). A locked row opens the club screen.

**Privacy.** The only network call is the owner tapping Refresh licence: `POST /v1/licence/refresh` with the licence key as the bearer and the app id, then `GET /v1/revocations/neon-club` (sends nothing). No account, no device id, no telemetry; "Data Not Collected" and relay no-logs stand. "Get the Neon Club" opens the buy page in the browser; the app sends nothing there (the `#parlor-android` at the end of the address stays in the browser and tells the page which edition the key is for).

**Release flag.** `ClubRuntime.OPEN` (`src/sideload/.../ClubRuntime.kt`) is `false`: a release build of the direct edition has no club row and none of the club's features; debug builds show the club, and `--ez club_member true` makes one behave as for a member (emulator lanes). Flip it in the release that is meant to sell the club.

**Release path.** A tag `android-vX.Y.Z` attaches the signed direct APK and its SHA-256 to the GitHub release of that tag (`scripts/check-android-direct.sh` refuses the Play edition, a debug build and a debug key). The Play edition goes only to Play. A tag without the signing secrets fails. A manual run builds and tests; it uploads to Play only when a track is picked, and never touches a release. The owner's F-Droid repository takes the APK by address and SHA-256 (its own `publish` workflow, by hand).

## Privacy

- Parlor collects nothing. Club purchases are processed by Apple (App Store builds) or by Stripe as merchant of record (the Android sideload licence). Parlor itself collects no receipt, identity or purchase history; StoreKit verification is on device, and the Android licence is verified on device.
- The cloud library uses the user's own iCloud private database and their own folder. We never see it, host it, serve it, or index it. Game files are never uploaded to any service of ours (there is none); they go only to the user's own iCloud, as the free sync already does.
- Store copy, the in-app club screen and the privacy policy page text must say, in plain words: "Parlor never hosts, stores, serves, mirrors or indexes games. Your cloud library is your own iCloud (or your own folder). Parlor includes no games and receives none of yours."
- Privacy label: the free app declares no data collected. With IAP the label stays "Data not collected" because purchase handling is Apple's; confirm in ASC at submission (owner step). The App Privacy answers and the existing EU non-trader position should be re-checked by the owner when the first in-app purchase is submitted: [ASC-NOTES.md](ASC-NOTES.md) says "no IAP", which is no longer true once the club ships (EU trader/DSA status is the owner's decision).
- Play Data safety: unchanged. The Google Play build has no in-app products and no payment path, so nothing about purchases is declared there; the sideload build is not on Play. The doc lists `Trader (DSA)` as "free, no IAP", which stays true for the Play build ([PLAY-DATA-SAFETY.md](PLAY-DATA-SAFETY.md)).

## Paywall and store copy

Required on the club screen (all nine languages: en, de, es, fr, it, ja, ko, pt-BR, zh-Hans):

- Title and plan names, billing period, price (from StoreKit, localised), and for subscriptions "Renews automatically until cancelled. Cancel any time in your Apple Account settings."
- Links: Privacy Policy (`https://wemiller.com/privacy/`), Terms of Use (Apple's standard EULA).
- The support note (below).
- Buttons: Subscribe (monthly, yearly), Buy once (lifetime), **Restore Purchases**, **Manage Subscription** (iOS `manageSubscriptionsSheet`; macOS opens the account page; tvOS shows the path "Settings, Users and Accounts, your account, Subscriptions" because tvOS has no manage sheet).
- Never: countdowns, "limited time", loss-framed copy, pre-ticked options, a close button hidden or delayed.

### The support note

Word for word under every paywall, in all nine languages:

> Paid features are completely optional. Parlor is one of more than 24 apps that one person makes as a hobby project, not as a full-time job. Your support funds new features and the fixes each new device and software update requires. If you find Parlor useful, it is appreciated, and the app keeps working either way.

Store listing wording must also say "Neon Club is optional", list only club items that actually exist in the shipped build, and not mention other platforms in ASC copy (house rule).

## Release gate

`ClubRelease.isOpen` is `false`. While false: release builds hide the Settings row entirely, so a TestFlight or App Store build cannot show an unfinished storefront. Debug builds, and the launch argument `--club`, show it (used by StoreKit tests and screenshots). Switch it on only after steps 3 and 4 are merged, the nine-language review of the strings is done, and the owner approves the ASC product metadata and review screenshot. The existing script `_shared/rocket/scripts/parlor-neon-club.mjs` created the products; this feature does not touch ASC.

## Owner steps (nothing here is automated)

1. ASC: add localisations (display name and description) for the three products in all nine languages, a review screenshot of the club screen, attach the subscription group to the app version at submission. (`MISSING_METADATA` stays until then.)
2. ASC: review the App Privacy label, trader declaration for EU, and the subscription terms/EULA section in the app description.
3. Android sideload licensing: see "Android: sideload and licensing Worker" below (Worker catalog line, Stripe prices, the buy page, how the APK is built and handed out). Nothing is created in Play Console.
4. Desktop: the merchant is decided (Stripe through the licensing Worker); the remaining work is the numbered list under "Desktop license: owner steps".
5. Flip `ClubRelease.isOpen` in the release that ships steps 3 and 4.

## Desktop license (Windows and Linux; step 5, desktop half)

Status: **built, tested in CI, switched off.** While `licence::RELEASE_OPEN` is `false` a release build draws no Neon Club row, reads nothing from disk, honours no licence and has none of the club's features. Debug builds can show it: `PARLOR_CLUB=open` (a player without a licence) or `PARLOR_CLUB=member`; a release build ignores the variable.

How it works (no store, no account, no telemetry):

- A membership is a **license key** from the owner's licensing Worker (`licensed.wemiller.com`, format v1: `NCL1.<claims>.<Ed25519 signature>`; product `neon-club`; feature `neon-club`; plans `monthly`, `yearly`, `lifetime`, the same names as the Apple and Play ids `com.blainemiller.parlor.club.*`). The app verifies it **offline** against the Worker's public key compiled into the program (`licence.rs`, `LIVE`/`TEST`). It follows the Worker's verification order and was checked against the Worker's own test vectors.
- **Subscription:** the Worker mints short licenses (14 days). After the expiry the license keeps working for a **7 day offline grace** (the Worker's own client grace; no invented extra), then it lapses and the player is simply not a member. A license with expiry 0 is a **lifetime** license and never lapses. A lapse removes nothing: free features, the library and saves are untouched; only new club extras would stop being offered.
- **Clock:** the time used is the latest of the clock, the latest time seen (kept in the saved file only while the license is usable) and the license's own issue time, so winding the clock back does not extend a subscription, a slow clock does not reject a new license, and a clock briefly set far ahead cannot lock a member out for good. 10 minutes of tolerance at the expiry.
- **Offline cache:** `<library folder>/club.json` holds the license and the latest time seen. It is **re-verified on every start**; hand-editing it never makes a member. Removing the license deletes the file.
- **The only network call** is the player pressing **Refresh license**. It is `POST /v1/licence/refresh` with the license as the bearer and `{"app":"parlor-windows"}` or `parlor-linux` as the whole body (the same id the license already carries), and a generic `User-Agent: Parlor`. No identifier, version, library or device data, no cookie. A test sends a refresh to a local stand-in and asserts the exact headers and body. Nothing is sent at start, in the background or when Settings opens. The service answering "revoked" or "not entitled" removes the saved license; an unreachable service or any other answer changes nothing. Revocation is therefore felt on the next refresh, or at the latest when the license passes its expiry plus grace (21 days at most).
- **UI**: a "Neon Club" row in Settings and every locked feature open the club sheet: what the club adds (one small drawing each), what is free, "Get the Neon Club" (opens the buy page, the same one Android opens), the licence key box, Refresh, Remove and the support note, in nine languages. No yellow, gold or amber.
- **The gate** is `App::club_gate(feature)`; `club_policy.rs` holds the limits. In the pause menu `player.rs` maps every action to its `ClubFeature` in one place (`club_feature`), so a row is locked, left out or usable by the same rule that runs it. Club on desktop: screenshots and GIF clips, CRT and LCD looks, whole-number scaling, cheats, long rewind and the 60 second jump, slots 4 to 12.

Tests (`cargo test -p parlor-desktop`, in `ci.yml` and `desktop.yml`): `licence::tests` (valid, expired, grace, lapse, lifetime, tampered, wrong key, key rotation, wrong app, wrong feature, malformed, wound-back clock, clock behind, far-future clock, accepting keys, offline cache and hand-edited cache, the Worker's own vectors, release-flag guard, Apple feature names) `club_policy::tests` and `player::tests` (the limits against the Swift file, each feature locked, absent and open), and `club::tests` (nine-language copy, banned wording, status texts, the refresh request and the Worker's answers, a closed build reading nothing).

### Desktop license: owner steps

Nothing below has been done; none of it was created from this branch.

1. **Worker catalogue (the licensing session):** add the app ids `parlor-windows` and `parlor-linux` to the `neon-club` product's `apps` in `catalog.json` and `catalog.live.json` (today `apps` is empty, so `POST /v1/licence/refresh` for Parlor answers 404 `unknown_app`) and redeploy. Plan names, prefix `NCL1`, feature `neon-club` and the three Stripe prices already exist in the catalogue.
2. **Lifetime expiry: solved in the service, nothing to do in the app.** The licensing service used to give every licence a 14 day expiry, lifetime included. Since 2026-12-15 it mints `exp: 0` (never) for a lifetime (one-time) purchase, on test and live, and a dated key becomes a never-ending one on its next refresh. Both readers honour `exp: 0` offline for good, checked against the service's own test vector. Subscriptions keep 14 day licences: after 14 days plus the offline grace (7 days on desktop, 30 on Android) a subscriber has to press Refresh, because the app never refreshes by itself. No Parlor licence has been sold yet, so there is no old key to replace.
3. **Public key:** `LIVE` in `licence.rs` is the live public key from the Worker's `clients/endpoints.json` (`z9RNhJ6Q...`). Confirm it equals `GET https://licensed.wemiller.com/v1/keys` and set `provisional: false` for `LIVE`. Keep the offline backup of the signing seed: losing it invalidates every license ever issued. The test key (`TEST`) is used only by debug builds with `PARLOR_LICENSING_ENV=test`.
4. **Checkout and the key page (site, owner):** a page on `wemiller.com` that shows the optional-support note, sends the buyer to Stripe Checkout (`POST /v1/checkout`, product `neon-club`, plan `monthly`/`yearly`/`lifetime`, `success_url` and `cancel_url` on an origin listed in the Worker's `CHECKOUT_ALLOWED_ORIGINS`, so add that origin), and on the success page calls `POST /v1/claim {session_id, app}` and shows the returned license key to copy. The desktop app only needs the buyer to paste that key. The app opens the page with `#parlor-windows` or `#parlor-linux` at the end so the page can pick the right `app` for the claim; without it the page has to ask, because a key works in one edition only. A "Manage subscription" link (Stripe customer portal via `POST /v1/portal`, service key, so it needs a small backend or a Worker route) is wanted by the copy rules and is not built.
5. **Stripe:** products and prices exist in the Worker catalogue (test and live price ids). Check Managed Payments is enabled for the live account and that the tax codes in the Worker's `docs/PRICING.md` are right for downloadable game software. The prices are the Apple ones; no desktop-specific price was invented.
6. **Store copy for the direct download:** the Windows and Linux release notes, the site and the winget and Scoop descriptions must say Neon Club is optional and list only club items that exist in that build. The Windows privacy text stays "Parlor collects nothing" because a refresh sends only the key the player pressed Refresh for, but the owner should read `docs/WINDOWS-DISTRIBUTION.md` and the site privacy page and add one sentence about it when the club opens.
7. **Open the club:** in the release that is meant to sell it, set `licence::RELEASE_OPEN = true` (the guard test then also requires `LIVE.provisional = false`), after everything in "What must exist before the switches go on" is there.
8. **Not covered here:** Android (see its own section) and the Mac direct-download DMG are separate (the DMG is the Swift app). The Worker's `docs/CLIENT-WIRING.md` ("No Play Billing anywhere") and this document now agree: Android is the sideload build described in "Android: sideload and licensing Worker", and the Worker catalog needs `parlor-android` added (Android owner steps). A Miller Suite or Player Won subscription would unlock the club on desktop only if the Worker issues a `neon-club` license for those plans; the `miller-suite` product has no desktop app ids yet.

## Owner steps for the Android sideload licence (nothing is created by the build)

1. Licensing Worker catalog (`catalog.json` and `catalog.live.json`): add `parlor-android` to the `neon-club` product's `apps` (it is empty today), redeploy. The three plans and their Stripe prices already exist there; confirm the live prices in Stripe and in Licensing `docs/PRICING.md`. No prices are in this app or repo.
2. Worker: the verifier needs `/v1/licence/refresh` and `/v1/revocations/neon-club` reachable (CORS is not needed; the app is native). Confirm the live DNS record for `licensed.wemiller.com` exists (open item in the Worker notes) and that the signing seed is backed up.
3. Publish the buy page at `https://wemiller.com/apps/parlor/neon-club/` (or change `ClubConfig.BUY_URL`): it shows the optional-support note and plan choice, calls `POST /v1/checkout` (`product: neon-club`, `plan`, success and cancel URLs on an origin in `CHECKOUT_ALLOWED_ORIGINS`), then on return calls `POST /v1/claim {session_id, app: "parlor-android"}` and shows the licence key to copy, with the same page also offering a link to paste into the app. The page, not the app, carries the Stripe flow.
4. The APK: a tag `android-vX.Y.Z` builds, signs and attaches it (see "Release path" above; an APK signed with the upload key cannot update a Play install signed with Google's key, so tell users to install it fresh). Then add it to the owner's F-Droid repository (its `publish` workflow). Never upload the sideload build to a Play track.
5. Flip `ClubRuntime.OPEN` to `true` in the release that is meant to sell the club.
6. Play Console: no in-app products. `PLAY-DATA-SAFETY.md` already says none; the Play build has no payment path. Keep it that way.

## What must exist before the switches go on

`licence::RELEASE_OPEN` (Windows, Linux) and `ClubRuntime.OPEN` (direct Android) stay off until all of this is true. None of it is in this repository except the last two.

1. **Catalogue:** `parlor-android`, `parlor-windows` and `parlor-linux` in the `apps` of the licensing service's `neon-club` product, test and live, deployed. Without them a claim or a refresh for Parlor answers 404 `unknown_app`.
2. **Live key:** `GET https://licensed.wemiller.com/v1/keys` returns the key compiled into both apps (`LIVE` in `licence.rs`, `ClubConfig.PUBLIC_KEYS`), and the signing seed is backed up.
3. **Buy page:** `https://wemiller.com/apps/parlor/neon-club/` is live (written: `docs/neon-club/`, checked by `scripts/test-club-page.mjs`; it goes up with the site when this is on `main`). It shows the plans with their real prices, the support note, sends the buyer to Stripe Checkout, and afterwards claims a key for the right edition (from the `#parlor-...` in its address, or by asking) and shows it to copy. Its origin is in the service's `CHECKOUT_ALLOWED_ORIGINS`.
4. **A way to manage or cancel a subscription** that a buyer can find from that page: done, it names link.com and the link in Stripe's receipt email (Stripe is the seller and runs both).
5. **One full test on the service's test environment** per edition: buy, claim, paste the key, restart offline, refresh, refund, refresh again.
6. **In the code:** `LIVE.provisional = false`, then `RELEASE_OPEN = true`; `ClubRuntime.OPEN = true`.
7. **In the release notes:** say that cheats, long rewind, the 60 second jump and, on Windows and Linux, screenshots, clips, CRT and LCD looks, whole-number scaling and new saves past the third slot now need the club.

## Decisions log (memory-worthy)

- 2026-12-12: Club unlocks exactly two things: cosmetic extras and the cloud library management layer. Both are *new* content/features only.
- 2026-12-12: The core iCloud file sync (library, saves, states, game and disc files) stays free on every platform, tvOS included; tvOS must be fully functional without the club and the club screen there is a single quiet row in Settings. Enforced by tests (`FreeCapability`, source guard over `Sync/Core`).
- 2026-12-12: Club cosmetics are recognised by the `club.` id prefix; anything without it is free forever.
- 2026-12-12: On lapse nothing is removed or deleted anywhere; club extras stop being applied and automatic cloud-library actions stop.
- 2026-12-12: Owner, absolute: nothing about games or ROMs ever sits on a server of ours or in a shared catalog; the cloud library is only the user's own private iCloud plus on-device features; no club feature needs a backend of ours for game content.
- 2026-12-12: Family Sharing off. No server, no accounts, no receipts leave the device. We never host or index games.
- 2026-12-14: Android has no Play Billing; the licensed Neon Club is a sideload build over the licensing Worker, and the Play build must never contain licence or purchase code (CI-enforced).
- 2026-12-12: Release is gated by `ClubRelease.isOpen` (false) until steps 3 and 4 land and the owner approves.
- 2026-12-14: Desktop (Windows, Linux) reads a signed license from the licensing Worker, offline, behind `licence::RELEASE_OPEN` (false); the only network call is the owner-pressed Refresh, which sends only the license key. Nothing free on desktop is gated.
- 2026-12-30: Owner: nothing that is paid on Apple may be free on another platform, and the free limits match. This replaces "both are new content/features only" (2026-12-12) and "nothing free on desktop is gated" (2026-12-14). The limits hold in every Windows, Linux and Android build; the switches only decide whether the club can be bought. The Google Play edition has none of the club's features and never mentions them.
