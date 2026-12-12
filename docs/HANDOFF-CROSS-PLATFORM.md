# Hand-off across platforms: Android, Windows and Linux joining the Apple hand-off

Status: design only (2026-12-12). Nothing here is built. It follows the Apple work in [SYNC.md](SYNC.md) (Seamless hand-off): picking up a game on another Apple device from the exact state, through the user's own iCloud, with no server of ours.

## The constraint that shapes everything

Apple hand-off works because iCloud is the user's own storage and Apple delivers the push. Android has no such account in Parlor ("no sync at all by design", [PARITY-ANDROID.md](PARITY-ANDROID.md)), Windows and Linux have only the folder mirror ([PARITY-DESKTOP.md](PARITY-DESKTOP.md), [MIRROR.md](MIRROR.md)), and the rules are: no server of ours that holds user data, no accounts, the relay keeps no logs ([REMOTE-SEAT.md](REMOTE-SEAT.md), Tether `SECURITY.md`), nothing the user imports is uploaded, never games.

## A second constraint nobody should skip: a save state is not portable by default

A save state is pinned to the core build that wrote it (`coreTag`). The netplay allow-list already records that only some cores are proven identical across platforms (`verified` versus `same_build`, and Android has no evidence yet, [PARITY-ANDROID.md](PARITY-ANDROID.md), Netplay gaps). So for any option below:
- Battery saves (SRAM) are portable and travel everywhere.
- A resume state travels only between builds that can load each other's states. Until a core has golden-hash evidence for the pair, hand-off falls back to "continue from the battery save" and says so (the receiving app already refuses a mismatched tag and starts from SRAM; `SavePrep` shows the reason).
Which cores get a cross-platform state guarantee is an evidence task (run the same state through both builds in CI, as the netplay allow-list does), and the owner decision below.

## The three options

### A. A folder the user chooses (Enter Space, any synced folder) through `parlor-mirror`

What exists: the format and the Rust crate, the Apple backend (`MirrorStore: SyncBackend`), Windows/Linux "Across platforms" in Settings (saves, three slots, auto state, library list; five-minute cadence and after a game; passphrase in the credential store). What is missing for Android: the JNI shim over the C ABI (about 80 lines, documented in MIRROR.md), a `Storage` over the Storage Access Framework (`DocumentFile`; SAF folders are not plain paths) or a local cache folder an Android Enter Space syncs, the Keystore-held passphrase, a settings screen, and the three-way merge, which lives in Swift (`SyncEngine`) and should move to Rust (about 250 lines, MIRROR.md "What remains") so Android and desktop share it. For hand-off proper it also needs the same pieces as Apple: a prompt upload cadence (20 s plus pause/background/exit), `sessionStartedAt` in the record (the mirror record has room; an item field, not a format bump), the ownership rule and a "Continue on this device" card.
- Latency: set by the folder's own sync client, seconds to minutes, not by us. Desktop could watch the folder (file events) instead of polling.
- Setup: the user picks a folder and sets a passphrase on every device: real friction, but one time.
- Privacy: nothing leaves the user's own storage; encrypted client-side (Argon2id, XChaCha20-Poly1305); no new infrastructure; no relay.
- Cost: none to us. Works offline-then-later (asynchronous), which is what makes a "Continue playing" shelf possible.
- Apple link: an Apple device with the mirror turned on is the bridge (CloudKit to folder), already built; an Apple device without it stays iCloud-only.
- Risk: cross-platform state compatibility (above); folder providers' placeholders and conflicted copies are handled by the format.

### B. An end-to-end encrypted, user-keyed blob store on the Tether relay

Idea: a Durable Object per user key keeps the newest encrypted auto state for a short time; every platform, Apple included, pushes and pulls it, giving the Android/desktop users a zero-setup shelf.
- Against the rules as they stand: the relay "stores nothing, logs nothing; rooms vanish when the last peer leaves" (relay README, `SECURITY.md`, `observability` off). Blob storage is the first thing the relay would keep, so it changes the privacy statement, the audit (`SECURITY-AUDIT.md`) and the store privacy answers (Play Data safety: today "no network except what a feature declares"). It stays ciphertext only, but it is still user content on our infrastructure, which this project has avoided on purpose ("no server of ours").
- Needs an identity without accounts: a random user key shown once and carried to each device by QR (like a seat link secret), key loss means loss of access, abuse and quota control per key, a hard size cap (states are 0.3 MB for most cores, over 100 MB for PSP, so a cap of a few MB means PSP never travels), a retention limit (for example 24 h, enforced by a Durable Object alarm) and rate limits (the relay already has per-IP limits). It must be opt-in, off by default, and must refuse anything that looks like a game (cap and a signed envelope type).
- Free plan: Durable Object SQLite storage and request limits apply; a pull per device per minute from many users adds up; the existing note about the free plan's session-hour budget in NETPLAY.md applies to anything that raises traffic.
- Gain: genuinely seamless and works across every platform including Apple (a third path next to iCloud); latency is a second or two.
- Cost: the most new surface (relay endpoints and tests, key handling, retention, abuse handling, a privacy-policy and store-form change on every platform) for the least reuse.

### C. Direct device-to-device transfer over the existing Tether peer link, no storage

Idea: "Continue on another device": the sending device shows a QR and a short room code; the receiving device scans or types it; the two join a relay room exactly like a netplay or seat invite, and the sender pushes the newest auto state, the battery save and the thumbnail, end-to-end encrypted with a key that rides in the QR fragment (the same pattern as `/seat/?c=CODE#s=SECRET`, so the relay never sees plaintext or the key). The relay forwards opaque messages and stores nothing; the room vanishes when they leave. No ROM travels: the receiver must already own the game (library row matched by CRC and system), otherwise it says which game to import first.
- Fastest to build: every platform already has the relay client (TetherKit on Apple, `netplay/Relay.kt` on Android, the Rust netplay crate on desktop), the QR show and scan exist on Android and Apple, and the invite parsing and deep links are shared. New: one message type, chunking (relay limit 16 KB per message and 40 messages per second per peer, so about 0.6 MB per second after base64; a 1 MB state is about 2 s, an 8 MB state about 15 s), the encrypt/verify envelope, a screen on each side.
- Larger states: later, over WebRTC data channels using `parlor-remote`/str0m with the relay as signalling only (NETPLAY.md option B); not needed for the first version (cap the first version at about 8 MB and fall back to SRAM above it).
- Privacy: nothing stored anywhere, no logs, no account, no folder; both devices must be online together. Quota: a transfer is seconds, not session-hours.
- Not seamless like Apple's shelf: it is a deliberate action each time ("Continue on another device"), both devices must be present, and nothing is waiting on the other device later. It does give the "right now" hand-off, in both directions, between any two platforms including Apple, which A cannot (A has no Apple-to-Apple benefit and is asynchronous).

## Comparison

| | A. Folder mirror | B. Relay blob store | C. Direct over the peer link |
|---|---|---|---|
| New infrastructure | none | yes (storage on the relay) | none |
| Breaks "relay stores nothing" | no | yes | no |
| Setup per device | pick folder + passphrase | scan a user key once | none (scan per transfer) |
| Asynchronous (shelf, "continue later") | yes | yes | no |
| Latency | sync client's (seconds to minutes) | 1-2 s | 2-15 s transfer, after the scan |
| Reaches Apple-to-other | via an Apple device running the mirror | yes | yes |
| Large states (PSP) | yes (64 MiB cap per item today) | no (cap) | not first version |
| Already built | format, crate, Apple backend, desktop settings | nothing | relay clients, QR, invite links |
| Android work | JNI, SAF `Storage`, merge in Rust, UI, Keystore | client + UI | client + UI (small) |
| Rough size | 2-3 weeks (Android is most of it) | 3-4 weeks plus audit and store-form changes | 1-2 weeks |

## Recommendation

Ship **C first**: it is the only option that works today between every pair of platforms with no storage, no account and no change to the privacy story, and it reuses code that already exists on all four. Then build **A** properly for the asynchronous shelf on Android, Windows and Linux (the Rust merge, the Android SAF `Storage`, file-watch plus the 20 s cadence, the ownership rule), because it is the only route to "Continue playing" that does not put user data on our servers. Do **not** build B unless the owner decides a zero-setup shelf is worth putting (encrypted, expiring) user data on our relay; if so it must be opt-in, capped and re-audited first.

Order of work for C: (1) the envelope and chunking in the shared Rust netplay crate with a test over the real relay (like the netplay lane in `android-qa.yml`); (2) the state-compatibility gate (which cores may send a state; others send SRAM only); (3) Apple and desktop UI ("Continue on another device" in the pause menu and on a game), then Android; (4) CI: two stand-in peers through the deployed relay, as the netplay lane does.

## What the owner must decide
1. Cross-platform save-state policy: which cores may hand a state across platforms (needs evidence per core and pair), and whether everything else falls back to the battery save with a clear message.
2. Whether Apple devices take part in C (a hand-off from iPhone to an Android phone) or C is only for Android, Windows and Linux among themselves.
3. Whether a relay blob store (B) is acceptable in principle. The recommendation is no.
4. For A: whether Enter Space is the suggested default folder, and whether the passphrase step is acceptable on Android, where the user has no keyboard-first flow.
5. The size cap for C's first version (suggested 8 MB) and whether PSP-class states wait for the WebRTC follow-up.

## Not verified
Everything above is design. The relay limits are from the relay README (16 KB per message, 40 messages per second per peer, 8 peers); the transfer times are arithmetic from them, not measured.
