# Packs and Player Won (iPhone and iPad)

Status: code on branch `game-packs`, not released. Nothing exists in App Store Connect for the packs yet.

## What is free, what is a pack

Parlor stays free: every system and core, saves, save states, rewind, cheats, iCloud sync, friends and netplay, every existing skin (the Classic skin of each system and the Slate, Paper and Lagoon colourways), the skin maker, imports, CRT and LCD looks. **Nothing that shipped free moved behind a pack.** Packs only add NEW touch-skin colourways. Accessibility is never paywalled.

| Pack | Product id (non-consumable) | Adds |
|---|---|---|
| Neon Tubes | `com.blainemiller.parlor.pack.tubes` | Cherry Cola, Ultraviolet, Seafoam, Electric Blue |
| Daylight | `com.blainemiller.parlor.pack.daylight` | Rose Quartz, Sky, Mint Leaf, Lilac Mist |
| Pocket Plastics | `com.blainemiller.parlor.pack.pocket` | Grape Clear, Ice Clear, Smoke, Atomic Teal |

Each colourway is generated for every touch-skin family (`BuiltInSkins.packPalettes`), so a pack adds looks, never layouts or controls. $1.99 each, family shareable, one purchase for every device on the Apple Account. No consumables, timers or ads. Touch skins exist on iPhone and iPad only. The plans screen on Mac and Apple TV sells the packs too, because one purchase covers every device, and says there that they are for the touch controls on iPhone and iPad. Android has no packs.

## Ways to unlock a pack (`PackAccess.swift`)

1. **Buy it.** Stays yours forever.
2. **One free pack of your choice.** A one-time claim (`FreePackClaim`) written to the keychain (survives reinstall) and to the iCloud key-value store (follows your Apple Account). Once made it is never changed: a second claim is refused, and if the two places ever disagree nothing is overwritten. Player Won subscribers can claim it too and keep it if they cancel.
3. **Player Won** (subscription, no lifetime) unlocks every pack while subscribed, through the shared `_shared/MillerSuite` package: `PackStore` asks `SuiteAccess.covers(bundleID:)`, caches the answer into a Bool, and refreshes at launch, on foreground and on `Transaction.updates`. The plans screen sells `SuiteProductID.sellable(in: .game)` (Player Won and Ultimate; the products appear once they exist in App Store Connect). When the subscription ends, packs that were bought or claimed stay unlocked and only the rest lock again. Player Won also carries the Neon Club benefits (`SuiteBridge.grantsNeonClub`, from `SuiteAccess.grants(.neonClub)`, asked by `ClubStore`).

A saved choice of a locked pack skin resolves to Automatic without being overwritten, so it comes back the moment the pack is unlocked (refund, lapse, entitlement not yet confirmed). Automatic never picks a pack skin.

## Friends and multiplayer

Skins are per-device presentation. They are never sent to a friend, a remote seat or netplay, and joining a game checks nothing: an invited player never needs a pack, and nothing about hosting a game is gated either.

## Files

- `Sources/Store/Core/PackCatalog.swift`, `PackAccess.swift`: the rules, Foundation only (compiled into `ParlorLogicTests`).
- `Sources/Store/PackStore.swift`: StoreKit 2, the free-claim storage, the Player Won bridge (`SuiteBridge`).
- `Sources/Store/PlansStore.swift`: everything on sale as one list for the plans screen (`SuiteShowcaseStore`): the club from `ClubStore`, the packs and bundles from `PackStore`, each marked when it is already owned, and the free pack.
- `Sources/Store/PlansSheet.swift`: the one plans screen, opened from Settings, a locked control, a locked pack skin (with that pack selected) or the rare offer. iPhone, iPad and Mac use MillerSuite's `SuiteShowcaseView`; its pictures and words are in `PaywallContent.swift`, `PaywallArt.swift` and `Resources/Paywall/`. Apple TV has `PlansViewTV.swift`.
- `Sources/Sync/App/Localizable.xcstrings`: the plans screen and the support note in the nine store locales (en, de, es, fr, it, ja, ko, pt-BR, zh-Hans). The rest of the app UI is English, as before.
- `Resources/AppleRootCA-G3.cer`: Apple's public root, used to verify Player Won receipts offline. If missing, no subscription is honoured (fails closed).
- `Support/Parlor.storekit`: local StoreKit configuration with all 11 purchases (club, packs, Player Won, Ultimate).
- Tests: `Tests/Logic/PackTests.swift` (catalog, rules, claim, copy), `Tests/PackStoreTests.swift` (store with a fake source), `Tests/PlansStoreTests.swift` (what is for sale, buying, plan sharing), `Tests/PlansStoreKitTests.swift` (simulated purchases), `Tests/PlansUI` (the screen itself, and the App Review pictures: one for each purchase, `--screen plans --club-plans --plans-focus <product id>`, debug builds only).

## Shared package in CI

`project.yml` links the in-repo library-only copy `packaging/macos/MillerSuite` (a copy of Ark `1ec8b2b`; it holds no app list, so it is fine in a public repo). Refresh it with `scripts/sync-millersuite.sh <path to MillerSuite>` and commit. The app list is private: `scripts/provide-suite-registry.sh` copies `_private/miller-suite-registry.json` into `Apple/Parlor/Resources/` (git-ignored, never committed) and `SuiteBridge` builds `SuiteCatalog(registryJSON:)` from it. A build without that file (public CI, a contributor) has no Player Won and offers no subscription; the packs still work. Run the script before every release build.

## Before release (owner and release session)

1. Sharing between the apps (done in the project, on iPhone, iPad, Mac and Apple TV): `keychain-access-groups` lists the app's own group first, then `com.blainemiller.suite` and `com.blainemiller.suite.entitlement`; the iCloud container `iCloud.com.blainemiller.suite` is beside the app's own; `MillerSuiteIdentifier` is in every Info.plist and `MillerSuiteCloudKit` in the iPhone and Apple TV ones. The App ID needs that container assigned in the developer portal and new profiles for all three platforms. `MillerSuiteCloudKit` may never be set in a build without the iCloud entitlement (CloudKit stops the app). The Mac download has none of these entitlements and no iCloud: MillerSuite reads the signed app there and leaves sharing out.
2. (Done 2026-12-12, unsubmitted, MISSING_METADATA until review screenshots are attached.) Created the three pack products in App Store Connect (`$1.99`), attach review screenshots, label the paid features in the store copy (Apple 2.3.2) and keep the optional-support note. Create the Player Won subscriptions in Parlor's own group when the owner approves prices.
3. Parlor is a free app. Neon Club gates extras for everyone alike: there is no grandfathering and no install-date check (owner decision 2026-12-13; exceptions are handled case by case by the owner). Membership is remembered for offline launches and re-checked against StoreKit; nothing fails open. The FAQ line "No ads, no subscription" on the site and in the store copy must be updated in the same release.
4. Nothing is submitted from this branch. Parlor 1.0.1 for Mac waits for 1.0.0 to leave review.

## Ideas for later packs (need engine work)

Phosphor-tint and handheld-ghosting looks (a shader change), library wall themes, cabinet and handheld shell colours.
