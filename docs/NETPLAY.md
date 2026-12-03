# Remote play (netplay)

Status: implemented on the `claude/parlor-netplay-c33d48` branch. Design context: [DESIGN.md](DESIGN.md) section 3 and [research/netplay.md](research/netplay.md). Rules this build keeps: **no accounts, the relay stores and logs nothing, no infrastructure of ours** (the free Tether relay Worker only forwards small JSON messages), offline play is untouched.

## What exists

| Piece | Where | Notes |
|---|---|---|
| Netcode engine | `crates/parlor-netplay` | Sans-IO. Rollback (GGPO-style) or pure lockstep, 1-4 slots, spectators, state-hash desync detection, host-authoritative resync. 19 tests. |
| libretro adapter + C ABI | `crates/parlor-host/src/netplay*.rs`, `include/parlor_host.h` (`pn_*`) | `HostSim` makes a libretro core a `Sim`; resimulated frames are muted so audio never plays twice. |
| Per-core allow-list | `crates/parlor-netplay/data/allowlist.json` | Status plus test evidence per core. Refused cores get a plain-language reason. |
| Sync-test | `parlor-netplay::synctest` | Save, step, load, re-step, byte-compare, every frame. Finds nondeterministic or incompletely serialized cores. |
| Network harness | `parlor-netplay::harness`, `examples/harness.rs` | Deterministic virtual-time simulator: latency, jitter, loss, ordered-stream vs datagram, relay 40 msg/s cap. |
| Two-process real-core tests | `crates/parlor-host/tests/netplay.rs`, `src/bin/np_peer.rs` | libretro cores are process-global, so each peer is a process; the test is the relay. |
| App UI | `Apple/Parlor/Sources/Netplay/` | Host / join, roster, rename, ready/start, couch seats, invite link + QR, in-game HUD. |
| Browser guest | `crates/parlor-netplay-web` | Bumper Bash (the unmodified C core) + the same Session compiled to WASM. Page: `web/index.html`, published at `/parlor/` on the relay. |

## Netcode

* Every peer simulates **all** slots. Local input for frame `f + delay` is recorded at frame `f`; remote slots are predicted by repeating their last confirmed input. A late real input that differs from what was simulated rolls back to that frame (load the saved state, resimulate, muted) and continues.
* `confirmed` = the lowest frame some slot still lacks real input for. The simulation may run at most `max_prediction` frames past it (default 12; **0 = pure lockstep** for cores too heavy to resimulate).
* Snapshots are the libretro serialization taken at the start of each frame, in a ring of `max_prediction + delay + 24`. The core must have a fixed-size state; a changing size is refused (`VariableStateSize`).
* **Input delay** defaults to 2 frames; `Session::suggested_delay()` returns `ceil(RTT / 2 / frame)` clamped 1..6 from measured pings. **Time sync**: `time_scale()` stretches the frame period (up to +5 %) on a peer that runs ahead.
* **Desync detection**: every 30 confirmed frames each peer hashes the saved state with 64-bit FNV-1a (bit-identical to `tether_core::fnv1a64`, Tether's default `state_hash`; duplicated so the workspace builds without the Tether checkout, pinned by test vectors) and broadcasts `(frame, hash)`. Frame 0 is hashed too, so a different ROM or core version is caught immediately.
* **Resync**: the host (slot 0 owner) is authoritative. A peer that disagrees with the host asks for a snapshot; the host sends the deflated state in 9 KB chunks (16 KB relay limit), the peer verifies the hash, loads it and continues. The same path serves **spectators** (late join), **rejoin** (a returning player fetches state, fast-forwards, and the other peers, who stalled at the prediction limit, carry on) and **desync repair**.
* **Couch + remote**: one device can own several slots (`local_slots`), so "two on this iPad + one friend on a phone" is a single peer with slots 0,1.
* Errors a user can see (all from `NetplayError` / `AllowError`): core cannot save its state; state size changes; core refused a load; core not tested; core blocked with reason; mismatched ROM (frame-0 hash).

## Determinism policy and the allow-list

Nothing is assumed deterministic. `allowlist.json` has three statuses: `verified` (passes sync-test **and** cross-architecture golden parity; may play with browser guests), `same_build` (passes locally; allowed between native apps running the same build only), `blocked` (reason shown to the user). A core that is not listed is "not tested yet".

Evidence collected on 2026-12-02 (`cargo test --release -p parlor-host --test netplay_matrix -- --nocapture`):

| Core / content | Result | Detail |
|---|---|---|
| bumperbash | **verified** | 1200 frames pass; state 4748 B; native macOS arm64 vs WASM32 hash vectors identical for 3600 frames x 4 players (60 hashes); two-process soak with 45 ms + 30 ms jitter + 4 % loss: 0 disagreements; forced desync detected and healed; late spectator via snapshot |
| sliceshowdown, pizzapuck, toppingpanic (Parlor Arcade originals, `Cores/kit`) | same_build | each: sync-test 1200 frames pass (state 3.5 / 3.6 / 4.6 KB, about 0.1 ms/frame); native golden vector 3600 frames x 4 players in `crates/parlor-host/tests/golden/`; two-process soak 900 frames with 45 ms + 30 ms jitter + 4 % loss: 0 disagreements of 30 hashes. Not `verified` because there is no WASM parity run yet (the web guest only builds Bumper Bash) |
| fceumm / nes/rhde.nes | same_build | sync-test 600 frames pass, state 21,958 B. No soak, no iOS/WASM parity yet |
| mgba / gb, gba | **blocked** | gb: frame 9 re-run differs (byte 768); gba: frame 2 load(save()) differs (byte 306). State carries non-game bytes (clock); needs a frozen-clock option and a canonical hash |
| stella / 2600 | **blocked** | frame 0 load(save()) differs at byte 557 |
| genesis_plus_gx / Genesis | **blocked** | frame 0 re-run differs at byte 144284 |
| pcsx_rearmed | blocked by design | PS1 is too heavy to resimulate; lockstep later |

This is the honest result: of the real cores we have, only the original and one NES core pass the strict test today. The failing cores are fixable (canonical hashing over game-visible regions, frozen RTC), tracked as follow-ups; they are not silently enabled.

## Transport: decision and trade-off

**Constraint**: the Tether relay is JSON text only, 16 KB/message, **40 msg/s per peer**, 8 peers, nothing stored. 60 Hz per-frame packets (60 msg/s) are impossible.

| Option | Latency | Cost / quota | Work and risk |
|---|---|---|---|
| **A. Batched inputs over the relay WebSocket (chosen)** | +<=50 ms batching, plus relay RTT (ordered stream: loss = stall) | every incoming message bills 1/20 of a Durable Object request (see below) | Done; works for native + browser guests with the existing relay, no relay change |
| B. P2P WebRTC data channels, relay as signaling only | direct path, unordered/unreliable channel, lowest latency | relay only sees ~6 messages per session; TURN fallback optional (Cloudflare free 1,000 GB) | Needs a native WebRTC stack on Apple (stasel xcframework is large and lists no tvOS; libdatachannel from source) and Android; ICE/NAT failures to handle |

**Decision: A now, B as the scaling follow-up.** The relay already forwards `msg` with an optional `to`, so SDP/ICE signaling needs **no relay change** (no "signaling-only mode" is required server-side); the blocker for B is the client-side WebRTC dependency, not the relay. The engine is transport-agnostic (`drain_out`/`handle` carry opaque text), so B swaps the transport only.

How A stays under the limits: inputs go out only on change (at most every 50 ms) plus a 100 ms heartbeat, each message carrying the last <=64 frames of that peer's inputs and per-slot acks (redundancy replaces per-frame packets); typical 15-16 msg/s per peer, ~1.5 KB/s. Prediction window 12 frames (200 ms) covers the 100 ms heartbeat plus one-way latency.

### Harness numbers

`cargo run -p parlor-netplay --release --example harness` (60 s of play per row, 2 peers over the simulated ordered relay link, relay cap 40 msg/s enforced; RTT is measured by the in-band ping, which includes jitter queueing):

| scenario | msgs/s/peer | bytes/s/peer | rollbacks/min | resim frames/s | stalled | max rollback (f) | RTT ms | dropped by relay cap | hash disagreements |
|---|---|---|---|---|---|---|---|---|---|
| ws relay, RTT 20 ms, jitter 5, loss 0%, delay 1f | 15.8 | 1402 | 117.5 | 3.0 | 0.0% | 3 | 25.8 | 0 | 0 |
| ws relay, RTT 60 ms, jitter 15, loss 0%, delay 2f | 15.9 | 1573 | 238.3 | 7.3 | 0.0% | 4 | 75.3 | 0 | 0 |
| ws relay, RTT 100 ms, jitter 30, loss 1%, delay 3f | 15.8 | 1743 | 190.8 | 11.0 | 1.4% | 12 | 132.5 | 0 | 0 |
| ws relay, RTT 160 ms, jitter 40, loss 2%, delay 5f | 15.6 | 1965 | 129.4 | 14.8 | 5.2% | 12 | 214.9 | 0 | 0 |
| ws relay, RTT 250 ms, jitter 60, loss 5%, delay 6f | 15.2 | 2289 | 153.9 | 16.7 | 25.1% | 12 | 535.4 | 0 | 0 |
| naive 60 Hz packets (rejected by cap), RTT 60 | 65.8 | 7315 | 188.1 | 8.4 | 16.9% | 12 | 72.0 | 3792 | 0 |
| 10 Hz batches, heartbeat 200 ms, RTT 60 | 10.7 | 1106 | 204.1 | 10.2 | 0.0% | 7 | 72.0 | 0 | 0 |
| 4 players, RTT 60 (peer 0 shown) | 17.8 | 1936 | 604.2 | 17.7 | 0.0% | 4 | 72.1 | 0 | 0 |
| pure lockstep, delay 4f, RTT 60 | 15.2 | 1344 | 0.0 | 0.0 | 35.6% | 0 | 69.7 | 0 | 0 |

Reading it: up to ~160 ms RTT is playable (<=5 % stalled); at 250 ms with 5 % loss an ordered stream stalls a quarter of the time, which is where P2P datagrams (B) would help most. 60 Hz packets are rejected 3,792 times per minute by the cap and lose a sixth of the frames. Lockstep needs delay 4 and still stalls 36 % of ticks at RTT 60 on this link, which is why rollback is the default for cores that can resimulate.

### The free-tier quota is the real limit (measured, not hidden)

Cloudflare bills incoming WebSocket messages to a Durable Object at 20:1 against the Free plan's 100,000 requests/day ([research/netplay.md](research/netplay.md) section 3, doc-verified). At 15.8 msg/s per peer, a 2-player session is ~31.6 incoming msgs/s = 1.6 requests/s = ~5,700 requests/hour. **The shared Worker can therefore carry about 17 session-hours per day in total** (about 26 at 10 Hz heartbeat). Play is also limited by the same budget the other Tether games use. That is "basically free" for a friends-and-family app, not for a hit. Mitigations, in order: (1) the 10 Hz profile (`min_send_ms`/`heartbeat_ms`); (2) move the relay to Workers Paid ($5/month = 10 M requests) if usage ever warrants it; (3) option B. Nothing is logged or stored in any of them.

## Wire protocol (for web and future clients)

One relay `msg` payload = one JSON object. `k:"np"` is engine traffic (opaque to the app, produced/consumed by `parlor-netplay`); `k:"pl"` is lobby control. u64 values travel as hex strings.

* `{"k":"np","t":"in","f":<from frame>,"c":<sender frame>,"s":[[slot,[mask...]]],"a":[[slot,<next frame needed>]]}` inputs (redundant), acks
* `{"k":"np","t":"h","p":<slot|-1>,"f":<frame>,"h":"<hex>"}` state hash; `ping`/`pong` (`n`,`ts`) for RTT; `rq` snapshot request; `snap` (`f`,`h`,`len`,`i`,`n`,`d`=base64 deflate chunk)
* `{"k":"pl","t":"hello","tok","couch","spec","core","crc"}` guest to host; `ready {tok,on}`; `couch {tok,n}`
* `{"k":"pl","t":"roster","game":{core,title,crc,max},"started","delay","pred","members":[{tok,peer,ready,spec,slots[]}]}` host to everyone. The host owns the roster; a member's `tok` (random per session) keeps their seat across relay reconnects (the relay may hand out a new peer id). `started:true` is the start signal; slots are compacted contiguous from 0 at start.
* Joypad masks are libretro `RETRO_DEVICE_ID_JOYPAD_*` bits (u16). Analog axes are not carried yet (Bumper Bash and the 8/16-bit allow-list targets are digital).

Untrusted-peer hardening: decode rejects malformed/oversized frames (limits on slots, window and chunk sizes), ignores inputs for local slots, caps rosters at 16 members, ring-limits input acceptance, and verifies snapshot hashes. Snapshots are only accepted when we asked for one.

## UI flow (app)

* Library: context menu **Play with friends...** on a game whose core is allowed (hidden otherwise); toolbar **Join a friend's game**; opening an invite link (`.../parlor/?c=CODE`) pre-fills the join sheet.
* Lobby: room code, QR, share sheet; roster with seat chips (P1, P1+P2, watcher), ready checkmarks, **Away** for dropped players; players edit their name any time (relay `name` message updates everyone) and choose how many players are on this device; Ready; host **Start** is enabled when all players are ready. Spectate is a join option; a full table or a game already in progress joins as a spectator.
* In game: ping chip, "Waiting for the other players..." when stalled, "Reconnecting..." when the relay drops (Tether's `RelayClient` reconnects with backoff and the model re-sends `hello` so the seat is kept), "Out of sync. Fixing..." / "Back in sync". Save states, rewind, fast-forward and autosave are off during a match (they would desync); local pause is a no-op so nobody freezes the table.
* Leaving as host ends the match for guests ("The host left the game"). Dropping mid-match keeps the seat; the others wait (stall), they do not get a silent AI substitute.

## Browser guests

`crates/parlor-netplay-web` compiles the unmodified `Cores/bumperbash/bumperbash.c` with clang's wasm32 backend plus the same `Session`, behind wasm-bindgen (`Guest`). The page (`web/index.html`, `parlor.js`, 291 KB wasm) joins by code, shows the roster, readies, then runs the game at 60 Hz with keyboard or touch pad, canvas and WebAudio. It speaks the protocol above, so a browser can fill any seat or spectate. Only `verified` cores can be built this way (any new one needs the same parity evidence). The page is hosted on the relay Worker under `/parlor/` (source of truth is this repo; Tether's `web/public/parlor/` is a deployed copy). Build: `cd crates/parlor-netplay-web && wasm-pack build --release --target web --out-dir web/pkg` (needs `brew install llvm` for clang's wasm backend; `WASM_CLANG` overrides the path).

Browser guests for **any** game (not just Bumper Bash) are a different feature: the host streams its own picture and sound to the browser and the browser sends only controller input. See [REMOTE-SEAT.md](REMOTE-SEAT.md).

## Verifying

```bash
cargo test -p parlor-netplay                                   # engine, harness, desync, spectator, wire, allow-list
cargo run -p parlor-netplay --release --example harness        # the table above
bash Cores/bumperbash/build.sh macosx                          # core for the real-core tests
cargo test --release -p parlor-host -- --test-threads=1        # real cores are process-global: run serially. Includes two real processes with injected latency/loss
cargo test --release -p parlor-host --test netplay_matrix -- --nocapture   # sync-test evidence + golden vector
cd crates/parlor-netplay-web && wasm-pack build --release --target nodejs --out-dir web/pkg-node && node web/parity.mjs
```

## Known limits and owner decisions

1. **Relay quota** (above): decide whether ~17 session-hours/day on the free plan is acceptable, or budget $5/month for Workers Paid, or fund option B (WebRTC).
2. Hosting the browser page on the shared Tether Worker means a Tether redeploy ships it; the page and the Rust/WASM source live in the Parlor repo.
3. Only Bumper Bash is `verified`; NES (FCEUmm) is `same_build`. mGBA, Stella and Genesis Plus GX fail the strict test today (details above); enabling them needs per-core canonical hashing and frozen clocks.
4. No analog sticks or pointer/lightgun input on the wire yet.
5. Host-leaves ends the match (no host migration of the game authority); a dropped player stalls everyone until they return or leave (no AI/zero-input substitution).
6. TetherKit is a local XcodeGen package (`../../../Tether/swift/TetherKit`); CI needs it vendored or cloned (same caveat as the other Tether apps). In git worktrees that path needs a sibling `Tether` checkout or symlink.
7. Native apps do not yet handle `https://.../parlor/?c=CODE` as a universal link (needs an associated domain and apple-app-site-association on the Worker); the in-app "Join" flow and the web page work today.
8. tvOS/macOS builds of the lobby compile paths are written but only the iOS Simulator was run.
