# Core QA: licenses, determinism, rollback, speed

Run 2026-12-02 on one machine: Apple M4 Pro (14 cores), macOS 27.2.1, Apple clang 21, 48 GB. Every core was built locally for macOS arm64 from a shallow clone of the upstream default branch (pinned commits below) and exercised headlessly by `tools/capture/qacore.c`. **None of this is legal advice.** License verdicts are from reading the shipped LICENSE/COPYING files and source headers (per-core scan of the source tree, not just the top-level file); the App Store question in [CORES-LICENSING.md](CORES-LICENSING.md) section 1 point 4 applies to every GPL/AGPL core equally and is not re-litigated here.

## Test ROMs (no free ROM existed, so we made them)

Original, tiny, deterministic two-player pad demos written for this project (source, generated art, build script and built ROM in `Homebrew/`; assembled with WLA-DX 10.8; AGPL-3.0-or-later, original art, no yellow/gold/amber). Each clears all RAM at boot, runs at the console's native frame rate, moves one orb per player, recolours it on button 1/I/B, plays a tone/blip on button 2/II/A, over a scrolling starfield and a fixed title banner (raster-split scroll on SMS and PCE, separate BG layers on SNES).

| ROM | System / mapper | Size | SHA-1 (first 12) | Notes |
|---|---|---|---|---|
| `Homebrew/snes/nebula-orbs.sfc` | SNES, LoROM, slow, internal header + checksum | 128 KB | 65e478785118 | SPC700 sound program uploaded through the IPL protocol (looping BRR square voice) |
| `Homebrew/sms/prism-orbs.sms` | Master System, `TMR SEGA` header + checksum, region 4 | 32 KB | b983d685043a | SN76489 tones. No `.gg` variant: the 160x144 window would crop the banner |
| `Homebrew/pce/comet-orbs.pce` | PC Engine HuCard, 16 x 8 KB banks, vectors at `$FFF6` | 128 KB | f05f216ab87a | HuC6280 PSG tones; reads two pads through the multitap protocol |

Genesis rows use the existing showcase ROM `Showcase/roms/genesis/FIREBRAWL.bin` (Apache-2.0 code; see Showcase/CATALOG.md) because no Mega Drive test ROM was part of this task. Screenshots: `docs/assets/shots/{nebula-orbs,prism-orbs,comet-orbs}-{1,2}.png`.

## Method

For each core and ROM, `qacore` forks cold child processes (fresh `dlopen`, nothing shared):

1. **Run A and run B**, 3,000 frames each, with a scripted pseudo-random pad on ports 0 and 1 (directions and face buttons; a function of port and frame only). Per frame it hashes the video frame as delivered, the audio samples as delivered and the whole `retro_serialize` blob. Determinism = A and B agree on every hash on every frame.
2. **Rollback**: run to frame 500, serialize, run 200 frames recording hashes, `retro_unserialize`, rewind the input clock to 500, run the same 200 frames, compare. Also checks `serialize -> unserialize -> serialize` is byte-identical.
3. **Speed**: 3,000 frames, no hashing and no serialization; mean and worst **thread CPU time** of one `retro_run` after a 60-frame warm-up. The Mac was shared with other build jobs (load average several hundred at times), so wall-clock was meaningless; CPU time is what is reported. It is a desktop M4 Pro number, not an iPhone number, and with the build flags of this table only.
4. **Liveness**: frames containing more than one distinct pixel value, audio samples that are non-zero and peak amplitude.

"Pass" below = all of the above except that audio samples and the serialized-state hash *after a restore* are reported but not failed (they can legitimately depend on resampler or ring-buffer state that is outside the savestate); rollback must reproduce **video** exactly and round-trip the blob.

Harness findings worth keeping: a frontend must call `retro_set_controller_port_device(port, RETRO_DEVICE_JOYPAD)` itself (Beetle PCE accurate ignores all input otherwise, which is also why `tools/capture/capture.c` shots of that core would show idle pads), and must call `retro_init` before `retro_set_video_refresh` (Mesen-S dereferences a null renderer otherwise and segfaults).

## SNES (ROM: Nebula Orbs)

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

ROMs: Prism Orbs (SMS) and FIREBRAWL (Mega Drive; `--press-start` taps Start every 150 frames so the run leaves the title). Genesis Plus GX and PicoDrive are non-commercial and were not tested (see CORES-LICENSING.md). SMS Plus GX was built for comparison only.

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

## PC Engine / TurboGrafx-16 (ROM: Comet Orbs)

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

One core by hand: `build/qacore --core build/cores/qa/mesens_libretro.dylib --rom Homebrew/snes/nebula-orbs.sfc --option "mesen-s_ramstate=All 0s"`. Add `--dump-state-diff 5` to see where two cold runs' blobs differ, and `--press-start` for games that wait at a title screen.

## Launch-list bring-up and size budget (2026-12-02, `parlor-systems`)

Machine: Apple M4 Pro, macOS 27.2.1, shared and heavily loaded (CPU-time numbers are thread CPU time, not wall clock). Cores built with `scripts/build-core.sh <core> macosx` from upstream default-branch tips (commits in `SystemRegistry.cores[].version`). Harness: `tools/capture/smoke-all.sh` (needs `make -C tools/capture`), using only ROMs that are in the repo. "smoke" = loads, video has content, audio non-silent over 1,000 frames. "qa" = `qacore`'s stricter determinism/rollback verdict; "diff" means a known, already documented difference (see the per-system sections above), not a crash.

| Core | System(s) | ROM used | smoke | qa | stripped size KB | ms/frame | peak RSS MB |
|---|---|---|---|---|---|---|---|
| mGBA | GB, GBC, GBA | tobu.gb / the-purple-night.gba | PASS / PASS | pass / diff (audio after restore) | 2,778 | 0.07 / 0.18 | 15 / 34 |
| FCEUmm | NES | annalog.nes | PASS | pass | 4,012 | 0.09 | 8 |
| bsnes | SNES | nebula-orbs.sfc | PASS | diff (state blob entropy) | 2,217 | 1.35 | 145 |
| Stella | 2600 | ripple.bin | PASS | diff (audio/state bytes) | 2,964 | 0.35 | 8 |
| ProSystem | 7800 | prism.a78 | PASS | pass | 219 | 0.10 | 3 |
| Handy | Lynx | lantern.lnx | PASS | diff (1 frame after restore) | 741 | 0.06 | 4 |
| Beetle PCE Fast | PCE | comet-orbs.pce | PASS | pass | 3,763 | 0.12 | 7 |
| Gearsystem | SMS, GG | prism-orbs.sms | PASS | pass | 738 | 0.15 | 6 |
| ClownMDEmu | Genesis | FIREBRAWL.bin | PASS | pass | 763 | 0.47 | 10 |
| BlastEm (not bundled) | Genesis, SMS | FIREBRAWL.bin | PASS | pass | **23,521** | 0.80 | 23 |
| PCSX-ReARMed | PS1 | **none**: no redistributable PS1 homebrew in the repo | UNTESTED | - | 1,586 | - | - |
| melonDS 0.9.3 | NDS | quina.nds (see 3D section below) | PASS (2026-12-03) | - | 2,608 | ~2.8 | - |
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
