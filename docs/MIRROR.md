# Mirror: sync across platforms through a plain folder

Parlor's CloudKit sync ([SYNC.md](SYNC.md)) only reaches Apple devices. The **mirror** is a second, independent backend that writes the same synced data into an ordinary folder, for example a folder inside the owner's **Enter Space** storage. A Parlor on Android, Windows or Linux (or any other Apple device) that can see the same folder shares saves, states, settings and the library list. No server of ours is involved, and nothing is uploaded unless the user picks a folder.

> **Status, stated plainly.** The format, the Rust crate (`crates/parlor-mirror`), the CLI, the Apple backend and the Apple settings UI exist. **Parlor for Windows, Linux and Android-with-mirror do not exist yet.** The Rust host, cores and the mirror crate are portable; the missing parts are UI/shell for Windows and Linux, and the JNI glue plus a folder picker (Storage Access Framework) for Android. See "What remains" below.

## Why a folder, and what that forces

A synced folder (Enter Space, Dropbox, Syncthing, SMB share) is the worst possible database: no locks, no transactions, whole-file last-writer-wins, "conflicted copy" duplicates, files that appear half-written or as undownloaded placeholders, and device clocks that disagree. The format is built around that:

| Hazard | Design answer |
|---|---|
| Two devices write the same file | **Nobody ever writes a file another device writes.** Each device appends *immutable* files into its own `devices/<id>/` folder. |
| Conflicted copies (`x (conflicted copy).pmseg`, `x 2`, Syncthing/Dropbox variants) | Files are identified by **content** (device, sequence, record ids), never by name. A copy carries the same record ids, so merging is a set union and duplicates vanish. Reported in `verify`; the owning device removes its own copies at compaction. |
| Half-written / truncated files | Atomic write-then-rename locally; every file ends in a **SHA-256 trailer** and a declared length, so a half-synced file is detected without any key and skipped until it completes. A head whose data file is incomplete reads as a retryable error, never as a bad save. |
| Dataless placeholders (File Provider, OneDrive, iCloud) | Reads report **NotMaterialized** (Apple: `SF_DATALESS`). The Apple layer asks the provider to download (`startDownloadingUbiquitousItem` or a coordinated read), waits briefly, retries on the next pass. Play never waits. |
| Clock skew | Ordering uses a **Lamport clock** (`max seen + 1`), so a device with a wrong clock that edits *after* seeing another's change still wins. Wall-clock `modified_ms` is carried as metadata only. |
| Concurrent edits | Every reader computes the same head per item: the record with the highest `(lamport, device_id, record_id)`. The Apple `SyncEngine` then three-way-merges against its base, so diverged SRAM is **kept both** exactly as with CloudKit. |
| Two devices create the folder at once | Each writes a manifest (own salt/key). Readers load *all* `parlor-mirror*.json` files into a keyring; the smallest `folder_id` is canonical for new writes and every file stays readable. |
| Sync clients that add a BOM or CRLF | Manifest parsing strips a BOM and ignores line endings; everything else is binary with a checksum. |
| Third-party storage reads your files | Optional client-side encryption (below). |

## Layout (format version 1)

```
parlor-mirror.json              manifest (plaintext, small): format, version, folder_id, created, encryption params
devices/<device-id>/            one folder per device; only that device writes here
    0000000007-a1b2c3d4.pmseg   immutable segment: a batch of records (zlib-deflate then AEAD)
blobs/<xx>/<blob-id>.pmbl       content-addressed data (a save, a state, an artwork file), deflate then AEAD
parts/<xx>/<id>.pmbl            named chunks (reserved for opt-in game files; API exists, app does not use it yet)
```

Names are lowercase ASCII only (safe on case-insensitive filesystems). Dot-files are ignored (our temp files `.name.tmp-xxxx`, `.DS_Store`).

### Container

`magic(4: PMSG|PMBL) | version u8 | flags u8 (b0 encrypted, b1 deflated) | kid[8] | len u32 BE | payload | sha256(everything before)[32]`

`kid` is the first 8 bytes of SHA-256 of the encryption key, so a reader picks the right key from its keyring. Unknown newer versions are refused, never "repaired".

### Records

A segment's payload is JSON `{device, seq, records[]}`. A record is an immutable fact: *item X became version V (or was deleted)*:

`rid` (`<device>-<seq>-<n>`, globally unique), `item`, `op` (`put`/`delete`), `lamport`, `hash` (SHA-256 of the plaintext, what the engine compares), `size`, `modified_ms`, `device_id`, `device_name`, `platform`, `origin`, `core_tag`, `game_title`, `system_id`, `play_seconds`, `thumb_b64`, `blob`, `written_ms`.

Item ids are the same strings as the Apple `ItemID.raw`: `<gameUUID>.sram`, `.sram.alt`, `.slot.N`, `.auto`, `settings.<key>`; plus `library.<gameUUID>` (title/system/file name only) and `skin.<id>` (reserved; the skins session's wiring is not merged here).

Write order is **blob first, then segment**. A blob without a record is harmless garbage (collected after a grace period); a record can never be visible before its data exists locally, though a remote reader may see it earlier than the blob (reported as retryable).

### Deletes, compaction, garbage collection

- Delete = a tombstone record. A later put beats it (Lamport). Tombstones expire after 90 days at the owner's next compaction. A device offline longer than that may resurrect an item; it never deletes data locally (same rule as CloudKit: remote deletion never deletes local files).
- **Compaction** rewrites only the device's *own* segments into one, keeping only records that are currently heads (plus unexpired tombstones). The new file is written before any old one is removed, and only files it fully read are removed. Other devices' files are never touched (tested by byte comparison).
- **GC** removes blobs that no record references and that are older than a grace period (7 days by default), so an in-flight upload is never collected.

## Encryption

The folder sits on third-party storage, so Parlor encrypts **everything except the manifest** (the manifest holds only format version, folder id, and KDF parameters/salt).

- Key: **Argon2id** (default 64 MiB, 3 passes) from the user's passphrase and a random 16-byte salt; sub-keys by HMAC-SHA256 (`enc` for data, `name` for blob names).
- Cipher: **XChaCha20-Poly1305**, 1 MiB chunks, nonce = 16 random bytes + chunk counter, last-chunk flag in the AAD (truncation at a chunk boundary is detected).
- Blob names are `HMAC(name key, plaintext hash)`, so the storage provider cannot confirm that you hold a known ROM or save by hashing it. Item ids, game titles and device names live inside encrypted segments.
- A check value in the manifest gives "wrong passphrase" instead of a later failure.
- **The passphrase is never written to the folder, to iCloud, or to any service.** On Apple it is stored in this device's Keychain (`ThisDeviceOnly`, not synchronizable). Other platforms should use the Android Keystore / Windows DPAPI / libsecret. Losing it makes the mirror unreadable; local data is unaffected.
- Without a passphrase the folder is plaintext (compression only). The app warns in Settings.

What a storage provider still learns: that Parlor is used, the file count and sizes (padded only by compression), device ids (random hex) and write times.

## What is mirrored (size policy)

Default: library list (titles only), battery saves, save-state slots 1-3, the auto state, display settings. Per-item cap 64 MiB. **Game files (ROM/disc images) are never mirrored unless the user opts in**, and the Apple app does not offer that opt-in yet (the format's `parts/` store and `Policy.include_roms` exist; wiring `RomSync` to the mirror is future work). A game can be excluded (`Policy.excluded_games`). Content is deflate-compressed; only changed items are written (idempotent on content hash), so a sync pass uploads just new segments and blobs.

## Rust crate and CLI

`crates/parlor-mirror` (`cargo test -p parlor-mirror`): `Mirror::open`, `refresh`, `publish`, `read_blob`, `compact`, `gc_blobs`, `verify`. Storage is a trait (`Storage`), so hosts can supply their own (the tests wrap the real filesystem in a fault injector). The C ABI (`pm_*`, JSON in/out, in `ffi.rs`) is linked into Apple builds through `parlor-host`'s static library and declared in `parlor_host.h`.

`parlor-mirror-cli <inspect|verify|merge|read> <folder> [--passphrase P | --passphrase-env VAR] [--device ID] [item]`: `verify` exits 1 if a segment is bad or data is missing; `merge` compacts this CLI's own device and collects blobs. A Windows/Linux Parlor would link the same crate.

### Android (JNI), documented only

The Android spike lives on branch `claude/parlor-android-8e6a05`; nothing was committed there. To wire it: build `parlor-mirror` as a `cdylib`/staticlib for the Android ABIs next to the host library, and call the C ABI through a thin JNI shim:

```kotlin
object Mirror {
    external fun open(root: String, cfgJson: String): Long          // pm_open; 0 on error
    external fun refresh(h: Long): String                            // pm_refresh
    external fun heads(h: Long): String                              // pm_heads
    external fun put(h: Long, metaJson: String, data: ByteArray): String? // pm_put (null = conflict/error; pm_last_error)
    external fun read(h: Long, item: String): ByteArray?             // pm_read
    external fun compact(h: Long): Int
    external fun verify(h: Long): String
    external fun close(h: Long)
}
```

The shim is about 80 lines of `JNIEnv` marshalling around those calls. Android specifics: pick the folder with the Storage Access Framework (`ACTION_OPEN_DOCUMENT_TREE`). SAF folders are not plain paths: either bridge through a `Storage` implementation over `DocumentFile` (the crate's `Storage` trait is exactly this seam) or mirror through a local cache folder that Enter Space Light syncs. Keep the passphrase in the Android Keystore.

## Apple backend

`Sources/Sync/Mirror/`: `MirrorFolder` (Swift face of the C ABI, one serial queue, never on the main thread), `MirrorStore: SyncBackend` (the same seam CloudKit uses), `MirrorService` (schedules a second `SyncEngine` with its own ledger over the same local store), `MirrorUI` (Settings section). The merge engine is **not forked**: it is `Core/SyncEngine` unchanged, with the mirror head's record id as the optimistic-concurrency tag.

### Running next to CloudKit: the bridge

When both are on, this Apple device is the bridge. Both engines read and write one `FileLocalStore`:

- CloudKit pass downloads a change → local file changes → the mirror pass sees `local != base` and publishes it (and vice versa). Each `syncNow` schedules the other backend (`syncSoon`), only when something was actually downloaded, so it terminates.
- **Loop prevention** needs no flag on the data: each engine's ledger records the base hash it agreed on, and the mirror publish is idempotent on content hash (`Outcome::Unchanged`). An echoed change has the same hash, so nothing is written. Records also carry `origin` (the device that first produced the bytes) for diagnostics.
- With CloudKit off, the mirror works alone; with the mirror off, nothing changes.

### Choosing the folder

- iOS/iPadOS/macOS: `fileImporter(.folder)` returns a security-scoped URL; a bookmark is stored (`.withSecurityScope` on macOS) and access is held while the service runs. Any Files-app location works, including Enter Space's File Provider domain and iCloud Drive.
- **tvOS has no document picker.** The Apple TV is mirrored by an iPhone/iPad/Mac through CloudKit (the bridge). For development, `--mirror-folder <dir>` or `PARLOR_MIRROR_FOLDER` is honored on every platform. The Settings section on tvOS says this instead of offering a picker.
- Dataless files: handled as above. Recommended on Enter Space: **long-press the folder, Keep Offline**, so its files are present and reads never wait on the network.

### Settings UI

"Sync across platforms": toggle, status (up to date / waiting for files to finish downloading / offline with N queued / problem), folder, passphrase, what to include, Mirror now, Check folder, device list (name, platform, last write), counts, and a plain explanation. It is a thin view over `MirrorService`; colors use `Theme`, which the design session can swap.

## Enter Space integration (read-only findings, nothing modified)

From the Enter Space repo's docs and plists:

- On iOS/iPadOS/macOS its storage is a **File Provider domain**: it shows up in the Files app and Finder, so Parlor's folder picker can choose or create a folder there with no Enter Space code involved. Dataless placeholders and **Keep Offline** pins (`docs/KEEP-OFFLINE-FILE-PROVIDER.md`) behave as described above.
- It registers the URL scheme `enterspace://` (`CFBundleURLSchemes`) but exposes no documented route to pick or create a folder for another app, and no shared App Group for third-party apps (its App Group is private to its own extensions).
- **Enter Space Light** (Windows/Linux; free, GPL-3.0, `blaineam/enter-space-light`) mounts rclone remotes as drive letters or folders and syncs on a schedule; an Android Light (DocumentsProvider) is planned. So a Windows/Linux Parlor only needs to be pointed at a mounted path: the Rust `FsStorage` works as is. Rclone-mounted folders are slow on first read; the same Keep-Offline/VFS cache advice applies (full cache mode).

### Requests for the owner (Enter Space)

None are required: the folder picker works today. Optional niceties, written exactly:

1. A documented **`enterspace://pick-folder?callback=<url>&name=ParlorMirror`** (or an `NSFileProviderManager` helper) that creates `ParlorMirror/` in a chosen remote and returns it, so setup is one tap.
2. A way to **pin a folder to Keep Offline programmatically** (App Intent: "Keep folder offline") so Parlor can ensure its mirror stays materialized.
3. For Android Light: expose the same tree through a `DocumentsProvider` with `FLAG_SUPPORTS_WRITE | FLAG_SUPPORTS_RENAME`; Parlor needs write-then-rename within a directory.

## Tests

`cargo test -p parlor-mirror` (about 1 s): three simulated devices on one temp folder, each through its own fault-injecting view (an Apple-like device, an Android-like device whose clock is 3 days behind and whose listings come back in reverse order, a Windows-like device 2 hours ahead whose sync agent adds a BOM and CRLF to the manifest):

clock skew does not reorder causality; concurrent edits converge to one head; truncated segment ignored until healed; truncated blob is retryable, never handed out; dataless placeholders reported, play unaffected; conflicted copies detected, deduplicated and compacted away; BOM/CRLF manifest; encryption leaves no plaintext, item id or plaintext hash on disk and distinguishes wrong/missing passphrase; simultaneous folder creation with two salts reconciled; compaction never touches foreign files and GC respects its grace period; tombstones and optimistic concurrency; policy (ROMs, excluded game, slot limit, size cap); republishing identical bytes writes nothing (bridge loop break); newer format refused; a 60-round randomized chaos run with all faults converges and verifies healthy; the C ABI round trip.

Not covered by automated tests: the Swift layer against a real File Provider (needs a device with Enter Space), and on-device materialization behavior.

## What remains to build

- **Windows / Linux Parlor**: the Rust host, cores and mirror crate compile for desktop; missing is the app shell (window, input, audio, a library UI, a settings screen) and an `FsStorage`-backed mirror pass equivalent to `MirrorService` (the merge rules are in `SyncEngine`, currently Swift; porting the three-way merge to Rust, about 250 lines, is the recommended first step so desktop and Android share it).
- **Android**: JNI shim, SAF `Storage` implementation, Keystore passphrase, a sync worker.
- **ROM mirroring (opt-in)**, **skins** and **artwork** items, and per-game exclusion UI.
- Core-version pinning of states is shared with SYNC.md (`core_tag` is the core id).
- A `pm_`-level progress callback for very large first syncs.

## Owner decisions

1. Default Argon2id cost (64 MiB / 3 passes) is tuned for phones; raise it for desktops?
2. Allow a plaintext mirror at all, or require a passphrase? (Currently allowed with a warning.)
3. Port the three-way merge to Rust now (needed by every non-Apple Parlor) or later?
4. Opt-in ROM mirroring: yes/no, given quota and the anti-piracy posture in [ANTI_PIRACY.md](../ANTI_PIRACY.md).
5. Which Enter Space nicety (above) is worth building.
