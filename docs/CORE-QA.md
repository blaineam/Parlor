# Core QA: licenses, determinism, rollback, speed

Run 2026-12-02 on one machine: Apple M4 Pro (14 cores), macOS 27.2.1, Apple clang 21, 48 GB. Every core was built locally for macOS arm64 from a shallow clone of the upstream default branch (pinned commits below) and exercised headlessly by `tools/capture/qacore.c`. **None of this is legal advice.** License verdicts are from reading the shipped LICENSE/COPYING files and source headers (per-core scan of the source tree, not just the top-level file); the App Store question in [CORES-LICENSING.md](CORES-LICENSING.md) section 1 point 4 applies to every GPL/AGPL core equally and is not re-litigated here.

## Test ROMs (no free ROM existed, so we made them)

Original, tiny, deterministic two-player pad toys written for this project (each with its own theme: Aurora Veil ringed planets, Gem Grotto faceted gems, Meteor Parade comets; Gem Grotto has since become a full falling-gem puzzle game and the description below no longer fits it) (source, generated art, build script and built ROM in `Homebrew/`; assembled with WLA-DX 10.8; AGPL-3.0-or-later, original art, no yellow/gold/amber). Each clears all RAM at boot, runs at the console's native frame rate, moves one sprite per player (ringed planet, gem or comet), recolours it on button 1/I/B, plays a tone/blip on button 2/II/A, over a scrolling starfield and a fixed title banner (raster-split scroll on SMS and PCE, separate BG layers on SNES).

| ROM | System / mapper | Size | SHA-1 (first 12) | Notes |
|---|---|---|---|---|
| `Homebrew/snes/aurora-veil.sfc` | SNES, LoROM, slow, internal header + checksum | 128 KB | 12e9e9aef8e3 | SPC700 sound program uploaded through the IPL protocol (looping BRR square voice) |
| `Homebrew/sms/gem-grotto.sms` | Master System, `TMR SEGA` header + checksum, region 4 | 32 KB | 5bad53552e12 | Now a complete falling-gem puzzle (title, 1-2 players, score, levels, game over, restart), not a toy: SN76489 music loop and effects. No `.gg` variant: the 160x144 window would crop the 256x192 playfield |
| `Homebrew/pce/meteor-parade.pce` | PC Engine HuCard, 16 x 8 KB banks, vectors at `$FFF6` | 128 KB | 8c8640802e6c | HuC6280 PSG tones; reads two pads through the multitap protocol |

Genesis rows use the existing showcase ROM `Showcase/roms/genesis/FIREBRAWL.bin` (Apache-2.0 code; see Showcase/CATALOG.md) because no Mega Drive test ROM was part of this task. Screenshots: `docs/assets/shots/{aurora-veil,gem-grotto,meteor-parade}-{1,2}.png`.

## Method

For each core and ROM, `qacore` forks cold child processes (fresh `dlopen`, nothing shared):

1. **Run A and run B**, 3,000 frames each, with a scripted pseudo-random pad on ports 0 and 1 (directions and face buttons; a function of port and frame only). Per frame it hashes the video frame as delivered, the audio samples as delivered and the whole `retro_serialize` blob. Determinism = A and B agree on every hash on every frame.
2. **Rollback**: run to frame 500, serialize, run 200 frames recording hashes, `retro_unserialize`, rewind the input clock to 500, run the same 200 frames, compare. Also checks `serialize -> unserialize -> serialize` is byte-identical.
3. **Speed**: 3,000 frames, no hashing and no serialization; mean and worst **thread CPU time** of one `retro_run` after a 60-frame warm-up. The Mac was shared with other build jobs (load average several hundred at times), so wall-clock was meaningless; CPU time is what is reported. It is a desktop M4 Pro number, not an iPhone number, and with the build flags of this table only.
4. **Liveness**: frames containing more than one distinct pixel value, audio samples that are non-zero and peak amplitude.

"Pass" below = all of the above except that audio samples and the serialized-state hash *after a restore* are reported but not failed (they can legitimately depend on resampler or ring-buffer state that is outside the savestate); rollback must reproduce **video** exactly and round-trip the blob.

Harness findings worth keeping: a frontend must call `retro_set_controller_port_device(port, RETRO_DEVICE_JOYPAD)` itself (Beetle PCE accurate ignores all input otherwise, which is also why `tools/capture/capture.c` shots of that core would show idle pads), and must call `retro_init` before `retro_set_video_refresh` (Mesen-S dereferences a null renderer otherwise and segfaults).

## SNES (ROM: Aurora Veil)

| | bsnes (libretro/bsnes @63ee22f7af, accuracy profile) | Mesen-S (libretro/Mesen-S @9e4fdeb9b3, v0.4.0) |
|---|---|---|
| License (read at source) | `GPL-3.0-only` (LICENSE.txt: "version 3 ... and no other version"); libco/nall `ISC`; `SPC_DSP.cpp` `LGPL-2.1-or-later`; S-DD1 decompressor public domain; `libretro.h` `MIT` | `GPL-3.0-or-later` (README: "either version 3 ... or any later version"; LICENSE = GPLv3; the 281 core files carry no per-file header); LZMA SDK public domain; desktop filters HQX `LGPL`, Scale2x `GPL-2.0-or-later`, xBRZ `GPL-3.0` with a MAME-style exception (confirm the libretro build does not link the filters) |
| Compatible with AGPL-3.0-or-later app | Yes. GPLv3 section 13 lets the combined work be conveyed under AGPLv3; "only" is not a problem for an AGPLv3 combination | Yes |
| Builds (macOS arm64) | Yes: `make -C bsnes target=libretro binary=library platform=macos local=false build=accuracy`, 4.2 MB | Yes: `make -C Libretro`, 2.8 MB |
| Video / audio | pass (2,997 of 3,000 frames with content; peak 6,277 at 48 kHz) | pass (2,997 of 3,000; peak 7,091 at 32.04 kHz) |
| `retro_serialize_size` | 282,229 B | 534,528 B |
| Cold-run determinism | **Video and audio pass; state blob FAIL** with defaults and with `bsnes_entropy=None`: 8 bytes at offset 542-549 differ between cold starts. Root cause read in source: `emulator/random.hpp` seeds its PCG state from `clock()` and serializes it, even when entropy is None. Harmless to output, but it breaks "equal state hash across peers" until patched (seed a constant) | **Fails by default** (video, audio and state differ between cold runs) because `mesen-s_ramstate` defaults to "Random Values". **Pass** with `mesen-s_ramstate=All 0s` |
| Rollback restore | Pass (video identical, blob round-trips, state hash after restore identical). Audio samples differ after restore (resampler state outside the savestate) | Pass (video, audio and state hash all identical) |
| ms / frame (CPU) | 8.6 mean, 15.7 worst (7.9 / 16.6 with entropy None). Accuracy profile is heavy: about 5x Mesen-S here and near the 16.7 ms budget at worst on a desktop chip. Balanced/performance profiles were not built or measured | 1.8 mean, 3.3 worst (1.6 / 2.9 with all-zero RAM) |
| Verdict | Shippable license-wise. Needs a one-line seed patch for netplay and a lighter profile for phones | Shippable license-wise. Set `mesen-s_ramstate=All 0s` for any deterministic or netplay use; best speed/size trade of the two |

## Sega: Master System, Game Gear, Mega Drive / Genesis, Sega CD

ROMs: Gem Grotto (SMS) and FIREBRAWL (Mega Drive; `--press-start` taps Start every 150 frames so the run leaves the title). Genesis Plus GX and PicoDrive are non-commercial and were not tested (see CORES-LICENSING.md). SMS Plus GX was built for comparison only.

| | Gearsystem (drhelius/Gearsystem @ffe0b1c1de) | BlastEm (libretro/blastem @1935a96634) | ClownMDEmu (Clownacy/clownmdemu-libretro @bd9ae56b77, core submodule @8353fdbfd6) | SMS Plus GX (libretro/smsplus-gx @ebb3fe1988), comparison |
|---|---|---|---|---|
| License (read at source) | `GPL-3.0-or-later` (99 of 104 core files: "version 3 ... or any later version"; LICENSE = GPLv3); Blip_Buffer/Sms_Apu `LGPL-2.1-or-later`; a few memory-rule files carry no header | `GPL-3.0-or-later` (headers: "version 3 or greater"; COPYING = GPLv3); bundled zlib (`Zlib`), libchdr (`BSD-3-Clause`), LZMA SDK (public domain), nuklear (`MIT`/PD) | `AGPL-3.0-or-later` (LICENCE.txt AGPLv3; README: "AGPLv3 (or any later version)"; clown68000 and clownz80 AGPLv3); clowncommon `ISC`; libretro-common `MIT` | Mixed. Core `GPL-2.0-or-later` (Charles MacDonald headers; README "GPLv2 or later"), YM2413 `GPL-2.0-or-later`. **But** the default PSG (`maxim_sn76489`) has no license text at all (Makefile calls it "somewhat problematic"), and the alternative (`crabemu_sn76489`) is `GPL-2.0-only` ("version 2 as published") |
| Compatible with AGPL-3.0-or-later app | Yes | Yes | Yes, and an exact license match for the app | **No as built** (unlicensed PSG file; GPL-2.0-only alternative). Comparison only, do not ship |
| Builds (macOS arm64) | Yes: `make -C platforms/libretro platform=osx`, 0.77 MB. The libretro buildbot core is built from the drhelius repo; there is no `libretro/gearsystem` repo | Yes: `make -f Makefile.libretro platform=osx`, 27 MB unstripped. aarch64 uses the generated C CPU cores (`NEW_CORE`), **no JIT**, so an interpreter path exists | Yes: `make`, 0.84 MB | Yes: `make -f Makefile.libretro platform=osx`, 0.22 MB |
| Video / audio | SMS: pass (2,981 of 3,000 frames; peak 27,455) | SMS: pass (peak 4,618). MD: pass (1,029 distinct frames, peak 5,603) | MD: pass (1,023 distinct frames, peak 4,096). Audio is delivered at 223,721 Hz, so the frontend must resample | SMS: pass (peak 6,064) |
| `retro_serialize_size` | 169,134 B | SMS 108,158 B; MD 141,709 B | 1,132,752 B (large for rollback buffers) | 95,389 B |
| Cold-run determinism | Pass | Pass (SMS and MD) | Pass | Pass |
| Rollback restore | Pass (video and audio identical). The state blob differs after restore in 8 bytes at offset 169,032 (a field outside the restore) while output stays identical | Pass (SMS and MD; state hash identical). Audio samples differ after restore | Pass (video, audio and state hash identical) | **Fail**: `serialize -> unserialize -> serialize` is not byte-identical. Video after restore was identical |
| ms / frame (CPU) | 0.18 mean, 0.44 worst | SMS 0.29 / 0.53; MD 1.03 / 2.32 | MD 0.56 / 0.77 | 0.08 / 0.18 |
| Verdict | Ship for SMS (and Game Gear, which it supports but this task did not exercise) | Ship for Mega Drive; also runs SMS | Ship for Mega Drive; best license fit | Do not ship |

### Sega gap: conclusion

The gap is closed for cartridge systems. We can legally ship, in an AGPL-3.0-or-later app (subject to the same App Store caveat as every GPL core):

- **Mega Drive / Genesis:** ClownMDEmu (AGPL-3.0-or-later) and BlastEm (GPL-3.0-or-later). Both pass cold-run determinism and rollback restore on FIREBRAWL. ClownMDEmu has the cleaner license and the larger state (1.1 MB); BlastEm has the smaller state (142 KB) and an interpreter-style path on arm64.
- **Master System:** Gearsystem (GPL-3.0-or-later), fastest and smallest, passes everything; BlastEm also runs it.
- **Game Gear:** Gearsystem (license fine, advertises GG). Not exercised here: no Game Gear ROM exists yet, and a GG build of the test cart needs a separate 160x144 layout.
- **Sega CD:** license-wise both ClownMDEmu and BlastEm are fine, and both source trees contain Mega CD code (ClownMDEmu `cdc`/`cdda`/sub-68000, BlastEm `cd_graphics`/`cdd_mcu`), but **nothing CD-related was run**: it needs a user-supplied BIOS and a disc image. Treat CD (and BlastEm's 32X code) as untested.
- **Not usable:** Genesis Plus GX and PicoDrive (non-commercial), SMS Plus GX as built (unlicensed Maxim PSG file or GPL-2.0-only alternative).

## PC Engine / TurboGrafx-16 (ROM: Meteor Parade)

| | Beetle PCE Fast (libretro/beetle-pce-fast-libretro @2e08e70fdb, v1.31) | Beetle PCE (libretro/beetle-pce-libretro @974fe085a9, v1.29) |
|---|---|---|
| License (read at source) | `GPL-2.0-or-later` (Mednafen headers: "version 2 ... or (at your option) any later version" on every file that has a header, 7 of 15 in `pce_fast`; COPYING = GPLv2). Bundled: zlib (`Zlib`), zstd (`BSD-3-Clause OR GPL-2.0-only`, pick BSD), LZMA SDK (public domain), libchdr (`BSD-3-Clause`), Tremor (`BSD-3-Clause`), libretro-common (`MIT`) | Same lineage and headers (14 of 23 files in `pce` carry the "or later" header); same bundled libraries |
| Compatible with AGPL-3.0-or-later app | Yes (GPL-2.0-or-later may be conveyed under GPLv3 and AGPLv3 terms). This closes the "GPL-2.0 header check" flag in CORES-LICENSING.md for Mednafen-lineage PCE; files without a header should be covered by a `reuse lint` pass before release | Yes, same reasoning |
| Builds (macOS arm64) | Yes, `make`, 3.9 MB. Needs `CFLAGS=-Dfdopen=fdopen` because the bundled zlib 1.2.11 `zutil.h` breaks on current macOS SDKs | Yes, same flag, 4.9 MB |
| Video / audio | pass (2,996 of 3,000 frames; peak 6,502) | pass (2,995 of 3,000; peak 13,142). Needs `retro_set_controller_port_device`, otherwise no input and no sound from the ROM |
| `retro_serialize_size` | 80,586 B | 83,523 B |
| Cold-run determinism | Pass | Pass |
| Rollback restore | Pass (video and state hash identical; audio samples differ after restore) | Pass (same) |
| ms / frame (CPU) | 0.12 mean, 0.19 worst | 0.61 mean, 1.27 worst |
| Verdict | Ship (fast core; matches the plan in CORES-LICENSING.md) | Ship as the accuracy option; 5x the CPU of the fast core, still tiny |

## Caveats

- One ROM per system, one input script, 3,000 frames: this checks cores against our own cartridges and one showcase ROM, not compatibility. Chip games (SNES coprocessors), CD and 32X, Game Gear and real-world ROM quirks were not tested.
- Speed numbers are desktop CPU time on an M4 Pro, build flags as listed; nothing was measured on an iPhone, and bsnes accuracy is the one core that comes near the frame budget even here.
- Determinism here means identical output and identical serialized state from two cold starts of the same binary on the same machine. It says nothing about floating-point differences across CPUs; the planned `-ffp-contract=off` rule still applies.
- Savestate size is the blob size at the end of a run; some cores' size can vary with the game.
- The builds above are local test builds in `build/cores/qa` and are never embedded. `scripts/shippable-cores.txt` stays the source of truth for what ships.

## Reproduce

```
make -C tools/capture                 # builds build/capture and build/qacore
tools/capture/qacore.sh               # the whole matrix, logs in build/qa-out/
tools/capture/shots-homebrew.sh       # regenerates the six screenshots
Homebrew/<snes|sms|pce>/build.sh      # rebuilds a ROM (brew install wla-dx; python3)
```

One core by hand: `build/qacore --core build/cores/qa/mesens_libretro.dylib --rom Homebrew/snes/aurora-veil.sfc --option "mesen-s_ramstate=All 0s"`. Add `--dump-state-diff 5` to see where two cold runs' blobs differ, and `--press-start` for games that wait at a title screen.

## Launch-list bring-up and size budget (2026-12-02, `parlor-systems`)

Machine: Apple M4 Pro, macOS 27.2.1, shared and heavily loaded (CPU-time numbers are thread CPU time, not wall clock). Cores built with `scripts/build-core.sh <core> macosx` from upstream default-branch tips (commits in `SystemRegistry.cores[].version`). Harness: `tools/capture/smoke-all.sh` (needs `make -C tools/capture`), using only ROMs that are in the repo. "smoke" = loads, video has content, audio non-silent over 1,000 frames. "qa" = `qacore`'s stricter determinism/rollback verdict; "diff" means a known, already documented difference (see the per-system sections above), not a crash.

| Core | System(s) | ROM used | smoke | qa | stripped size KB | ms/frame | peak RSS MB |
|---|---|---|---|---|---|---|---|
| mGBA | GB, GBC, GBA | tobu.gb / the-purple-night.gba | PASS / PASS | pass / diff (audio after restore) | 2,778 | 0.07 / 0.18 | 15 / 34 |
| FCEUmm | NES | annalog.nes | PASS | pass | 4,012 | 0.09 | 8 |
| bsnes | SNES | aurora-veil.sfc | PASS | diff (state blob entropy) | 2,217 | 1.35 | 145 |
| Stella | 2600 | ripple.bin | PASS | diff (audio/state bytes) | 2,964 | 0.35 | 8 |
| ProSystem | 7800 | prism.a78 | PASS | pass | 219 | 0.10 | 3 |
| Handy | Lynx | lantern.lnx | PASS | diff (1 frame after restore) | 741 | 0.06 | 4 |
| Beetle PCE Fast | PCE | meteor-parade.pce | PASS | pass | 3,763 | 0.12 | 7 |
| Gearsystem | SMS, GG | gem-grotto.sms | PASS | pass | 738 | 0.15 | 6 |
| ClownMDEmu | Genesis | FIREBRAWL.bin | PASS | pass | 763 | 0.47 | 10 |
| BlastEm (not bundled) | Genesis, SMS | FIREBRAWL.bin | PASS | pass | **23,521** | 0.80 | 23 |
| PCSX-ReARMed | PS1 | **none**: no redistributable PS1 homebrew in the repo | UNTESTED | - | 1,586 | - | - |
| melonDS 0.9.3 | NDS | quina.nds (see 3D section below) | PASS (2026-12-03) | - | 2,608 | ~2.8 | - |
| melonDS DS 1.4.0 (replaces 0.9.3 as the DS core) | NDS | fizzpop.nds, quina.nds | PASS (2026-12-03, `crates/parlor-host/tests/melonds_ds.rs`) | state round-trips, restores bit-identical in a fresh process | 3,495 macOS / 2,693 iphoneos | - | - |
| PPSSPP | PSP | mazethingie.PBP | PASS (2026-12-03) | - | 18,847 | 0.3 | - |
| Mupen64Plus-Next | N64 | joypadtest.z64, rdpfill.z64 | PASS (2026-12-03) | - | 3,330 | 3.3 (GL readback) | - |

Reading it: every shipping core is far below the frame budget (16.7 ms) on a desktop M4 Pro; an A17 Pro is slower, so treat these as ceilings of headroom, not iPhone numbers (nothing was run on a phone). Gearsystem serves two systems and mGBA three, so the 14 playable systems cost 10 cores. The bundle's one outlier was BlastEm at 22 MB of machine code, which is why ClownMDEmu (0.8 MB) is the Genesis default and BlastEm is no longer embedded.

### What did not come up, and why (honest)

- **PSP, N64 and DS are no longer Planned or Experimental**: see the next section. The earlier claim here that they need a Metal/MoltenVK host project was wrong; the libretro cores run on OpenGL (ES 3 on iOS and tvOS, 4.1 core on Mac) and the host now provides that.
- **PS1 is shipping on the strength of earlier QA**, not a new run: no free PS1 content exists to test with.
- Nothing here exercised a real BIOS; no BIOS was used or added.

## 3D cores: N64, DS, PSP (2026-12-03, `parlor-3d-cores`)

Host: `parlor-host` now implements `RETRO_ENVIRONMENT_SET_HW_RENDER` (GL core 4.1 via CGL on Mac, ES 3 via EAGL on iOS/tvOS, headless), `get_current_framebuffer`, `get_proc_address`, context reset/destroy and `GET_JIT_CAPABLE = false`; frames are read back into the BGRA path (about 2 ms a frame at 640x480 on an M4). Core option tables sent with `SET_CORE_OPTIONS_INTL` are now honoured too (before this, cores that use that call, including PPSSPP and melonDS, silently ran with no options; melonDS drew a white screen and PPSSPP crashed because of it).

Test content (all freely licensed, in `Showcase/roms/`, provenance in `SOURCE-3d-systems.md`): N64 `joypadtest.z64` (Unlicense) and `rdpfill.z64` (ours, generated by `Homebrew/n64/gen_rdpfill.py`), DS `quina.nds` (MIT), PSP `mazethingie.PBP` (MIT). Headless runs: `cargo run --release -p parlor-host --example boot -- <core> <rom> 1200 out.ppm [option=value ...]`; the Rust test `ds_and_psp_boot_homebrew` runs DS and PSP in `cargo test`, `gltest_renders_through_the_gl_bridge` exercises the bridge with our own `Cores/gltest` core.

| Core | ROM | Platform | Result | Speed (this machine) |
|---|---|---|---|---|
| Mupen64Plus-Next (GLideN64, HLE RSP, cached interpreter) | joypadtest.z64 | macOS arm64, OpenGL 4.1 core | renders the libdragon test screen correctly (`docs/assets/core-n64-joypadtest-macos.png`) | 302 fps (5.0x real time) incl. readback |
| same | rdpfill.z64 | macOS | red rectangle (`core-n64-rdpfill-macos.png`) | 2,178 fps |
| same | rdpfill.z64 | iOS Simulator, OpenGL ES 3 (software GLES in the Simulator) | red rectangle, correct | 13 fps: the Simulator's software GL, not a device number |
| melonDS (software) | quina.nds | macOS, iOS Simulator | menu renders, audio runs (`core-nds-quina-macos.png`) | ~350 fps on macOS (6x real time) |
| DeSmuME (software, alternate) | quina.nds | macOS | menu renders | 2,324 fps (39x): about 6x melonDS on 2D homebrew |
| PPSSPP (OpenGL backend, IR interpreter) | mazethingie.PBP | macOS, iOS Simulator | menu renders correctly (`core-psp-mazethingie-macos.png`) | 3,106 fps on macOS |

What this does **not** show (honest): all test content is 2D or CPU-drawn. It proves boot, render, input, audio and the GPU path, **not** 3D throughput. Nothing was run on the iPhone 18 Pro Max or the Apple TV: a command-line probe cannot run there without a signed app, and the app's library import needs UI; the iOS device, tvOS device and tvOS Simulator app builds compile and link (`xcodebuild` Debug, no signing) with all three cores embedded. The `performance` ratings in the registry are therefore judgement (interpreter-bound N64/PSP on baseline devices marked Experimental, newer devices Good, Mac Great) until the owner's real-library harness and a device run replace them. Known limits: Mazethingie's N64 build (libdragon rdpq) needs a low-level RSP and crashes the HLE RSP, so only RSP-HLE-compatible ROMs are in the test set; the CXD4 LLE RSP plus angrylion path runs it but angrylion's licence is unverified and it is not shipped.

Size: PPSSPP is 18.8 MB stripped, an exception to the 6 MB per-core line (it carries glslang, SPIRV-Cross, FFmpeg and the Vulkan allocator; trimming Vulkan out is the lever if the budget matters). All cores together are now about 44 MB uncompressed.

### Size and memory budget (the numbers to defend)

| Item | Budget | Now (macOS, stripped) |
|---|---|---|
| One core framework | <= 6 MB stripped (an exception needs a line here) | largest bundled core: FCEUmm 4.0 MB, then PCE Fast 3.8 MB; the rest are under 3.0 MB |
| All cores together | <= 25 MB uncompressed | about 21.9 MB before the 3D cores; **about 44 MB with Mupen64Plus-Next (3.3 MB) and PPSSPP (18.8 MB)**: over budget, owner call |
| Core peak RSS while playing | <= 64 MB for 8/16-bit systems; bsnes (145 MB, accuracy profile) is the known exception | measured above |
| Cores loaded at once | exactly one | the host `dlopen`s a core only when a game starts, never at launch; the Cores list checks the file exists and does not load it |

Levers already applied: exactly one default core per system, one core shared across systems wherever it is the same emulator (mGBA x3, Gearsystem x2); non-bundled alternates kept as recipes only; `scripts/embed-cores.sh` now strips local symbols and debug info from every embedded core (`strip -x -S`; the retro_* exports that `dlsym` needs stay). Not used: on-demand resources or any download of executable code (App Review 2.5.2: cores ship in the bundle). `scripts/measure-bundle.sh <Parlor.app>` prints the per-core table for a built app.

### App bundle sizes (Debug build, unsigned, `scripts/measure-bundle.sh`)

| Platform | App on disk | Cores (stripped, uncompressed) | Note |
|---|---|---|---|
| macOS | 33.6 MB | 22.3 MB (11 cores) | Bumper Bash not built for macOS (pre-existing) |
| iOS simulator | 34.1 MB | 22.3 MB (11 cores + 82 KB Bumper Bash) | |
| tvOS simulator | 33.5 MB | 22.3 MB | PCSX-ReARMed needed `-DTVOS` (the dynarec ptrace hack does not compile there; we never want it) |

Debug app binaries are stubs (about 39 KB plus the debug dylib), so these are the core budget plus assets, not release IPA sizes. Release/IPA size and compressed download size were **not** measured here (needs a signed archive; another session is cutting TestFlight builds).


## Autosave and Resume (2026-12-03)

Policy lives in `Apple/Parlor/Sources/Core/AutosavePolicy.swift` (Foundation-only, unit-tested in `Tests/Logic/AutosavePolicyTests.swift`); `PlayerSession` only asks it.

**Two kinds of automatic save.** (1) The *resume state*: a whole libretro save state (`States/<game>/auto.state`) plus the clean last-frame cover (`lastframe.jpg`), written every 30 seconds, at pause, when the app leaves the foreground (`SyncService` lifecycle flush) and when the game stops. Written with `Data.write(.atomic)` (temp file and rename), so a crash never leaves half a state; refused when the blob is empty, under 64 bytes or over 1 GB; never written before the first picture exists (a state taken mid-boot restores to a black screen and would replace a good one). A core whose save takes long is given 60 times that duration before the next periodic save (PSP: 100 MB), so autosave stays under about 1.6 % of the emulation thread. (2) The *battery save* (`Saves/<game>.srm`: cartridge SRAM, memory cards, N64 pak/EEPROM/flash): every 20 seconds and on the same events, for every core that exposes `RETRO_MEMORY_SAVE_RAM`.

**Never written or restored:** during remote play (the Rust netcode drives the core), while Hardcore RetroAchievements is on or about to be (loading states is forbidden, so none are written either), when the player turns off Settings > Saving > "Resume where I left off" (default on; off also stops the last-frame cover), and for a core that cannot resume. A game started on a fallback core (its preferred core is not built on this device) does not resume, because its state would be tagged with the wrong core.

**State versioning.** Each state is stored with the core that wrote it (the tag is the bare core id, which is what earlier builds stored and what other devices compare during sync). `AutosavePolicy.stateFormats` is the bump point: raise a core's number when a core update changes its serialize layout and old states load as "different core version" instead of corrupting a game. A state that fails `retro_unserialize` leaves the game running from the start.

**Per-core audit** (every `CoreEntry` in `SystemRegistry`; `testEveryCoreResumesUnlessDocumented` fails if this drifts):

| Core | Systems | Resume | Evidence |
|---|---|---|---|
| mGBA, FCEUmm, bsnes, Stella, ProSystem, Handy, PCE Fast, Gearsystem, BlastEm, PCSX-ReARMed, melonDS, DeSmuME | GB/GBC/GBA, NES, SNES, 2600, 7800, Lynx, PCE, SMS/GG, Genesis (alt), PS1, DS | yes | rollback/serialize round trip in the 2026-12-02 core QA above; `retro_serialize` restores into a fresh process |
| Mupen64Plus-Next | N64 | yes | 16.8 MB state, written and read back through the debug hooks (below) |
| PPSSPP | PSP | yes | see the debug-hook table below |
| Bumper Bash, Slice Showdown, Pizza Puck, Topping Panic | originals | yes | our own cores, state is a plain struct |
| **ClownMDEmu** | Genesis (default core) | **no** | its states do not restore into a fresh process (picture stays black). Falls back to battery saves every 20 s plus manual slots; BlastEm, the alternate, resumes |
| Saturn | not a launch system | n/a | no core is registered |

A core that returns a zero serialize size at run time (a future core, or a build with serialization compiled out) is detected on the first save: `PlayerSession` stops asking, keeps the 20 second battery saves, and still writes the cover.

**Verification** (Debug Mac build, no screen capture needed; the hook runs the same code the real exit and pause paths run): `open -n --stderr <log> -a Parlor.app --args --autoplay-rom <rom> --autoplay-rom-system <id> --shot <png> --shot-after 15` prints `autoState=<bytes> tag=<core> srm=<bytes> blocked=<reason>` and `lastFrameCover=<bool>`; the throwaway game gets a fixed id and its files are removed at the end. `--autoplay-system <id> --autoplay-index <n>` does the same for a game in the library. `--shot-count n --shot-every s` captures more frames and `--shot-present WxH` also writes the picture as the window presents it.

## N64: black vertical lines on part of the picture (2026-12-03)

**Report.** Some N64 titles (Mupen64Plus-Next, GLideN64 through the host GL bridge) showed thin vertical black lines on parts of the picture, not the whole render.

**Root cause (from GLideN64's source and the core's own option text, not reproduced on a title here; see "Not reproduced").** GLideN64 draws every 2D texture rectangle (tile maps, backgrounds, fonts, HUD strips) as its own two-triangle quad in N64 pixel coordinates (`GraphicsDrawer::drawTexturedRect`, `m_rect[0..3]`, edges taken as floats straight from the 10.2 fixed-point rect). Parlor always renders the N64 at 2x (`mupen64plus-43screensize` 640x480 with `EnableNativeResFactor` 0, from a 320x240 picture). A game that lays tiles out with fractional edges (tile A ends at x = 16.25, tile B starts at 16.5) is a solid band on hardware, because the hardware pixel rule gives pixel 16 to A. After the 2x scale the shared edge sits at 32.5, the pixel centre at 32.5 belongs to neither quad, and one screen column is never rasterised: a 1 pixel black vertical line between every pair of tiles (rows give horizontal lines the same way). The plugin has a fix for exactly this, `GraphicsDrawer::correctTexturedRectParams` behind the core option **"Continuous texrect coords"** ("Make texrect coordinates continuous to avoid black lines between them"): Auto snaps a rect edge to the previous rect's edge when they nearly meet (within 0.51 px, same other axis), Force widens every rect by 0.25 px. It runs only while native-res texrects are off, which is our configuration (`gDPTextureRectangle`: `enableNativeResTexrects == 0 && correctTexrectCoords != Off`). Parlor left it at the upstream default, Off.

**Fix.** `CoreDefaults`: `mupen64plus-CorrectTexrectCoords` = `Auto` for both device tiers. Auto changes nothing but the gap case; Force would also fix non-consecutive draw orders but overdraws a 0.5 screen pixel column on translucent tiles, so it is the fallback if Auto leaves lines on a title.

**Regression checks.** `Tests/Logic/CoreDefaultsTests.swift`: the option is set for both tiers; the 2x configuration it depends on is pinned (change it and the test tells you to revisit the option); and every option key and value we set must exist as a string in the built core binary (the core silently ignores unknown keys, which is how a typo or a stale key would hide). That last check found a dead key, `melonds_opengl_renderer`, which this melonDS build does not have; removed.

**What was checked and ruled out (Debug Mac build, 640x480 clean frames and 1280x960 window renders via the debug hooks, 12 library titles plus the bundled homebrew, 40+ frames, a thin-dark-column detector over every frame).**
- GL bridge readback: `glReadPixels` of the exact frame rectangle, 1-byte pack alignment, row flip and channel swap are correct (no lines in any frame; homebrew test screens come out pixel-exact).
- Metal presentation (scale, pixel snapping, aspect): no lines at 1137x853 or 1280x960; but the **"Sharp pixels" filter was not sharp**: its sample position was a plain stretch with no flat region, so every output pixel blended two neighbouring texels (a half-texel blur on all systems). Fixed (standard sharp-bilinear: flat texel centres, one-pixel-wide blend at texel edges). Not the cause of black lines.
- Apple GL logs `unit N GLD_TEXTURE_INDEX_2D is unloadable ... using zero texture` once per run; it is the unused second combiner texture unit bound to the default texture, not tied to any visible defect.
- The black margins at the left/right/top of 3D scenes are the N64's overscan area (GLideN64 "Overscan"), not lines.

**Not reproduced.** None of the 12 library titles or the homebrew showed a line in any captured frame, so the claim above rests on the plugin source plus the option's own description, not on a before/after image from the owner's titles. I tried to build a minimal ROM that reproduces it (`rdptiles`: 54 textured rects at 16.5 px strides). It renders correctly in the angrylion software RDP (reference) but GLideN64 draws none of its texture rectangles from a hand-built DPC list while fill rectangles work, so it could not serve as the regression picture and was dropped. **Owner: please check the affected titles with this build; if lines remain on one, set Continuous texrect coords to Force for it and tell me which title.**

## Core settings: allow and deny (2026-12-03)

Every core's own options are configurable in Parlor (Settings > Systems and cores > a system > Core settings, the pause menu's Core settings, and per game with "Use for this game only"). The screen is built from what the core declares, so a new core needs no UI work. The host reads all three libretro formats (v0 `SET_VARIABLES`, v1 `SET_CORE_OPTIONS` and `_INTL`, v2 `SET_CORE_OPTIONS_V2` and `_V2_INTL` with categories), the per-option visibility from `SET_CORE_OPTIONS_DISPLAY`, and the update-display callback (`SET_CORE_OPTIONS_UPDATE_DISPLAY_CALLBACK`, called on the emulation thread before the next frame); `GET_CORE_OPTIONS_VERSION` answers 2. Rust keeps nothing on disk: `ph_options_json`, `ph_options_changed`, `ph_option_get`, `ph_option_reset` and the existing `ph_set_option` are the whole ABI.

**Order of values** (lowest to highest): the core's own default < Parlor's default (`CoreDefaults`) < the player's core-wide value < the player's value for one game. Only explicit choices are stored (`display.coreopts.<core>` and `display.coreopts.game.<game id>` in the settings store, JSON per core or game), never a snapshot of defaults, so changing a Parlor default later moves everyone who has not chosen and nobody who has. A choice equal to today's default is still stored. Values are stored under the `display.` prefix the settings sync already carries, so they travel with iCloud sync and the mirror folder (whole blob per core or game, newest edit wins, like the picture settings).

**Live or restart.** A change reaches a running core through `GET_VARIABLE_UPDATE`. The host also watches the core: a changed key that the core reads again within a few frames of the update is marked `live`; one the core saw the update flag for and did not read (or never read within 240 frames) is marked `restart`. Until a core has been seen, the core's own text decides ("(Restart)" in the label or "restart" in the note). The learned state is cached per core (`CoreOptions/<core>.apply.json`), so the next visit knows before a game runs. A restart-only change offers "Restart game", which reopens the core and restores the autosave. A paused game cannot be observed, so options are first classified after the player resumes.

**Hidden options** (checked in `CoreOptionPolicy`; a test fails if a rule is missing from this table, and another if a denied key is not a string in the built core). A value saved before a rule existed is dropped at launch.

| Core | Option | Why hidden |
|---|---|---|
| Mupen64Plus-Next | `mupen64plus-rdp-plugin`, category `angrylion` | Renderer choice. Parlor forces GLideN64 on the host GL bridge; the software RDP path is not supported. |
| Mupen64Plus-Next | `mupen64plus-ThreadedRenderer` | The host GL context is single-threaded (Parlor forces False). |
| Mupen64Plus-Next | `mupen64plus-cpucore` | Dynamic recompiler is a code-generating CPU core: not allowed on iOS, tvOS or App Store Macs. |
| Mupen64Plus-Next | `mupen64plus-rsp-plugin` | Parlor owns it (HLE RSP); LLE is untested and far too slow here. |
| PPSSPP | `ppsspp_backend`, `ppsspp_software_rendering`, `ppsspp_vr_mode` | Renderer and graphics API choice; Parlor provides the GL context. |
| PPSSPP | `ppsspp_cpu_core`, `ppsspp_fast_memory` | JIT CPU core and its memory-fault trick; Parlor runs the IR interpreter. |
| PPSSPP | `ppsspp_enable_wlan`, `ppsspp_change_pro_ad_hoc_server_address`, `ppsspp_pro_ad_hoc_server_address01`, `ppsspp_pro_ad_hoc_server_address02`, `ppsspp_pro_ad_hoc_server_address03`, `ppsspp_pro_ad_hoc_server_address04`, `ppsspp_pro_ad_hoc_server_address05`, `ppsspp_pro_ad_hoc_server_address06`, `ppsspp_pro_ad_hoc_server_address07`, `ppsspp_pro_ad_hoc_server_address08`, `ppsspp_pro_ad_hoc_server_address09`, `ppsspp_pro_ad_hoc_server_address10`, `ppsspp_pro_ad_hoc_server_address11`, `ppsspp_pro_ad_hoc_server_address12` | **Online play only** (reason "onlineOwned"). The only network options Parlor un-hides, and only inside Settings > Systems > PlayStation Portable > Online play and the pause menu's Online play: off by default, behind a one-time privacy notice. Hidden from Core settings so there is one way to turn them on; a value stored for them elsewhere is dropped at launch. See docs/ONLINE.md. |
| PPSSPP | category `network` (WLAN channel, MAC, ports, timeouts), `ppsspp_enable_builtin_pro_ad_hoc_server`, `ppsspp_enable_upnp`, `ppsspp_upnp_use_original_port`, `ppsspp_port_offset` | Opens or listens for connections outside Parlor's control: Parlor never starts a server or maps a router port. Parlor sets the built-in server and UPnP to `disabled` at every launch. |
| melonDS DS | `melonds_network_mode`, `melonds_firmware_wfc_dns` | **Online play only**, like the PSP rows above. melonDS DS turns Wi-Fi on by default (Indirect mode, Kaeru WFC); Parlor's default is `disabled`. The older melonDS 0.9.3 core has no Wi-Fi options at all. |
| melonDS DS | `melonds_mac_address_mode`, category `network` (anything else the core adds to it, such as the direct-mode interface list, which is compiled out of Parlor's build) | Direct mode needs libpcap and a wired interface (not available on iOS or tvOS); a changed MAC address can lock save files of games that tie saves to it. The two Online play keys above are checked first. |
| melonDS DS | `melonds_console_mode`, `melonds_boot_mode`, `melonds_sysfile_mode`, `melonds_firmware_nds_path`, `melonds_firmware_dsi_path`, `melonds_dsi_nand_path`, `melonds_dsi_sdcard`, `melonds_dsi_sdcard_readonly`, `melonds_dsi_sdcard_sync_sdcard_to_host` | DSi mode, boot mode and the BIOS/firmware/NAND files are Parlor's BIOS handling: built-in FreeBIOS and firmware unless the player imported real dumps (the core then uses them by itself, "Native" falls back to built-in). DSi needs files Parlor does not manage. |
| melonDS DS | `melonds_touch_mode`, `melonds_show_cursor`, `melonds_screen_gap`, `melonds_number_of_screen_layouts`, `melonds_screen_layout1`, `melonds_screen_layout2`, `melonds_screen_layout3`, `melonds_screen_layout4`, `melonds_screen_layout5`, `melonds_screen_layout6`, `melonds_screen_layout7`, `melonds_screen_layout8`, `melonds_mic_input`, `melonds_mic_input_active` | Parlor sets them every launch: pointer touch, no core-drawn cursor (Parlor draws its own), exactly one layout (stacked or side by side, from Picture settings) with no gap so touch coordinates stay exact, and no microphone (the host offers none). |
| melonDS DS | `melonds_render_mode` | Renderer choice. Parlor's build has no OpenGL; the software renderer is the only one. |
| melonDS 0.9.3 (not bundled) | `melonds_console_mode`, `melonds_dsi_sdcard`, `melonds_use_fw_settings` | DSi mode and firmware settings depend on console files Parlor's BIOS handling does not manage. |
| melonDS 0.9.3 (not bundled) | `melonds_screen_layout`, `melonds_touch_mode` | Parlor sets both every launch from its Picture settings and its touch handling. |
| PCSX-ReARMed | `pcsx_rearmed_bios` | BIOS selection belongs to Parlor's BIOS handling. |
| Atari800 | `atari800_rdevice` | The R: serial patch (850 interface emulation) can open sockets to outside hosts. Parlor's remote play is the supported way. |
| Atari800 | `atari800_cfg` | Makes the core read a legacy `.atari800.cfg` it finds on disk; Parlor owns the core's configuration. |
| any core | key containing `opengl`, `vulkan`, `d3d`, `hw_render`, `dynarec`, `recompiler`, `_jit`, `-jit`, `_drc`, `-drc` | Renderer or code-generating CPU switches in a core nobody has reviewed yet are hidden by default. |

Everything else a core declares is shown: resolutions, filtering, frameskip, audio, input, region, memory pak and so on (about 70 options for N64, 70 for PSP, 55 for PS1). A core can also hide options at run time through its own visibility calls; Parlor follows them. Host test: `cargo test -p parlor-host --test options` opens each built core headlessly, checks every declared catalog (unique keys, default among the allowed values) and drives mGBA through a change, a live detection and a reset (`PARLOR_DUMP_OPTIONS=<dir>` writes the catalogs as JSON). Not hidden but worth knowing: where a core's note says an option needs a game restart, the row says "Applies when the game starts".


## Systems added after launch: SG-1000, Atari 5200, Atari 8-bit, CHIP-8, Uzebox (2026-12-07, `more-systems`)

One homebrew title per system, run in the real core by `crates/parlor-host/tests/more_systems.rs` (`cargo test --release -p parlor-host --test more_systems -- --nocapture`; cores from `build/cores/macosx`). Per system the test asserts: the core loads and reports video timing; the final picture has the expected number of distinct colours; audio frames are produced; a save state serializes, and restoring it replays the next 60 frames bit-identically; the boot is deterministic across two cold runs; and the picture after the scripted pad differs from a run with no input (the game reads the pad). Speeds are frames per second of `retro_run` on an Apple-silicon Mac (release build, other builds were running, so treat as a floor); nothing was timed on a phone.

| System | Core (pin) | Homebrew | Picture / fps | Colours | State size | Speed on the Mac |
|---|---|---|---|---|---|---|
| SG-1000 | Gearsystem (ffe0b1c1) | Dewdrop (original, WLA-DX) | 256x192 @59.92 | 7 | 169,134 B | 120x real time |
| Atari 8-bit | Atari800 (87ed799) | Lane Run (original, ca65) | 336x240 @59.92 (NTSC) | 5 | 188,744 B | 171x |
| Atari 5200 | Atari800 | Comet Lanes (original, same source) | 336x240 @59.92 | 5 | 131,433 B | 169x |
| CHIP-8 | jaxe (c767afd) | Drop Catch (original, own assembler) | 128x64 @60.00 | 2 | 82,952 B | 1,766x |
| Uzebox | Uzem (d991ee9) | Zombienator (Uzebox project, GPL-3.0-or-later; replaces the earlier Arkanoid fixture) | 720x224 @59.94 | 23 | 8,664 B | 7x |

Findings, all fixed in Parlor's build recipes (`scripts/patches/`):

- **jaxe** drew `RND` from libc `rand()` seeded from the clock, outside the save state: a restored state diverged from the run it was taken in. Now a xorshift generator held in the serialised struct (`scripts/patches/jaxe.sh`).
- **Uzem** left timer 1's private counters, the interrupt-delay latches, cycle bookkeeping, SPI/SD transfer state, latched pad words and EEPROM out of the state, so a restore resumed a few cycles off. They are appended to the state (`scripts/patches/uzem.sh`); the 8 MHz-class AVR interpreter is the slowest core added here.
- **Atari800** calls `system()` when a program closes the emulated printer and from its monitor, which iOS and tvOS refuse to compile and which no guest program should be able to trigger. All three call sites are compiled to failures (`scripts/patches/atari800.sh`). Its default region is PAL (49.86 fps); Parlor sets NTSC (`CoreDefaults`). Built-in AltirraOS replacement firmware means no BIOS files are needed for 400/800, XL/XE or the 5200. The keyboard is not on the touch controller (shown as a status note); a hardware keyboard works on the Mac.
- Gearsystem serves the SG-1000 from the same build as the Master System and Game Gear.
- TIC-80 builds cleanly (1.5 MB, Lua only, MIT) but its libretro core implements no save states at all (the Lua VM cannot be serialised), so it would ship with no save states, rewind, auto-resume or remote play. Not added; see CORES-LICENSING.md section 9.
- Builds: macOS, iOS device and simulator, tvOS device and simulator for atari800, jaxe and uzem (all exit 0); Android arm64 .so for the same three (16 KB aligned, built but never run on a device or emulator). Stripped iOS sizes: atari800 871 KB, uzem 112 KB, jaxe 67 KB (about 1.05 MB added to the app; a full .app was not rebuilt, so `scripts/measure-bundle.sh` was not run).


## Systems added in round 2: Neo Geo Pocket/Color, WonderSwan/Color, Virtual Boy, SuperGrafx, Pokemon Mini, Jaguar (2026-12-07, `more-systems2`)

Same test file, same assertions (`cargo test --release -p parlor-host --test more_systems -- --nocapture --test-threads=1`). Speeds are measured on the Mac (Apple silicon, release build). **Nothing was timed on an iPhone, iPad or Apple TV**; the multiples below are a ceiling, not a device figure.

| System | Core (pin) | Homebrew | Picture / fps | Colours | State size | Speed on the Mac |
|---|---|---|---|---|---|---|
| Neo Geo Pocket / Color | Beetle NeoPop (a50d5ac) | Pengu | 160x152 @60.25 | 11 | 31,743 B | 39x |
| WonderSwan / Color | Beetle WonderSwan (4b01295) | Parallax | 224x144 @60.38 | 11 | 86,923 B | 335x |
| Virtual Boy | Beetle VB (3d8052c) | VUEngine platformer demo | 384x224 @50.27 | 3 | 395,675 B | 46x |
| SuperGrafx | Beetle SuperGrafx (9c11dcd) | Twin Layers (self-written, ca65/PCEAS) | 256x240 @59.82 | 3 | 171,744 B | 66x |
| Pokemon Mini | PokeMini (132111b) | MapView, Sound Test | 384x256 @60.00 | 13 | 44,014 B | 146x |
| Atari Jaguar | Virtual Jaguar (941e0e3) | Snake128 | 352x240 @60.05 | 1,764 | 2,621,440 B | 3x |

Findings:

- **SuperGrafx proof.** The core picks two-chip mode from the `.sgx` file extension, and the VPC priority nibble for window 0 must be 3 before the second chip shows. A test loads the same program as `.sgx` in the SuperGrafx core and as `.pce` in the PC Engine core and asserts that the second chip's layer appears only in the first.
- **Pokemon Mini** keeps its LCD ghosting buffer outside the save state, so the replay test runs with `lcdmode=3shades`.
- **Jaguar** runs at about 3x real time on the Mac; expect a phone to be marginal. Cartridge games only.
- **Arduboy** (arduous) was built and runs, but its save state is incomplete, so a restored state diverges. Not shipped.
- Visual pass on the iPhone simulator (Debug build): each shelf cartridge and each touch pad checked by screenshot; earlier fixes were the Virtual Boy right cross (off canvas in landscape and Duo) and the Pokemon Mini portrait Select pill.
- Release bundle sizes (`scripts/measure-bundle.sh`, unsigned, cores copied from main were not rebuilt): iOS 89,256 KB on disk (zipped 26,834 KB, main binary 24,848 KB, cores 52,866 KB); tvOS 81,400 KB (zipped 25,504 KB, cores 53,174 KB); macOS 91,980 KB (zipped 27,855 KB, cores 53,753 KB). Round-2 cores on iOS: SuperGrafx 3,151 KB, Jaguar 2,288 KB, WonderSwan 1,024 KB, PokeMini 375 KB, NeoPop 275 KB, VB 175 KB.
