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
| fceumm / NES | same_build | 2026-12-03: sync-test 900 frames on 5 of 6 bundled ROMs (rhde 21,958 B, croom, thwaite128, zorchen-runner, robotfindskitten); soak 900 frames on rhde and croom: 0 disagreements of 30; golden vectors. **annalog.nes (MMC3 + battery RAM) fails at frame 3**: input/APU-dependent state the core does not save. Kept allowed with that exception noted (owner decision) |
| mgba / Game Boy, Game Boy Color | same_build (1 player + spectators) | core patched (frozen clock, no turbo). 8 of 8 ROMs pass 900 frames, 7 of 8 pass 2,400; soak 900 frames on tobu.gb and geometrix.gbc: 0 of 30. **waternet.gbc diverges at frame 994** (timer register after a reload). Canonical hash ignores the sound generator's private state |
| mgba / Game Boy Advance | **blocked** | load(save()) differs in the sound generator from frame 0 and a replayed frame drifts 8 cycles on some frames; soak: 29 of 30 hashes disagree |
| clownmdemu / Mega Drive (the shipped Genesis core) | same_build | unpatched. 900 frames on 3 ROMs (1,132,752 B state, 1.6-2.2 ms per sync-test frame); soak on FIREBRAWL and kleleatoms: 0 of 30; golden vectors |
| genesis_plus_gx, blastem / Genesis | **blocked** | gpgx: re-run differs from frame 0 (RAM/VDP); blastem: load(save()) differs at frame 7. Neither is the shipped core |
| stella / Atari 2600 | same_build | core patched (4 fixes). 900 frames on 3 ROMs (1,216 B); soak on 2: 0 of 30; golden vectors |
| prosystem / Atari 7800 | same_build | core patched (carry-over cycles and RIOT timer added to the state). 900 frames on the one bundled ROM; soak 0 of 30; golden vector |
| pce_fast / PC Engine | same_build | unpatched. 900 frames (80,586 B); soak 0 of 30; golden vector |
| gearsystem / SMS, Game Gear | **blocked** | sync-test passes (900 frames, 3 ROMs, two sound clocks masked) but the soak shows 1-3 transient hash disagreements per 20-30 after rollbacks |
| bsnes / SNES | **blocked** | synchronised save states move the timeline; a replayed frame differs from frame 1. See "What was tried" below |
| mesens (Mesen-S) / SNES | same_build, **not shipped** | `mesen-s_ramstate=All 0s`; 900 frames pass, soak 0 of 30; 534,528 B state, about 3.5 ms per save-and-step |
| handy / Lynx | **blocked** | replay ends a few cycles apart from frame 9 |
| mednafen_lynx / Lynx | same_build, **not shipped** | 900 frames, soak 0 of 30 |
| pcsx_rearmed (PS1, 4.4 MB), mupen64plus_next (N64, 16.8 MB), melonds (DS, 6.5 MB, re-run differs at frame 37), ppsspp (PSP, 80 MB) | **blocked** | all fail the sync-test at or near frame 0; far too heavy to resimulate on a phone. Only fixed-delay lockstep could ever work, and none is deterministic enough yet |

Evidence from 2026-12-03 comes from `netplay_wide` (sync-test on every bundled homebrew ROM), `netplay` `real_cores_two_process_rollback_soak` (two processes, 45 ms + 30 ms jitter, 4 % loss, forced rollbacks up to 12 frames deep, 30 hash exchanges per run) and `netplay_golden` (native hash vectors, 3600 frames x 2 players). Each row's full evidence is in `allowlist.json`.

The honest summary: **real emulator cores are not deterministic out of the box, and each needed its own diagnosis.** Of the eight emulator cores now allowed, four needed a patch or a forced option (mGBA, Stella, ProSystem, Mesen-S); FCEUmm, ClownMDEmu, Beetle PCE Fast and Beetle Lynx passed unchanged. Nothing is enabled on a one-frame sync-test alone: the soak and golden vectors are required too, and that is what kept Gearsystem blocked.

## Making real cores deterministic (2026-12-03)

Three mechanisms, all driven by `crates/parlor-host/src/netplay_cores.rs`, keyed by the core's library name:

1. **Remote-play mode** (`Host::enter_netplay_mode`, `ph_enter_netplay_mode`): forces core options before the game loads (the app calls it in `PlayerSession.start` whenever a remote-play session exists; `pn_tick` calls it again as a safeguard). Options that a core does not declare are still answered by the host's GET_VARIABLE, so they never appear in Core settings. Today: `mgba_parlor_netplay`, `stella_parlor_netplay`, `mesen-s_ramstate`.
2. **Canonical state** (`Sim::canonical`): what two peers hash and what the sync-test compares. Snapshots for rollback and resync still carry the full state. Masks: mGBA Game Boy sound generator state, rendered audio and NR52 channel bits; Gearsystem's two sound clocks; ProSystem's dead stack bytes (below the stack pointer). Each mask is a documented byte range from the core's own state layout, and was added only after the diff showed those bytes (and only those) differ.
3. **Core patches** (`scripts/patches/<core>.sh`, applied to an out-of-tree copy by `build-core.sh`; mGBA's by `build-core-mgba.sh`):
   * `mgba.sh`: remote-play mode uses mGBA's own fake-epoch clock (advances with emulated frames, so the real-time clock of Game Boy and GBA cartridges is identical on both peers) and disables the libretro wrapper's turbo toggle, which flipped a static flag on every frame outside the state.
   * `stella.sh`: `JitterEmulation::load` zeroed counters it had just read; `TIA::load` re-applied developer settings after the saved flags; `Audio::save` wrote and cleared the audio sample list; the power-on RNG seed came from the clock (constant in remote-play mode).
   * `prosystem.sh`: the 7800 frame loop carries leftover cycles and a RIOT timer between frames and neither was in the state (+64 bytes; old states still load).

Also changed in the harness: `sync_test_with(ReloadCheck::{Exact, ReplayOnly})` (kept for cores like bsnes whose reload may differ in bookkeeping bytes; no allowed core uses `ReplayOnly`), the allow-list gained `max_players` (mGBA exposes one controller: the roster offers one seat and the rest watch) and `blocked_systems` (mGBA is cleared for Game Boy and Color, not Advance), and the library menu now shows "Play with friends: not available" with the reason instead of hiding the option.

### What was tried and did not work

* **bsnes**: libretro's `retro_serialize` calls `System::serialize(synchronize = true)`, which runs the emulator forward to a sync point on every save. A rollback replay saves a loaded state again before stepping, so it takes an extra run the original timeline did not. Teaching it that a loaded or just-saved state is already synchronised made the sync-test pass for longer (first failure moved from frame 1 to frame 9 and 57) but not completely. libco's non-synchronised states (`co_serializable()` is 1 on arm64) were exact in-process but contain the co-thread stacks, i.e. absolute return addresses, so they cannot be sent to another device. bsnes also seeds its RNG from `clock()` and serializes it (CORE-QA.md), so frame 0 would differ between peers. The experiment is not shipped.
* **Genesis Plus GX / BlastEm**: not the shipped Genesis core (ClownMDEmu passes without changes), so no time was spent beyond the diagnosis in the table.
* **mGBA Game Boy Advance**: the `GBAAudioDeserialize` register rewrites explain the sound state diff, but a replayed frame still drifts 8 cycles on some frames; not found.
* **Gearsystem**: see the table. The one-frame sync-test hides the problem; only the multi-frame soak exposes it.

### Frame-0 / ROM matching

Peers hash frame 0 like any other frame, so a different ROM or core build is caught at once; the guest also needs the same game in its library (matched by core, then CRC-32). The hash covers battery saves held in the state. The app does not inject its stored SRAM into a remote-play session (`PlayerSession` skips it when a session exists), but a core that reads its own save file from the save folder (mGBA) still can, so two players with different save files for the same game start in different states: the frame-0 hash disagrees at once and the host's state wins through the normal resync. The soak runs both peers from empty save folders and frame 0 agrees for every allowed core.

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
* **Pre-game lobby (no game chosen yet).** A host may open a room before any game is loaded, so everyone picks together. Backward compatible: a client that predates it sees an empty `game.core` and says it cannot seat that game, so hosts of a pre-game room should expect only current builds.
  * `roster` gains `"pre": true` while no game is chosen (then `game` is `{core:"",title:"",crc:"",max:4}` and `started` is false) and `"picks":[{tok,core,crc,title,sys}]` (suggestions, at most 8, newest last; `sys` is the system id). A chosen game sets `game` as today, `pre` false (or absent), `picks` empty.
  * `{"k":"pl","t":"lib","tok","games":[{core,crc,title,sys}]}` member to host, each seated player's netplay-capable games (title at most 60 chars, at most 300 entries; only core id, crc, title and system id, never paths or files). Rules (decisions D1, D4, D5, D8):
    * **To the host only**: addressed to the host's relay peer id, never broadcast. Sent only while the room is pre-game (`roster.pre` true), or on first join to a room that is pre. Never in a classic host(game:) room, and never after a game has been chosen or started.
    * Sent once the host has seated the player (their token appears in the roster), not with every `hello` retry; sent again after a reconnect and when the player's own library changes while the room is pre.
    * **Spectators never send `lib`** and never count toward `common`.
    * A game whose file is not downloaded on this device (cloud-only) is not put in `lib`.
    * Implementations build the list and run the allow-list checks off the main/UI thread, or cache them and refresh when the library changes (no UI stalls).
  * `{"k":"pl","t":"common","games":[{core,crc,title,sys}]}` host to everyone (a new joiner gets it too): the games **every seated, non-spectator player has**, at most 300, sorted by title. Computed by the host from the `lib` messages plus its own library; a game whose core fails the allow-list check for the table's device kinds (`pn_check_peers`) is left out. The host recomputes and re-sends when anyone joins, leaves or sends a new `lib`. Rules (D2, D5):
    * **Game match.** Two entries are the same game when their cores are equal and (either crc is empty, or the crcs are equal ignoring case). An empty crc means unknown. The guest's lookup after the host chooses uses the same rule, so whatever was offered can always be resolved.
    * **No empty flicker.** While any seated non-spectator player's `lib` has not arrived, the host does not broadcast a new `common`; everyone keeps the previous list. After 3 seconds the host gives up waiting and computes with what it has, then recomputes when a late `lib` arrives.
  * `{"k":"pl","t":"suggest","tok","core","crc"}` **any member, spectators included (D4)**, to host: "let's play this". The host accepts only an entry present in `common`, replaces that member's previous suggestion, and publishes the roster. `{"k":"pl","t":"unsuggest","tok"}` withdraws it. UIs show Suggest to spectators too.
  * **Who may speak (D3).** A guest accepts `common` and `roster` (and `refuse`) only from the host's relay peer id. The host accepts `lib`, `suggest` and `unsuggest` only when the sender's relay peer id owns the `tok` in the roster. The host drops a member's stored `lib` when that member leaves.
  * Choosing is a host action (no message): the host taps a suggestion or any game in `common`. That sets `roster.core/title/crc/max`, clears `pre`, `picks` and every `ready`, and publishes. The host can go **back to picking** (clears the game, sets `pre`, clears ready) until the match has started. Ready and Start work exactly as before once a game is chosen, and Start is disabled while `pre`.
  * **Seat limits (D6).** When the chosen core seats fewer players than are seated, the host re-seats in join order keeping each player's couch count; players left without a seat become watchers (`spec` true, `slots` empty). They stay watchers if the host goes back to picking, until the host's next choose, when everyone who was demoted by a seat limit is re-seated again in join order if the new core has room. The host tracks who was demoted by a seat limit, so a watcher who joined as a watcher is never promoted.
  * **Title (D7).** While `pre`, every client shows the room title "Pick a game" (localised like neighbouring strings), not "Room".
  * Nobody needs a game loaded to be in the room. A member without the chosen game cannot happen (only `common` games can be chosen), but a player who joins after a choice and lacks it gets today's "You need X in your library" message.
* **Anyone's library (nothing in common).** When the table shares no game, it may pick from any seated player's library. The picked game runs on **its owner's device only**, which streams picture and sound to the rest and takes their buttons back: the remote seat ([REMOTE-SEAT.md](REMOTE-SEAT.md)), one per member. No game file or save ever travels, and the core does not have to be on the netplay allow-list, because only one device runs it.
  * **When.** The host decides after every `common` it computes. Two or more players seated and no common game **except the free games that come with Parlor** (every install has those, so counting them would mean the shelves never open). The free games stay on the common list. With anything else in common nothing changes.
  * **Who can.** `hello` and every roster member carry `cap`: `["seat","stream"]` (iPhone, iPad, Mac, Windows, Linux), `["seat"]` (Android, which has no way to capture and stream a running game yet; a desktop without an encoder), `[]` (Apple TV, which has no web view for the seat page). Missing means a build from before this feature.
  * roster `shelf`: `"open"`, or why not: `"old"` (someone seated has an older build), `"tv"` (someone seated cannot take a seat), `"off"` (nobody seated can stream). Absent while there are games in common.
  * `{"k":"pl","t":"shelf","tok","games"}` member to everyone (and directly to whoever comes in later), only while `pre` and `shelf` is `open`: the games that member's device can stream (at most 1000; same four fields as `lib`). Accepted only from the relay peer that owns `tok`, and only if that member has `stream`.
  * `suggest` for such a game adds `own` (the owner's token) and `title`; the entry must match one on the owner's shelf exactly (core, crc **and title**: disc games have no crc). `picks` entries carry the same `own`.
  * The host chooses one: `game.own` in the roster names the owner. The owner sits first and keeps their couch; everyone else gets one controller per device, in join order, up to the system's controller ports; the rest watch (a one-player game: everyone but the owner).
  * `{"k":"pl","t":"seat","c":<room code>,"s":<secret>}` owner to each member directly, once the match has started and the stream is up, and again after a member reconnects. Every member gets **their own secret**. Accepted only from the relay peer the host's roster names as owner; the receiver always builds the relay's own `/seat/` address from it, never an address from the message.
  * `{"k":"pl","t":"over","tok"}` owner to host: the game has ended. The host goes back to picking: couches are handed back, players a small game had turned into watchers are players again, people who dropped out lose their seat, and whoever arrived mid-game to play gets one.
  * **The owner leaves.** Before the start, or by leaving the room: straight back to picking. If their connection just drops (a phone switching apps), the room waits 45 s, then picks again. The host can end it at any time ("Pick another game"). If the **host** leaves, the room closes as always.
  * Latecomers watch and get their own pass.
* **Long lists go out in pages.** The relay drops a message over 16 KB (and anything past 40 messages a second) without a word, so before 1.1.2 a library of roughly 170 games or more never reached the host and the room looked as if nothing was in common. `lib`, `common` and `shelf` are now cut into pages of at most 12,000 bytes of games, 40 ms apart. One page is the message older builds know; more pages add `o` (index of the first game) and `n` (games in all). An older build reads each page as a whole list, so with a long library it sees part of it rather than nothing.
* Joypad masks are libretro `RETRO_DEVICE_ID_JOYPAD_*` bits (u16). Analog axes are not carried yet (Bumper Bash and the 8/16-bit allow-list targets are digital).

Untrusted-peer hardening: decode rejects malformed/oversized frames (limits on slots, window and chunk sizes), ignores inputs for local slots, caps rosters at 16 members, ring-limits input acceptance, and verifies snapshot hashes. Snapshots are only accepted when we asked for one.

## UI flow (app)

* Library: context menu **Play with friends...** on a game whose core is allowed (hidden otherwise); toolbar **Join a friend's game**; opening an invite link (`.../parlor/?c=CODE`) pre-fills the join sheet.
* Apple pre-game lobby: library toolbar/sidebar **Start a lobby** hosts a room with no game. The room shows **Pick a game** (games everyone has, suggestions with who suggested, **Suggest** / **Withdraw** for everyone, **Play this** for the host); once chosen the host also has **Back to picking** until the match starts. Ready and Start stay hidden or disabled while picking.
* Lobby: room code, QR, share sheet; roster with seat chips (P1, P1+P2, watcher), ready checkmarks, **Away** for dropped players; players edit their name any time (relay `name` message updates everyone) and choose how many players are on this device; Ready; host **Start** is enabled when all players are ready. Spectate is a join option; a full table or a game already in progress joins as a spectator.
* Pre-game lobby (Android): **Start a lobby** on the Play with friends screen opens a room with no game; the room shows suggestions and the games everyone has, each with Suggest or Withdraw, and the host also gets **Play this** and, once a game is chosen, **Back to picking**. Ready and Start appear after a choice.
* In game: ping chip, "Waiting for the other players..." when stalled, "Reconnecting..." when the relay drops (Tether's `RelayClient` reconnects with backoff and the model re-sends `hello` so the seat is kept), "Out of sync. Fixing..." / "Back in sync". Save states, rewind, fast-forward and autosave are off during a match (they would desync); local pause is a no-op so nobody freezes the table.
* Windows and Linux: the Join a friend window has **Start a lobby**, which opens a room with no game (pre-game lobby). The room lists the suggestions and the games everyone has, each with Suggest or Withdraw; the host also sees Play this and, once a game is chosen, Back to picking. Ready and Start stay off while no game is chosen. Desktop only lists and picks games its allow-list can play (verified cores).
* **From anyone's library** (every app) appears under the games in common when the only games everyone has are the free ones: one list of every player's games, each with whose library it is from, a search field and Show more. Once chosen the room says "From Ann's library. It runs on their device." The owner's app opens the game as usual; the others get the seat page and are let in without asking (in the app on iPhone, iPad, Mac and Android; in the browser on Windows and Linux). When it cannot open, the room says why.
* Leaving as host ends the match for guests ("The host left the game"). Dropping mid-match keeps the seat; the others wait (stall), they do not get a silent AI substitute.

## Browser guests

`crates/parlor-netplay-web` compiles the unmodified `Cores/bumperbash/bumperbash.c` with clang's wasm32 backend plus the same `Session`, behind wasm-bindgen (`Guest`). The page (`web/index.html`, `parlor.js`, 291 KB wasm) joins by code, shows the roster, readies, then runs the game at 60 Hz with keyboard or touch pad, canvas and WebAudio. It speaks the protocol above, so a browser can fill any seat or spectate. Only `verified` cores can be built this way (any new one needs the same parity evidence). The page is hosted on the relay Worker under `/parlor/` (source of truth is this repo; Tether's `web/public/parlor/` is a deployed copy). Build: `cd crates/parlor-netplay-web && wasm-pack build --release --target web --out-dir web/pkg` (needs `brew install llvm` for clang's wasm backend; `WASM_CLANG` overrides the path).

Browser guests for **any** game (not just Bumper Bash) are a different feature: the host streams its own picture and sound to the browser and the browser sends only controller input. See [REMOTE-SEAT.md](REMOTE-SEAT.md).

## Windows and Linux

The desktop app joins the same rooms with the same wire format (`roster.rs`, `room.rs`, `relay.rs`; docs/DESKTOP.md, "Round three"). Until Windows and Linux builds of the cores have their own golden-vector evidence, desktop hosts and joins only `verified` cores (Bumper Bash), so a desktop player can sit at a table with Apple, Android and browser players for that game. The platform strings in a hello are `windows-x64`, `windows-arm64`, `linux-x64`, `linux-arm64`. Evidence: a headless two-peer test through a local relay on every desktop CI run, and a two-process run of the original Bumper Bash through the deployed relay (`scripts/ci-netplay-selftest.sh`).

## Cross-platform parity (macOS and iOS)

`same_build` used to mean "the same Parlor build on the same kind of device". The golden vectors pinned the Mac arm64 build only. On 2026-12-03 the same test binaries were built for `aarch64-apple-ios-sim` and run **inside the iOS Simulator** (`xcrun simctl spawn`, cores built by `scripts/build-core.sh <core> iphonesimulator`, `PARLOR_CORE_DIR=build/cores/iphonesimulator`). The golden vectors in `crates/parlor-host/tests/golden/` were generated on macOS and **reproduced bit for bit on iOS** for every allow-listed core: NES (fceumm: rhde, croom), Game Boy / Color (mGBA: tobu, geometrix; new vectors), Mega Drive (clownmdemu: FIREBRAWL, kleleatoms), Atari 2600 (stella: 2048, cyloid), Atari 7800 (prosystem: prism-chase), PC Engine (pce_fast: comet-orbs), the three Parlor Arcade originals and Bumper Bash (3600 frames, a hash every 60). The 900-frame sync-test in remote-play mode (`netplay_wide`) gives the same pass and fail set as macOS, including the known failures (annalog.nes, GBA).

Why a simulator run is a fair proxy: the simulator runs the same arm64 instruction set natively on the Mac (no emulation), with the iOS SDK's libc and libm. A device build compiles the same C sources for the same ISA (the cores use no floating-point fast-math flags and no platform `#ifdef` in emulation paths that we know of), so a mismatch on a real iPhone would need a codegen or libm difference that the simulator hides. **A device run has not been done**; it is the one remaining gap, and is cheap: build the test binary for `aarch64-apple-ios` and run it from an XCTest on a phone.

What changed in the product: a core entry's `platforms` list names the platforms whose golden vectors matched (`macos-arm64`, `ios-arm64`). `Allowlist::check_peers` (C ABI `pn_check_peers`) takes the device kind of every player. One kind of device is the old local check; a mix needs every kind to be in the list (or the core to be `verified`). The lobby carries each player's platform (`plat` in hello and roster); a host refuses a player whose device would make the table unproven, with a plain message, and a guest checks the roster the same way. Cores without `ios-arm64` in their list (Mesen-S, Lynx, both not shipped) stay same-device-kind only. `status` stays `same_build` because browser guests still need a WASM build (only Bumper Bash has one). tvOS has not been run, so it is not listed.

Join a friend from iOS against a Mac host (and the reverse) uses the same relay lobby and roster; nothing in it is Mac specific. The iOS-specific changes: the screen stays awake during a match, and the platform check above.

## Verifying

```bash
cargo test -p parlor-netplay                                   # engine, harness, desync, spectator, wire, allow-list
cargo run -p parlor-netplay --release --example harness        # the table above
bash Cores/bumperbash/build.sh macosx                          # core for the real-core tests
cargo test --release -p parlor-host -- --test-threads=1        # real cores are process-global: run serially. Includes two real processes with injected latency/loss
cargo test --release -p parlor-host --test netplay_matrix -- --nocapture   # sync-test evidence + golden vector
cd crates/parlor-netplay-web && wasm-pack build --release --target nodejs --out-dir web/pkg-node && node web/parity.mjs
# real emulator cores (need build/cores/macosx from scripts/build-core.sh; ROMs are the bundled homebrew):
PARLOR_MATRIX_ONLY=mgba,stella PARLOR_MATRIX_FRAMES=900 cargo test --release -p parlor-host --test netplay_wide -- --ignored --nocapture   # sync-test on every ROM; PARLOR_OPTS="k=v" and PARLOR_SOLO=1 for experiments
PARLOR_DIAG=stella:atari2600/2048.bin PARLOR_DIAG_BOOT=120 PARLOR_DIAG_FRAMES=300 cargo test --release -p parlor-host --test netplay_wide diag_diff_ranges -- --ignored --nocapture   # which state bytes differ
PARLOR_SOAK_ONLY=stella cargo test --release -p parlor-host --test netplay -- --ignored --nocapture real_cores   # two processes, jitter, loss, rollbacks, hash exchange
cargo test --release -p parlor-host --test netplay_golden                                                   # native golden vectors (PARLOR_WRITE_GOLDEN=1 to regenerate)
# the same on iOS: build the test binaries for the simulator and run them inside it
IPHONEOS_DEPLOYMENT_TARGET=17.0 cargo test --release --target aarch64-apple-ios-sim -p parlor-host --test netplay_golden --test netplay_matrix --test netplay_wide --no-run
for s in sliceshowdown pizzapuck toppingpanic; do bash scripts/build-core.sh $s iphonesimulator; done   # plus the other cores for iphonesimulator
SIMCTL_CHILD_PARLOR_CORE_DIR=$PWD/build/cores/iphonesimulator xcrun simctl spawn booted target/aarch64-apple-ios-sim/release/build/parlor-host/<hash>/out/netplay_golden-<hash> --nocapture
```
Rebuild a patched core: `scripts/build-core.sh mgba|stella|prosystem <sdk>` (patch scripts in `scripts/patches/`).

## Known limits and owner decisions

1. **Relay quota** (above): decide whether ~17 session-hours/day on the free plan is acceptable, or budget $5/month for Workers Paid, or fund option B (WebRTC).
2. Hosting the browser page on the shared Tether Worker means a Tether redeploy ships it; the page and the Rust/WASM source live in the Parlor repo.
3. Only Bumper Bash is `verified`; every emulator core is `same_build`. macOS against iOS parity is proven in the iOS Simulator (see "Cross-platform parity"); an iOS **device** run and a tvOS run have not been done. Open per-core issues are in the table above (fceumm annalog.nes, mGBA waternet.gbc and Game Boy Advance, Gearsystem, bsnes).
4. No analog sticks or pointer/lightgun input on the wire yet.
5. Host-leaves ends the match (no host migration of the game authority); a dropped player stalls everyone until they return or leave (no AI/zero-input substitution).
6. TetherKit is a local XcodeGen package (`../../../Tether/swift/TetherKit`); CI needs it vendored or cloned (same caveat as the other Tether apps). In git worktrees that path needs a sibling `Tether` checkout or symlink.
7. Universal links: iOS/iPadOS and the Mac App Store build declare `applinks:tether-relay.wemiller.workers.dev` (Parlor, Parlor-prodck, Parlor-mac entitlements) and the relay Worker serves `/.well-known/apple-app-site-association` and `/.well-known/assetlinks.json` (Tether `relay/app-links.json`). A tapped invite opens `LibraryView.onOpenURL` -> `Lobby.code(fromInvite:)` -> pre-filled Join. Needs the Associated Domains capability on the App ID and a Worker deploy before it works; the direct DMG (Developer ID, no profile) and tvOS do not use universal links, the web page has an "Open in the Neon Parlor app" button instead (`neonparlor://room?c=CODE`). Guard: `scripts/check-applinks-entitlements.sh`.
8. tvOS/macOS builds of the lobby compile paths are written but only the iOS Simulator was run.
