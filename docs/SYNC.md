# Sync and continuity

Parlor syncs through the user's **own iCloud account only** (CloudKit private database). There is no server of ours; nothing the user imports is ever uploaded anywhere else. Sync is on by default for signed-in iCloud users (toggle in Settings > iCloud) and the app is fully functional offline and signed out.

Code: `Apple/Parlor/Sources/Sync/`
- `Core/` pure Foundation logic (merge planner, engine, ROM chunking, resume resolver, folder/CloudKit-agnostic protocols). Also built by `swift test` in `Apple/Parlor` (no Rust, no simulator): the fast test lane.
- `App/` CloudKit store, on-disk store, service + UI, Handoff, hooks. Built by the Xcode project.

## What syncs, and how

| Data | Transport | Conflict policy |
|---|---|---|
| Library metadata (`Game` rows, favorites, titles, last played) | SwiftData + CloudKit private DB (automatic mirroring) | CloudKit record-level last writer wins (per-field is not available); duplicate rows from importing the same ROM on two devices are merged by `LibraryDedupe` (same CRC + system, earliest row survives, saves moved or backed up) |
| Battery saves (`.srm`) | `SyncItem` record + CKAsset | Three-way merge; **diverged = keep both** (see below) |
| Save states (slots 1-3) and auto state | `SyncItem` record + CKAsset | Three-way merge; diverged = last writer wins, **loser is always backed up** |
| Display settings (`display.*`) | `SyncItem` record | Last writer wins, no backup (not precious) |
| ROM / disc image files | `RomPart` records (CKAsset, 64 MB parts) + a manifest `SyncItem` | Content-addressed (SHA-256), immutable; no conflicts |

### ROM transport decision: CKAsset parts, not iCloud Drive

DESIGN.md originally planned the iCloud Drive document container. We chose **CKAsset in the private DB** instead:

1. **tvOS has no iCloud Drive / ubiquity container for apps** (CloudKit and key-value storage only). The owner requirement is that Apple TV works standalone and receives the files, so Drive cannot be the only path. (Verify on an Apple TV device; if a future tvOS adds Drive, nothing here changes.)
2. One transport for all four platforms, one account, one auth model, no `NSFileCoordinator`/eviction state machine.
3. We control download-on-demand, progress, resume and integrity (SHA-256 of the reassembled file) ourselves.

Limits and handling: CloudKit documents a per-asset cap (about 250 MB) and private-DB data counts against the user's iCloud quota. So files are split into 64 MB parts (`RomSync`), uploaded part by part (parts already in the cloud are skipped, so an interrupted upload resumes) and the manifest is written last, so a half-uploaded ROM is never advertised. Downloads stage parts on disk and resume; the ROM appears at its final path only after the checksum verifies. Quota exceeded is surfaced ("iCloud storage is full, your saves are safe on this device") and never blocks play. ROM transfers skip cellular/Low Data Mode unless the user allows cellular. Multi-GB PS1/PSP images work but are heavy on quota; the UI shows progress and the user can switch "Sync game files" off (then other devices see the library entry but must import the file locally).

Only user-imported files travel (the bundled original game and bundled homebrew are never uploaded; they are in every install).

### Disc folders, large files and upload status (2026-12-04)

Every disc game (PS1, PSP, Saturn, PC Engine CD, Sega CD ... anything the importer sorts as a `disc` bundle: .cue/.bin sets, .m3u multi-disc sets and even a single .iso/.chd/.pbp/.cso) is stored in its **own folder** under `ROMs/` (`Importer.place`, so `fileName` is `<folder>/<main>`). Until now `SyncService` skipped every `fileName` containing "/" ("never uploaded"), so no disc game ever reached a second device, and a failed upload of a plain file was swallowed. Now:

- **Folder = one archive.** `FolderArchive` packs the folder into a deterministic stream (sorted relative paths, no dates, 1 MB blocks, never in memory) that travels through the same `RomSync` parts as a single file; the manifest carries `kind: "folder"`. The receiver unpacks it into the same folder (`ROMs/<folder>/...`), so cue sheets, bins and m3u playlists keep resolving each other. Unpacking rejects absolute paths, `..` and empty components. The unpacked folder replaces any old one in one swap after the SHA-256 of the archive matched.
- **Streaming and bounded.** Parts are copied file to file in 1 MB blocks (the old code read each 64 MB part into one `Data`). A download appends each part to one staged file and deletes it, so peak extra space is the file plus one part (folders: twice the archive, checked up front). A cut connection resumes at the first missing part (the staged file's size says where); uploads skip parts already in the cloud. Part names carry the first 8 hex digits of the content hash, so a changed file never mixes with stale parts.
- **Retry with backoff.** Rate limits and transient errors retry per part with `RetryPolicy` (2 s doubling to 60 s, 6 tries); offline fails fast and resumes later. Cancellation is honoured.
- **Free space.** `RomSyncError.insufficientSpace` says how much is needed and free before any bytes move (tvOS uses `volumeAvailableCapacity`, which is the only key tvOS has).
- **Upload status travels with the entry.** The `<game>.rom` entry's metadata (`coreTag`/`gameTitle` fields, no schema change) says `uploading n%`, `failed: reason` or (empty) ready. The receiving device therefore tells apart *not in iCloud* (no entry: "open Parlor on the device that has this game"), *waiting for the other device* (uploading n%), *upload failed on the other device* (with the reason) and *in iCloud*. The source device shows `Upload failed: reason` with a Retry button on the game's detail page and a chip on the tile; the error is kept per game (it is no longer swallowed) and the pass retries it after 10 minutes (an iCloud-full error after an hour, or at once on Retry).
- `SyncEngine` ignores `.rom` entries (they used to be run through the save merge and written to UserDefaults under a garbage key).
- Opening a game whose file is in iCloud downloads it (`ensureROM` handles folders) with real progress on every platform, including Apple TV.

### Saves: what is fetched when (2026-12-04)

- **Before the core starts.** Opening a game from its tile now waits (at most about 20 s, 6 s to learn what iCloud holds plus 12 s of transfer) for the battery save (SRAM) and the auto-resume state (`SavePrep.run`, `SyncService.prepareSaves`). Before, only the Continue shelf did this; a tile launch used whatever the last sync pass had delivered, and a fresh Apple TV could start the game from the beginning while the saves were still in iCloud.
- **All slots.** The pause menu lists every cloud slot ("In iCloud, from iPhone. Load downloads it."); Load downloads that slot on demand, then loads it, with a visible reason on failure. Slots are no longer limited to the single newest one.
- **State tags.** `GameInfo.coreTag` was the bare core id while states are tagged `AutosavePolicy.stateTag` (`ppsspp#2`), so every PSP resume point was judged incompatible; fixed.
- **Visible reasons.** A cloud save that cannot be applied says so in the player's message line: different core version (names both tags), could not be downloaded in time, or the core rejected the state (then the game starts from its battery save, which is always fetched and applied first).

### Artwork

Chosen covers (`customCoverData`, a SwiftData external-storage attribute that CloudKit mirrors as an asset on the Game record) already travel with the row and are written back by `restoreCustomCovers`. Fetched covers only synced as a *file name* (`coverFileName`), so a second device had a name and no picture. `ArtworkService.backfill` now fetches the same libretro art for any synced, identified game whose cover file is missing, once per launch, in the background and also on Apple TV, storing it under the **row's own file name** (the row is not rewritten, so devices cannot keep renaming each other's covers). `ArtworkRevision` redraws tiles when the file appears. Bundled starter covers are repaired from the app bundle as before; the last-frame cover is seeded from the auto state's thumbnail.

## Cartridge and disc scans

`Game.mediaScanData` (a PNG of at most 512 px, `.externalStorage`, so CloudKit carries it as an asset like a chosen cover) and `Game.mediaScanMissAt` ride on the library row, so a scan fetched on the iPhone appears on the Apple TV with no request from the TV, and a miss found on one device is remembered by all for 30 days. Turning the setting off clears both. The setting itself (`art.mediaScans`) is per device and does not sync: it is a privacy consent. Schema: both fields are new, so after running a build against the Development environment the owner must Deploy Schema Changes to Production in the CloudKit Console before shipping.

## Merge model (per item)

Each device keeps a **ledger** (`Sync/ledger.json`): server change token, the **base hash** both sides last agreed on per item, cached remote metadata, and the pending queue. A pass fetches remote changes, then for every known item compares `local`, `remote`, `base` (`MergePlanner`):

| local vs base | remote vs base | result |
|---|---|---|
| same | same | nothing |
| changed | same | upload (fast-forward) |
| same | changed | download (fast-forward) |
| changed | changed, different | **diverged** (below) |
| exists | missing | upload (a remote deletion never deletes local data) |
| missing | exists | download (states beyond the 12 newest stay cloud-only until asked for) |

Diverged:
- **States / auto state:** newer `modifiedAt` wins (exact ties break on device id so every device picks the same winner). The losing bytes are written to `Backups/<game>/` (newest 12 kept per item) on the device that discovers the loss. Nothing disappears silently.
- **SRAM:** policy `keepBoth` (default). The newer copy becomes the primary `.srm`; the older copy is preserved as a second item (`<game>.alt.srm`) locally **and in the cloud**, so every device sees the conflict. Settings shows "Two devices changed the same save" with *Keep newest* / *Use older copy*; the discarded side is still backed up. Policy `newestWins` exists for tests/advanced use (still backs up the loser).
- A freshly created **blank** SRAM (all 0x00/0xFF) never overwrites real progress, whatever its timestamp.
- **Never swap files under a running game:** items of the running game are deferred to the next pass, except in the background (we flush an auto state + SRAM first, then upload).
- Downloads are verified against the recorded SHA-256 before being written. Uploads use optimistic concurrency (`recordChangeTag`, `.ifServerRecordUnchanged`); a stale tag triggers a refetch and re-merge.
- States are pinned to the core that wrote them (`coreTag`, currently the core id; extend with the core build version once cores are pinned). A mismatching state is not loaded ("saved with a different core version").

### Offline and limited connectivity

- Play never waits on sync. Saves are written locally first; `markDirty` queues them in the persisted ledger, so the queue survives relaunch.
- A dropped connection mid-pass stops cleanly; the next pass sends only what is left. ROM transfers resume per part.
- Errors map to behavior: offline/network -> retry with backoff (2 s doubling to 5 min, honoring CloudKit retry-after) and an immediate pass when `NWPathMonitor` reports connectivity; not signed in -> treated as offline, status says so; quota -> reported, local data untouched; rate-limited/zone busy -> backoff.
- Triggers: launch, foreground, 8 s after a save/import, when the network returns, every 5 min, on background/quit, and right before Handoff.

### Keep games downloaded (offline play)

Settings > iCloud > **Keep games downloaded**: *Automatic* (a game file downloads when you open it) or *Keep my games downloaded* (every game file plus its SRAM, auto-resume state and newest save state is fetched in the background). **Keep on this device** in a game's menu (and its Edit info page) keeps single games in either mode. All of it is local-only state: the mode is a `UserDefaults` key and pins live in `Offline/pins.json` in the profile's folder, so there is no CloudKit schema change.

- Logic is in `Sources/Sync/Core/OfflineKeep.swift` (`KeepPolicy`, `KeepRunner`, `PinStore`, `DownloadCleaner`, `GameAvailability`), driven by `KeepService` and tested with fakes.
- Order: pinned first, then most recently played, then by title. Size accounting comes from the cloud ROM manifest entry. Game files use Wi-Fi/Ethernet; cellular and Low Data Mode only when "Use cellular data for game files" is on. Saves are small and fetched on any connection that is up. Below 512 MB free after a download the game is skipped and Settings says how much space it needs.
- Pause cancels the transfer; staged parts stay, so Resume continues. Offline or waiting for Wi-Fi resumes by itself when the network changes.
- Kept games are never evicted: *Clear this profile's local cache* (tvOS) skips kept games' files and covers, and a kept game that goes missing (OS purge of Caches on tvOS) is fetched again on the next sync pass, launch, foreground or network change.
- *Remove downloads* frees only game files the cloud also holds (it never deletes the only copy), turns keeping off and leaves library entries, saves, states and covers.
- The last-frame cover is local-only; on a device that has none, it is seeded from the auto state's synced thumbnail.
- Library: "Available offline" filter, a "You're offline" strip, tiles say In iCloud / Downloading n% (and Downloaded once you keep games), and a game that is only in iCloud explains itself instead of trying the network while offline.

## Continuity

- **Autosave:** `PlayerSession` already writes `auto.state` every 30 s, on pause and on stop. New: `SyncHooks.flushRunningSession()` runs on `willResignActive`/`willTerminate`, then a background-task sync uploads it (with a small JPEG thumbnail of the last frame).
- **Continue playing shelf** (top of the library): newest auto state per game across all devices, computed offline from cached metadata (`ResumeResolver`). Cards show device and time, a cloud icon when the state/ROM must be downloaded, and a warning when the newest state is from a different core build (falls back to the local one).
- **Resume on another device, with a controller:** tap/select the card (tvOS: focus + A, no touch needed) -> `prepareResume` downloads the ROM if missing, fetches the auto state, then the Player loads it exactly (`PlayerSession.start` already restores `auto.state`).
- **Handoff (iPhone/iPad/Mac):** while a game runs we advertise `NSUserActivity` `com.blainemiller.parlor.play` (`gameID`, `modifiedAt`, `deviceName`). When the user picks it, the sender flushes an autosave and uploads it at once (`UploadCadence.handoffRequested`); the receiver waits up to 15 s for that exact version (`HandoffWait`, a sync pass at the start and every third second) while a "Picking up <game>" card shows each stage (checking iCloud, waiting for the other device, downloading the game with progress, loading the save), then launches from the exact state. Cancel on the card leaves everything as it was. If the state does not arrive in time the game starts from what is on the device and says so. tvOS has no Handoff; it uses the shelf. The Top Shelf (see TVOS-TOP-SHELF.md) is built.

See "Seamless hand-off" below for push, cadence, the offer card and ownership.
- Library metadata and the Continue shelf only show games whose `Game` row has synced.

## Seamless hand-off (2026-12-12)

Goal: stop playing on one device, pick up on another within seconds, from the exact state, with no conflicting writes. Logic is in `Sources/Sync/Core/Handoff.swift` (pure, tested by `HandoffTests`); the wiring is in `SyncService`, `SyncPush`, `HandoffUI`, `PlayerSession`.

**Push (`CKRecordZoneSubscription`, id `parlor-sync-zone`, silent: `shouldSendContentAvailable` only, no alert, sound or badge, so no permission prompt).** `CKCloudStore.ensureSubscription` saves it after the zone exists (idempotent; verified daily by `SubscriptionPolicy`, again after `CKAccountChanged`). `PushRegistration.register()` calls `registerForRemoteNotifications` on iOS, iPadOS, macOS and tvOS. The push lands in `ParlorAppDelegate` (iOS), `ParlorMacAppDelegate` (macOS, Mac App Store build only; the direct DMG has no iCloud) or `ParlorTVAppDelegate` (tvOS); `CKCloudStore.isOurs` ignores SwiftData's own pushes. `PushGate` turns a burst (autosave, battery save, thumbnail) into one pass and never overlaps a running pass; the completion handler waits for the pass (at most about 25 s). Without a push the old paths still work (launch, foreground, 5-minute timer, connectivity) and the app additionally polls every 30 s while it is open, idle and has not yet seen a push.
- tvOS: `remote-notification` is in the shared Info.plist and `aps-environment` in the tvOS entitlements, but Apple's own documentation on silent pushes to Apple TV is thin and forum reports are mixed, so treat push on Apple TV as unconfirmed until tested on the owner's Apple TV (two devices: CloudKit does not notify the device that made the change). The 30 s poll is the fallback and is the reason Apple TV still picks a game up within about half a minute while Parlor is open. A suspended or quit Apple TV app is refreshed at launch/foreground.
- Development builds use the development APNs environment; TestFlight and App Store builds need `aps-environment` = `production` (the `-prodck` entitlements).

**Upload cadence (`UploadCadence`).** While a game runs, every 5 s the service asks the cadence whether to flush and send the autosave: every 20 s on Wi-Fi/Ethernet for states up to 8 MB, 60 s up to 64 MB, 180 s above (PSP). Event triggers send at once (minimum 4 s apart): pause, app leaves the foreground, game stops, the system asks for a Handoff, and a few seconds after a session starts ("claim", below). Metered networks (cellular, Low Data Mode) send only on events and only states up to 8 MB, unless "Use cellular data for game files" is on (then the timer runs at a third of the rate). Nothing is sent when there is nothing new, sync is off, offline, or this device yielded. The upload goes through `SyncEngine.pushRunning`, an upload-only path for the running game (the normal pass still defers the running game's files so nothing is swapped under the core); the thumbnail travels with the state as before.

**Pre-fetch (`PrefetchPlanner`).** When another device's newer auto state shows up after a pass, this device fetches that state and the battery save for the newest three games (never the game running here, never an older or incompatible state), seeds the last-frame cover from the synced thumbnail, and, only when Keep games downloaded covers the game (everything, or pinned) and the network is Wi-Fi or cellular is allowed, downloads the game file too. The Top Shelf republishes when a resume point changes, so a game just played on the iPhone moves to the front.

**Receiving side.** The Continue playing shelf and Handoff both show the progress card. While the app is open and another device has a state newer than anything here (within 2 hours, loadable, not dismissed), a "Continue on this device" card sits at the top of the library (`ContinueOfferPolicy`; Not now hides it until a newer state arrives).

**Ownership (`HandoverPolicy`): the session that started later owns the game.** Every auto state carries `sessionStartedAt` (new optional `SyncItem` field). The sender of a Handoff usually keeps running, so "newest write wins" would let the two devices steal the game back and forth. Instead: when a device sees the other device's autosave with a later session start it **yields**: it stops writing the autosave (`SyncHooks.isYielded`), pauses, its own autosave goes to `Backups/<game>/` (`yielded-to-other-device`) and is replaced by the other device's state, and a card says "Continued on <device>" with **Close this game** and **Play here instead**. Play here instead saves what is local to Backups (`replaced-by-claim`), starts a new session epoch and uploads at once; the other device then yields in turn. The receiver writes and sends its first autosave 4 s after starting so the sender learns quickly. An older build that does not send `sessionStartedAt` is treated as yielding only if it wrote after everything here. Offline on both devices: the later session wins the main line when they meet and the earlier one's progress is in Backups (`pushRunning` saves the cloud copy first). Battery saves keep the existing keep-both policy. Nothing is deleted in any case.

**Schema.** New optional field `sessionStartedAt` (Date) on `SyncItem`. After running a build against the Development environment, Deploy Schema Changes to Production in the CloudKit Console before shipping (like the other recent fields).

**Strings.** The Apple app has no string catalog today (its UI text is English literals); the hand-off text is in `Sources/Sync/App/Localizable.xcstrings` in nine languages (en, de, es, fr, it, ja, ko, pt-BR, zh-Hans). The rest of the Apple UI stays English until a full catalog is made.

**What only a signed multi-device test proves:** that the silent push arrives (and how fast) on each platform, especially Apple TV and a backgrounded or locked phone; that the system delivers the `NSUserActivity` and fires `userActivityWillSave` before the receiver reads; end-to-end seconds from "stop here" to "playing there"; that CloudKit accepts the new field after the schema deploy; and the two-device ownership race on real timing. The unit tests prove the rules and the engine behaviour on an in-memory cloud, not CloudKit.

## What the owner must set up (developer portal)

1. Team `8ZVSPZYSVF` -> Identifiers -> create/enable **iCloud (CloudKit)** and **Push Notifications** on the App ID `com.blainemiller.parlor` (same ID for iOS, tvOS, macOS in this project).
2. Containers -> create **`iCloud.com.blainemiller.parlor`** (always `iCloud.` + bundle ID; code and entitlements derive it from the bundle ID, so renaming the app means creating a new container). Attach it to the App ID.
3. Xcode: signing on all three targets (entitlements are already in `Support/Parlor.entitlements` and `Support/Parlor-mac.entitlements`). `aps-environment` is `development`; change to `production` for TestFlight/App Store archives.
4. First run on a signed device creates the record types in the **Development** environment (`SyncItem`, `RomPart`, plus SwiftData's `CD_Game`). Before shipping, open CloudKit Console -> Deploy Schema Changes to Production. Add queryable/sortable indexes only if you later add queries (current code only uses zone change feeds and record-name lookups).
5. Test with two devices on the same Apple ID. The simulator needs a signed-in iCloud account to exercise CloudKit; without one, or in an unsigned build, sync stays off by design (no crash).

Dev/test without CloudKit: launch with `--sync-folder <dir>` (or `PARLOR_SYNC_FOLDER`) to use `FolderCloudStore`, a plain directory standing in for the cloud (two simulators / Mac instances can share it).

## Tests

`cd Apple/Parlor && swift test` (host-side, ~1 s). A fake CloudKit layer (`FakeCloud`: shared in-memory zone with failure injection for offline, mid-pass drop, quota, rate limit, corrupt download, stale tag) drives these matrices:

- `MergePlannerTests`: 16-row decision table, retry policy, item id parsing.
- `SyncEngineTests` (19): fast-forward both ways; diverging SRAM keep-both on both devices + both resolutions; state LWW with loser backup on either side; blank SRAM; **offline queue survives relaunch**; connection drop mid-pass resumes sending only the remainder; rate-limit backoff recovers; gives up cleanly when staying offline; stale tag race; running game deferred; remote deletion never deletes local; corrupt download not written; quota exceeded; not signed in; settings LWW; three devices converge.
- `RomAndResumeTests`: chunk plan; Apple TV standalone download; **download resumes after dropped connection (no partial ROM exposed)**; upload resumes skipping existing parts, manifest last; corrupt part rejected; missing manifest; Continue shelf (newest across devices, local newest, incompatible core falls back, same bytes, unknown game, stale cutoff); lazy state download (`eagerStateLimit`, `fetchNow`) over a shared folder store.

- `HandoffTests` (32): upload cadence, push coalescing, subscription re-verify, pre-fetch plan, the Continue offer, session ownership (including the race where the sender keeps running), the receiver's wait, and two engines on one cloud for hand-off, play-here-instead and offline-on-both-sides (nothing lost, losers in Backups).

Not covered by automated tests (need a signed iCloud device): the CloudKit-specific mapping in `CKCloudStore` (including the subscription), SwiftData mirroring, Handoff delivery, push-driven wakeups.

## Known gaps / decisions for the owner

- Per-core-version state pinning: `coreTag` is the core id until cores publish versions.
- Push: a CloudKit zone subscription now exists (see Seamless hand-off). Not proven on a real device or on Apple TV; the app polls every 30 s while open and idle wherever push has not been seen.
- Library-row sync is whole-record last-writer-wins (a SwiftData/CloudKit limitation).
- Hardcore RetroAchievements (sibling work) must refuse to load a state that arrived via sync; the `SyncHooks.stateLoadable` gate is the place.
- Slot thumbnails are not synced (only the auto state's shelf thumbnail).
- Not verifiable from here: the Production CloudKit schema must contain the SwiftData-generated `CD_customCoverData` asset field (deploy the Development schema in the CloudKit Console after the first run of this build); until then chosen covers fall back to the automatic art lookup above.

## Backend seam (`SyncBackend`)

`Sources/Sync/Core/` imports only Foundation. All vendor code sits behind `protocol SyncBackend`
(`SyncProtocols.swift`): `fetchChanges(since:)` (opaque change token, nil = full listing), `download`,
`upload(entry, data, expectedTag)` (compare-and-swap on the backend's per-item tag), `delete`, and named ROM-part
blobs (`partExists/downloadPart/uploadPart`). Implementations: `CKCloudStore` (CloudKit), `FolderCloudStore`
(plain folder, also the `--sync-folder` dev lane), `FakeCloud` (tests). The merge planner, ledger, ROM chunking,
resume points and conflict policy are backend-agnostic. Item keys (`ItemID.raw`: `<uuid>.sram`, `.sram.alt`,
`.slot.N`, `.auto`, `settings.<key>`) and `SyncEntry` fields are the cross-platform file layout contract.
A second backend (e.g. an Enter Space folder mirror for Android/Windows/Linux) only has to implement `SyncBackend`.

## tvOS account detection and settings sync

`ubiquityIdentityToken` belongs to iCloud Drive, which tvOS lacks, so on Apple TV the account is read from CloudKit (`CloudAccount`) and drives `SyncConfig.cloudKitAvailable`. App preferences travel through iCloud key-value storage (`SettingsSync`, allowlist in `SettingsSyncPolicy`), and the RetroAchievements token through iCloud Keychain, on all platforms. All of it stays in the owner's own iCloud account.
