# Libretro core research for a free, open-source multi-system emulator (iOS/iPadOS/macOS/tvOS)

Researched 2026-12-02. Method: GitHub API (license SPDX, pushed_at, archived flag), raw LICENSE/COPYING files, source file headers (to separate "GPLv2-only" from "GPLv2-or-later"), and libretro-super `dist/info/<core>_libretro.info` (license, firmware, savestate_features, hw_render). Items marked UNVERIFIED are from background knowledge or secondary sources, not from a primary page I read. Performance numbers are estimates, not benchmarks. None of this is legal advice.

## 0. Bottom line

1. **Ship list (clean for a GPLv3 or AGPLv3 app):** Mesen (NES, GPL-3), Nestopia UE / FCEUmm (NES, GPL-2.0-or-later headers), QuickNES (LGPL-2.1+), bsnes (SNES, GPL-3), Mesen-S (GPL-3), mGBA (GB/GBC/GBA, MPL-2.0), SameBoy (MIT, but see the iOS-build caveat), VBA-M and gpSP (GBA), melonDS (GPL-3), PCSX-ReARMed (GPL-2.0-or-later headers), BlastEm (GPL-3), Stella (GPL-2, check headers), Handy (zlib), Virtual Jaguar (GPL-3), Beetle PCE/WSwan/NGP (GPL-2.0-or-later, Mednafen lineage, UNVERIFIED headers).
2. **Blocked for a free, App Store, open-source app by license:**
   - Snes9x: non-commercial license.
   - Genesis Plus GX: non-commercial license.
   - PicoDrive: same non-commercial text as Genesis Plus GX.
   - DuckStation upstream: CC-BY-NC-ND 4.0.
   - FBNeo: non-commercial, plus MAME license.
   - Gambatte: GPLv2-**only**, so it cannot go in a GPLv3 app. It is fine if the app stays GPLv2-or-later, which is not the owner's stated plan.
   - Details are in section 4.
3. **JIT is the central technical constraint.** App Store apps have no JIT. PPSSPP's own docs say so, and RetroArch's App Store build also lacks it. Sideload JIT on iOS 26+ is unreliable. Section 3 covers this.
   - Cores that run acceptably interpreter-only on A17 Pro: all 8/16-bit cores, GB/GBC/GBA, PS1 via PCSX-ReARMed or Beetle, and probably melonDS and PPSSPP's IR interpreter.
   - Cores that need a dynarec to be playable: N64 (maybe), Saturn, Dreamcast, GameCube/Wii (out of scope).
4. **Precedent for the license plan:** RetroArch (GPL-3.0) ships on the App Store. PPSSPP (GPL-2.0-or-later, owned by hrydgard) ships on the App Store. Delta is AGPL-3.0, but its repo says App Store distribution needs the author's written permission. The FSF/VLC conflict is real but was a third-party-submission problem. Section 5 covers this.
5. **Recommendation, pending the owner's decision:** choose GPL-3.0-or-later or AGPL-3.0 for the app, but be explicit that the owner is the sole copyright holder only of their own code. Third-party cores keep their licenses. Add a written App Store distribution exception for the owner's own code only (see section 5).

## 1. Per-system table

Column key: SPDX is what I read in the repo or the .info file. "Last push" is the GitHub `pushed_at` of the libretro repo on 2026-12-02. Savestate class is from the .info `savestate_features` (deterministic means it is safe for rollback/netplay). "AS" means App Store shippable.

### NES / Famicom
| Core | Repo | SPDX | Last push | AS verdict | BIOS | JIT / perf (A17 Pro) | Determinism / netplay |
|---|---|---|---|---|---|---|---|
| Mesen (libretro port of Sour's Mesen) | github.com/libretro/Mesen (upstream SourMesen/Mesen is **archived**, last push 2024-12-18) | GPL-3.0 | 2026-11-25 | Yes if app is GPLv3/AGPL. The libretro fork is maintained. | disksys.rom optional (FDS) | No JIT. .info warns it needs more CPU than other NES cores. Expect full speed with huge headroom on A17 Pro. | deterministic savestates; best accuracy |
| FCEUmm | libretro/libretro-fceumm | GPL-2.0 (source header: "version 2 ... or any later version") | 2026-11-22 | Yes (GPL-2.0+ is GPLv3-compatible) | optional disksys.rom, gamegenie.nes, nes.pal | Trivial perf. | deterministic |
| Nestopia UE | libretro/nestopia | GPL-2.0 (COPYING Version 2; I did not confirm the "or later" header, so UNVERIFIED) | 2026-11-30 | Likely yes. Verify header before relying on GPLv3 linking. | none required | Trivial perf. | deterministic |
| QuickNES | libretro/QuickNES_Core | LGPL-2.1+ (info) / GPL-2.0 on GitHub | 2026-07-06 | Yes | none | Fastest, least accurate | deterministic |

Verdict: Mesen (accuracy) + FCEUmm or Nestopia (speed/compat). Mesen is the best default.

### SNES
| Core | Repo | SPDX | Last push | AS verdict | BIOS | JIT / perf | Determinism |
|---|---|---|---|---|---|---|---|
| Snes9x | libretro/snes9x | **Non-commercial, custom** | 2026-11-17 | **NO, see section 4** | BS-X.bin, STBIOS.bin optional | n/a | deterministic |
| bsnes (v115-line libretro) | libretro/bsnes | GPL-3.0 | 2026-09-04 | Yes. LICENSE.txt in repo is bsnes's GPLv3. | Optional coprocessor firmware for special-chip games (dsp1-4, cx4, st010/011 etc.); SGB ROMs for SGB. Most HLE'd or optional. | Accuracy-focused: heavy but A17 Pro should hold 60 fps on all but a few chip games. | serialized savestates (not .info "deterministic"). It has its own run-ahead. Netplay OK. |
| bsnes-hd beta | libretro/bsnes-hd | GPL-3.0 | **2020-09-14** (stale) | License fine, project stale. Skip. | same | heavier | serialized |
| Mesen-S | libretro/Mesen-S | GPL-3.0 | 2026-08-23 | Yes. Also does SGB and GB. | firmware optional | heavy but OK | OK |
| snes9x2005/2010, chimerasnes | libretro/... | Snes9x lineage, non-commercial | n/a | NO | n/a | n/a | n/a |

Verdict: **bsnes or Mesen-S** as the SNES core, because Snes9x is out. Snes9x is the one core that people assume is fine but is not.

### Game Boy / Game Boy Color
| Core | Repo | SPDX | Last push | AS verdict | BIOS | JIT / perf | Determinism |
|---|---|---|---|---|---|---|---|
| mGBA | libretro/mgba (upstream mgba-emu/mgba) | MPL-2.0 | 2026-12-02 / 2026-11-30 | Yes. MPL-2.0 is file-level copyleft and works under GPLv3 and App Store. | optional gba/gb/gbc/sgb bios | Fast. mGBA's GB core is decent. | deterministic |
| SameBoy | libretro/SameBoy (upstream LIJI32/SameBoy) | MIT | 2026-07-22 | License yes. **Not in libretro's own apple ios-arm64 / tvOS recipe lists**, so expect to build it yourself (it is plain C, so low risk, UNVERIFIED). | optional boot ROMs (it has open replacements built in) | Highest GB accuracy; fine on A17. | serialized |
| Gambatte | libretro/gambatte-libretro | GPL-2.0 **only**: COPYING is v2 and the source header reads "version 2 as published by the FSF" with no "or later" | 2026-11-27 | **Not compatible with a GPLv3/AGPL app.** Fine only if the app is GPLv2. | optional gb_bios/gbc_bios | Very fast | deterministic |
| TGB Dual | libretro/tgbdual-libretro | GPL-2.0 (.info; repo has no LICENSE file for GitHub to detect) | 2026-08-23 | Unverified headers. Only worth it for its link-cable feature. Low priority. | none | fast | deterministic |

Verdict: mGBA for GBC and GBA, SameBoy as an accuracy option. Skip Gambatte unless the app is GPLv2-or-later. Delta uses it, but Delta's licensing is AGPL with a separate arrangement.

### GBA
| Core | Repo | SPDX | Last push | AS verdict | BIOS | JIT / perf | Determinism |
|---|---|---|---|---|---|---|---|
| mGBA | see above | MPL-2.0 | 2026-12-02 | Yes (primary) | gba_bios.bin optional; mGBA has an HLE BIOS | No JIT needed. Easily full speed. | deterministic |
| gpSP | libretro/gpsp | GPL-2.0+ (header "or any later version") | 2026-09-19 | Yes | optional BIOS (info marks it required=false) | Has an ARM dynarec; the interpreter is fine on A17. Compatibility is lower than mGBA. | deterministic |
| VBA-M | libretro/vbam-libretro | GPL-2.0 (.info) | 2026-08-23 | Probably yes, headers not checked (UNVERIFIED) | optional | Fast | deterministic |
| Beetle GBA | libretro/beetle-gba-libretro | GPL-2.0 | 2026-09-03 | Mednafen lineage, probably GPL-2.0+ (UNVERIFIED) | optional | fast | no savestate flag set in .info |

Verdict: mGBA only is enough. It covers GB, GBC, GBA with one MPL core.

### N64
| Core | Repo | SPDX | Last push | AS verdict | BIOS | JIT / perf | Determinism |
|---|---|---|---|---|---|---|---|
| Mupen64Plus-Next | libretro/mupen64plus-libretro-nx (branch `develop`) | GPL-2.0 (repo LICENSE v2; libretro.c header is "or later"; bundled GLideN64, angrylion-rdp, ParaLLEl-RDP and RSP plugins carry their own mixed GPL/MIT licenses, UNVERIFIED per-plugin) | 2026-11-24 | Likely yes with an audit of each bundled plugin. Is in libretro's iOS recipe, not in the tvOS one. | 64DD IPL optional | **Has an ARM64 new_dynarec; the pure/cached interpreter is the no-JIT fallback and is much slower.** Without JIT, expect 3D-heavy games to fall below full speed even on A17 Pro. UNVERIFIED, test early. GLideN64 uses OpenGL ES; Apple deprecated GL, so a Metal path via MoltenGL/ANGLE is likely needed. | serialized (not deterministic) |
| ParaLLEl-N64 | libretro/parallel-n64 | GPL-2.0 (no license file on GitHub) | 2026-12-02 | Maybe; same plugin audit. In both iOS and tvOS recipes. | optional | Interpreter and legacy plugins for weak devices | serialized |
| ParaLLEl-RDP (Vulkan) | inside Mupen64Plus-Next / ParaLLEl-N64 | per-plugin | n/a | Requires Vulkan. On Apple that means MoltenVK (a Khronos Apache-2.0 layer). I did not verify that libretro's iOS builds enable it. Treat as unproven on iOS. | n/a | Strong GPU needed; A17 Pro Metal path might handle it but unverified. | n/a |
| simple64 | github.com/simple64/simple64 (not in libretro org; I did not fetch it) | GPL-3.0 (UNVERIFIED) | n/a | not a libretro core | n/a | n/a | n/a |

Verdict: **N64 is the hardest system on iOS without JIT. Treat it as "experimental / best effort".** Mupen64Plus-Next is the only realistic candidate.

### Nintendo DS
| Core | Repo | SPDX | Last push | AS verdict | BIOS | JIT / perf | Determinism |
|---|---|---|---|---|---|---|---|
| melonDS (libretro) | libretro/melonDS | GPL-3.0 (source header: "version 3 ... or any later version") | 2026-11-15 | Yes, GPLv3-compatible. In libretro's iOS and tvOS recipes. Delta's DS support uses melonDS (0.9.5 per the search result I read; also a "Delta Legacy" app on 0.9.1), proving it ships on iOS. | optional: firmware.bin, bios7.bin, bios9.bin. melonDS has FreeBIOS fallbacks. DSi needs real files. | melonDS has an ARM JIT; the interpreter runs most DS games at or near full speed on recent Apple Silicon (UNVERIFIED, test). | serialized |
| melonDS DS | JesseTG/melonds-ds | GPL-3.0 | 2026-10-28 | Yes (more feature-complete, Wi-Fi, OpenGL upscaling) but it is a third-party fork; not in libretro's iOS recipe. | same | same | serialized |
| DeSmuME | libretro/desmume | GPL-2.0+ (header "version 2 ... or (at your option) any later version") | 2026-09-20 | Yes | optional | Has an ARM JIT; interpreter is slower than melonDS on Apple Silicon (UNVERIFIED). Core is in both recipes. | serialized |

Verdict: melonDS, with DeSmuME as fallback.

### PlayStation 1
| Core | Repo | SPDX | Last push | AS verdict | BIOS | JIT / perf | Determinism |
|---|---|---|---|---|---|---|---|
| PCSX-ReARMed | libretro/pcsx_rearmed | GPL-2.0+ (headers "or any later version") | 2026-12-01 | Yes. libretro builds a `pcsx_rearmed_interpreter` variant for iOS/tvOS. | Optional: scph5500/5501/5502, psxonpsp660. It has an HLE BIOS, which is compatible with most games but not all. | **Best no-JIT PS1 option.** Interpreter mode plus GTE/GPU work is fine on A17 Pro at native resolution. No upscaling. | deterministic |
| Beetle PSX (software) | libretro/beetle-psx-libretro | GPL-2.0 (COPYING v2; Mednafen is GPL-2.0+, UNVERIFIED for this repo) | 2026-11-27 | Yes. In libretro's recipes as mednafen_psx. | **Required**: real BIOS (.info lists it as strictly needed) | Software renderer, no dynarec, accurate. Should run full speed on A17 Pro. | deterministic |
| Beetle PSX HW | same repo | same | same | Not in libretro's iOS recipe (OpenGL/Vulkan HW renderer). Possible later. | required | GPU-heavy | deterministic |
| DuckStation (upstream) | stenzek/duckstation | **CC-BY-NC-ND 4.0** (I read the LICENSE file; the .info says "Non-commercial") | 2026-12-02 | **NO.** NoDerivatives plus NonCommercial. | optional/required BIOS | n/a | n/a |
| SwanStation | libretro/swanstation | GPL-3.0 (fork of DuckStation from before the relicense) | 2026-10-24 | License OK, but it is a frozen fork. It needs the AArch64 dynarec; not in libretro's iOS or tvOS recipes. No interpreter-only story I could verify. Skip. | optional | needs JIT | "basic" savestates |
| rustation | libretro/rustation-libretro | none declared | **2016-01-25** | Dead. Unusable. | | | |

Verdict: PCSX-ReARMed as primary, Beetle PSX as accuracy option. DuckStation upstream and SwanStation are out.

### Sega 8/16-bit, Sega CD, 32X
| Core | Repo | SPDX | Last push | AS verdict | BIOS | JIT / perf | Determinism |
|---|---|---|---|---|---|---|---|
| Genesis Plus GX | libretro/Genesis-Plus-GX | **Non-commercial, custom** (LICENSE.txt text quoted in section 4) | 2026-11-25 | **NO** | optional (HLE for most) | n/a | deterministic |
| PicoDrive | libretro/picodrive | **Same non-commercial text** in COPYING (GitHub reports "MAME") | 2026-09-26 | **NO** | Sega CD BIOS required for CD | n/a | deterministic |
| BlastEm | libretro/blastem | GPL-3.0 | 2026-11-25 | Yes, and it covers MD, Sega CD, 32X, SMS, GG, SG-1000 (per the .info description). In no libretro iOS recipe, so it needs a custom build. | CD games need BIOS; 32X needs BIOS; cartridge games need none | Cycle-accurate but fast. Uses a recompiling CPU core on desktop; the .info does not say whether the libretro build has an interpreter path (UNVERIFIED, check). | serialized |
| smsplus, gearsystem, clownmdemu | listed in libretro iOS recipe (clownmdemu appears in the list) | smsplus-gx is GPL/MAME lineage (UNVERIFIED), gearsystem GPL-3 (UNVERIFIED), clownmdemu AGPL-3 or similar (UNVERIFIED) | | Candidates for Master System/Game Gear and Mega Drive if BlastEm is unsuitable. Check licenses before use. | | | |

Verdict: **Sega is the hardest license gap.** BlastEm is the leading clean candidate. Evaluate clownmdemu and gearsystem too. 32X without PicoDrive is only via BlastEm.

### PSP
| Core | Repo | SPDX | Last push | AS verdict | BIOS | JIT / perf | Determinism |
|---|---|---|---|---|---|---|---|
| PPSSPP | hrydgard/ppsspp (libretro core builds from the same tree) | GPL-2.0-or-later (Core.cpp header: "version 2.0 or later versions"; README: "GPL 2.0 (and later)") | 2026-12-02 | Yes license-wise. **The official PPSSPP iOS app is on the App Store without JIT.** The libretro `ppsspp` core is in libretro's iOS and tvOS recipes. | None (HLE). Needs assets (ppge_atlas.zim, flash0 fonts), which the core bundles in system/PPSSPP. | App Store PPSSPP runs an IR-based caching interpreter with no JIT. The official docs say PSP "does not require a JIT compiler to be emulated at full speed on modern iOS devices", framing the loss mostly as a battery cost. Expect most PSP games full speed on A17 Pro; the heaviest titles will be borderline. Graphics via Vulkan/MoltenVK or OpenGL ES. Vulkan was removed at the first App Store release and was promised back (UNVERIFIED current status). | serialized; not a netplay target |

### Atari
| Core | Repo | SPDX | Last push | AS verdict | BIOS | Notes |
|---|---|---|---|---|---|---|
| Stella (2600) | libretro/stella2023 (also `stella`, `stella2014` in recipes) | GPL-2.0 (License.txt GPL v2; headers UNVERIFIED) | 2026-08-29 | Probably yes if headers say "or later"; verify | **None** | deterministic |
| ProSystem (7800) | libretro/prosystem-libretro | GPL-2.0 (GitHub-detected) | 2026-08-22 | Probably yes; verify headers | **Needs 7800 BIOS (U)**; the .info marks it optional but the ProSystem line has no HLE | savestate serialized |
| Handy (Lynx) | libretro/libretro-handy | **zlib** (.info; lynx/license.txt present) | 2026-04-20 | Yes, zlib is permissive | `lynxboot.img` optional in this core | Preferred over Beetle Lynx |
| Beetle Lynx | libretro/beetle-lynx-libretro | zlib / GPL-2.0 (.info "Zlib\|GPLv2") | 2026-04-20 | Yes | optional | older fork, skip |
| a5200 | libretro/a5200 | GPL-2.0 | 2026-08-01 | Probably yes | **5200.rom required** | |
| Atari800 (8-bit + 5200) | libretro/libretro-atari800 | GPL-2.0 (.info) | 2026-11-28 | Probably yes | OS ROMs optional, it has built-in replacement OS | |
| Virtual Jaguar | libretro/virtualjaguar-libretro | GPL-3.0 | 2026-11-30 | Yes | **None required** (embedded boot ROM/HLE BIOS per .info) | Actively maintained |
| Hatari (ST/STE/TT/Falcon) | libretro/hatari | GPL-2.0 (.info) | 2026-11-29 | Probably yes | **tos.img** (EmuTOS replacement exists in Hatari, UNVERIFIED for libretro) | |

### Stretch / one-liners
| System | Core | SPDX | Verdict |
|---|---|---|---|
| PC Engine / TurboGrafx | Beetle PCE / PCE Fast (libretro/beetle-pce*) | GPL-2.0 | Yes. CD needs syscard BIOS. Cheap and fast. Pushed 2026-11-22 / 2026-11-27. |
| WonderSwan | Beetle Cygne / WSwan (beetle-wswan-libretro) | GPL-2.0 | Yes. No BIOS. Pushed 2026-07-31. |
| Neo Geo Pocket | Beetle NGP (beetle-ngp-libretro) | GPL-2.0 | Yes. No BIOS. Pushed 2026-06-14. |
| Neo Geo (MVS/AES) | FBNeo | **Non-commercial + MAME license** | **No.** "You may not sell... or seek to gain monetary profit", "may not ask for donations", and bound by the MAME license. Free app with no donations is arguably compatible, but it also forbids anything with an IAP or tip jar, and it is incompatible with the GPL as a combination (restriction on use). Treat as unusable. |
| Saturn | Beetle Saturn (GPL-2.0, pushed 2026-11-17) | GPL-2.0 | License OK but "high CPU requirements" and no dynarec; software only. Needs real BIOS. Stretch, likely not at full speed on A17 Pro. |
| Saturn | Kronos / Yabause | GPL-2.0 | In libretro's iOS recipe; needs a dynarec for speed (UNVERIFIED). Stretch. |
| Dreamcast | Flycast | GPL-2.0 | Needs JIT. The libretro forum thread (2025-12-02) says Flycast is the JIT core, and that no iOS core has the StikDebug-specific JIT support. Not feasible on App Store. Needs real BIOS (dc_boot.bin). Not in iOS recipe. Stretch/never. |
| GameCube/Wii/3DS/PS2 | out of scope | | |

## 2. Maintenance summary (as of 2026-12-02)

Active within 3 months (all good): mGBA, Mesen (libretro), FCEUmm, Nestopia, bsnes, Mesen-S, melonDS, DeSmuME, PCSX-ReARMed, Beetle PSX, BlastEm, PPSSPP, Virtual Jaguar, Hatari, Atari800, Stella, Beetle PCE.
Slow or stale: bsnes-hd (2020), Beetle Lynx / Handy (2026-04), Beetle NGP (2026-06), QuickNES (2026-07). rustation (2016) and SourMesen/Mesen upstream (archived) are dead.

## 3. JIT and iOS reality

What I read:
- PPSSPP's own iOS doc: "Emulators on iOS can't JIT"; no JIT in the App Store build; sideloading is needed for JIT. Their position: PSP does not need JIT to run at full speed on modern iOS devices, mainly a battery impact. Release news confirmed App Store launch in 2024 without JIT (and Vulkan/MoltenVK, RetroAchievements temporarily disabled at launch).
- libretro forum thread (posted 2025-12-02): on iOS 26, older sideloaded RetroArch claimed JIT but did not work; newer sideloaded builds correctly report JIT unavailable even under a debugger; StikDebug would need a per-JIT modification **and** a per-JIT script, and no iOS libretro core had either as of the post. Flycast was the example.
- PiunikaWeb (2026-03-26): iOS 26.4 may have broken the offline workaround for StikDebug JIT, reports mixed, some users advised staying on 26.3.x.
- Apple Platform Security guide (via search): on A15-or-later and M2-or-later, SPTM plus TXM replace PPL. A third-party StikJIT wiki says TXM devices need a different, script-based JIT enablement and that iOS 27+ treats TXM as the default for almost all devices (UNVERIFIED, unofficial).
- StikDebug was reported pulled from the App Store in Dec 2025 (Ubergizmo headline; I only saw the search snippet).

My conclusions:
1. **Design for no JIT.** Do not make any ship-list core depend on a recompiler. Hold JIT-dependent systems (Dreamcast, Saturn, GameCube, PS2) as sideload-only or never.
2. A17 Pro is an A15+-class chip, so it falls on the TXM/harder-JIT side on iOS 26 and later. "Newer chips" follow the same trend, so JIT will not become more available.
3. `com.apple.developer.cs.allow-jit` is not obtainable for ordinary App Store apps (I did not find a primary Apple source in this run; this is background knowledge, UNVERIFIED). Do not plan on it.
4. Interpreter-only expectation on A17 Pro: 8/16-bit, GB/GBC/GBA, PS1 (PCSX-ReARMed interpreter or Beetle software) are comfortable at full speed with spare headroom, so rewind and run-ahead are practical. DS and PSP (IR interpreter) are probably full speed for most games. N64 is the risk. Newer chips raise the ceiling modestly for N64, DS, and PSP, but do not change what is feasible.
5. App Store landscape (from search results; all consistent): Delta (AGPL-3.0, repo pushed 2026-10-24), Provenance (App Store, repo active 2026-12-02, license shown as NOASSERTION), RetroArch (GPL-3.0, on App Store, no JIT), PPSSPP (App Store), Manic EMU (App Store, PS1/Dreamcast/Genesis claims per one guide, not verified). Emulators have been allowed since the April 2024 guideline change.

## 4. Flagged unusable (with license evidence)

| Core | Why | Evidence I read |
|---|---|---|
| **Snes9x** (and snes9x2002/2005/2010, chimerasnes) | Non-commercial license: "Permission to use, copy, modify and/or distribute Snes9x in both binary and source form, for non-commercial purposes, is hereby granted without fee ... Snes9x is freeware for PERSONAL USE only. Commercial users should seek permission ... Commercial use includes ... charging money". The libretro port adds "Under no circumstances will commercial rights be given". | github.com/libretro/snes9x LICENSE; .info `license = "Non-commercial"` |
| **Genesis Plus GX** (and Wide) | "Redistributions may not be sold, nor may they be used in a commercial product or activity." Not an OSI/FSF free license and not GPL-compatible. | github.com/libretro/Genesis-Plus-GX LICENSE.txt |
| **PicoDrive** | Same text as Genesis Plus GX in COPYING. GitHub labels it "MAME" (NOASSERTION). The .info says `license = "MAME"`. | github.com/libretro/picodrive COPYING |
| **DuckStation (upstream)** | Attribution-NonCommercial-NoDerivatives 4.0 International (license file read). | github.com/stenzek/duckstation LICENSE |
| **FBNeo** | Non-commercial, forbids selling and asking for donations, also subject to the MAME license. | FBNeo src/license.txt |
| **Gambatte** | GPL-2.0 **only** (header: "version 2 as published by the Free Software Foundation", no "or later"). GPLv2-only code cannot be combined into a GPLv3/AGPL app. Fine in a GPLv2-licensed or GPL-2.0-or-later app. | libretro/gambatte-libretro COPYING + libgambatte/src/cpu.cpp header |
| **SwanStation** | GPL-3 fork of a pre-relicense DuckStation; license fine, but needs AArch64 dynarec and is not built for iOS/tvOS in libretro's recipes. Effectively unusable on App Store. | libretro-super recipes |
| **rustation-libretro** | Last push 2016-01-25, no license declared. | GitHub API |
| **bsnes-hd beta** | License OK (GPL-3.0) but last push 2020-09-14. | GitHub API |
| **SourMesen/Mesen upstream** | Archived 2024-12-18; use the libretro fork. | GitHub API |
| **Flycast** | GPL-2.0, but dynarec-dependent and no working iOS libretro JIT. | libretro forum thread |

Everything else in the ship list should still have per-file headers re-checked before the first release (a license audit tool such as `scancode` or `reuse lint` on the vendored trees is the right control).

## 5. License compatibility with a GPL/AGPL app on the App Store

Facts I could source:
- GPLv2-only and GPLv3 are not compatible; GPLv2-or-later is compatible (it can be taken as GPLv3). This is standard FSF position and matches headers I read: PCSX-ReARMed, FCEUmm, gpSP, DeSmuME, PPSSPP ("version 2.0 or later") are "or later"; Gambatte is "version 2" only.
- MPL-2.0 (mGBA), zlib (Handy), MIT (SameBoy), LGPL-2.1+ (QuickNES) are all permissive or weak-copyleft and combine with GPLv3/AGPL without trouble.
- VLC precedent (2010-11): VideoLAN contributors complained to Apple about GPL (v2) VLC in the App Store; Apple removed it; the FSF said App Store terms add restrictions the GPL forbids. The dispute arose because a **third party** submitted VLC rather than the copyright holders. Sources: Computerworld "GPLv2 blocks VLC from Apple's App Store", VLC-devel archive, michelf.ca blog (author's opinion, notes only that each contributor holds copyright and has standing). I found no authoritative source that settles the "sole copyright holder" question.
- Existing precedent: RetroArch is GPL-3.0 on the App Store; PPSSPP (GPL-2.0+) is on the App Store, published by its main author; Delta is AGPL-3.0, with a README note that App Store distribution needs the author's written permission.

Reasoning (not legal advice, UNVERIFIED legally):
- As sole copyright holder of **your own app code**, you may license your code to Apple under App Store terms regardless of what license you also offer publicly. Copyright holders are not bound by their own license.
- You are **not** the copyright holder of cores. The App Store terms impose restrictions (device limit, DRM, Apple EULA). Distributing a third-party GPLv3 core through them could be argued to add "further restrictions" the third party can object to. Practical exposure is that a core author sends Apple a takedown, as in VLC. RetroArch and Delta show this is tolerated in practice, but there is no guarantee.
- To lower risk: (a) keep each core in a separate dylib/framework with a clear source offer; (b) prefer permissive, MPL, LGPL, and "GPL-2.0+" cores; (c) choose AGPL/GPLv3 only for your own code, with an explicit additional permission for App Store distribution of **your own code** (Apple-compatible exception); (d) get your lawyer to review before launch.
- Prefer GPL-3.0-or-later over AGPL for a pure client app (AGPL only adds value if a network service is involved; Delta's AGPL choice came from its cores).
- App Store review has accepted GPL emulators when a source link and license text are present in the app and listing.

## 6. Proposed v1 core set

| System | Core | Notes |
|---|---|---|
| NES | Mesen (primary), FCEUmm (fallback) | |
| SNES | bsnes (primary), Mesen-S | Snes9x excluded |
| GB/GBC/GBA | mGBA (primary), SameBoy (optional, custom build) | Gambatte excluded for GPLv3 |
| N64 | Mupen64Plus-Next | experimental without JIT |
| NDS | melonDS | DeSmuME fallback |
| PS1 | PCSX-ReARMed (primary), Beetle PSX | BIOS user-supplied or HLE |
| Sega | BlastEm (to validate), evaluate clownmdemu / gearsystem | big gap |
| PSP | PPSSPP | IR interpreter |
| Atari | Stella, ProSystem, Handy, Virtual Jaguar, Atari800, Hatari | 7800 and 5200 need BIOS |
| Others | Beetle PCE, WSwan, NGP | cheap wins |
| Later | Beetle Saturn (CPU heavy), Flycast (JIT needed, not feasible) | |

## 7. Sources actually read

- GitHub repo metadata (license SPDX, pushed_at, archived) via `gh api repos/...` for every repo listed above, 2026-12-02.
- Raw license files: github.com/libretro/snes9x LICENSE; libretro/Genesis-Plus-GX LICENSE.txt; libretro/picodrive COPYING; libretro/FBNeo LICENSE.md and finalburnneo/FBNeo src/license.txt; stenzek/duckstation LICENSE; hrydgard/ppsspp LICENSE.TXT and README.md; libretro/melonDS LICENSE; libretro/gambatte-libretro COPYING; libretro/mupen64plus-libretro-nx LICENSE; libretro/pcsx_rearmed COPYING; libretro/beetle-psx-libretro COPYING; libretro/stella2023 License.txt; libretro/Mesen LICENSE; libretro/bsnes LICENSE.txt.
- Source headers: pcsx_rearmed libpcsxcore/psxcommon.h and r3000a.c; mupen64plus-libretro-nx libretro/libretro.c; libretro-fceumm src/fceu.c; gpsp main.c; desmume NDSSystem.cpp; melonDS src/NDS.cpp; hrydgard/ppsspp Core/Core.cpp; libretro/mgba src/gba/gba.c; gambatte libgambatte/src/cpu.cpp.
- libretro-super `dist/info/*_libretro.info` for ~45 cores: github.com/libretro/libretro-super/tree/master/dist/info
- libretro-super `recipes/apple/cores-ios-arm64-generic` and `cores-tvos-arm64-generic` (which cores libretro builds for iOS/tvOS).
- https://forums.libretro.com/t/what-is-the-current-situation-with-ra-on-ios-26-and-jit-support/49244
- https://www.ppsspp.org/docs/reference/ios-support
- https://piunikaweb.com/2026/03/26/ios-26-4-may-break-jit-for-sideloaded-apps/
- https://michelf.ca/blog/2011/gpl-ios-app-store
- Search-result snippets only (not opened in full): ppsspp.org/news/live-on-app-store, Ubergizmo StikDebug removal, Apple Platform Security guide on SPTM/TXM, deepwiki StikJIT TXM strategy, Computerworld "GPLv2 blocks VLC from Apple's App Store", Wikipedia/GitHub for Delta, App Store listings for Delta, Provenance, Manic EMU, MacRumors App Store emulator list.

## 8. Open items to check before committing

1. Per-file license audit of Mupen64Plus-Next's bundled plugins, Nestopia headers, Stella and ProSystem headers, the Beetle/Mednafen cores, and VBA-M.
2. Build a no-JIT iOS prototype and measure N64 (Mupen64Plus-Next interpreter), melonDS interpreter, and PPSSPP IR on a real A17 Pro device. My perf calls for those three are estimates.
3. Confirm BlastEm builds for iOS and has an interpreter path. If not, evaluate clownmdemu, gearsystem, smsplus under license review.
4. Ask a lawyer about the App Store distribution exception wording and about third-party GPL cores on the App Store.
5. Confirm SameBoy and BlastEm iOS builds.
