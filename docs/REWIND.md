# Rewind and Back 10/30/60 s

Two features, one history kept by the host (`crates/parlor-host/src/rewind.rs`, C ABI `ph_rewind_*` in `parlor_host.h`).

* **Hold to rewind**: a fine tier (a state every frame on 8/16-bit cores) plays backward while a button is held: controller chord Select + L1, Backspace on a keyboard, a `rewind` skin button. About 2x speed; the picture is re-rendered by `retro_unserialize` + one `retro_run` per step with audio muted. Release resumes from that point and drops the newer history.
* **Back**: a coarse tier (a keyframe every 2 s; every 4-6 s on heavy cores) reaches minutes. One press goes back 10/30/60 s (Settings > Saving), lands on the nearest earlier keyframe (or the oldest point when history is shorter) and repeats. Select + D-pad down, `B` on a keyboard, a `jumpBack` skin button, and "Back 30 s" in the pause menu (the only route on Apple TV with a Siri Remote, which is never a player). From the pause menu the game stays paused; otherwise it keeps running.

## Storage
Each tier keeps its newest state whole and every older state as a reverse XOR delta against the next newer one, zero-run-length coded. XOR is its own inverse, so one delta steps backward and forward, and evicting the oldest state is a pop. Bounded by a byte budget (Short 32 MB / Long 64 MB on devices under 8 GB, 48 / 128 MB on 8 GB and up; grown to 4-8 states for big cores, never past 128 / 192 MB) and by a time window (Short: hold 30 s, Back 5 min; Long: 60 s, 15 min). A tier whose single state exceeds half its budget switches itself off.

## Rules
Off in Hardcore achievements (`RAService.hardcoreActive/hardcoreLikely`; the host is also told to block and drops the history), remote play, while a browser remote seat is hosted, and while a state loads. History is cleared on state load, reset, disc change and iOS/tvOS memory warnings. Setting per system: Settings > Systems and cores > a system > Rewind (Off / Short / Long).

## Per-system defaults (`RewindPolicy.profile`)
| System | Default | Fine tier | Keyframe |
|---|---|---|---|
| NES, SNES, Genesis, SMS, GG, 2600, 7800, Lynx, GB, GBC, GBA, PCE, Parlor Arcade | Short | every frame | 2 s |
| PlayStation | Short | every 6th frame | 4 s |
| Nintendo DS | Off (opt in) | none (Back only) | 4 s |
| N64 | Off (opt in) | none | 5 s |
| PSP | Off (opt in); states over ~16-32 MB give up automatically | none | 6 s |

## Measured cost (release build, Apple silicon Mac, `examples/rewind_bench.rs`, 900 frames, homebrew/freeware ROMs)
| Core / system | State | Frame without | Added per frame with capture | Hold step | Memory for 15 s |
|---|---|---|---|---|---|
| mGBA GB | 198 KB | 0.089 ms | +0.083 ms (fine 1) | 0.14 ms | 0.6 MB |
| mGBA GBA | 516 KB | 0.079 ms | +0.150 ms | 0.14 ms | 2.1 MB |
| FCEUmm NES | 21 KB | 0.138 ms | +0.003 ms | 0.14 ms | 0.1 MB |
| bsnes SNES | 276 KB | 1.282 ms | +0.053 ms | 5.7 ms | 0.7 MB |
| Genesis Plus GX | 1012 KB | 0.246 ms | +0.066 ms | 0.31 ms | 2.6 MB |
| Gearsystem SMS | 165 KB | 0.149 ms | +0.026 ms | 0.16 ms | 0.4 MB |
| PCE Fast | 79 KB | 0.121 ms | +0.016 ms | 0.18 ms | 0.2 MB |
| Stella 2600 | 1 KB | 0.308 ms | +0.003 ms | 0.32 ms | 0.1 MB |
| Handy Lynx | 131 KB | 0.076 ms | +0.013 ms | 0.08 ms | 0.7 MB |
| ProSystem 7800 | 48 KB | 0.105 ms | +0.003 ms | 0.10 ms | 0.1 MB |
| PCSX-ReARMed PS1 | 4352 KB | 1.22 ms | +0.046 ms (every 4th), +0.058 (6-8th), +0.300 (every frame) | 1.5 ms | 6-12 MB |
| melonDS DS | 18.8 MB | 1.66 ms | +0.023 ms (keyframe only, 4 s) | n/a | 18 MB at 10 s |
N64 and PSP need a GPU context and could not be measured headless; they stay off by default. Homebrew changes less per frame than commercial games, so expect memory per second to be several times higher on real games; the byte budget and time window keep it bounded either way. bsnes does not serialize identically after restoring (state bytes differ); landings are verified exactly on mGBA and FCEUmm and by "moved" on bsnes.

## Verification
Rust: 15 unit tests (`rewind/tests.rs`: delta round trip, bounded memory, step back/forward, clear, jump landing on the nearest earlier keyframe, repeated jumps, buffer shorter than the step, time windows) and `tests/rewind.rs` against real cores. Swift: `RewindPolicyTests`. Simulator: iPhone 17, Tobu Tobu Girl, held rewind 3 s went back 6.3 s with the badge shown; Back 5 s reported "Back 5 s".

## Not done
* Android (`Android/Parlor`): it has no hotkey engine (only Tab fast-forward in `MainActivity`). Remaining: JNI shims for `ph_rewind_configure/step/end/jump/set_blocked/clear` in `parlor_jni.c`, an `Emulator.kt` loop branch calling `rewindStep` instead of `run` while a key is held, a Back key, and a per-system setting.
* The Mac app could not be driven in this session (no display); the same Swift code ran in the simulator.
* The "Rewinding" badge sits at the top edge; on a phone without a controller it overlaps the first rows of picture pixels in portrait.
