# Neon Club

Neon Club is Parlor's **optional** paid membership. It adds two kinds of **new** things on top of a complete, free app:

1. **Cosmetic extras**: new skins, wall themes, cabinet and handheld colourways, neon accents and app icons.
2. **Cloud library**: convenience and capacity tools for a library you already sync through your own iCloud (see "What the cloud library is" below).

> Status: step 5 (Android half) built on branch `claude/android-billing`: sideload-only licence module and Settings row, hidden behind a release flag; see "Android: sideload and licensing Worker". Original status: design (step 1). Apple StoreKit 2 wiring is step 2 (`Apple/Parlor/Sources/Club/`), content is step 3, the cloud library is step 4, Android billing and the desktop hook are step 5. **Nothing here is submitted, tagged or published.** The three products exist in App Store Connect as unsubmitted drafts (`MISSING_METADATA`); the Settings row is hidden in release builds until `ClubRelease.isOpen` is switched on (see "Release gate").

## Owner rules (these bind every change to this feature)

1. **Nothing live today moves behind the club.** Free users and anyone who has paid for anything keep every feature, core, system, skin, theme, sync path and platform that exists on `main` today. Club content is only ever *new*.
2. **The free app is complete on every platform, tvOS included.** The Apple TV app is a dedicated standalone app. It works fully, forever, without Neon Club: library, saves, save states, **and game and disc files arriving from iPhone or Mac through the owner's own iCloud** ([SYNC.md](SYNC.md)) are free. The club never gates the file sync.
3. **Absolute: we never host, store, serve, mirror or index anyone's games.** Nothing about a game or ROM file (its bytes, name, hash, size, cover or save) ever sits on a server of ours or in any shared catalog, and no club feature needs a backend of ours for game content. The "cloud library" is only (a) the user's own private iCloud (their account, their quota) and (b) on-device features. The cross-platform "mirror" is a folder the *user* picks in their own storage; Parlor writes to it, we never receive it. There is no "Parlor cloud", no Parlor account, no catalog, no database of games, no content-matching service. The only network services Parlor touches for games are the ones that already exist and are user-initiated (libretro-thumbnails and ScreenScraper lookups for artwork, which carry a title or checksum for a picture and never a file), and the club adds none.
4. **Copy rule.** Every paywall and store text says it is optional, that it funds new features and the fixes each new device and OS update needs, that one person makes 24+ apps in spare time, with no pressure (no countdowns, no "only today", no guilt, no locked-door imagery). Restore Purchases and a Manage Subscription link are always on the screen. The free app stays free either way.
5. Family Sharing is **off** (the three ASC products were created with `familySharable: false`; turning it on later is irreversible per product, so it stays off).
6. Original art only. No console logos or trade dress. No yellow, gold or amber as accents (the existing colour test already enforces this for skins; step 3 extends it to every club asset).

## What is free, what is club

### Free, forever (the baseline; guarded by tests)

| Capability | Where it lives |
|---|---|
| Every emulator core and system that ships, every starter game, the whole player (rewind, cheats, capture, netplay, remote seat, achievements) | everywhere |
| Every skin, wall piece, cabinet, handheld look and app icon that ships today (Slate, Paper, Lagoon, every Classic skin, ...) | iOS, iPadOS, macOS, tvOS |
| Library metadata sync, favourites, titles, last played | CloudKit private DB ([SYNC.md](SYNC.md)) |
| Battery saves, save states, auto state, display settings sync | same |
| **Game and disc file sync (CKAsset parts), on demand download, resume, "Continue playing" across devices, tvOS receiving its games from iPhone/Mac** | same |
| Mirror to a plain folder (saves, states, settings, library list) for cross-platform | [MIRROR.md](MIRROR.md) |
| Importing your own skins, `.parlorskin` sharing, the skin maker | iOS, macOS |
| Everything on Android and desktop that exists today | Android, desktop |

The machine-readable version is `FreeCapability` in `Sources/Club/Core/ClubModel.swift`. A unit test asserts every `FreeCapability` is allowed for a non-member, that no club feature overlaps it, and that the sync core never even references the club (a source guard over `Sources/Sync/Core`). Adding a club check inside the free sync path therefore fails CI.

### Club (new things only)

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
- `EntitlementProvider`: the platform seam. Apple implements it with StoreKit 2 (`ClubStore`); Android (sideload build) with the licence module (step 5, below); desktop with a license hook that returns `none` until the owner picks a merchant of record.

Unverified StoreKit transactions are ignored. No receipts or account identifiers leave the device; there is no Parlor account and no entitlement server.

### Cross-device on Apple

StoreKit entitlements follow the Apple Account on every device, so iPhone, iPad, Mac and Apple TV are all members after one purchase and one Restore. tvOS shows the same club screen (compact, one screen of focusable rows); it works with the Siri Remote, never appears as a banner or prompt, and the app has no "upgrade" nags anywhere.

### Platform plan

| Platform | Billing | Step |
|---|---|---|
| iOS, iPadOS, macOS (App Store), tvOS | StoreKit 2: one subscription group (monthly, yearly) plus a non-consumable lifetime | 2 |
| Android (sideloaded APK) | **No Google Play Billing.** The licensed Neon Club is a separate sideload build that sells through the shared licensing Cloudflare Worker (Stripe-managed checkout, Stripe is merchant of record) and verifies a signed licence offline. The Google Play build has no licence code, no purchase link and no steering to an outside payment (enforced by CI, see "Android: sideload and licensing Worker"). | 5 |
| macOS direct download (DMG), Windows, Linux | Needs a merchant of record (Paddle, Lemon Squeezy, or similar). **Owner decision, not built.** Step 5 builds only the entitlement hook (a signed-token verifier behind `EntitlementProvider`), no checkout. | 5 |

An Apple subscription does not unlock Android or desktop and vice versa unless the owner later builds the multiplatform-service path (Apple guideline 3.1.3(b)); the design leaves room for it (`ClubSource.license`).

## Android: sideload and licensing Worker (step 5, Android half)

Decision (owner, 2026-12-14): there is no Google Play Billing. Android sells Neon Club the way Blade does: a **sideloaded APK** and the shared licensing Worker (`licensed.wemiller.com`, Stripe-managed products, Stripe is merchant of record). Format and API are the Licensing repo's `docs/LICENCE-FORMAT.md` and `docs/API.md`; the Kotlin verifier is copied from its `clients/kotlin` so the token format matches exactly (`NCL1.<claims>.<signature>`, Ed25519, claims `p` = `parlor-android`, feature `neon-club`).

**Two builds from one source tree.** The default Gradle build is the Google Play build (what `android.yml` uploads to the Play tracks; version code scheme and upload path are unchanged). It compiles the empty stubs in `Android/Parlor/app/src/play`. The sideload build is `./gradlew assembleRelease -Psideload`: it adds `src/sideload` (the licence module, the Neon Club Settings row and strings in all nine languages) and the BouncyCastle Ed25519 dependency. **Play policy:** the Play build contains no licence code, no purchase link, no steering to an outside payment, no licence strings. CI proves it three ways: `PlayBuildPurityTest` (a source guard over `src/main` and `src/play`, and that the licence classes exist only when `BuildConfig.SIDELOAD`), `scripts/check-android-play-purity.sh` (greps the built Play APK and AAB for the licence package, `NCL1`, the Worker hosts, the buy URL, the strings and BouncyCastle; runs in `android.yml` and `android-qa.yml`), and the sideload job in `android.yml` (licence unit tests and a sideload debug APK).

**What it does.** `ClubLicence` verifies the stored token offline against the pinned live public key (debug builds also trust the test key and the test Worker). States: none, member (with end date, or no end date), grace (past its end but still honoured), ended, revoked (signed revocation list), rejected (bad signature, wrong app, malformed). Time only moves forward (the highest clock reading is kept, so setting the clock back does not revive an ended licence); a clock up to 5 minutes ahead of the signer is tolerated; the offline grace is 30 days because refreshing is manual (the Worker's own default of 7 days assumes a background refresh). Features ask `ClubAccess.isMember(feature)` (the six `ClubFeature` names match the Apple app). **Nothing on Android is gated**: no feature that is free today asks, and the owner has not decided which move.

**Privacy.** The only network call is the owner tapping Refresh licence: `POST /v1/licence/refresh` with the licence key as the bearer and the app id, then `GET /v1/revocations/neon-club` (sends nothing). No account, no device id, no telemetry; "Data Not Collected" and relay no-logs stand. "Get a licence" opens the owner's buy page in the browser; the app sends nothing there.

**Release flag.** `ClubRuntime.OPEN` (`src/sideload/.../ClubRuntime.kt`) is `false`: release sideload builds hide the Settings row; debug builds show it. Flip it in the release that ships the sideload build.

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
- The optional-support note: "Neon Club is completely optional. Everything in Parlor that was free stays free. Membership funds new features and the fixes every new device and OS update needs. Parlor is made by one person who maintains 24+ apps in their spare time. If you find it useful, thank you; if not, enjoy the free app."
- Buttons: Subscribe (monthly, yearly), Buy once (lifetime), **Restore Purchases**, **Manage Subscription** (iOS `manageSubscriptionsSheet`; macOS opens the account page; tvOS shows the path "Settings, Users and Accounts, your account, Subscriptions" because tvOS has no manage sheet).
- Never: countdowns, "limited time", loss-framed copy, pre-ticked options, a close button hidden or delayed.

Store listing wording must also say "Neon Club is optional", list only club items that actually exist in the shipped build, and not mention other platforms in ASC copy (house rule).

## Release gate

`ClubRelease.isOpen` is `false`. While false: release builds hide the Settings row entirely, so a TestFlight or App Store build cannot show an unfinished storefront. Debug builds, and the launch argument `--club`, show it (used by StoreKit tests and screenshots). Switch it on only after steps 3 and 4 are merged, the nine-language review of the strings is done, and the owner approves the ASC product metadata and review screenshot. The existing script `_shared/rocket/scripts/parlor-neon-club.mjs` created the products; this feature does not touch ASC.

## Owner steps (nothing here is automated)

1. ASC: add localisations (display name and description) for the three products in all nine languages, a review screenshot of the club screen, attach the subscription group to the app version at submission. (`MISSING_METADATA` stays until then.)
2. ASC: review the App Privacy label, trader declaration for EU, and the subscription terms/EULA section in the app description.
3. Android sideload licensing: see "Android: sideload and licensing Worker" below (Worker catalog line, Stripe prices, the buy page, how the APK is built and handed out). Nothing is created in Play Console.
4. Desktop: choose a merchant of record or decide the desktop apps stay free.
5. Flip `ClubRelease.isOpen` in the release that ships steps 3 and 4.

## Owner steps for the Android sideload licence (nothing is created by the build)

1. Licensing Worker catalog (`catalog.json` and `catalog.live.json`): add `parlor-android` to the `neon-club` product's `apps` (it is empty today), redeploy. The three plans and their Stripe prices already exist there; confirm the live prices in Stripe and in Licensing `docs/PRICING.md`. No prices are in this app or repo.
2. Worker: the verifier needs `/v1/licence/refresh` and `/v1/revocations/neon-club` reachable (CORS is not needed; the app is native). Confirm the live DNS record for `licensed.wemiller.com` exists (open item in the Worker notes) and that the signing seed is backed up.
3. Publish the buy page at `https://wemiller.com/parlor/neon-club/` (or change `ClubConfig.BUY_URL`): it shows the optional-support note and plan choice, calls `POST /v1/checkout` (`product: neon-club`, `plan`, success and cancel URLs on an origin in `CHECKOUT_ALLOWED_ORIGINS`), then on return calls `POST /v1/claim {session_id, app: "parlor-android"}` and shows the licence key to copy, with the same page also offering a link to paste into the app. The page, not the app, carries the Stripe flow.
4. Build and distribute the APK: `./gradlew assembleRelease -Psideload` signed with the upload key (or a separate sideload key; a sideload APK cannot update a Play install signed with Google's key, so tell users to install it fresh). Use the owner's existing sideload channel (the android-repo flow used for Blade). Never upload the sideload build to a Play track.
5. Flip `ClubRuntime.OPEN` to `true` in the release that ships it.
6. Play Console: no in-app products. `PLAY-DATA-SAFETY.md` already says none; the Play build has no payment path. Keep it that way.

## Decisions log (memory-worthy)

- 2026-12-12: Club unlocks exactly two things: cosmetic extras and the cloud library management layer. Both are *new* content/features only.
- 2026-12-12: The core iCloud file sync (library, saves, states, game and disc files) stays free on every platform, tvOS included; tvOS must be fully functional without the club and the club screen there is a single quiet row in Settings. Enforced by tests (`FreeCapability`, source guard over `Sync/Core`).
- 2026-12-12: Club cosmetics are recognised by the `club.` id prefix; anything without it is free forever.
- 2026-12-12: On lapse nothing is removed or deleted anywhere; club extras stop being applied and automatic cloud-library actions stop.
- 2026-12-12: Owner, absolute: nothing about games or ROMs ever sits on a server of ours or in a shared catalog; the cloud library is only the user's own private iCloud plus on-device features; no club feature needs a backend of ours for game content.
- 2026-12-12: Family Sharing off. No server, no accounts, no receipts leave the device. We never host or index games.
- 2026-12-14: Android has no Play Billing; the licensed Neon Club is a sideload build over the licensing Worker, and the Play build must never contain licence or purchase code (CI-enforced).
- 2026-12-12: Release is gated by `ClubRelease.isOpen` (false) until steps 3 and 4 land and the owner approves.
