# Apple TV Top Shelf

Parlor on Apple TV shows two rows on the Top Shelf when its icon is in the top row of the Home Screen: **Continue playing** (the eight games played most recently) and **Favorites** (up to ten starred games, by title). Selecting a game opens Parlor and starts it. With nothing to show (new install, empty library, App Group not available) the system shows the static Top Shelf image from `Assets-tvOS.xcassets` (`Top Shelf Image` and `Top Shelf Image Wide`, original Parlor artwork, already in the brand assets).

## How it works
- `Sources/TopShelf/TopShelfModel.swift` (shared by the app and the extension, Foundation only): the snapshot types, the builder that picks the rows from library metadata, the section model the extension shows, and the `neonparlor://play?id=<game UUID>` link.
- `Sources/TopShelf/TopShelfPublisher.swift` (tvOS app only): when the library changes (a game played, a favorite toggled, a cover changed) the library view republishes. It writes `snapshot.json` and a JPEG of at most 600 px per game (the game's cover, or its last frame when the player chose that) into `<App Group container>/TopShelf`, removes pictures of games no longer shown, and asks the system to reload the shelf.
- `TopShelf/ContentProvider.swift` (the `ParlorTopShelf` extension, bundle id `com.blainemiller.parlor.TopShelf`): reads the snapshot and returns `TVTopShelfSectionedContent`; each item's play and display action is the deep link.
- `Sources/TopShelf/TopShelfHooks.swift`: opens a linked game from `onOpenURL` (waits for the library to load on a cold start). The scheme `neonparlor` is now declared on tvOS as well (iPhone, iPad and Mac already had it).

## Privacy
Only games already in the player's library appear, and only their title, system name and the cover or last frame already on the device. Nothing is downloaded or sent anywhere. The snapshot lives in the App Group container, which only Parlor and its extension can read.

## What the owner must register (developer portal; not done by this change)
1. **App Group** `group.com.blainemiller.parlor` (Certificates, Identifiers and Profiles, Identifiers, App Groups).
2. Enable the **App Groups** capability on the existing App ID `com.blainemiller.parlor` (tvOS) and assign that group.
3. Create the App ID **`com.blainemiller.parlor.TopShelf`** (Explicit, tvOS), enable **App Groups** with the same group.
4. Regenerate the tvOS App Store and Development provisioning profiles for both IDs (with automatic signing, Xcode does this once the IDs exist). The entitlements already name the group: `Support/Parlor-tvOS.entitlements`, `Support/Parlor-tvOS-prodck.entitlements`, `Support/Parlor-TopShelf.entitlements`.
Until then a signed device build cannot embed the extension and the group; unsigned simulator builds work.

## Verified and not verified
- Unit tests (`Tests/Logic/TopShelfTests.swift`): row choice, caps, order, favorites by title, system names, missing pictures, deep link round trip and refusals, snapshot file round trip.
- tvOS simulator: the app built with the extension embedded; run with `--seed-demo` it wrote `snapshot.json` into the simulated App Group container (checked on disk).
- Not verified: the Top Shelf row itself. The tvOS simulator's Home Screen shows only the app icon art for Parlor and does not render extension content, so the shelf and a select-to-launch need a real Apple TV with the profiles above.

## Refresh from another device's save (2026-12-12)
The shelf's `Continue playing` order uses the newer of a game's `lastPlayedAt` and its newest auto state's time on any device (`TopShelfPublisher.resumeTimes`, the Continue shelf's resume points), and the publisher republishes when that changes. So after a silent push (or the 30 s poll) brings a state played on the iPhone, the game moves to the front and its picture is that device's last frame (seeded from the synced thumbnail). Not verified on a real Apple TV (see the Top Shelf notes above and docs/SYNC.md, Seamless hand-off).
