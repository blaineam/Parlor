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
| N64 | **Mupen64Plus-Next** (experimental) | libretro/mupen64plus-libretro-nx | GPL-2.0, `or later` in libretro.c; bundled GLideN64/angrylion/ParaLLEl plugins each carry their own license ⚠ audit each | ⚠ likely ✅ after plugin audit | none required | **Risk.** ARM64 dynarec is the fast path; interpreter is much slower. Many 2D/light titles fine; heavy 3D likely sub-60. ⚠ measure | better, still below dynarec speed | ❌ lockstep/stream only |
| Nintendo DS | **melonDS** · DeSmuME fallback | libretro/melonDS · libretro/desmume | GPL-3.0+ ("or any later version") · GPL-2.0+ | ✅ (Delta ships melonDS on iOS) | optional; FreeBIOS fallback; DSi needs real files | Probably near full speed in interpreter ⚠ measure | comfortable | ❌ lockstep/stream |
| PS1 | **PCSX-ReARMed** (interpreter build; libretro builds one for iOS/tvOS) · Beetle PSX (software, needs BIOS) | libretro/pcsx_rearmed · libretro/beetle-psx-libretro | GPL-2.0+ · GPL-2.0 ⚠ header check | ✅ / ⚠ | HLE BIOS ok for most games; optional real BIOS import | Full speed at native res; no HW upscale | comfortable | ⚠ marginal (3.5 MB state) |
| Genesis / Mega Drive / SMS / GG / Sega CD / 32X | **BlastEm** (to validate) · evaluate clownmdemu, gearsystem ⚠ | libretro/blastem | GPL-3.0 | ✅ **Genesis Plus GX and PicoDrive are NOT usable (non-commercial)** | CD/32X need BIOS; cartridge none | BlastEm's CPU core is recompiling on desktop; **must confirm an interpreter path** ⚠ | n/a | ✅ if serialization deterministic |
| PSP | **PPSSPP** | hrydgard/ppsspp (libretro build) | GPL-2.0-or-later | ✅ official iOS app is on the store, no JIT | none (HLE) | IR interpreter; PPSSPP states PSP does not need JIT at full speed on modern iOS devices; heavy games borderline ⚠ measure | better | ❌ |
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
| NDS | melonDS (GPL-3.0-or-later) | see docs/CORE-QA.md | Built-in FreeBIOS/firmware, so no files required. DeSmuME (GPL-2.0-or-later) is the fallback if melonDS fails to run in the host. |
| PSP | PPSSPP (GPL-2.0-or-later) | **Planned** | License is fine. The libretro core needs a GL/Vulkan context from the host, which parlor-host does not implement (it only handles software framebuffers), and an interpreter cannot carry 3D games. Not hidden: listed with this reason. |
| N64 | Mupen64Plus-Next (GPL-2.0-or-later, plugins carry their own) | **Planned** | Same missing GPU path (no GLES on tvOS at all); angrylion software RDP plus the cached interpreter is far below full speed. Mac-only JIT build is possible later. Plugin license audit (GLideN64, ParaLLEl-RDP/RSP, angrylion) still open. |

Policy for **BIOS files**: we never bundle or download one. Where one is optional or needed, `SystemRegistry` names the exact file and says the user imports their own dump.

**JIT**: no App Store build has JIT. Each core carries `jit: none | optional | required` and a note. "Optional" cores (PCSX-ReARMed, melonDS, PPSSPP, Mupen64Plus-Next) are built with their dynarec off; macOS/sideload builds could turn it on later.
