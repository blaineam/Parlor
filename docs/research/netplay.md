# Emulator remote play (netplay) research, 2026-12-02

Legend: [V] = verified this session from the cited page. [U] = engineering knowledge NOT verified this session; confirm before relying on it. Several pages were truncated by the fetch tool, and some searches returned nothing; those gaps are called out in section 6.

## 0. Local context read
- Tether `GameCore` (crates/tether-core/src/lib.rs): `new(seed, Config)`, `step(&[SlotInput<Input>]) -> Vec<Event>`, `snapshot() -> Vec<u8>`, `restore(&[u8]) -> bool`, default `state_hash() = fnv1a64(snapshot())`. Doc: a core never touches clock/global RNG/network/renderer. README lesson: Apple libm vs WASM libm `pow` differ by 1 ulp (changed ~10% of rounds), fixed with generated tables.
- CROSSPLAY-AUDIT-2026-12-02.md: Zap `RealtimeProtocol` is the lockstep template; "Session: rollback or host-authoritative mode per game"; Transport adapters (GKMatch, iMessage, WebSocket, WebRTC); reuse the Haven no-logs relay pattern.
- Haven docs/ARCHITECTURE.md: transport ladder "nearby (MultipeerConnectivity) -> iroh QUIC -> relay"; connection relay is "a stateless dumb pipe that forwards encrypted QUIC/WebRTC"; `haven-net` (iroh), `haven-relay`, `haven-p2p` crates exist under Haven/core. Reuse: same ladder, same sealed-payload idea. Haven already ships iroh (QUIC + relay servers + hole punching) and may be the cheaper path than WebRTC for native-only; WebRTC is needed only for browser guests. (iroh was not researched here.)

## 1. Rollback / lockstep for emulators

### RetroArch netplay [V] https://docs.libretro.com/development/retroarch/netplay/
- Built on replay. Inputs arrive late; each client runs ahead on predicted/simulated remote input, and when real input contradicts the guess it rewinds to the last fully-synced frame ("other") and replays. Ring buffer tracks self / unread / other positions.
- If remote input is too far behind the local side stalls; too far ahead it briefly disables the frame limiter to catch up.
- Input latency frames are optional, off by default; raising them makes rewinds rarer and cheaper.
- Sync is guaranteed only if the core is deterministic, uses only gamepad/analog input, and core + content match on both machines ("not actually a guarantee").
- Transport is TCP (reliable, ordered). Server is authoritative for global events (slot changes, resets, savestate loads). Up to 16 players plus many spectators; spectators receive all data, send no input.
- Cores should support savestates; without them netplay is limited. Late joiners receive a serialized state from the server.
- Desync: peers exchange a CRC for a frame; on mismatch the receiver requests a savestate, sent zlib-compressed if both sides support it. Source note [V] (netplay_frontend.c): in lockstep mode a CRC is sent when frame number is a multiple of `check_frames`; handshake rejects core-name mismatch, only warns on content-CRC or version mismatch. Numeric values of buffer size / check_frames / stall thresholds were not retrievable (live in netplay_private.h).
- Docs did not state savestate sizes or buffer frame counts.
- Run-ahead guide: https://docs.libretro.com/guides/runahead/ [V via search summary]: relies on clean, fast savestates; second-instance mode works around some savestate limits; higher frame counts cost more CPU.

### libretro API pieces [V] https://raw.githubusercontent.com/libretro/RetroArch/master/libretro-common/include/libretro.h
- `RETRO_ENVIRONMENT_SET_SERIALIZATION_QUIRKS` (44): core reports quirks, set in retro_init or retro_load_game, not both; frontend sets flags it supports, clears the rest.
- Quirk flags: INCOMPLETE (1<<0, state incomplete in some way), MUST_INITIALIZE (1<<1, core needs time before serialization works; serialize/unserialize/size initially fail), CORE_VARIABLE_SIZE (1<<2, size may change within a session), FRONT_VARIABLE_SIZE (1<<3, frontend acks variable size), SINGLE_SESSION (1<<4, state only loadable in same session), ENDIAN_DEPENDENT (1<<5), PLATFORM_DEPENDENT (1<<6).
- For rollback a core must have none of INCOMPLETE, CORE_VARIABLE_SIZE (unless handled), SINGLE_SESSION (that one is fine in-session but blocks late-join snapshot to another process), PLATFORM_DEPENDENT. Treat any of these as "not netplay safe" for cross-device play. [U for the exact policy; flags are V]
- `RETRO_MEMORY_SYSTEM_RAM` (2): "lets a frontend peek into a game system's main RAM" [V]. Usable for a cheap partial hash, but only covers main RAM, not CPU/PPU/APU registers, so it detects divergence late.
- "netplay safe" in core info (.info files): not confirmed this session [U]; I could not fetch it. Verify at https://github.com/libretro/libretro-super/tree/master/dist/info (look for `is_experimental`/`database` fields; do not assume the key name).

### GGPO / GGRS / Matchbox
- GGPO: rollback SDK, MIT license, "uses input prediction and speculative execution", repo currently Windows build only, ships Vector War sample. [V] https://github.com/pond3r/ggpo (requirements for save/load/checksum callbacks, input delay and max prediction not on the landing page; see docs folder [U]).
- GGRS: Rust reimagining of GGPO; returns requests for the caller to fulfil instead of callbacks; MIT OR Apache-2.0; sync-test and spectator examples; Matchbox socket feature for WebRTC incl. WASM. [V] https://github.com/gschup/ggrs . Max prediction and desync detection not stated on the page; GGRS has `max_prediction_frames` and desync detection in its API [U], verify at docs.rs/ggrs.
- Matchbox: Rust p2p WebRTC for native + wasm, reliable and unreliable channels, `matchbox_server` signaling (full mesh), `socket.is_relayed(peer)` tells you if a TURN relay is used; MIT OR Apache-2.0. [V] https://github.com/johanhelsing/matchbox . This is the closest existing Rust "WebRTC data channel + signaling server + GGRS" stack and directly fits the Tether Rust core.
- Fightcade: uses a custom FinalBurn Neo build with its own GGPO implementation; free GGPO MIT release in 2019. [V via search] https://en.wikipedia.org/wiki/Fightcade , https://en.wikipedia.org/wiki/GGPO . FBNeo-era arcade cores are small-state, deterministic, integer; that is why GGPO works.
- Dolphin NetPlay [V header only] https://github.com/dolphin-emu/dolphin/blob/master/Source/Core/Core/NetPlayClient.h : per-pad input queues, a target buffer size (packets in flight), host-authority mode where client speeds up to drain buffer; `OnDesyncDetected(frame, player)`; also syncs save data and cheats up front. This is buffered lockstep/delay-based, NOT rollback: Dolphin does not rollback (GC/Wii state is far too large and dynarec is used). [U that it is "not rollback"; header does not say]
- melonDS: abstraction layer `MPInterface` with local / LAN (ENet) / internet netplay modes; netplay tags input frames with frame counts, delays inputs "a bit on all sides"; a client that runs out of input frames blocks; a user comment mentions a hardcoded 4-frame delay (user claim, unconfirmed). [V via search] https://deepwiki.com/melonDS-emu/melonDS/5.2-multiplayer-support , https://melonds.kuribo64.net/?id=17&p=7 . libretro docs warn emulated Wi-Fi is unrelated to LAN netplay and does not work through VPN/tunnels: https://docs.libretro.com/library/melonds_ds/ . So DS = lockstep with fixed delay, not rollback.
- Mesen / FCEUX / bsnes netplay: searches returned nothing; not verified. Do not cite.

### Which systems suit rollback
No source gave savestate byte sizes (search returned none; snes9x `retro_serialize_size` just returns `S9xFreezeSize()` with no visible number). Therefore the sizes below are ENGINEERING ESTIMATES [U] derived from hardware RAM that must be in the state; **measure with `retro_serialize_size()` per core before committing**:
| System | Dominant state (hardware) | Rough state | Rollback fit |
|---|---|---|---|
| NES | 2 KB RAM + 2 KB VRAM + OAM + mapper RAM | ~5-40 KB | Excellent |
| GB / GBC | 8-32 KB WRAM + 8-16 KB VRAM | ~30-60 KB | Excellent |
| Master System / Genesis | 8 KB + 64 KB VRAM + 64 KB Z80/68k RAM + Z80 | ~150-300 KB | Very good |
| SNES | 128 KB WRAM + 64 KB VRAM + 64 KB SPC RAM | ~300-500 KB | Very good (save-state diffing helps) |
| PC Engine | 8 KB + 64 KB VRAM | ~100 KB | Very good |
| Atari 2600/7800/Lynx | tiny | <50 KB | Excellent |
| GBA | 256 KB EWRAM + 32 KB IWRAM + 96 KB VRAM | ~400-500 KB | Good; ~30 serializes/s of 0.5 MB is fine on modern ARM |
| N64 | 4-8 MB RDRAM + TMEM + RSP; plugin (GPU) state | 8-16+ MB | Poor: 16 MB x 60/s ~ 1 GB/s memcpy; dynarec; HLE GPU state not serializable |
| PS1 | 2 MB RAM + 1 MB VRAM + SPU 512 KB | ~3.5 MB | Marginal (rollback is feasible on desktop with good cores; heavy on phone) |
| DS | 4 MB RAM + VRAM ~656 KB + wifi | ~4-6 MB | Poor (lockstep with fixed delay, as melonDS does) |
| PSP | 32-64 MB RAM, JIT | 30+ MB | No |
Rule of thumb: rollback needs, per frame, 1 serialize (save) + up to N unserialize+run frames on a misprediction (N<=8 -> up to 8 extra emulated frames in one 16.7 ms frame). So the emulator must be able to run ~9x real-time on the target device for the worst case; this is the real filter, not just serialize cost. Cores that can do 9x: all 8/16-bit systems on any phone; GBA likely on A-series; not N64/DS/PS1/PSP.

### Float and cross-architecture determinism
- Tether lesson [V local README]: Apple libm vs WASM libm `pow` differ by 1 ulp. The audit also notes sin/cos/pow/exp can differ across libms while + - * / sqrt are IEEE-exact [V local audit].
- Other hazards [U, well-known]: x86 vs ARM fused multiply-add contraction (compiler may emit FMA on ARM64 by default: `-ffp-contract`; Rust does not contract by default, clang/C does), x87 extended precision (only 32-bit x86), different SIMD reductions, denormal flush modes, `memcmp`-hashing of padded structs, uninitialized memory in states, hash-map iteration order, pointers in state.
- Safe set: cores that are integer-only or soft-float (NES, GB, SNES (bsnes/snes9x integer), Genesis, PCE, Atari, GBA interpreter). Unsafe: anything with float audio resamplers inside the sim path (resampling is output-side and may differ safely if not fed back), JIT/dynarec cores (N64, DS with JIT, PS1/PSP dynarec), HLE GPUs.
- Policy: same core binary build family across peers; treat cross-platform (iOS vs Android vs WASM) netplay as a per-core allow-list proven by golden-vector parity tests (the Tether approach): run N thousand frames with scripted input on each platform, compare per-frame state hash.

## 2. Host-streaming for heavy cores (N64, DS, PS1, PSP)
Model: host runs core; video frames -> hardware encoder -> RTP over a WebRTC video track; guest inputs -> data channel. Latency budget (target ~60 ms click-to-photon over LAN/good WAN) [U engineering budget]: input 1-8 ms, emulation 16.7 ms (1 frame), encode 3-8 ms with HW low-latency mode, network RTT/2 (10-40 ms), jitter buffer ~0-1 frame (set playout delay 0), decode 3-8 ms, display 8-16 ms.
- VideoToolbox low-latency mode: H.264 only, no frame reordering, always hardware encoder, session-creation flag (`EnableLowLatencyRateControl`); Apple says it can cut delay by up to 100 ms for 720p30. [V via search] https://developer.apple.com/wwdc21/10158 . Forum reports of error 12902 and "requires hardware encoder" are 2021 threads (re-test): https://developer.apple.com/forums/thread/684262
- Google WebRTC iOS builds (stasel) add VP9, H.264, AV1; "H.265 signaling/packetization compiled, but no HEVC encoder or decoder for Apple platforms"; supports iOS 15+, macOS 12+, Catalyst; **tvOS not mentioned**; dynamic xcframework; size not stated. [V] https://github.com/stasel/WebRTC
- Bandwidth [U typical]: 480p-720p60 H.264 at 3-8 Mbps per guest for emulator content (low motion, pixel art compresses well; 240p-480p at 2-4 Mbps). Host uplink must be N_guests x bitrate (one encode can be shared across guests; RTP fan-out is per peer connection). Android MediaCodec has HW H.264 encode on essentially all devices, low-latency keys from API 30 (`KEY_LOW_LATENCY`) [U]. Browsers: H.264 + VP8 are mandatory-to-implement WebRTC codecs per RFC 7742 [U]; Safari uses VideoToolbox H.264.
- iPhone cost [U]: HW encode of 720p60 plus a heavy emulator on the same SoC adds sustained load; expect thermal throttling in ~10-20 min for PS1/N64-class cores on phones; viable on iPad/Mac/Apple TV as host. Recommend host-capable devices = Mac, iPad, Apple TV (tvOS has VideoToolbox) with iPhone as guest/controller.
- Free forever: all P2P; the only recurring cost is TURN fallback (section 3). Video through TURN is costly (3-8 Mbps = 1.4-3.6 GB/h per guest), so with Cloudflare's 1,000 GB free that is ~300-700 guest-hours/month; data-channel-only sessions are ~100x cheaper.
- Also viable [U]: guest-side input prediction is impossible in streaming; add input-to-host timestamps so host can compensate and show RTT.

## 3. Near-zero-cost P2P infrastructure
### STUN
- Cloudflare `stun.cloudflare.com` (3478): "free and unlimited" [V] https://developers.cloudflare.com/realtime/turn/faq/
- Google `stun.l.google.com:19302`: no official terms page could be fetched (404); it is widely used but undocumented/unsupported [U]. Prefer Cloudflare, keep Google as second entry; allow user override.
### TURN
- Cloudflare Realtime TURN: first 1,000 GB free, then $0.05/GB; billing counts egress from edge to the TURN client incl. overhead, after auth; creds up to 48 h; no TCP relaying (RFC 6062), no IPv6 relay addresses; throughput loss above ~50-100 Mbps or 5-10 kpps per client. [V] https://developers.cloudflare.com/realtime/turn/faq/ . Credentials are minted via a Cloudflare API call, so you need a tiny Worker holding the API token (cannot ship it in the app). Per-key vs per-account free tier not stated (check dashboard).
- Metered Open Relay: 20 GB/month free TURN; free signup gives API key -> credential REST endpoint; terms not summarized on page. [V] https://www.metered.ca/tools/openrelay/ . Do NOT use the published static shared secret (`openrelayprojectsecret`) for anything real.
- Self-hosted coturn on NAS: free but exposes NAS IP and needs port-forwarding (3478 + relay UDP range) on the Firewalla router; no TLS-on-443 needed for most. [U] Keep optional: the owner's NAS only, never default for strangers.
- Fraction needing TURN: callstats.io 2016: ~22% of conferences; vendor claims 15-30%; no recent (2024-26) study found. [V via search] https://webrtchacks.com/usage-stats/ , https://bloggeek.me/webrtcglossary/turn/ . For game data channels (tiny traffic), relay cost is negligible even at 20-30% relay rate: 60 fps x ~20 B x 2 directions ~ <10 KB/s ~ 36 MB/h per session. 1,000 GB covers ~25,000+ session-hours. Mobile CGNAT-to-CGNAT is the main failure case.
- Make TURN optional: settings field "custom ICE servers" (urls/username/credential), build-time default list = Cloudflare STUN only; TURN credentials fetched from the Worker only when ICE fails (after ~5 s) and only if user toggles "Allow relay"; show "Relayed" badge (Matchbox `is_relayed`). Alternative second transport: iroh via existing Haven code (own relay discovery, QUIC).
### Native WebRTC stacks
| Stack | Platforms / notes | License |
|---|---|---|
| libwebrtc via stasel prebuilt xcframework | iOS 15+, macOS 12+, Catalyst; no tvOS listed; large (size not stated); full media incl. H.264 [V] https://github.com/stasel/WebRTC | BSD-3 build scripts, WebRTC BSD |
| libdatachannel (C++) | POSIX incl. Android, macOS, iOS; MPL-2.0 since 0.18 [V via search] https://libdatachannel.org/ ; tvOS not in its list, but third-party wrappers list tvOS (datachannel-native; HaishinKit xcframework "tvOS 13.0+") [V via search] https://awesome.ecosyste.ms/projects/github.com%2Fswarm-cloud%2Fdatachannel-native ; mobile binary size not found (Linux desktop pkg 2.58 MB, not comparable) | MPL-2.0 |
| webrtc-rs | Rust, tokio, active v0.21.x, pre-1.0, sans-IO `rtc` core + async `webrtc` layer, ring or aws-lc-rs [V] https://github.com/webrtc-rs/webrtc | MIT/Apache-2.0 |
| str0m | Rust sans-IO; data channels, SDP, ICE, RTP packetizers; **no TURN, no media capture/encode/decode**; macOS/Windows/Linux tested, iOS and Android aarch64 "compile but not tested"; `apple-crypto` backend [V] https://github.com/algesten/str0m | MIT/Apache-2.0 |
| Pion (Go) | not researched [U]; Go + gomobile adds a runtime to iOS/tvOS | MIT |
- Recommendation for Rust core + Swift/Kotlin hosts: **str0m or libdatachannel for the data-channel-only (rollback) path**; sans-IO str0m fits Tether's "no clock/network in core" philosophy and WASM-less native hosts, but you must write a UDP socket + STUN/TURN client yourself (it has no TURN). libdatachannel is the lowest-risk C++ option with ICE+TURN built in (via libjuice), MPL-2.0 is fine for a free OSS app (file-level copyleft). Use libwebrtc (stasel) only for the host-streaming video path on iOS/macOS. tvOS: no prebuilt Google WebRTC found; plan on libdatachannel built from source for tvOS (verify it builds; Apple TV is a likely streaming host so video support matters there). For browser guests use native browser WebRTC; the Rust core compiled to WASM runs the same rollback code (GGRS + Matchbox-style).
### Signaling
- Workers Free: 100,000 requests/day, 10 ms CPU/request, 50 subrequests [V] https://developers.cloudflare.com/workers/platform/limits/
- Durable Objects on Workers Free: allowed, **SQLite-backed only**; 100,000 requests/day, 13,000 GB-s duration/day, 5 M rows read/day, 100,000 rows written/day, 5 GB storage; limits reset 00:00 UTC; exceeding => operations fail. WebSocket incoming messages billed 20:1 as requests (100 msgs = 5 requests); connect = 1 request; outgoing free; use the Hibernation API or duration bills for the whole connection. [V] https://developers.cloudflare.com/durable-objects/platform/pricing/
- Capacity math [U, derived]: a handshake is ~6 messages per peer (join, offer, answer, ~3 ICE batches) => ~3 request-equivalents (6/20 + 1 connect + HTTP create) ~ 5 requests/session; so 100k/day ~ 20,000 sessions/day before the free tier is exhausted. Hibernated DO with no storage writes costs nothing in duration. Room state lives in memory only (do not write to SQLite -> no row counts, no data at rest).
- Pure Worker alternative: KV short-code mailbox (put offer, poll answer) — avoid: KV is eventually consistent (up to ~60 s) and writes persist data; DO is better for no-logs. [U]
- NAS alternative: small Go/Node binary behind existing infra (Haven `haven-relay` patterns). Free, but NAS is single point of failure and home-IP exposure; use as selectable fallback (`signaling URL` setting).
### Room code / invite flow (design)
1. Host taps "Play together": client makes `room = 5-6 chars base32` (~30 bits; rate-limited, TTL 10 min) and `secret = 128-bit random`. Invite link `https://<domain>/join/<room>#<secret>` — the fragment never reaches any server; QR encodes the same link; universal link opens the app, else web guest page; iMessage/SharePlay/GKMatch carry the same link.
2. Both connect WebSocket to DO `room`. Messages are sealed: `AES-GCM/ChaCha20-Poly1305(key = HKDF(secret, "sdp"), plaintext = SDP/ICE)`. Server sees only ciphertext + peer IPs (inherent to WebSocket).
3. DTLS fingerprint is inside the sealed SDP, so a MITM that does not know `secret` cannot substitute a fingerprint = pinning for free. Optionally a short authentication string (SAS) of the DTLS fingerprint shown on both screens.
4. Once the data channel opens, both close the WebSocket; DO destroys room (alarm TTL). No logging: no `console.log`, disable Workers Logs/observability, no analytics binding. Matches Haven rule "relay is a stateless dumb pipe, no logs" [V local ARCHITECTURE.md; memory note Relay No-Logs Is Absolute].
5. Reconnect: ICE restart over the existing data channel before falling back to signaling.
### Apple options (all optional transports)
- SharePlay/Group Activities works on tvOS since tvOS 15 and GameKit `GKMatchmaker.startGroupActivity` links a FaceTime call to a match. [V via search] https://developer.apple.com/videos/play/tech-talks/110338 , https://developer.apple.com/jp/shareplay . Apple DTS: GKMatch ~ Multipeer + remote play; the tvOS "custom peer-to-peer protocol" sample (Network.framework) supports macOS, iOS, watchOS, tvOS. [V via search] https://developer.apple.com/forums/thread/739445 . Use GKMatch only between Apple devices (the existing Zap adapter); it cannot reach Android/web.
- LAN: Network.framework + Bonjour (`NWBrowser`/`NWListener` with peerToPeer) gives zero-server LAN play and is what Haven's "nearby" step uses (MultipeerConnectivity). Bonjour needs `NSBonjourServices` + local-network permission string; tvOS availability of every API not individually verified [U].

## 4. Spectating, late join, desync, mixed controllers, numbers
- Spectate: spectators receive the ordered input log (+ a starting snapshot); they run the core read-only. RetroArch does this exactly [V above]. Bandwidth is tiny (inputs only). Spectator catch-up: snapshot + replay N frames fast-forward (core must run unthrottled, "advance without render").
- Late join / save-state sync: host sends `snapshot()` at frame F (zlib; RetroArch compresses with zlib [V]), then the input stream from F; guest `restore()` then fast-forwards to the live frame. SNES ~0.5 MB raw compresses well (mostly zeros) [U]. Chunk over the reliable data channel (16 KB messages for SCTP interop [U]).
- Desync detection: every N frames (e.g. 30-60 = 0.5-1 s [U]; RetroArch uses a configurable `check_frames` [V]) exchange `(frame, hash)` on the *confirmed* frame only (never predicted). Hash of the full serialized state is exact but costs a pass over state; 64-bit FNV-1a is ~1 GB/s [U] so 0.5 MB = ~0.5 ms; fine for 8/16-bit, too costly for 16 MB every frame (but every 60 frames is OK). On mismatch: host-authoritative resync via snapshot push (RetroArch does the same) and report in UI. Add a GGRS-style sync-test mode in dev: run each frame twice with save/load and compare hashes to find nondeterminism early (GGRS has a sync-test example [V]).
- Mixed controllers: input type must be fixed-width per slot (e.g., 16-bit joypad bitmask + 4 analog axes i8). RetroArch netplay guarantees sync only for gamepad+analog cores [V]; mouse/lightgun/touch/pointer need absolute coords and are rarely deterministic; keyboard cores out of scope. Map each remote slot to `RETRO_DEVICE_JOYPAD` port N; local touch controls produce the same bitmask.
- Latency numbers [U, standard practice]: frame = 16.67 ms (60 Hz; NTSC consoles ~16.64-16.74); input delay 2-3 frames local (33-50 ms) hides ~RTT 60-100 ms; rollback window max 8 frames (133 ms) ~ RTT up to ~250 ms; GGPO commonly uses ~8 predicted frames, GGRS default `max_prediction_frames` 8 [U]. Beyond the window stall (RetroArch stalls [V]). Show a ping/rollback indicator. Time sync: slow the faster peer by fractional-frame stretching (GGPO "time sync").
- Audio under rollback: do not output audio from resimulated frames; only emit audio for the final confirmed-or-latest frame. Mute-then-fade on large rollbacks.

## 5. Integration with Tether `GameCore`
### Wrapping a libretro core as a GameCore
```
struct LibretroCore { core: Dylib/static, content_hash, state_buf: Vec<u8> }
type Config = { core_id, content: bytes/path, content_crc32, region, options: BTreeMap<String,String> }
type Input = u16 joypad bitmask + [i8;4] analog (fixed width, Copy)
type Event = enum { FrameDone{ video: Arc<Frame> }, Audio(Vec<i16>), RumbleLike.. }  // see changes
new(seed, cfg): retro_init, set env callbacks (deterministic: fixed system dir, no RTC, options from cfg only), retro_load_game; verify serialization quirks; seed unused (or pass to RETRO_ENVIRONMENT RNG if core needs; most don't) 
step(inputs): set input_state callback from inputs[slot]; retro_run(); return events collected from video_refresh/audio_batch callbacks
snapshot(): retro_serialize_size -> retro_serialize into buf
restore(b): retro_unserialize; false on failure
state_hash(): override: hash (crc32 or xxh3) over serialized bytes; optional cheap mode: hash of retro_get_memory_data(SYSTEM_RAM) + CPU regs if core exposes
```
Notes: libretro cores are C with global state: one core instance per process (libretro is not re-entrant), so hosts that need rollback + "run-ahead second instance" need dylib copies or separate processes; WASM builds are one instance per module instance (fine). Cores must not read wall clock/files during run; set options before load and freeze them.
### Gaps in the current trait [analysis of lib.rs]
1. **No render-free resimulation**: `step` always returns `Vec<Event>` and (for emulators) would produce video/audio each call. During rollback you resimulate up to 8 frames and must skip video/audio work. Add `fn step_with(&mut self, inputs, mode: StepMode /*Live|Resim|Headless*/, sink: &mut dyn EventSink)`; libretro cores honor this partly via `RETRO_ENVIRONMENT_GET_AUDIO_VIDEO_ENABLE` (bit flags to skip video/audio, used by run-ahead) [U; env id exists in libretro.h, verify].
2. **Events allocate `Vec` each step**: replace with caller-provided sink; avoids per-frame allocation and lets the host drop resim events. Keep `Vec` convenience wrapper.
3. **No input prediction hook**: the session layer does prediction (repeat last input is the GGPO default), but game-specific prediction (e.g., hold-direction decay) belongs in a `fn predict(&self, slot, last: &Input) -> Input` default = repeat last. Also need `Input: Copy + Eq + Default` and a fixed-size `encode/decode` so the wire format is not each game's JSON.
4. **`snapshot() -> Vec<u8>` allocates each frame**: add `fn snapshot_into(&self, buf: &mut Vec<u8>)` / `fn snapshot_size(&self)`; a ring of preallocated buffers (9-10 frames) avoids malloc; add optional delta/zlib only for network, never for rollback ring.
5. **`restore` returns bool but no error detail**; add `Result<(), RestoreError>` (size mismatch, quirks, platform-dependent state).
6. **`state_hash` default hashes the full snapshot (allocation + full pass)**: allow `state_hash_partial()` / hash over registered regions (RAM) and a `HashKind` so the session can do a cheap per-frame hash and a full hash every K frames. Also hash must exclude non-sim fields (video buffers, timestamps, pointers); document "snapshot must be canonical" (padding zeroed).
7. **No frame counter or version/identity**: add `fn frame(&self) -> u64` (or have Session own it), `fn core_id() -> &'static str` and `fn determinism_class() -> {Strict, SameBinaryOnly, HostAuthoritativeOnly}` + `fn serialization_flags()`. Session picks rollback / lockstep / host-stream from it (maps to the audit's "rollback or host-authoritative mode per game").
8. **`new(seed, config)` for libretro**: content bytes/BIOS make Config large; add `Config: Serialize` + content hash so peers can verify identical ROM before play (RetroArch only warns on CRC mismatch [V]; we should refuse).
9. **Async/slow snapshot**: keep sync API but allow a worker-thread hash/compress hook for big states; for N64/PS1 do not rollback at all.
10. **Late-join/spectator**: add `fn fast_forward(&mut self, inputs_iter, n)` convenience that steps in `Headless` mode.
11. **Sync-test harness in tether-core**: a generic `fn sync_test<G: GameCore>(...)` that steps, snapshots, restores, re-steps and compares hashes each frame (GGRS does this [V]). Make it a CI gate along with golden-vector parity.
### Recommended Session layer
`Session<G>`: modes `Rollback{input_delay, max_prediction}`, `Lockstep{delay}` (DS-class), `HostStream` (video track). Transport trait with `send_unreliable/send_reliable/recv`, adapters: WebRTC (libdatachannel/str0m/browser), iroh (Haven), GKMatch, Network.framework LAN. Prefer building rollback on GGRS (MIT/Apache, Rust, WASM + Matchbox) rather than hand-rolling; Tether's trait maps naturally to GGRS's save/load/advance requests.

## 6. Unverified / gaps (do before building)
- No verified savestate byte sizes or serialize timings; table in 1 is estimates. Measure `retro_serialize_size()` and time `retro_serialize` for target cores on A-series hardware.
- libretro core-info "netplay safe" key name not confirmed; netplay constants (default buffer, check_frames) not confirmed.
- Mesen/FCEUX/bsnes netplay design not found.
- Google STUN terms not found; recent TURN-needed % not found (only 2016 data).
- libdatachannel/stasel/str0m binary sizes and tvOS builds not measured; build libdatachannel for tvOS arm64 to confirm.
- Cloudflare free TURN scope (per account vs per key) and DO WebSocket behavior under real load not tested.
