# Cores and licensing

Researched 2026-12-02 by reading upstream LICENSE/COPYING files, source headers, GitHub metadata and libretro-super `.info` files. Full evidence, with URLs and an UNVERIFIED tag on anything not read at source, is in [research/cores.md](research/cores.md). **None of this is legal advice.** Items marked ⚠ need a header audit or lawyer before release.

## 1. The licensing rules that drive core choice

1. **App license decides which cores are legal.** If the app is GPL-3.0-or-later or AGPL-3.0, every linked core must be GPLv3-compatible. That means **GPL-2.0-*or-later***, GPL-3, LGPL, MPL-2.0, MIT, zlib. **GPL-2.0-only cores are out** (e.g. Gambatte).
2. **Non-commercial licenses are out**, even for a free app: they are not open-source licenses, not GPL-compatible, and block any future tip jar or IAP (Snes9x, Genesis Plus GX, PicoDrive, FBNeo, DuckStation upstream).
3. **Cores must ship inside the app bundle** (App Review 2.5.2: no downloading code that changes functionality). RetroArch's App Store build ships signed `.framework` cores in the IPA. We do the same. No downloadable cores on Apple platforms. Android may differ later.
4. **GPL vs App Store terms.** The FSF's 2010 position is that App Store usage rules are "further restrictions"; VLC was removed in 2011 after a *copyright-holder* complaint and returned relicensed MPL-2.0. In practice RetroArch (GPL-3.0), PPSSPP (GPL-2.0+), Delta (AGPL-3.0) and Manic EMU (AGPL-3.0) ship on the store. We could not find an App Store exception clause in any of them. We are sole copyright holder of **our own code only**; core authors can object. Mitigations: prefer permissive/MPL/LGPL/GPL-2.0+ cores, keep cores as separate frameworks with a visible source offer and license screen, and **have a lawyer review before the first submission.**
5. Tether (our own repo) is currently `AGPL-3.0-only`. AGPL-3.0 may be combined with GPL-3.0 code (GPLv3 §13), so it is compatible with a GPL-3.0+ app. Because we own Tether, we can relicense it if needed.

## 2. Verdict per system

"Run" = interpreter-only (no JIT) on iPhone 15 Pro Max (A17 Pro). Performance numbers are **estimates from architecture and upstream docs, not benchmarks**; Phase 0/1 measures them. "Newer tier" means the newest Pro Max chips, which raise headroom but do not change what is possible without JIT.

| System | Ship core | Repo | License (read at source) | App Store + GPLv3 app | BIOS | iPhone 15 PM (no JIT) | Newer tier | Rollback netplay |
|---|---|---|---|---|---|---|---|---|
| NES/Famicom | **Mesen** (libretro port) · FCEUmm (fast fallback) | libretro/Mesen · libretro/libretro-fceumm | GPL-3.0 · GPL-2.0+ | ✅ | none (FDS BIOS optional) | Full speed, big headroom | same | ✅ Excellent |
| SNES | **bsnes** (accuracy) · Mesen-S | libretro/bsnes · libretro/Mesen-S | GPL-3.0 · GPL-3.0 | ✅ **Snes9x is NOT usable** | none (coprocessor firmware optional) | Full speed for nearly all; a few chip games heavy ⚠ test | comfortable | ✅ |
| GB/GBC | **mGBA** · SameBoy (option) | mgba-emu/mgba (libretro/mgba) · libretro/SameBoy | MPL-2.0 · MIT | ✅ **Gambatte is NOT usable** (GPL-2.0-only) | none (HLE + open boot ROMs) | Full speed, huge headroom | same | ✅ |
| GBA | **mGBA** | same | MPL-2.0 | ✅ | none (built-in HLE BIOS) | Full speed | same | ✅ (~0.5 MB state) |
| N64 | **Mupen64Plus-Next** with GLideN64 on the GPU (OpenGL ES 3 on iOS/tvOS, OpenGL 4.1 core on Mac), HLE RSP, cached interpreter | libretro/mupen64plus-libretro-nx | glue and mupen64plus-core GPL-2.0-or-later; **GLideN64 "GPL version 2", no "or later"**, so the built core is GPL-2.0-only (see section 8); angrylion unclear, not built | ⚠ owner decision (section 8) | none required | **Plays** homebrew on Mac and in the iOS Simulator; the interpreter limits heavy 3D on phones, device numbers still to measure | better | ❌ lockstep/stream only |
| Nintendo DS | **melonDS DS** (software, Wi-Fi) · melonDS 0.9.3 and DeSmuME (alternates, not bundled) | JesseTG/melonds-ds · libretro/melonDS · libretro/desmume | GPL-3.0+ ("or any later version") · GPL-3.0+ · GPL-2.0+ | ✅ (Delta ships melonDS on iOS) | optional; FreeBIOS fallback (BSD-2-Clause); DSi needs real files | **Plays** homebrew on Mac and in the iOS Simulator; 3D-heavy commercial games are the demanding case | comfortable | ❌ lockstep/stream |
| PS1 | **PCSX-ReARMed** (interpreter build; libretro builds one for iOS/tvOS) · Beetle PSX (software, needs BIOS) | libretro/pcsx_rearmed · libretro/beetle-psx-libretro | GPL-2.0+ · GPL-2.0 ⚠ header check | ✅ / ⚠ | HLE BIOS ok for most games; optional real BIOS import | Full speed at native res; no HW upscale | comfortable | ⚠ marginal (3.5 MB state) |
| Genesis / Mega Drive / SMS / GG / Sega CD / 32X | **BlastEm** (to validate) · evaluate clownmdemu, gearsystem ⚠ | libretro/blastem | GPL-3.0 | ✅ **Genesis Plus GX and PicoDrive are NOT usable (non-commercial)** | CD/32X need BIOS; cartridge none | BlastEm's CPU core is recompiling on desktop; **must confirm an interpreter path** ⚠ | n/a | ✅ if serialization deterministic |
| PSP | **PPSSPP** with its OpenGL backend through the host's GL bridge | hrydgard/ppsspp (libretro build) | GPL-2.0-or-later | ✅ official iOS app is on the store, no JIT | none (HLE) | IR interpreter; **plays** homebrew on Mac and in the iOS Simulator; heavy games borderline ⚠ measure on device | better | ❌ |
| Atari 2600 | **Stella** | libretro/stella2023 | GPL-2.0 ⚠ confirm "or later" headers | ⚠ likely ✅ | none | trivial | | ✅ |
| Atari 7800 | **ProSystem** | libretro/prosystem-libretro | GPL-2.0 ⚠ headers | ⚠ | 7800 BIOS (user-supplied, optional per core info) | trivial | | ✅ |
| Atari Lynx | **Handy** | libretro/libretro-handy | zlib | ✅ | optional boot image | trivial | | ✅ |
| Atari Jaguar | **Virtual Jaguar** | libretro/virtualjaguar-libretro | GPL-3.0 | ✅ | none | fine | | ⚠ |
| Atari 5200/8-bit/ST | a5200, Atari800, Hatari | libretro/… | GPL-2.0 ⚠ | ⚠ | 5200.rom; A800 has replacement OS; ST needs TOS (EmuTOS replacement ⚠) | fine | | ✅ |
| PC Engine / TG-16 | Beetle PCE / PCE-Fast | libretro/beetle-pce* | GPL-2.0 ⚠ (Mednafen lineage) | ⚠ | syscard for CD | trivial | | ✅ |
| WonderSwan, NGP | Beetle Cygne/WSwan, Beetle NGP | libretro/beetle-* | GPL-2.0 ⚠ | ⚠ | none | trivial | | ✅ |

### Blocked or unusable (license text read)

| Core | Why |
|---|---|
| **Snes9x** (and snes9x2002/2005/2010/chimerasnes) | "freeware for PERSONAL USE only … non-commercial purposes"; libretro port adds "Under no circumstances will commercial rights be given". |
| **Genesis Plus GX** | "may not be sold, nor … used in a commercial product or activity". |
| **PicoDrive** | Same non-commercial text in COPYING. |
| **DuckStation (upstream)** | CC-BY-NC-ND 4.0 (NonCommercial + NoDerivatives). |
| **SwanStation** | GPL-3.0 but a frozen DuckStation fork that needs an AArch64 dynarec; not built for iOS/tvOS. |
| **FBNeo** | Non-commercial, forbids donations, bound by MAME license. No Neo Geo/arcade via FBNeo. |
| **Gambatte** | GPL-2.0-**only** (source header lacks "or later"): incompatible with a GPL-3/AGPL app. Delta uses it under its own arrangement; we cannot. |
| **rustation** | Dead since 2016, no license. |
| **bsnes-hd**, **SourMesen/Mesen** upstream | stale (2020) / archived; use libretro forks. |
| **Flycast** (Dreamcast) | Needs JIT; no workable iOS JIT story. Never on App Store. |

*(Superseded by section 7: the Sega gap is closed, BlastEm is the Genesis default.)* **Biggest gap: Sega.** Both mainstream cores are non-commercial. BlastEm (GPL-3) is the leading candidate but there is no libretro iOS recipe and we have not confirmed an interpreter path. Fallbacks to license-check: clownmdemu, gearsystem, smsplus-gx (not verified). If none pass, Sega ships later.

## 3. JIT on iOS: honest position

- **App Store builds cannot rely on JIT.** PPSSPP's App Store release and RetroArch's App Store build both run without it. We could not find a primary Apple source granting `allow-jit` to ordinary store apps; treat as unavailable.
- **Sideload JIT is fragile and getting worse.** Libretro forum (2025-12): on iOS 26 sideloaded RetroArch correctly reports JIT unavailable even under a debugger, and no libretro core has the StikDebug-specific support; reports in 2026-03 said iOS 26.4 broke an offline workaround. A15+ chips (A17 Pro included) use the stricter TXM path. Newer chips follow the same trend.
- **Plan: design for no JIT.** Anything needing a recompiler (Flycast, SwanStation, GameCube/Wii/PS2, Saturn at full speed) is out of scope for the store build. N64 ships "experimental" with an honest compatibility list; DS and PSP are expected to work via interpreters and need Phase 1 measurement. A separate non-store (AltStore/sideload or macOS-notarized) build may enable JIT for macOS, where JIT is available through the hardened-runtime entitlement `com.apple.security.cs.allow-jit`.
- **macOS** is not constrained: JIT works, so Mac builds can enable dynarecs (N64, melonDS JIT, PPSSPP JIT). Same codebase, build flag.

## 4. Launch recommendation (owner decision pending, see DESIGN.md)

- **Wave 1 (ship first):** NES, SNES (bsnes/Mesen-S), GB/GBC/GBA (mGBA), Atari 2600/7800/Lynx, PC Engine, PS1 (PCSX-ReARMed).
- **Wave 2 (after QA on device):** DS (melonDS), PSP (PPSSPP), Genesis family (once a clean core is validated).
- **Wave 3 / gated:** N64 (experimental label; dynarec on macOS), Jaguar, ST, WonderSwan/NGP.
- Device gating is by measured speed: the app benchmarks a core at first launch (or per-device allow-list) and shows an honest "may run below full speed on this device" label rather than hiding the system.

## 5. What to do before each core is built in

1. Run `scancode`/`reuse lint` on the vendored tree; confirm each per-file header says what we think.
2. Add the core, its license text and a source-offer link to the in-app Licenses screen.
3. Pin the commit, build with `-ffp-contract=off` for any netplay-allowed core, record `retro_serialize_size` and determinism results in a core manifest.
4. Record the legal findings in this file.

## 6. QA-confirmed license and behaviour results (2026-12-03)

Read from source headers by the QA runs; details and per-core numbers are in [CORE-QA.md](CORE-QA.md) and [CORE-QA-ATARI.md](CORE-QA-ATARI.md).

| Core | Verdict |
|---|---|
| bsnes | GPL-3.0-only: OK for an AGPL/GPL-3 app. Raw state bytes differ between cold starts (seed from `clock()`); video/audio deterministic. |
| Mesen-S | GPL-3.0-or-later: OK. Non-deterministic by default (random RAM); set `mesen-s_ramstate=All 0s` for netplay. |
| Gearsystem (SMS/GG), BlastEm (MD/SMS), ClownMDEmu (MD) | GPL-3.0-or-later, GPL-3.0-or-later, AGPL-3.0-or-later: OK. **Sega gap is closed for cartridges**: Mega Drive = ClownMDEmu or BlastEm, Master System/Game Gear = Gearsystem. Sega CD and 32X not exercised. |
| Beetle PCE / PCE Fast | GPL-2.0-or-later: OK. Needs `retro_set_controller_port_device` (our host now calls it). |
| SMS Plus GX | **Not shippable as built** (unlicensed PSG file). |
| Stella (stella2023) | GPL-2.0-or-later plus BSD-3-Clause: OK. |
| Handy | zlib plus LGPL-2.1-or-later: OK (a few glue files lack headers). Runs with no BIOS (HLE boot). |
| ProSystem | Mostly GPL-2.0-or-later, **but `Pokey.c` is LGPL-2.0-only**: a GPLv2-only trap. Replace with Atari800's `mzpokeysnd.c` or get counsel's view before shipping. Runs with no BIOS. |
| Beetle Lynx | Needs `lynxboot.img`; blank without it. Not shippable; use Handy. |
| a5200 | Same Pokey file issue as ProSystem. |

Frontend quirk: Mesen-S crashes if the video callback is registered before `retro_init`; parlor-host registers callbacks after init.

## 7. Launch list decisions (2026-12-02, `SystemRegistry`)

The single source of truth is `Apple/Parlor/Sources/Core/SystemRegistry.swift`; `data/systems.json` is generated from it (`scripts/gen-systems-json.sh`) for Android and the web, and a test fails when they drift. Another test fails if a default core is missing, not in `shippable-cores.txt`, or has a license outside the allowed set. Owner's launch list: NES, SNES, N64, PS1, PSP, Genesis, Atari 7800, GB, GBA, NDS (plus the systems the same cores give for free: GBC, SMS, GG, 2600, Lynx, PCE).

| System | Default core | Status | Why this core |
|---|---|---|---|
| NES | FCEUmm (GPL-2.0-or-later) | Shipping | Smallest, full speed. Mesen (GPL-3.0) is larger for no launch benefit. |
| SNES | bsnes (GPL-3.0-only) | Shipping | Already QA'd; GPL-3-only is fine for an AGPL-3 combination. |
| GB / GBC / GBA | mGBA (MPL-2.0) | Shipping | One core, three systems. Gambatte is GPL-2.0-only: out. |
| Genesis | **ClownMDEmu** (AGPL-3.0-or-later) | Shipping | Both ClownMDEmu and BlastEm are license-clean. Measured on macOS arm64: ClownMDEmu is **0.8 MB** (0.47 ms/frame, 10 MB RSS) vs BlastEm **22 MB** of code (0.80 ms/frame, 23 MB RSS), and ClownMDEmu has the same license as Parlor. Cost: its savestates do not restore into a fresh process, so no auto-resume (manual slots work) and a 1.1 MB state. BlastEm stays buildable (`blastem` recipe) as a non-bundled alternate if auto-resume matters more than 21 MB; owner can flip it by editing the registry and `shippable-cores.txt`. Genesis Plus GX and PicoDrive stay out (non-commercial). |
| SMS / GG | Gearsystem (GPL-3.0-or-later) | Shipping | One core for both. |
| Atari 2600 / Lynx | Stella / Handy | Shipping | See CORE-QA-ATARI.md. |
| Atari 7800 | ProSystem | Shipping, **owner decision** | No other libretro 7800 core exists (Atari800 and a5200 do not run 7800). `core/Pokey.c` is LGPL-2.0-only; the effective license of the built core is therefore GPL-2.0-only-or-LGPL-2.0-only, not "or later". We keep it as a separate framework talking to the app only through the libretro API (aggregate, same position as every GPL core here), but counsel should confirm before the first submission. Options if counsel objects: replace Pokey.c with Atari800's `mzpokeysnd.c` (GPL-2.0-or-later, needs an adapter), or ship 7800 later. |
| PS1 | PCSX-ReARMed (GPL-2.0-or-later) | Shipping (Good) | Interpreter build, HLE BIOS, user BIOS optional. Beetle PSX needs a BIOS and is heavier. |
| PCE | Beetle PCE Fast | Shipping | |
| NDS | melonDS DS 1.4.0 (JesseTG/melonds-ds, GPL-3.0-or-later) | **Shipping** (see docs/CORE-QA.md, docs/ONLINE.md) | Built-in FreeBIOS/firmware, so no files required. Replaced libretro/melonDS 0.9.3 on 2026-12-03 because it has Wi-Fi (Online play). 0.9.3 and DeSmuME (GPL-2.0-or-later) stay buildable, not bundled. |
| PSP | PPSSPP (GPL-2.0-or-later) | **Shipping** | The host now provides the GPU context (section 8); PPSSPP runs its OpenGL backend and the IR interpreter. |
| N64 | Mupen64Plus-Next (GPL-2.0-only as built, see section 8) | **Shipping** | GLideN64 on the host GL bridge, HLE RSP, cached interpreter. Needs an owner decision on the GPL-2.0-only point before the first submission. |

Policy for **BIOS files**: we never bundle or download one. Where one is optional or needed, `SystemRegistry` names the exact file and says the user imports their own dump.

**JIT**: no App Store build has JIT. Each core carries `jit: none | optional | required` and a note. "Optional" cores (PCSX-ReARMed, melonDS, PPSSPP, Mupen64Plus-Next) are built with their dynarec off; macOS/sideload builds could turn it on later.

## 8. The 3D cores: N64, DS, PSP (2026-12-03)

Full evidence (what Provenance and Manic EMU ship, Makefile flags, option keys, header quotes) is in [research/3d-cores.md](research/3d-cores.md). This section is the decision record.

**How the open-source apps do it.** Provenance downloads libretro buildbot builds (`mupen64plus_next`, `melonds`, `melondsds`, `desmume`, `ppsspp` for `ios-arm64` and `tvos-arm64`) and also builds a native Mupen64Plus and a native PPSSPP (MoltenVK) itself. Manic EMU (AGPL-3.0) ships prebuilt frameworks and a RetroArch fork with an EAGL OpenGL ES 3 context (and MoltenVK). Both use OpenGL ES 3 through EAGL on iOS and tvOS, interpreters (no JIT) in store builds, and the cores' built-in HLE BIOS paths. Parlor does the same with its own small bridge instead of a RetroArch fork: `crates/parlor-host/csrc/parlor_gl.m` creates the context (EAGL ES 3 on iOS/tvOS, CGL core profile on Mac, both headless), `host.rs` implements `SET_HW_RENDER`, `GET_PREFERRED_HW_RENDER`, `get_current_framebuffer`, `get_proc_address`, `context_reset`/`context_destroy` and `GET_JIT_CAPABLE = false`, and each frame is read back into the same BGRA path as the software cores. No Vulkan, no MoltenVK, no new dependency. (tvOS still has OpenGLES.framework; the earlier claim that it does not was wrong.) A zero-copy IOSurface path is a later optimisation: the readback costs about 2 ms a frame on an M4.

**Licence verdict per core** (header text read in the source trees):

| Core | Text | As built | Separate framework in an AGPL-3.0-or-later app |
|---|---|---|---|
| melonDS (libretro 0.9.3, not bundled) | "either version 3 ... or (at your option) any later version" | GPL-3.0-or-later; FreeBIOS BSD-2-Clause (notice must ship) | OK. GPLv3 section 13 / AGPLv3 section 13 allow combining GPL-3.0 and AGPL-3.0 works. |
| **melonDS DS** (JesseTG/melonds-ds 1.4.0, GitHub licence GPL-3.0; `src/libretro/core/core.cpp` header "version 3 ... or (at your option) any later version") | its melonDS fork's headers: same "or any later version"; src/dolphin "Licensed under GPLv2+"; Teakra MIT; tiny-AES-c Unlicense | GPL-3.0-or-later; FreeBIOS BSD-2-Clause; statically linked libslirp BSD-3-Clause, zlib, fmt, GLM, pntr, yamc, span-lite, date, libretro-common (all permissive); Open Sans fonts for its error screens | OK, same reasoning as the 0.9.3 row: a separate GPL-3.0-or-later framework that talks to the app only through the libretro API, and GPLv3 section 13 / AGPLv3 section 13 allow the combination. Credit: Jesse Talavera-Greenberg (melonDS DS), the melonDS team, the Dolphin, Teakra, libslirp and FreeBIOS authors, all in THIRD_PARTY_NOTICES.md; the full text the core generates (`melondsds-LICENSE.txt`) is a build output. No JIT (`ENABLE_JIT=OFF`, no `MAP_JIT`), no OpenGL, no libpcap (direct mode compiled out), hardened runtime unaffected. Built by `scripts/build-core-melonds-ds.sh` (pinned f394adb + melonDS fork 16f127d, patches in `scripts/patches/melonds_ds.sh`). |
| DeSmuME (libretro) | "version 2 ... or (at your option) any later version" | GPL-2.0-or-later | OK (used under GPLv3). Alternate, not bundled. |
| PPSSPP (libretro) | "version 2.0 or later versions" | GPL-2.0-or-later; FFmpeg configured LGPL-2.1-or-later (`CONFIG_GPL 0`); PSPSDK BSD notice | OK. Other bundled libraries (zstd, glslang, SPIRV-Cross, libpng, glew, miniupnp, rcheevos) still need the per-file audit in section 5. |
| Mupen64Plus-Next | glue and mupen64plus-core: "version 2 ... or any later version"; **GLideN64/LICENSE: "licensed under the GNU General Public License version 2"** | **GPL-2.0-only** (strictest part); CXD4 RSP CC0; ParaLLEl-RDP MIT and ParaLLEl-RSP/lightning (MIT or LGPL-3.0) are **not built**; angrylion's licence is unverified (MAME-style, non-commercial) and is **not shipped** | **Not clean.** GPL-2.0-only code cannot be combined with GPL-3.0/AGPL-3.0 code into one work. Our position is the aggregate reading: the core is its own Mach-O framework with its own licence file, loaded with `dlopen` and spoken to only through the MIT libretro C ABI; Parlor's own code contains no GPL-2.0-only source and runs without the core. Counter-risk: libretro cores share the process and the GL context, and the FSF calls that "intimate". RetroArch (GPL-3.0) ships GPL-2.0-only cores on the same reading, but that is practice, not a safe harbour. This is the same class of problem as ProSystem's `Pokey.c`. |

**Owner decision needed** (recorded in `SystemRegistry.ownerApprovedLicenseExceptions`, test-guarded): ship Mupen64Plus-Next as a GPL-2.0-only framework on the aggregate reading, with counsel's view before the first submission. If counsel objects, the alternatives are: ask the GLideN64 authors to relicense "or later" (the Mupen64Plus-Next maintainers may know them), swap the renderer for ParaLLEl-RDP (MIT, needs Vulkan/MoltenVK and a JIT-free RSP, a much bigger project), or ship N64 on Mac only as a non-store build. Until decided, the test suite keeps `GPL-2.0-only` out of the general allow-list; only this one core is excepted.

**Attribution to show** (Settings, Licences): for each core its name, git revision, copyright holders, licence text and a link to the exact source; the melonDS FreeBIOS BSD-2-Clause notice verbatim; PSPSDK BSD notice and FFmpeg LGPL source offer for PPSSPP; GLideN64 and Mupen64Plus credits for N64. `THIRD_PARTY_NOTICES.md` lists them.

**Build, per `scripts/core-recipes.sh`** (each recipe patched by `scripts/patches/<core>.sh` on an out-of-tree copy, upstream untouched): N64 `platform=osx|ios-arm64|tvos-arm64`, `HAVE_PARALLEL_RDP=0 HAVE_PARALLEL_RSP=0`, `WITH_DYNAREC=` (empty); PSP `platform=osx|ios-arm64|tvos-arm64 TARGET_ARCH=arm64 WITH_DYNAREC=1` (the arm64 emitter sources must link, they never run); DS `platform=unix` (melonDS) and `osx|ios-arm64|tvos-arm64` (DeSmuME), `JIT_ARCH=` and no OpenGL. The patches fix real bugs: libco did not save d8-d15 on arm64; libpng and PPSSPP assumed Linux headers (`fp.h`, `sys/auxv.h`, `system()`); GLideN64 enabled a vertex attribute with no buffer, which Apple's core profile rejects with `GL_INVALID_OPERATION` and which left the whole N64 picture black on Mac.

## 9. Bundled homebrew for the 3D systems (2026-12-03)

Every launch system has at least one bundled, legal title (App Review can test each core; marketing never shows protected IP). N64, PlayStation, PSP and DS had none, so the Parlor project wrote one original game for each, and no two share a title, concept or look (a library never shows the same game under two system labels; `StarterPackTests` fails on a duplicate title). AGPL-3.0-or-later, original code, art drawn and audio synthesised in code. The games are portable integer C in `Homebrew/games/` (`moonlap.c`, `tidebeat.c`, `dimmer.c`, `fizzpop.c` on a small shared kit: `pg.h` interface, `kit.h` drawing helpers, `synth.c` four-voice synth driven by each game's own `PgScore`); each system adds a thin platform layer and `build.sh`. Host preview: `cc -O2 -o /tmp/pg Homebrew/games/host_test.c Homebrew/games/<game>.c Homebrew/games/synth.c && /tmp/pg <w> <h> <out-prefix>`.

| System | Game | Concept |
|---|---|---|
| N64 | **Moonlap** | Orbit game: lap a shaded moon on three tilted rings, swap rings, reverse the spin, scoop stardust, dodge retrograde meteors. |
| PlayStation | **Tidebeat** | Four-lane rhythm game on a reef highway with dithered gradients; shapes as well as colours mark the lanes. |
| PSP | **Dimmer** | 5x5 lamp puzzle; boards are scrambled by real moves, so every one is solvable. |
| DS | **Fizzpop** | Stylus game: drag through bubbles to pop chains, avoid urchins; playfield on the touch screen, score and clock on the top screen. |

The earlier shared game (Glimmer Dash) is retired. The Super NES, Master System and PC Engine cartridges are likewise themed individually now (Aurora Veil, Gem Grotto, Meteor Parade).

| System | Core | Toolchain (licence of what is linked in) | Output | Notes |
|---|---|---|---|---|
| N64 | Mupen64Plus-Next | libdragon "classic" (Unlicense) via the `anacierdem/libdragon` image | `.z64`, 1 MiB | CPU draws to the VI framebuffer, audio through the AI registers. No RSP or RDP, so it also runs on HLE-RSP builds. |
| PlayStation | PCSX-ReARMed | PSn00bSDK v0.24 (libraries MPL-2.0, GCC runtime exception) | `.iso`, 120 KiB | Boots on the HLE BIOS (no BIOS file). Music and effects are SPU ADPCM made by `Homebrew/ps1/gen_audio.py` from the shared synth. |
| PSP | PPSSPP | PSPDEV / PSPSDK (BSD-style) | `EBOOT.PBP`, 175 KiB | Software framebuffer plus an audio thread, no GU. Built with the `pspdev/pspdev` image when no local PSPDEV exists. |
| DS | melonDS | BlocksDS v1.25 (libnds zlib licence) | `.nds`, 101 KiB | Runs on FreeBIOS. Stylus play on the bottom screen, dual-screen output. |

No Sony or Nintendo SDK code or BIOS is used. Verified headlessly with `tools/capture/import-qa.py` (and the `parlor-host` `boot` example for the GL cores): 900 frames each, picture and audio present. The starter-pack manifest (`Showcase/starter-pack.json`) carries one entry per system with licence, credit and source URL; `StarterPackTests` fails if a launch system has no bundled title.



## 9. Systems added after launch: audit (2026-12-07, `more-systems` and `more-systems2`)

Read at source in pinned clones. "Shipped" rows are registered and tested (CORE-QA.md); the rest are blocked and why. "No BIOS needed" means the title boots with no user-supplied file at all.

| System | Core | Licence read at source | Decision |
|---|---|---|---|
| SG-1000 | Gearsystem (already bundled) | GPL-3.0-or-later | **Shipped.** No BIOS. |
| Atari 8-bit, Atari 5200 | libretro-atari800 @87ed799 | Upstream Atari800 GPL-2.0-or-later headers; libretro glue files carry no header (its `.info` says GPLv2); compiled `pokeysnd.c` is GPL-2.0-or-later (a comment cites Ron Fries' LGPL-2 text, the file itself is not LGPL-2.0-only like ProSystem's Pokey.c). Replacement ROMs (AltirraOS 800/XL, Altirra 5200 OS, Altirra BASIC) carry "copying and distribution permitted in any medium". | **Shipped** as GPL-2.0-or-later; no BIOS from the user. `votrax.c` (MAME-derived, permission note) is not built into this core. |
| CHIP-8 | jaxe @c767afd | MIT | **Shipped.** Chip8 Archive programs have no per-program licence field, so the test title is an original game. |
| Uzebox | libretro-uzem @d991ee9 | MIT headers on every compiled file; `gdbserver.cpp` (GPL) is not in the build | **Shipped.** Test fixture is the Uzebox project's own GPL-3.0-or-later Zombienator, rebuilt from its source (`Homebrew/uzebox/build.sh`), not bundled in the app. |
| PC Engine SuperGrafx | Beetle SuperGrafx @9c11dcd | GPL-2.0-or-later (headers say "any later version") | **Shipped.** The core picks the two-chip mode from the `.sgx` extension (or a CRC list), so `.sgx` moved from the PC Engine system to its own. Test title: Twin Layers, an original Parlor program that drives both HuC6270 chips and the VPC; a test proves the mode (below). |
| Neo Geo Pocket / Color | Beetle NeoPop @a50d5ac | GPL-2.0-or-later | **Shipped.** No BIOS. Test title: PENGU by Steven MacDonald (MIT). |
| WonderSwan / Color | Beetle WonderSwan @4b01295 | GPL-2.0-or-later | **Shipped.** No boot ROM needed. Test title: wsc-parallax by Joe Kennedy (MIT), a colour parallax demo that ignores the pad. |
| Virtual Boy | Beetle VB @3d8052c | GPL-2.0-or-later | **Shipped.** No BIOS. Test title: VUEngine Platformer Demo (MIT). |
| Pokemon Mini | PokeMini @132111b | GPL-3.0-or-later; free replacement BIOS built in | **Shipped.** The analogue LCD mode keeps a ghosting buffer outside the core's save state, so Parlor sets `pokemini_lcdmode=3shades` and the replay test passes. Test titles: the PokeMini project's own `mapview` and `sound_tst` examples (repository GPL-3.0). |
| Atari Jaguar | Virtual Jaguar @941e0e3 | GPL-3.0 (LICENSE and file headers) | **Shipped as Experimental.** No BIOS needed (boot is built in). It runs about 3 times real time on an Apple silicon Mac, and a saved state is 2.6 MB, so phones and Apple TV may run below full speed and rewind is off by default. Test title: snake128 by 42Bastian (public domain with credit). |
| Arduboy | arduous (simavr) @831b83e | GPL-3.0 | **Blocked, built and tested:** the save state omits cycle timers, interrupt state and peripherals (`src/arduous/arduous.cpp` carries TODOs for exactly that), so a restored state does not replay: `arduboy: replay after restore diverged` in the same test every other system passes. No save states, rewind, auto-resume or remote play until upstream completes them. The title it ran was Arduboy3D (MIT). |
| TIC-80 | nesbox/TIC-80 libretro build | MIT | **Blocked:** the core has no `retro_serialize`, so no save states, rewind, auto-resume or remote play. Revisit if upstream adds state support. |
| ColecoVision | Gearcoleco @28d8ea1 | GPL-3.0-or-later | **Blocked: no built-in replacement.** README: "Firmware is not included. Select the ColecoVision BIOS (OS-7)". Nothing boots without it, so it cannot be BIOS-optional. |
| Intellivision | FreeIntv @23fdc03 | GPL-2.0-or-later | **Blocked:** requires `exec.bin` and `grom.bin` in the system folder (README "Add BIOS Files"); no replacement. |
| Odyssey 2 | O2EM @679d6fe | Artistic-2.0 | **Blocked:** "Place o2rom.bin (required)"; no replacement. |
| Vectrex | libretro-vecx @dccff54 | GPL-3 | **Blocked:** `bios/system.h` and `fast.h` embed the Vectrex system ROM (the bytes spell MINE STORM and the title text); that is the proprietary ROM compiled into the core. |
| Famicom Disk System | fceumm (already bundled) | GPL-2.0-or-later | **Already handled, no change:** the NES system lists `disksys.rom` as an optional BIOS (`BIOSKind.optional`): cartridges need nothing, `.fds` disks need the user's own dump (the core prints "FDS BIOS image (disksys.rom) missing"). |
| MSX | blueMSX libretro @75de53a | `license.txt`: "BSD license, GPL or freeware" per file | **Blocked by licence, not by ROMs.** The C-BIOS machines ship free BIOS ROMs, so MSX would boot without a user file, but `Src/VideoChips/V9938.c` (compiled in) is "Alex Wulms - Freeware" and says it "may not be used in any other kind of softwares" than MSX emulators: a field-of-use restriction GPL-3.0 section 10 forbids. Also keyboard-first. |
| ZX Spectrum | Fuse libretro | GPL-2.0-or-later, `LICENSE` GPLv3 | **Not added; best next candidate.** `fuse/roms/README.copyright`: the 48K/128K/+2/+3 ROMs are Amstrad's ("may not sell the ROMs"), explicitly not GPL, and they are compiled into the core. The one GPL ROM is SE Basic (`se-0.rom`, `se-1.rom`, GPL v2 or later, Nine Tiles / Andrew Owen), selectable as the "Spectrum SE" machine. A build that strips the Amstrad ROM arrays and defaults to SE, plus an original `.sna` game and an on-screen keyboard path (the core draws its own, opened with Select), would qualify. Not done in this round. |
| Amstrad CPC | Caprice32 libretro | GPL-2.0 | **Blocked:** the firmware arrays `rom/464.h`, `6128.h`, `664.h`, `amsdos.h` are Amstrad code compiled into the core, with no replacement set. |
| Commodore 64 | VICE libretro | GPL-2.0 | **Blocked:** `COPYING`: the ROM files in `C64`, `C128`, `DRIVES` and the rest "are Copyright by Commodore Business Machines"; the core needs them in `system/vice`. |
| Amiga | PUAE (libretro-uae) | GPL-2.0 | **Blocked:** the built-in AROS Kickstart (`aros.rom.c`, a compressed binary with no licence text in the file) is described by the project as "somewhat compatible"; real Kickstarts are needed for most software, and the system is keyboard and mouse first. |
| Mega CD / 32X | Genesis Plus GX, PicoDrive | non-commercial | **Blocked: no clean-licence core.** |

On the keyboard-first computers (MSX, Spectrum, CPC, C64, Amiga): none of these has a touch keyboard in Parlor today, and only Fuse draws one itself (Select opens it). That path is credible for the Spectrum alone, and the ROM licensing above is what decides it.

Proof that the SuperGrafx program really uses the second chip: `supergrafx_shows_the_second_video_chip` (crates/parlor-host/tests/more_systems.rs) runs Twin Layers in Beetle SuperGrafx and in the single-chip PC Engine core and looks at the pictures. The program writes the magenta layer to the first video chip and the cyan layer to the second through the SuperGrafx ports, with the priority controller set to show both. The SuperGrafx core shows both colours; the plain PC Engine core, where those ports mirror one chip, shows only one.
