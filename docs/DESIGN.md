# Parlor: design

> "Parlor" is a **placeholder name** (a parlor is where friends gather to play). Free, open-source, ad-free retro game player for iOS, iPadOS, macOS and tvOS (Android later), built around playing together. Nothing is bundled but original skins and a handful of freely licensed homebrew. Evidence for every claim below is in [research/](research/) and [CORES-LICENSING.md](CORES-LICENSING.md).

## Owner decisions needed (top of the doc, nothing is blocked on them yet)

| # | Decision | Recommendation | Needed by |
|---|---|---|---|
| 1 | **App name** (and domain, bundle ID). Avoid console names/trademarks; check "Parlor" for App Store/trademark clashes. | Parlor works; or pick something else. | Before Phase 1 / TestFlight |
| 2 | **App license.** DECIDED 2026-12-03: Manic EMU-style copyleft. **AGPL-3.0-or-later** for all app code (Manic EMU is AGPL-3.0; Provenance uses a BSD-3-style license plus a name/logo clause, which we did not choose). Matches Tether (AGPL) and covers the signaling server. Files: `LICENSE`, `THIRD_PARTY_NOTICES.md`, `ANTI_PIRACY.md`, `CONTRIBUTING.md` (DCO + App Store distribution grant). Still open: lawyer review of the App Store grant wording before first submission. | Done; lawyer pass before submission | Before App Store |
| 3 | **Wave 1 systems** | NES, SNES, GB/GBC/GBA, Atari 2600/7800/Lynx, PC Engine, PS1. Then DS, PSP, Genesis family. N64 experimental. | Before Phase 1 |
| 4 | **Sega scope.** Both mainstream Sega cores are non-commercial. | Hold Sega until BlastEm (or another clean core) is validated; do not block launch on it. | Phase 1 |
| 5 | **Monetization.** Free + open source. Optional tip jar would be fine with all recommended cores; an IAP would still be fine. | Free, no IAP at launch. | Before submission |
| 6 | **Create the GitHub remote** (repo is local only). | Push when you say so (your rule: new remotes need your go-ahead). | When ready |
| 7 | **Apple dev account/signing** for tvOS+iOS+macOS bundle IDs, CloudKit container, App Group. | Create under your team. | Phase 1 |
| 8 | **tvOS Siri Remote policy.** Can tvOS require a game controller? Only 2016 sources found. | Support Siri Remote for menus; require a controller for play unless App Review says otherwise. | Phase 4 review |
| 9 | **Artwork source posture** (libretro-thumbnails is unlicensed community art). | On-demand, user-initiated fetch, never bundled; optional ScreenScraper account. | Phase 1 |

## 1. Goals and non-goals

**Goals:** polished native UI (Manic EMU-level), instant play on every Apple device, play with friends with near-zero running cost, works offline, all your data yours (CloudKit private DB).

**Non-goals:** bundling or downloading games/BIOS; in-app ROM search; streaming from our servers; JIT-dependent systems on the store build; accounts of our own; ads/tracking.

## 2. Architecture

```
┌───────────────────────── SwiftUI app (iOS/iPadOS/macOS/tvOS) ──────────────────────────┐
│ Library · Player · Skins/Touch · Controllers · Settings · Netplay UI · Achievements     │
├────────────────────────────── Swift services layer ────────────────────────────────────┤
│ LibraryStore (SwiftData+CloudKit) · SaveStateStore · ArtworkService · SkinStore         │
│ CheatStore · RAClient (rcheevos) · Session (Tether) · SyncService (CloudKit)            │
├───────────────────────── ParlorHost (Rust, C ABI via UniFFI/cbindgen) ─────────────────┤
│ libretro frontend: load core, env callbacks, input, serialize ring, run-ahead,          │
│ rewind, fast-forward, resampler, video frame handoff, tether-core GameCore adapter      │
├──────────────────── Cores (C/C++ libretro, one embedded framework each) ───────────────┤
│ mesen · bsnes · mgba · melonds · pcsx_rearmed · ppsspp · stella · handy · …             │
└─────────────────────────────────────────────────────────────────────────────────────────┘
          Renderer: Metal (MTKView/CAMetalLayer) · Audio: AVAudioEngine · Input: GameController
```

### 2.1 Core host: Rust over the libretro ABI

- A Rust crate `parlor-host` implements the libretro **frontend** side: environment callback table, core options v2, input bitmask, memory maps, serialization, content loading from file/memory, system/save directories.
- libretro's header is MIT, so using the ABI is license-clean; each core stays its own library.
- **Cores are separate dynamic frameworks inside the app bundle** (`Frameworks/<core>.framework`, signed with the app), loaded with `dlopen` by bundle path. This is what RetroArch does on the store and satisfies 2.5.2 (code ships in the binary, not downloaded). Cores export `retro_*` symbols, so they cannot be statically linked together without prefixing; frameworks avoid that and keep GPL cores separated from our code for the source-offer story.
- tvOS/iOS builds of cores come from libretro's own Apple recipes where they exist (mGBA, melonDS, PCSX-ReARMed interpreter, PPSSPP, Mupen64Plus-Next, DeSmuME, FCEUmm, Nestopia, Stella, Beetle PSX); others (bsnes, Mesen, SameBoy, BlastEm) need our own CMake/Makefile targets and are built by us in CI.
- Android reuses `parlor-host` (Rust → JNI via UniFFI) and the same cores as `.so`. Web guests (spectators/netplay) use WASM builds of rollback-friendly cores only.

### 2.2 Video: Metal, and the libretro HW-render gap

- libretro defines HW contexts for OpenGL, GLES, Vulkan, D3D; **there is no Metal context** (verified in libretro.h). Therefore:
  1. **Software-framebuffer cores** (all 8/16-bit, GBA, PS1 software path, melonDS software, PPSSPP is the exception) hand us a pixel buffer; we upload to a `MTLTexture` and render with our shader pipeline. This is the common path and gives us full control.
  2. **GL cores** (N64 GLideN64, PSP PPSSPP; as built, 2026-12-03): the host owns a headless GL context (`crates/parlor-host/csrc/parlor_gl.m`: EAGL ES 3 on iOS and tvOS, CGL core 4.1 on Mac), implements `SET_HW_RENDER` and friends, lets the core draw into an FBO and reads the picture back into the same BGRA frame the software cores produce, so the Metal renderer and every shader pass are unchanged. No Vulkan, MoltenVK or ANGLE: PPSSPP and Mupen64Plus-Next both have GLES paths. The readback costs about 2 ms a frame at 640x480; the zero-copy upgrade is an IOSurface-backed colour attachment shared with Metal (`CGLTexImageIOSurface2D` / `EAGLContext.texImageIOSurface`), only worth doing if profiling on a device says so. The GL context is released after every host call so the emulation thread owns it. Vulkan cores (ParaLLEl-RDP, melonDS-DS compute) stay out.
- **Shader pipeline** (`Renderer/`): pass-based like slang/librashader. Passes: integer/fractional scaling with sharp-bilinear, xBR/ScaleFX/HQ-like upscalers (own MSL implementations; do not copy GPL shader presets without checking), CRT (scanlines, shadow-mask, curvature, bloom), LCD grid (GB/GBC/GBA ghosting), per-system color correction (GBC/GBA gamma). Presets are JSON, user-selectable per system. Evaluate [librashader](https://github.com/SnowflakePowered/librashader) (MPL-2.0, Rust) to run existing slang presets via a Metal backend; check preset licenses individually.
- Output to the display: ProMotion/`CADisplayLink` sync, frame pacing tied to audio clock, optional BFI/VRR; external display and **AirPlay** use the system mirroring/`UIScreen`/`UIWindowScene` for the game view only (controls stay on the device).

### 2.3 Audio

`AVAudioEngine` with a ring buffer; cores push batches at their native rate, resampler (Rust, linear→sinc) adapts to the device rate with dynamic rate control driven by buffer fill (RetroArch-style) so video can stay vsync-locked. Bluetooth latency compensation option. Muted during rollback resimulation.

### 2.4 Input

- **GameController framework**: up to **8 simultaneous controllers** (iOS 14+/tvOS support multiple), per-player port assignment UI, per-system remapping profiles saved per controller model, hot-plug, Switch/Xbox/PS/MFi/Backbone, rumble via `GCDeviceHaptics`, motion where cores support it.
- Normalize to libretro `RETRO_DEVICE_JOYPAD` bitmask + 4 analog axes (fixed width, also the netplay wire format).
- **Touch controls** are skins (below). Keyboard (macOS/iPad) and pointer (DS touch screen, lightgun) mapped to the appropriate device.

### 2.5 Touch skins and Delta compatibility

- `.deltaskin` is a ZIP with `info.json` (name, identifier, gameTypeIdentifier, debug, representations {iphone/ipad × standard/edgeToEdge/splitView × portrait/landscape}: assets (PDF resizable or PNG), items (inputs, frame, extendedEdges, thumbstick), screens (inputFrame, outputFrame, filters), mappingSize, translucent). The format is publicly documented by the Delta community.
- **Legal posture:** Delta is AGPL-3.0, but its DeltaCore (parser) has **no license (all rights reserved)**, so we write a **clean-room parser from the public docs** and never copy their code. Reading a file layout for interoperability is low risk; Manic EMU already does it. We **import only user-supplied skins** and **bundle only original skins we draw**. No catalog, no mirroring of community skins (the gallery states no license and "I do not own any skins"). Mentioning "supports .deltaskin files" is fine; do not use Delta's name/branding.
- Our own skin superset: same JSON with extra optional keys (haptics, per-control opacity, fonts), additional game type ids (PS1, PSP, Atari…), and a visual skin editor in a later phase.

### 2.6 Saves, states, continuity, sync

- **Battery saves** (SRAM/memory cards) and **save states** are files in the app container with per-game folders. **Automatic save state** on backgrounding/quitting and every N minutes (ring of 3), thumbnail captured for the resume card. "Resume where you left off" is the default tap action.
- **Continuity across devices:** CloudKit private database for library metadata, saves, states and settings (see below). **NSUserActivity Handoff** carries `gameID + stateID + frame time` so a Mac/iPad/Apple TV can pick up the same game; state files are made portable by pinning the core build version in the state header and refusing/migrating mismatches. Controller-only resume on Apple TV: launch from Top Shelf "Continue Playing".
- **CloudKit** (private DB, no server of ours): `Game`, `SaveSlot`, `SaveState` (CKAsset), `Settings`, `Skin` metadata records; ROM files themselves sync via **iCloud Drive document container** (user's own files, never ours) so tvOS works standalone. Conflict policy: newest-wins for states; for battery saves keep both and prompt. Fully functional offline; sync is opportunistic.
- No Parlor account, no analytics; crash logs only via Apple.

### 2.7 tvOS, AirPlay, macOS

- tvOS is first-class: Top Shelf extension, focus-driven library, controller-only play, 8 controllers, iCloud library. App Store review requires touch-free controls; tvOS has no touch overlay so skins are not used.
- **AirPlay**: mirror or extended display; render game-only on the external screen.
- macOS: native Mac app (not Catalyst), keyboard/mouse, JIT-enabled build flag (hardened runtime `allow-jit`) for N64/DS/PSP dynarec, Metal on Apple Silicon only (Intel dropped, per portfolio rule).

### 2.8 Library, metadata, artwork

- **Import:** Files picker, drag/drop, share sheet, iCloud Drive folder watching, zip/7z extraction, multi-disc `.m3u` handling, CHD for PS1. System detected by extension + header; duplicates by hash.
- **Identify:** CRC32/serial hash → runtime-downloaded libretro-database RDBs (CC-BY-SA-4.0, attributed) → canonical name/region/year. Same hash feeds RetroAchievements.
- **Artwork:** on demand, user-initiated fetch from libretro-thumbnails (no license; art belongs to publishers; never bundled or re-hosted); optional user ScreenScraper account (content is CC-BY-NC-SA, **needs our devid and a user account**; off by default). IGDB is free for non-commercial use under Twitch terms but needs a client secret (cannot ship a secret in an open-source app: skip). TheGamesDB, Giant Bomb, MobyGames terms could not be read: skip. User can replace any cover from Photos/Files, and edit title/year/genre/notes/tags. Generated placeholder covers keep it usable offline.
- **Display modes:** grid, list, shelf, cover-flow-style carousel (tvOS), per-system sections, recently played, favorites, collections, sort/filter, size slider, titles on/off. Search and Spotlight indexing.

### 2.9 Cheats

- Code types per Delta source: NES Game Genie; SNES Game Genie/Pro Action Replay; GB/GBC Game Genie/GameShark; GBA Action Replay v1/v3 + GameShark (CodeBreaker partially unverified); Genesis Game Genie/Action Replay; N64 GameShark; PS1 GameShark; DS Action Replay. Apply through libretro `retro_cheat_set` when the core implements it, otherwise a memory-poke fallback for cores exposing `RETRO_MEMORY_SYSTEM_RAM`.
- **Database:** libretro-database `cht/` (CC-BY-SA-4.0 repo, community-scraped codes). Download per game on demand, cached; never bundled. Users can add/edit codes. Cheats disable when RetroAchievements hardcore is on. (Legality: *Lewis Galoob v. Nintendo*, 9th Cir., held private Game Genie use is fair use.)

### 2.10 RetroAchievements

- **rcheevos** (MIT, no networking) via `rc_client`; we supply HTTP, hashing and memory reads. Needs a unique user agent. Hardcore mode blocks save-state loading, cheats, rewind and slow-motion; casual mode allowed. Official hardcore approval process exists (public for six months, contact RAdmin). A free app with non-commercial cores is an auto-fail for them; we use none.
- Delta ships RA on the App Store, so this is review-safe. Hash logic shares the library hashing pass.

## 3. Remote play (netplay) on Tether

Design target: **zero marginal operating cost, no logging, no accounts**. Full research: [research/netplay.md](research/netplay.md).

### 3.1 Which cores get which mode

| Mode | Cores | Why |
|---|---|---|
| **Rollback** (GGRS-style, input delay 2-3f, max prediction 8f) | NES, GB/GBC, GBA, SNES, Genesis family, PC Engine, Atari, Lynx | Small states (≈5 KB-0.5 MB, **estimates: measure `retro_serialize_size`**), integer/soft-float, must resim up to 8 frames in a 16.7 ms budget (9× realtime), which all of these can do on a phone |
| **Lockstep** (fixed 3-4 frame input delay, resync by snapshot) | PS1, DS | States 3-6 MB; rollback is marginal on phones; melonDS and Dolphin ship delay-based sync |
| **Host-streaming** (host encodes H.264 → WebRTC video track; guests send inputs) | N64, PSP, anything JIT/GPU-state-heavy, plus any core guest cannot run | Hosts should be Mac, iPad or Apple TV; thermals make iPhone a poor host for heavy cores |
| **Spectate** | all | Input stream + starting snapshot; tiny bandwidth |

Cross-platform determinism is an **allow-list per core**, proven the way Tether proved Tri-Add: scripted input for N thousand frames on each platform, compare per-frame state hashes (CI gate). Build rules for netplay cores: `-ffp-contract=off`, no x87, canonical (zero-padded) serialization, same core version on both peers, **refuse mismatched ROM hash** (RetroArch only warns). The Tether `pow` 1-ulp lesson applies to any core calling libm in simulation; those cores are not on the allow-list until proven.

### 3.2 Transport (all P2P)

- **WebRTC data channels** (unreliable-ordered for inputs, reliable for snapshots/control). STUN: `stun.cloudflare.com:3478` (free, unlimited) with Google's as backup.
- **TURN is optional fallback:** Cloudflare Realtime TURN gives 1,000 GB/month free then $0.05/GB; data-channel-only sessions are ~100× cheaper than video, so the free tier is generous. Users can supply their own TURN. Relay share historically ~15-22% (2016 data, re-measure).
- **Signaling:** one tiny Cloudflare Worker + Durable Object (SQLite-backed, allowed on the Workers Free plan; free limits 100k requests/day and 13,000 GB-s/day; incoming WebSocket messages bill 20:1; ≈20k sessions/day by our estimate), or the same code as a small Go/Node binary on the NAS. It only forwards sealed SDP/ICE blobs, keeps nothing after connect, and **logs nothing** (Workers Logs/observability disabled, no analytics bindings), matching the no-logs rule from Haven.
- **Invite flow:** host makes a short room code and a 128-bit secret; link `https://<domain>/join/<room>#<secret>` (fragment never reaches a server), also QR / Messages / SharePlay. SDP is sealed with a key derived from the secret, so the signaling server cannot read it and DTLS fingerprints are pinned; both sides close signaling once the channel opens and the room is destroyed.
- **Apple-only extras:** GKMatch/GroupActivities (SharePlay) for FaceTime sessions; Network.framework + Bonjour for zero-server LAN. Neither reaches Android/web, so WebRTC is the baseline.
- **WebRTC stack (open question):** the prebuilt Google WebRTC package covers iOS/macOS but **not tvOS**. Candidates: libdatachannel (MPL-2.0, C++, Apple+Android; tvOS needs our own build), str0m/webrtc-rs (Rust; no TURN in str0m). Prefer a Rust sans-IO stack inside `parlor-host` so it is the same code on every platform including WASM; spike in Phase 3 before committing.

### 3.3 Tether integration

Wrap a libretro core as `GameCore`: `step` = `retro_run` with the input bitmask, `snapshot` = `retro_serialize`, `restore` = `retro_unserialize`, `state_hash` = hash of serialized bytes (or RAM-region hash for big states). Gaps in the current trait that must change first (all in `Tether/crates/tether-core`, owner is us):

1. Render-free resimulation (`StepMode::{Live,Resim,Headless}`; libretro `GET_AUDIO_VIDEO_ENABLE` ⚠ verify).
2. Caller-provided event sink instead of `Vec<Event>` per step.
3. Fixed-width `Copy+Eq+Default` input with encode/decode and a `predict()` hook.
4. `snapshot_into(&mut buf)` and a preallocated ring (≈10 buffers), no per-frame malloc.
5. `Result<(), RestoreError>`.
6. Cheap partial/region hash with a full hash every K frames.
7. `frame()`, `core_id()`, `determinism_class()` so the session picks rollback/lockstep/stream.
8. ROM-hash identity in `Config`.
9. A generic `sync_test` harness as a CI gate (run frame, save, load, re-run, compare hashes).
10. Fast-forward/headless catch-up for late join and spectators.

Session layer: `Session<G>` modes `Rollback | Lockstep | HostStream`, a `Transport` trait with WebRTC, GKMatch, LAN and (for Haven reuse) iroh adapters. Prefer building rollback on **GGRS** (Rust, MIT/Apache) rather than hand-rolling; Tether's trait maps onto GGRS save/load/advance. Desync: exchange `(confirmed_frame, hash)` every 30-60 frames; on mismatch push a host snapshot and show it in the UI. Late join: zlib snapshot then input stream. Libretro cores are single-instance per process (global state), so run-ahead second instances need a duplicated framework copy.

## 4. Feature roadmap

| Area | Features |
|---|---|
| Play | Auto-save/resume, save states (slots + thumbnails), rewind, fast-forward, slow-mo, run-ahead (8/16-bit cores), screenshot/record, disc swapping, per-game core and options, per-game shader |
| Controls | 8 controllers, remapping, rumble, touch skins with haptics, Delta skin import, skin editor (later), Siri Remote menu navigation |
| Library | Grid/list/shelf/carousel, collections, search, Spotlight, artwork fetch + manual art, metadata editing, hash ID, duplicate detection |
| Social | Remote play, spectate, invite links, voice via SharePlay/FaceTime (no in-app voice), shared leaderboards via RetroAchievements |
| Cloud | CloudKit saves/states/library, iCloud Drive ROM container, Handoff, tvOS standalone |
| Achievements | RetroAchievements (rcheevos) incl. hardcore mode |
| Cheats | libretro-database + user codes |
| Polish | Haptics, animations, accessibility (VoiceOver, Dynamic Type, reduce motion), localization (9 languages like other portfolio apps), widgets/Top Shelf/Live Activities for resume |
| Android (later) | Shared `parlor-host`, Compose UI, same signaling/netplay |

**Polish bar (Manic EMU parity):** every screen has a designed empty state; library and player share the same glass/blur design language; no yellow/gold accents anywhere; 60/120 fps UI; offline everything; the first-run flow ends with a playable homebrew game with no import required.

## 5. App Review plan

**Guideline 4.7 (read 2026-12-02):** retro game console and PC emulator apps may offer to download games; the developer is responsible for all such software; 4.7.1–4.7.5 add: content filtering/report mechanism, no extending native APIs, no sharing permissions, **an index of software with universal links**, and an age-restriction mechanism. Apple's text is written for software "offered in your app"; whether it applies to purely user-imported libraries is ambiguous: ask in the review notes and use App Review's one-on-one consult. Also 2.5.2 (no downloaded executable code → cores bundled) and 5.2.1/5.2.2 (IP; documentation on request).

**Real-world outcomes:** Delta approved 2024-04-17 (names consoles in its description, rated 4+); RetroArch (GPL-3.0) and PPSSPP approved May 2024; Manic EMU, Gamma, Folium listed; iGBA removed as a copycat; Bimmy pulled by its author, not rejected; PPSSPP's built-in Homebrew Store drew an Apple copyright complaint; PPSSPP Gold was rejected under 4.1/4.3/5.2.2 and Apple asked to remove "PSP" from metadata or give written proof of rights; one dev's no-ROM NES/GB/GBA emulator was rejected "appears to contain copyrighted video game files" and Apple offered a consultation. Outcomes are inconsistent per reviewer. We found no Nintendo action against any iOS emulator; the Yuzu settlement concerned Switch key circumvention, which we do not do.

**Mitigations:**

- Original name and metadata; **no console trademarks in name, subtitle, keywords or screenshots**; a short factual "compatible with" system list in the description only; trademark disclaimer line like PPSSPP's.
- **No ROMs, no BIOS, no ROM search, no web view to ROM sites, no in-app download.** User import only. No "homebrew store" unless every title has a recorded license (this bit PPSSPP).
- Bundle at most a small **permissively licensed** demo set (below), each with license file in-app; otherwise supply them only in review notes.
- Rate honestly; because users can load arbitrary content, answer the age questionnaire conservatively and provide an age-gate in the library per 4.7.5 if Apple requires it.
- DMCA/takedown contact on the support page and in-app; one-page IP rights statement ready on request.
- Review notes template (from research): "Retro game emulator under 4.7. No commercial games, BIOS or firmware are included and there is no download or search. Users import their own files. For review we supply freely redistributable test files with licenses: …. Legal contact: … Documentation on request."
- Keep a single binary (the PPSSPP free-vs-paid split got different outcomes); join App Store Connect one-on-one consult before first submission.

**Review-safe content (verified at source):**

| System | Title | License |
|---|---|---|
| GB | **Tobu Tobu Girl** (S. Larsen) | MIT code, **CC BY 4.0 assets** (repo README read): best bundle candidate |
| GB | 2048gb, Tobu Tobu Girl Deluxe | zlib / MIT per Homebrew Hub metadata ⚠ confirm repo |
| NES | Cybercoaster | CC-BY-4.0 per database ⚠ confirm on author page |
| GBA | The Purple Night, The Hat Chooses the Wizard, Skyland | MPL-2.0 per database ⚠ confirm assets |
| Libretro-native | 2048 (public domain), Mr.Boom (MIT), Lutro engine (MIT) | per libretro info files |
| N64 / DS / PS1 / PSP / SNES / Genesis / 2600 | libdragon examples (Unlicense), BlocksDS invaders (CC0 source), PSn00bSDK (MPL-2.0), PSPSDK samples (BSD-style), PVSnesLib (MIT), SGDK (MIT), 2048-2600 (MIT) | **source only: we must build ROMs ourselves**; asset licenses not audited |
| Do not use | Nova the Squirrel (assets CC BY-NC-SA + restrictions), Dinothawr (non-commercial) | |
| No verified free ROM found | PC Engine, Atari 7800, Lynx games, SMS/GG, prebuilt Genesis/PS1 | build from SDK samples |

## 6. Phased plan

| Phase | Scope | Exit criteria |
|---|---|---|
| **0 – Spike** (started) | One libretro core (mGBA) loaded from the app bundle, software frame → Metal texture, AVAudioEngine audio, GameController input, bundled CC homebrew. iOS Simulator + a device. | A homebrew GB/GBA game plays with sound and a controller; frame time and serialize size logged |
| **1 – Library app** | Multi-core host, system detection, library UI (grid/list), import, artwork/metadata, save states + auto-resume, shaders v1, skin renderer + Delta import, settings; macOS + tvOS targets; first measurements for DS/PSP/N64/PS1 on device | TestFlight; ≥8 systems pass a Soren-style QA suite |
| **2 – Controls and polish** | 8 controllers, remap, haptics, rewind/FF/run-ahead, cheats, RetroAchievements, CloudKit sync + Handoff, tvOS Top Shelf, AirPlay | Continuity demo iPhone→Apple TV with controller |
| **3 – Remote play** | Tether trait changes + libretro adapter + sync-test CI; GGRS rollback for 8/16-bit; signaling Worker; invite links; spectate | Two phones + a Mac in a rollback session with desync-free 30-minute soak |
| **4 – App Store** | Licenses screen, review notes, IP statement, metadata, localization, lawyer pass, one-on-one consult | Submission |
| **5 – Heavy cores + streaming** | N64/PSP via ANGLE/MoltenVK, lockstep for PS1/DS, host-streaming for N64/PSP, wider systems | Per-system compatibility list published |
| **6 – Android and web guests** | Compose UI on `parlor-host`, WASM guests | Cross-platform session |

## 7. Risks

1. **GPL/App Store conflict** (core authors, not Apple, can object): permissive-first core choice, separate frameworks, lawyer.
2. **No JIT on store builds:** N64 weak, DS/PSP unmeasured. Honest labels, Mac JIT builds.
3. **Sega core gap:** non-commercial cores unusable.
4. **App Review variability:** the checklist above plus consult.
5. **tvOS WebRTC:** no prebuilt Google WebRTC for tvOS; Rust sans-IO stack is the plan.
6. **Savestate sizes/timings are estimates:** measure in Phase 1/3.
7. **Netplay determinism across architectures:** allow-list via golden-vector CI; never assumed.
