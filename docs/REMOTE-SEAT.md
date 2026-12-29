# Remote seat in a browser 

Status: working end to end between a macOS host and real Chrome guests (evidence below); iPhone and iPad hosting written and run in the iOS Simulator (section "iPhone and iPad as the host"); app UI wired behind **Settings > Friends**; physical iPhone/iPad/Apple TV runs not yet done (listed under "Not proven"). Rules this keeps: **free to operate, no accounts, no logs, privacy first, no infrastructure of ours** (the Tether relay Worker only passes the join and answer messages; media is peer to peer).

Goal: a friend with only a web browser (any phone or computer, nothing to install) joins a game hosted from Parlor, for **any** game the host can run, and plays a seat or watches. This is *host-rendered streaming*: the emulator keeps running on the host; the guest sees the picture and hears the sound, and their controller goes to a player seat. Unlike [NETPLAY.md](NETPLAY.md) nothing has to be deterministic, the core never runs in the browser, and the guest needs no copy of the game.

## What the owner gets

* Library > game menu > **Play with friends…** shows **A friend in a web browser ** once Settings > Friends > "Friends can play in a web browser" is on (games whose core is not on the netplay allow-list get just the browser option).
* An invite screen: link, QR, Share, **New link** (rotates the secret), streaming quality, "let people in without asking" (off by default).
* Guests ask to join; the host taps **Let in to play**, **Just watch** or **No**. Each guest has a seat chip (P2, P3… or WATCH) that moves them to a free seat or removes them. Guests can join, leave and rejoin while the game runs.
* A small in-game badge (`2 IN BROWSER`) opens the same panel; join requests show as a banner.
* The browser page (`crates/parlor-remote/web/index.html`, one static file) shows the picture, plays the sound, draws a per-system touch pad (only the buttons that system has), reads keyboard and Gamepad API controllers, and shows seat, ping, fps and Mbps.

## Architecture

```
 host (iPhone / iPad / Mac)                                              guest (any browser)
 ┌────────────────────────────────────────────────────────────────┐    ┌──────────────────────────────┐
 │ libretro core ─ frame ─► CleanRender (game only, no UI)        │    │ RTCPeerConnection            │
 │                          │  integer-scaled canvas, no bars      │    │  <video> ◄─ H.264 (RTP/SRTP) │
 │                          ▼                                      │    │  audio   ◄─ Opus  (RTP/SRTP) │
 │   CapturePipeline: VideoToolbox H.264 Constrained Baseline,     │    │  "ctl" channel  (reliable)   │
 │   low latency, no B-frames, ONE encode for every guest          │    │  "in"  channel  (unordered,  │
 │   + AudioToolbox Opus 20 ms (shared with the AAC path)          │    │          no retransmit)      │
 │                          │ Annex-B access units / Opus packets  │    │ touch pad / keys / gamepad   │
 │                          ▼                                      │    └──────────────▲───────────────┘
 │   parlor-remote (Rust, str0m, sans-IO, one UDP socket)          │ ◄── UDP, DTLS-SRTP, SCTP ──┘
 │   N × Rtc: packetise, SRTP, pace, BWE, NACK/PLI, data channels  │
 │          ▲ input masks            │ events (stats, PLI, input)  │
 │   RemoteSeatHost (Swift): roster, approve / kick / seats, input │
 │   routing, adaptive bitrate, overload governor                  │
 └──────────────▲─────────────────────────────────────────────────┘
                │ SDP offer/answer only, JSON {"k":"rs",...}, ~3 messages per guest
                ▼
        Tether relay lobby  (existing Worker, no change; STUN: public servers)
```

* **Signalling** rides the existing relay lobby (`/ws/<code>`). The guest connects, sends one `join` message (`{"k":"rs","t":"join","v":1,"gid","n","s":<secret>,"sdp":<offer>}`); the host answers with `answer` (or `deny` / `full` / `kick`); the guest then closes the relay socket, so **browser guests do not hold relay peer slots** during play. No relay change is needed: `msg` with `to` already routes. The offer carries every ICE candidate (the page waits up to 2.5 s for gathering), so there is no trickle traffic.
* **Media**: WebRTC, peer to peer, DTLS-SRTP (end to end encrypted between the two devices; the relay never sees it). Public STUN (`stun.l.google.com`, `stun.cloudflare.com`) is used once per side to learn the public address; nothing else is contacted.
* **One encode, N sends.** The capture pipeline encodes once; `parlor-remote` writes the same access unit into each guest's RTP stream. Cost per extra guest is packetising and SRTP (measured below), not another encode.
* **Input**: the browser sends `{"t":"in","q":<seq>,"m":<libretro joypad mask>}` on the unordered channel on every change, every 50 ms while held and every 100 ms when idle. A mask is idempotent, so a lost packet is repaired by the next; a press or a release is also echoed twice, a frame apart, so one lost packet costs an edge 16 ms and not the 50 to 100 ms until the next repeat. The host holds the latest mask per seat and zeroes it after 600 ms of silence (no stuck buttons when a phone sleeps). Masks use the same libretro bits as [NETPLAY.md](NETPLAY.md); analog sticks are not carried yet.
* **Seats**: guests get free player ports after the host's own (`RemoteSeatPolicy.nextSeat`); the game loop uses the guest's mask for that port and the host's local controller for the others. A system whose core has fewer ports than the table gives the extra guests **watch-only** seats (`RemoteSeatPolicy.ports`: GB/GBA/Lynx 1, NES/SNES/Genesis/PSX 2, N64 4, PC Engine 5, Parlor Arcade 4).
* **Per-guest controller layout**: the host sends `{"t":"seat","seat":n,"layout":"nes|snes|gb|gba|genesis|sms|pce|arcade|generic"}` on `ctl`; the page draws only that system's buttons. `sys` (the running system's id, e.g. `"sms"`, only when it has a Classic skin) is additive: a page that has the system's skin in `skins.json` draws that system's own controller (shell, button shapes, colours, labels, analog sticks, portrait and landscape); a page or host that predates it falls back to the layout name, then to the generic pad. `skins.json` is generated from the app's Classic skins by `scripts/export-seat-skins.sh` (`--check` fails when stale) and is copied to the Tether relay's `web/public/seat/`. The page also sends `{"t":"key","why":"stall"}` on `ctl` when it has shown no picture for 700 ms while connected; the host answers with a keyframe (hosts that predate it ignore it). The page's Haptics button follows the app's own Haptics settings when opened inside Parlor (`window.__parlorHaptics`). Keyboard/gamepad bindings are local to each guest's device.
* **System pad, sticks and library** (additive; older hosts and pages ignore the new fields): the `seat` message also carries `pad` (face and shoulder buttons from the same table as the built-in touch skins, `ls`/`rs` sticks, Select/Start labels) and `lib` (may the guest browse). Input is `{"t":"in","q","m","a":[lx,ly,rx,ry]}` with `a` only while a stick is pushed. Guest sends `{"t":"lib"}`, `{"t":"cover","i"}`, `{"t":"pick","i"}`; host answers with `lib` pages of 60 `[title, system]`, `cover` (base64 JPEG, 120 px) and `picked`.

## Windows and Linux as the host

The desktop app hosts the same seats (docs/DESKTOP.md, "Round four"): the same relay messages, the same `parlor-remote` engine, the same policy numbers (ported with Apple's tests), but the encode is the Windows Media Foundation H.264 encoder (Linux: Cisco's libopenh264 when installed, see DESKTOP.md "H.264 and its licence") and libopus built into the app instead of VideoToolbox and AudioToolbox, and joining is the seat page in the default browser. `crates/parlor-desktop/testdata/seat-wire.json` holds the messages as the Apple host and the page send them; both sides are tested against it. Not on the desktop yet: guests browsing and suggesting games from the host's library (the page is told `lib:false`), the per-system button layout in the guest's pad (the page uses the layout name), thermal and metered-network rules (a PC is treated like a Mac).

## Decision: str0m (Rust) on the host, not libwebrtc, not the relay

| Option | Evidence | Verdict |
|---|---|---|
| **A. libwebrtc binary (stasel/WebRTC SwiftPM)** | Release M158: `WebRTC-M158.xcframework.zip` is **46.2 MB** (iOS device, simulator, macOS, Catalyst slices; **no tvOS slice**), repo has no SPDX licence file (the library itself is BSD-3, redistributable). Its encoder is internal: it wants raw frames and runs its own VideoToolbox session, so the capture pipeline's encoder, clean-frame path and thermal governor could not be reused, and a second hardware encode would be needed. Adds a ~20 MB per-architecture binary (not measured here) and a large C++ surface to an App Store build. | Rejected: size, duplicate encode, no tvOS, opaque pacing |
| **B. str0m (MIT or Apache-2.0), Rust, sans-IO** | The repo already ships a Rust static library with the same pattern (`parlor-netplay`, `parlor-mirror`). Takes **pre-encoded** H.264 Annex-B and Opus packets, so VideoToolbox output from the capture pipeline goes straight out. Pure Rust protocol stack (`dimpl` DTLS, `sctp-proto`, `is` ICE; all MIT/Apache-2.0) with a **`apple-crypto` backend (Security / CommonCrypto)**, so no OpenSSL or BoringSSL is linked; `rust-crypto` (pure Rust) for tvOS, where the Apple backend (CryptoKit bridge) does not build, and everywhere else. Includes TWCC bandwidth estimation, NACK, PLI/FIR, stats. Code added to the app binary ≈ **2.5 MB of arm64 text** (measured on the spike binary: 2,490 KB of 4,298 KB text carry str0m/dimpl/sctp symbols; the rest is the existing host). Small enough that every platform's host library carries it (iOS and macOS use the system crypto; tvOS the pure-Rust one). | **Chosen** |
| **C. WebSocket relay of fMP4/H.264 over the Tether Worker** | Measured stream at the 720p-class canvas: delta frames avg **4.9 KB** (max 18 KB) at 60 fps / 2.5 Mbps; keyframes avg **35.6 KB** (max 38.9 KB). At 30 fps / 1 Mbps: delta avg 3.8 KB (max 14.7 KB), keyframes avg 28.4 KB. Relay limits: **40 msg/s per peer, 16 KB per message, JSON text only** → raw payload ≤ ~11.5 KB after base64 and the envelope. 60 fps needs 60 msg/s: impossible. 30 fps needs 30 msg/s for video plus 10 msg/s for batched audio = exactly the cap, with no headroom for control or input, every keyframe (3 to 4 messages) breaking the budget, and large deltas splitting. Quota: Cloudflare bills incoming WebSocket messages 20:1 against 100,000 requests/day, so 40 msg/s is 2 requests/s = 7,200/hour, **about 14 hours a day for everything on the shared Worker** (and see NETPLAY.md: netplay already spends from the same budget). It is TCP (head-of-line blocking after any loss), adds a Durable Object hop in the media path, needs WebCodecs in the browser (not in older Safari/Firefox) and uses the owner's relay as a media server, which breaks "no infrastructure of ours". Fan-out to extra viewers would be free (outgoing messages are not billed) but input and approval already work without it. | **Ruled out** as the transport; also not kept as a fallback (see failure modes) |

### Licence and distribution notes

str0m, str0m-proto, str0m-apple-crypto, dimpl, sctp-proto and `is`: MIT OR Apache-2.0 (add to THIRD_PARTY_NOTICES). No code is downloaded at run time: the host and the page are static code shipped in the app and on the relay; the page only receives H.264/Opus media and sends controller bits. For App Review: this is a video call style peer-to-peer stream of the app's own output, equal in kind to AirPlay mirroring or a video chat; it uses encryption already exempt under the standard HTTPS/DTLS category (`ITSAppUsesNonExemptEncryption` stays as it is now; DTLS-SRTP is provided by the system crypto, not custom algorithms). The feature is on by default (Settings > Friends can turn it off) and the host approves every guest. Review notes (2.3.2 / 5.2.x): "Streams the host's own emulator window to a friend's browser over WebRTC; the user supplies their own games; no game files are sent or downloaded; no executable code is downloaded."

## iPhone and iPad as the host

Written and checked 2026-12-03 (iOS Simulator host on a Mac, browser guests on the same Mac; no physical iPhone or iPad was used).

| Concern | What the app does |
|---|---|
| Capture and encode | The same pipeline as macOS: Metal clean frame, VideoToolbox H.264 Constrained Baseline with low-latency rate control and hardware acceleration, AudioToolbox Opus. Both run on iOS (`RemoteSeatTests` run on an iOS Simulator; the encoder needs iOS 14.5+ for low latency rate control and the app targets 17). |
| Crypto in the engine | str0m with `apple-crypto` (Security / CommonCrypto) on macOS and iOS; tvOS uses pure Rust. The iOS Simulator library links and the DTLS handshake with Chrome and WebKit guests completes (measured below). |
| Screen sleep | `isIdleTimerDisabled = true` from the invite screen until the session ends (the previous value is restored). A locked phone suspends the app and freezes every guest. Same during a rollback netplay match. |
| App in the background | iOS suspends the app moments after it leaves the screen (the app has no audio or voip background mode, on purpose). On `didEnterBackground` the host asks for background time, pauses the emulation (autosave and SRAM are written), and sends `{"t":"paused","why":"background","text":"Host paused: ..."}` to every guest; the page keeps the last picture and shows a bar and releases held buttons. On return it resumes, sends `{"t":"resumed"}` and forces a keyframe. Measured in the simulator, which suspends the app at once and grants no background time: the guest saw the paused bar 0.1 s after leaving, and Safari's WebRTC ended the session about 3 s later; the page then says the friend left Parlor and offers Try again. On a device the background task keeps the process running for up to about 30 s, which should keep a quick app switch alive; that is unproven. The pause menu uses the same message (`why":"menu"`). |
| Audio interruptions (call, alarm, Siri, headphones) | `AudioOut` watches `AVAudioSession.interruptionNotification`, `AVAudioEngineConfigurationChange` and media-services-reset, re-activates the session and restarts the engine (this also restarts the guests' audio, which is tapped from that engine). Guests are told "Host paused: a call or alarm interrupted the game" while it lasts; the game keeps running. |
| Heat and Low Power Mode | `ProcessInfo.thermalStateDidChange` and `NSProcessInfoPowerStateDidChange` now trigger a re-plan at once (before, only roster and stats events did). The generic capture governor no longer overwrites the table's bitrate while guests are connected (it computed a scale for recordings). |
| Cellular | `NWPathMonitor` classifies Wi-Fi, wired, cellular (a phone hotspot counts, `isExpensive`) and offline. Default **Wi-Fi only on**: on mobile data joins are refused ("The host is on mobile data..."); with it off, guests may join, the shared bitrate is capped at 1.5 Mbps and the screen says about 0.8 GB an hour per guest (`RemoteSeatPolicy.networkAdvice`). A network change mid-game drops the connection (no ICE restart); guests rejoin from the same link. |
| Memory | New guests are refused when `os_proc_available_memory()` is below 120 MB or after a memory warning; existing guests keep playing. A guest costs a few hundred KB (packet buffers); the encoder and Metal targets are the 720p clean frame. Not measured on a device. |
| Local network | `NSLocalNetworkUsageDescription` was missing from the app (it is now in `project.yml`). Guests on the same Wi-Fi are reached through the local network, which iOS gates behind that prompt; if the host declines, guests still connect through their public address when the router allows it. |

### The guest page on iPhone and iPad Safari

`crates/parlor-remote/web/index.html` now: loads with `viewport-fit=cover`, `100dvh`, `apple-mobile-web-app-capable`; primes an `AudioContext` and the video element in the "Ask to join" tap and shows a **Tap to start the game** button when Safari still refuses to start sound or video (iPhone Safari does not allow unmuted playback that did not begin inside a tap); has a landscape phone layout where the picture takes the middle and the pad sits in the side margins (never over the picture); hides the Full screen button where the browser has none (iPhone) ; releases held buttons when the page is hidden; tells the host when the tab closes (seat freed at once); blocks pinch zoom; hides the touch pad when a controller connects (the Gamepad API works in Safari on iOS and iPadOS); and shows the "Host paused" bar.

### Measured on the iOS Simulator (2026-12-03)

Host: the real app (Debug build) on an iPhone 17 Pro simulator, bundled homebrew only (Pizza Puck, started with the DEBUG-only `--install-starter --remote-seat-auto "Pizza Puck"` launch arguments, which also write the invite link to `PARLOR_REMOTE_INVITE_FILE`). Guests: Playwright WebKit (Safari's engine) with the iPhone 15 and iPad profiles and Chromium with the iPhone profile, the page served locally with `?relay=` pointing at the live relay for signalling. Driver: `crates/parlor-remote/web/mobile-guest.mjs`.

| Check | Result |
|---|---|
| Connect (page tap to first decoded frame) | 2.8 to 3.4 s, WebKit and Chromium |
| Video | H.264 Constrained Baseline 960x720, 46 to 53 fps shown, 0 packets lost, 0 freezes, 0 NACKs in 8 s runs |
| Bitrate | 0.73 to 0.79 Mbps on the static title screen (bandwidth estimate still ramping) |
| Audio | Opus, 440 to 650 packets, 0 lost |
| Round trip over loopback | 1.7 to 3 ms (page ping on the control channel) |
| Autoplay with sound | video element not paused and not muted in WebKit; the Tap to start fallback did not need to show |
| Touch | a WebKit touchscreen tap on D-pad right put bit 7 (128) on the wire; before the press latch a tap shorter than one animation frame was lost |
| Pause | background the host: the guest showed "Host paused: they switched to another app..." 0.1 s later (control channel `paused`) |
| Layout | iPhone portrait and landscape and iPad: no button off screen, no button over the picture (checked with `layout.mjs`) |

What this cannot show: the simulator encodes H.264 in software and rejects the low-latency rate-control key, so glass-to-glass latency and CPU figures are not meaningful (the Mac figures above remain the evidence; a phone adds hardware-encoder and cellular effects). Two real defects the run found and fixed: the pad was never visible on touch devices (a stylesheet rule hid it) and overflowed a 390 px phone, and `VideoEncoder` gave no video at all where the low-latency key is refused (it now retries without the key, then without hardware; the simulator also needs a per-frame flush, in `#if targetEnvironment(simulator)`).

## Latency budget

Measured on one Apple M4 Pro Mac (macOS 27) with the real capture pipeline and Chrome guests on loopback. Frame latency is host capture time to the browser's presented frame (`requestVideoFrameCallback.expectedDisplayTime`); input latency is the page's key-down timestamp to the first presented frame whose host telemetry says it contained that input. Same machine = same clock.

| Run | frame p50 / p95 | input to photon p50 / p95 | per-guest | host process CPU (1 core = 100 %) | upload |
|---|---|---|---|---|---|
| 60 fps, 2.5 Mbps, 1 guest | 52-56 / 55-74 ms | 65-66 / 66-83 ms | 54 fps shown, 0 lost, 0 freezes | 11-23 % | 2.5-2.6 Mbps |
| 30 fps, 1 Mbps, 1 guest | 36 / 53 ms | 66 / 83 ms | 30 fps, 0 lost | 11-12 % | 1.05 Mbps |
| 60 fps, 4 guests | 33-42 / 34-43 ms | 49-50 / 50-66 ms | 54-59 fps, 0 lost | 18-25 % | 10.3-11 Mbps |
| 60 fps, 7 guests | 33-51 / 39-51 ms | 49-66 / 50-83 ms | 44-59 fps, 0 lost | 18-27 % | 17.6-19 Mbps |

(0 guests: 9-10 % CPU with the capture running. The Mac was running other builds at a load average of 350-700 during these runs, and the guests were seven Chrome contexts decoding on the same box, so CPU and frame-rate figures are pessimistic; the latency floor is not network-bound because this is loopback.)

Where the time goes at 60 fps (typical, ms): page input sample 0-8 · data channel one way (RTT/2) · host applies the mask before the next emulated frame 0-17 (avg 8) · emulation + capture render 1-3 · VideoToolbox low-latency H.264 3-6 · RTP + pacing 1 · network one way (RTT/2) · Chrome decode (hardware) 2-5 with jitter buffer target 0 · display vsync 0-17 (avg 8). The measured loopback figure of **~50-65 ms input to photon is therefore the local floor; a real path adds one RTT** (for example 30 ms RTT, about 80-95 ms; on mobile data, 100-150 ms). That is comparable to a fast cloud-gaming session and fine for turn-based, puzzle, platformer and party games; fighting games and rhythm games will feel the delay. Rollback netplay remains the right tool for those between two Parlor apps ([NETPLAY.md](NETPLAY.md)).

## Measured over a bad link (2026-12-17)

The report: a friend at about 90 ms saw a playable picture while idle and second-long freezes, skipped frames and 1 fps or less as soon as he played. Cause: the page asked for H.264 with `setCodecPreferences([...H264 only])`, which drops `video/rtx` from the offer (checked in Chrome and WebKit). str0m marks packets "not nackable" for a guest that did not offer RTX, so the host could not resend anything: one lost packet froze the picture until the next keyframe, which the limiter grants once a second at best (2 s, then 4 s) and which is itself 30 packets that the same link loses about half the time. A still picture is one or two packets a frame and survives for seconds; playing moves the picture, each frame becomes five or more packets, and at 2 % loss some frame is hit several times a second. Input itself was not the cause: it is on its own unordered channel, about 30 small packets a second, and reached the host at the link's own loss rate in every run.

The engine can simulate a link (`Config::impair`, or `PARLOR_REMOTE_IMPAIR=delay=45,loss=0.02` for a run with real browsers): every datagram in both directions is held 45 ms and 2 % are dropped. The headless Mac host (`tools/remote-seat-spike`, real VideoToolbox encode at 30 fps, 960x720, about 1.6 Mbps of a moving picture) and one real Chrome guest (`crates/parlor-remote/web/lossy.mjs`), 30 s each, page ping 93 to 95 ms:

| Page | Guest | Frames shown per second | Seconds under 10 fps | Freezes (total) | Resends asked / received |
|---|---|---|---|---|---|
| before | idle | 0.8 | 30 of 30 | 4 (17.4 s) | 972 / 0 |
| before | pressing a button | 3.0 | 28 of 30 | 6 (25.4 s) | 820 / 0 |
| RTX offered, no buffer | idle | 27.8 | 0 | 10 (3.4 s) | 90 / 88 |
| RTX offered, no buffer | pressing | 28.5, 29.5 (two runs) | 1, 0 | 6 (2.0 s), 7 (1.5 s) | 105 / 104 |
| RTX offered and the loss buffer (shipped) | idle | 29.9 | 0 | 0 | 118 / 114 |
| RTX offered and the loss buffer (shipped) | pressing | 29.7 (worst second 28) | 0 | 0 | 99 / 99 |

(The spike's picture always moves, so "idle" there is already the bad case; with no loss the same link shows 29.6 fps.) `cargo test -p parlor-remote --test lossy` holds the engine's side of it without a browser: a str0m guest with a decoder model, 12 s of five-packet frames over the same link with input at 30 Hz, shows 30.0 fps with RTX offered (longest gap about 230 ms) and under 60 % of the frames, in freezes of seconds, without.

### Short dropouts (2026-12-29)

A friend's Android phone showed 0 fps with 0.6 Mbps still arriving, seconds apart, upright, with resending offered. str0m stops resending once resends are more than 15 % of a second's bytes and throws away everything still queued. A dropout of a quarter second uses that share up on its own, so anything lost in the next second was never sent again and the picture stood still although video kept arriving. The engine now allows half (`RESEND_SHARE`). Real desktop Chrome against the engine, live seat page, buttons pressed, 640x480 at 30 fps and 1.2 Mbps, 92 ms round trip, about 35 s a run:

| Link | 15 % (before) | 50 % |
|---|---|---|
| 200 ms gone every 1.1 s, 3 % loss | 20.9 fps, 29.7 s frozen, longest 2.7 s | 29.3 fps, 6.0 s, longest 0.46 s |
| 20 % loss | 5.5 fps, 30.6 s frozen, longest 4.7 s | 28.9 fps, 12.2 s, longest 0.67 s |
| 1500 kbps link, 300 ms gone every 4 s, 2 % loss | 29.7 fps, 11.5 s frozen, longest 1.4 s | 29.4 fps, 9.2 s, longest 0.85 s |
| 1500 kbps link, 1 % loss | no freeze | no freeze |

A link slower than the video itself (1150 kbps) is unusable either way until the app lowers the bitrate. The 15 % rule was there all along, so this explains freezes on a link that drops out, not why it was fine on 2026-12-18. Not measured on a phone, and the friend's own link was not measured. `a_short_dropout_is_repaired_and_does_not_stop_the_resending` holds the engine's side.

Looked at and left alone, because the measurements did not ask for them: forward error correction (retransmission already repairs every loss inside the buffer at this loss rate; FEC would add bitrate to every guest), pacing of keyframe bursts (the simulated link has no queue to overflow, so it cannot show a burst being dropped; a real router can, see "Not proven"), reference-frame invalidation or intra refresh in place of keyframes (with RTX the browser asked for a keyframe once in six runs), and a history of masks in each input message (a press whose packet is lost and that is released within 16 ms can still be missed).

## Capacity and degradation

Evidence: 7 simultaneous Chrome guests held 44-59 fps with 0 lost packets and 0 freezes on the Mac, while the single shared encoder kept producing about 60 frames per second (encode cost does not grow with guests). Per extra guest the host spends roughly **2-3 % of one core** (packetise + SRTP) and **one more stream of upload**, which is the real limit: 7 guests at 2.5 Mbps is 18 Mbps.

Chosen ceilings (`RemoteDevice.maxGuests`, enforced by the host and shown honestly in the UI):

| Host | Guests | Why |
|---|---|---|
| Mac | **7** (8 peers in the relay lobby is the other cap; browser guests leave the lobby after connecting) | Measured above |
| iPad | **6** | Same per-guest cost; fanless but thermally limited and often on Wi-Fi only. Not measured on hardware |
| iPhone | **4** | Same per-guest cost; sustained encode + 4 uploads on a phone is a heat and cellular-uplink question. Not measured on hardware |
| Apple TV | none (menu hidden) | No Settings entry, no input device for approval |

These numbers for iPhone and iPad are engineering limits derived from the measured per-guest cost, a thermal margin, and typical uplinks; they are enforced at run time by the governor below, and should be tightened or raised after a device run.

One shared encode serves everyone, so quality follows the table, not each guest:

1. **Shared uplink budget** `RemoteSeatPolicy.uplinkBudgetKbps` = 12 Mbps split across the live guests (7 guests ≈ 1.7 Mbps each; 2 guests keep the full 2.5 Mbps).
2. **Slowest guest sets the bitrate** (`RemoteLink`): no WebRTC bandwidth estimator or pacer. The stream starts at the preset's rate (Automatic 2.2 Mbps, climbing to 6); two seconds of more than 8 % loss, or a round trip 120 ms over that guest's best, cut it by 30 %, and loss over 25 % halves it at once (floor 250 kbps). After a cut it only climbs while the stream is really using the rate, and creeps near the rate that failed. Under 900 kbps the picture is 240 lines, under 1.8 Mbps 480, else 720, and under 700 kbps 30 fps (stepping back up needs 25 % headroom). The host sees "slow connection" in the table panel, never as a banner.
3. **Heat, Low Power Mode, or the encoder dropping more than 15 % of frames**: 30 fps and at most 1.5 Mbps (rebuilds the encoder once; one keyframe).
4. **Very hot (thermal critical) or encoder dropping more than 40 %**: only the first guest keeps a player seat, extras watch, and new joins are refused.
5. **More guests than a device's ceiling**: "The table is full" with a clear message in the browser.

Quality choices: Automatic (adapts), Long distance (30 fps, 240 lines, ~0.5 Mbps), Smooth (30 fps, ~1 Mbps), Balanced (60 fps, ~2.5 Mbps), Sharp (60 fps, ~5 Mbps).

## Security and privacy

* **The invite link is the capability.** `https://<relay>/seat/?c=<room>#s=<secret>`: the room code comes from the relay (`crypto.getRandomValues`, 31^5 ≈ 28.6 M values) and the secret is **16 random characters (80 bits)** generated on the host. The secret is in the URL *fragment*, which browsers never send in HTTP requests or Referer. It is checked with a constant-time compare on the host; a wrong or stale secret is refused with "That invite link isn't valid any more". **New link** rotates it at any time.
* **The host approves every guest** (auto-approve is a visible, off-by-default toggle). Approval is per guest, per page load; the SDP answer is only ever sent to the relay peer that asked, so someone who learns the room code cannot get media.
* **A netplay room's members bring a pass** (docs/NETPLAY.md, "Anyone's library"). When a room plays one player's game, the owner's app makes a separate secret for every member and sends it to that member alone. A join with such a secret is let in without asking, into the seat the room gave them, and a reload replaces their earlier page; those seats are held, so someone with the plain invite link never gets one. A member who leaves the room, or is kicked, loses their pass. Everyone else still has to be approved.
* **Kick** sends `kick` on the data channel, then closes that peer connection (0.4 s later so the message arrives) and forgets its seat. A removed guest who still has the link can ask again and the host sees a new request; use **New link** to stop that. (The guest id is random per page load, so a kick is not a hard ban; the real control is the rotating secret plus approval.)
* **Rate limits and bounds**: relay 40 msg/s and 16 KB per message (existing); host accepts offers ≤ 14 KB, names ≤ 20 chars, at most 4 pending requests, one open request per guest id, at most 7 guests, control messages ≤ 512 bytes, 30 s to connect before a stalled guest is dropped, 120 s for an unanswered request.
* **No logs**: the relay is unchanged and keeps nothing; the engine writes nothing (debug prints only when `PARLOR_REMOTE_DEBUG` is set in a developer build); the page uses no analytics, no cookies, no third-party scripts (only a remembered display name in `localStorage`). The only third parties contacted are the two public STUN servers by IP and port. `_headers` (see "Deploying") sets `Referrer-Policy: no-referrer`, a strict CSP and a Permissions-Policy.
* **What the relay and STUN servers can see**: the room code, the guest's name and SDP (which contains the guest's and host's IP addresses) and the secret in the join message, as the relay is already trusted not to log. The secret defeats guessing, not a malicious relay; a host who does not trust the relay should not use it for this. Media and input are end-to-end encrypted between the two devices (DTLS-SRTP, DTLS data channels).
* **Guest cannot do anything but press buttons**: input is a 16-bit mask for the guest's own seat only; the host never executes anything from the page.

## Failure modes

| Situation | What happens |
|---|---|
| Guest behind a network that blocks UDP / symmetric NAT on both sides (some school, work and carrier-grade NAT networks) | ICE cannot pair; after 20 s the page says "Couldn't connect directly. Some networks block this kind of connection. Try another network or Wi-Fi." **There is no relay for media**: a TURN service is not free and keyless, so none is configured. Cloudflare's TURN gives a free allowance but requires an account and an API key held by the owner; skipped on purpose. If the owner ever wants it, it is a one-line change (`ICE` in the page, `iceServers` plus a TURN-capable candidate path in the engine); the engine currently only gathers host and server-reflexive candidates |
| Both on the same Wi-Fi | Host candidates pair directly (LAN speed). Browsers hide local addresses behind mDNS names; the host still answers the guest's checks because it advertises raw addresses, which is how the spike connected |
| Host switches network (Wi-Fi to cellular) mid-game | The connection drops; guests see "The connection dropped" and rejoin through the same link (a new request) |
| Host app backgrounds | iOS suspends the emulator and the stream; guests see frozen video then a timeout. The in-game panel and README tell hosts to keep Parlor open |
| Lost video packets | NACK retransmit over RTX, which the page must offer (`videoCodecs` in the page: H.264 **and** `video/rtx`; str0m does not resend to a guest that did not offer RTX, see "Measured over a bad link"). While the browser is asking for resends the page holds the picture back by a round trip plus 40 ms (60 to 200 ms, `bufferMs`), so a repair arrives before its frame is due; ten seconds after the last resend request it holds nothing again. A keyframe is requested on persistent loss (PLI), limited to one per 0.4 s (requests inside the gap are delayed and merged, not dropped). When the game gives no new picture (a still screen, a core that duplicates frames) the capture tap re-encodes the last picture every 0.1 s for a browser guest (0.5 s when only recording) and cuts a requested keyframe from it at once; the desktop host repeats a static picture after 0.5 s. |
| Guest on very slow link | Bandwidth estimate lowers the shared bitrate; if still too slow the guest is told and can be moved to watch-only by the host |
| Game has fewer seats than guests | Extras are watchers (video only), shown as WATCH in the roster |
| Hot host | See degradation steps 3-4 |
| Relay unreachable | Invite screen shows "Couldn't reach the lobby". Guests already connected are unaffected (they left the relay) |
| Old browser | Page checks for `RTCPeerConnection`; `requestVideoFrameCallback`, `playoutDelayHint` and `jitterBufferTarget` are optional |

## Deploying (owner action; nothing has been deployed)

The Tether Worker needs **no code change**: the lobby already forwards `msg` with `to`, caps peers at 8 and holds nothing. Only static files are added to its asset directory:

1. `crates/parlor-remote/web/index.html` and `Tether/web/public/seat/index.html` are the same file (the Tether copy also has `skins.json` next to it, generated by `scripts/export-seat-skins.sh`); change one, copy it to the other. As of 2026-12-15 the Tether copy is the one that was ahead.
2. Append `crates/parlor-remote/web/_headers` to `Tether/web/public/_headers` (create it if absent; Workers static assets honour it).
3. `cd Tether/relay && npx wrangler deploy`.

Cost: static asset requests on the Workers free plan; media never touches the Worker. Joins add about 3 relay messages per guest (≈ 0.15 Durable Object requests), negligible next to netplay.

The page and host protocol are versioned (`"v":1` in `join`); a host refuses an older page politely ("That page is out of date. Reload and try again.").

## Seat page layout and input rules

The playing screen is a fixed grid: a 30 px bar (player chip, menu button), the picture, the pad. Nothing in the bar or picture can change a row's size, so the picture never moves: text never wraps, the connection details (ping, fps, Mbps, loss, stalled; off by default, `seat.debug` / `?debug=1` / long press on the chip / Menu) are an absolute overlay, the menu is a layer. Upright, the pad is at the bottom; sideways, each hand's controls sit in the margin beside the picture, which the page works out from the picture's own shape and `--pm`, shrinking the pad to half size and then the picture before it would draw a control over the picture. The sideways pad is two small layers (`.hand`), one per margin, and nothing puts an opacity, filter or layer around the whole pad: that makes the browser draw every video frame twice (Tether `qa/seat-layers.mjs` checks it in a browser). Everything between `<input-path>` markers in the page runs per touch, key or frame and must not read layout or build objects; `node crates/parlor-remote/web/seat-pure.mjs` (CI job `seat-page`) evaluates the page's `<pure>` block for all skins at 360x640, 412x915, 915x412, 640x360 and 768x1024 and lints the input path by text. Frame rate is counted from `getVideoPlaybackQuality().totalVideoFrames`, not from `requestVideoFrameCallback`; a keyframe request (`{"t":"key","why":"stall"}`) is never sent within 1.5 s of input or after the page's own check ran late. Full screen reports itself through `document.fullscreenElement` and `<html data-fullscreen>`; there is no JavaScript bridge.

## Verifying

```bash
cargo test --release -p parlor-remote                       # str0m-vs-str0m loopback: connect, H.264 + Opus out, data channels both ways, table limit; `--test lossy`: frame rate over a 90 ms, 2 % loss link with and without RTX
bash scripts/build-host.sh macosx && bash Cores/bumperbash/build.sh macosx && bash tools/remote-seat-spike/build.sh
# local relay: copy Tether/relay + web/public to a scratch dir, add crates/parlor-remote/web/index.html as web/public/seat/index.html, `npx wrangler dev --port 8799`
.build/remote-seat-spike --auto --code SPIKE --secret TESTSECRET12345A --ports 8        # headless Mac host (capture pipeline + engine)
cd <dir with playwright-core>; node <repo>/crates/parlor-remote/web/e2e.mjs "http://localhost:8799/seat/?c=SPIKE#s=TESTSECRET12345A" --guests 4 --seconds 20
node <repo>/crates/parlor-remote/web/control.mjs ...        # approve / watch / bad secret / seat move / kick (host without --auto, commands on stdin)
xcodebuild -project Apple/Parlor/Parlor.xcodeproj -scheme ParlorLogicTests ...   # RemoteSeatTests: policy, Annex-B, Opus
```

`control.mjs` result on 2026-12-03: 8 of 8 checks pass (wrong secret refused; guests wait for approval; player seat; watch-only; move a watcher to a seat; occupied seat refused; kick removes the guest and shows the reason; other guests unaffected).

## Not proven yet (be honest)

* **Real devices as host.** Everything above ran on a Mac. iPhone and iPad runs (heat, battery, cellular uplink, background behaviour) are still to do; the iPhone cap of 4 and iPad cap of 6 are conservative guesses from the measured per-guest cost.
* **Real networks.** Loopback only: no STUN/NAT traversal across the internet, no cellular. Loss and delay are simulated in the engine (uniform random loss, fixed delay): real links lose packets in bursts, reorder them, and drop a keyframe's burst at a full router queue, none of which the simulation shows. Whether the 2026-12-17 fix is enough for the friend at 90 ms needs that friend. The engine gathers host + server-reflexive candidates and the page includes the same, but a cross-NAT run with a friend's phone is the first thing to try.
* **Safari, Firefox, Android Chrome guests.** Only desktop Chrome was driven. Constrained Baseline H.264 and Opus are the lowest-common-denominator choices for exactly this reason.
* **Combining browser guests with a live netplay match.** A remote-seat session is its own relay lobby and runs the plain single-device game loop (browser guests take the ports after the host's). Mixing with rollback netplay (browser guests in the couch slots of a netplay host) is a follow-up.
* **Analog sticks and pointer/touchscreen games (DS)** are not carried.
* **Apple TV** is excluded from the menu and UI; the Rust library and ParlorTV build and link with the pure-Rust crypto backend, but it has never been run there.
