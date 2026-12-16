# More systems: 3DS, GameCube, Wii, Wii U, PS2, Vita, Xbox 360, PS3, PS4

Researched 2026-12-15. Research only, no code. **None of this is legal advice.** Sources are listed per row; anything not read at source is tagged UNVERIFIED. Nobody has benchmarked any of these on our target devices, so every speed statement below is an inference from upstream docs, not a measurement.

## The rules every system is judged by

1. **No BIOS, firmware or key file may ever be required from the user.** A system whose only usable core needs one is NOT supported. "User supplies their own decrypted game dump" is allowed only if no key file is needed for it.
2. **Play together must work**: Parlor's netplay lobby (rollback or lockstep, see docs/NETPLAY.md) or the Remote Seat browser streaming fallback (docs/REMOTE-SEAT.md), where the host runs the core and streams video to the guest.
3. **Same cores on every platform** (iOS/iPadOS/tvOS/macOS, Android, Windows, Linux), per docs/CORES-LICENSING.md and the Parlor core-parity rule. iOS apps cannot JIT (docs/CORES-LICENSING.md section 3), which already excluded Dolphin, Flycast and PCSX2-class cores.
4. **Licence must be GPLv3-compatible** (docs/CORES-LICENSING.md section 1): GPL-2.0-or-later, GPL-3, LGPL, MPL-2.0, MIT, BSD are fine; GPL-2.0-only is not.
5. **Nothing about the owner's games goes to a server.**

Existing state for context: docs/NETPLAY.md marks pcsx_rearmed, mupen64plus_next, melonDS and PPSSPP as **blocked** for rollback (they fail the sync-test at or near frame 0). So no core in this document will get rollback soon; "play together" for all of them realistically means **Remote Seat streaming**, which works for any core the host can run, at the cost of the host needing enough CPU/GPU for the core plus a video encode. A host that cannot run the core cannot host that game.

## Verdict table

| System | Best core | Verdict | One-line reason | Effort |
|---|---|---|---|---|
| Nintendo 3DS | Azahar (libretro port) | **YES** | GPL, no user key file, ships a JIT-less interpreter for iOS/tvOS | 6-8 wk |
| GameCube | Dolphin | **LATER** | No BIOS needed, but JIT-only for playable speed; fails rule 3 on iOS/tvOS | 4-5 wk after an owner exception |
| Wii | Dolphin | **LATER** | Same core and JIT problem, plus motion/pointer input design | +3-4 wk on top of GameCube |
| PlayStation 2 | Play! (not PCSX2) | **LATER** | Play! needs no BIOS but needs JIT and has weaker compatibility; PCSX2 needs a real BIOS | 5-6 wk after an owner exception |
| Wii U | Cemu | **NO** | Desktop-class CPU/GPU demand, JIT, Vulkan, no mobile or iOS path, keys for common dump formats | n/a |
| PS Vita | Vita3K | **NO** | Requires Sony firmware PUP files from the user (rule 1); no iOS | n/a |
| Xbox 360 | Xenia Edge / Canary | **NO** (revisit) | No BIOS needed, but experimental, x64 JIT, Vulkan/D3D12, not credible on phones | n/a |
| PS3 | RPCS3 | **NO** | Requires PS3UPDAT.PUP firmware (rule 1); LLVM recompilers; no savestates | n/a |
| PS4 | shadPS4 | **NO** | Requires sys_modules dumped from a console (rule 1); x86-64/desktop only | n/a |

Ranked recommendation (what to build, in order): **1. 3DS.** Then, only if the owner approves a documented exception to rule 3 (see "Owner decision" below): **2. GameCube, 3. Wii, 4. PS2 via Play!**. Everything else stays out.

Owner decision needed: Dolphin and Play! are the same shape as Flycast and PCSX2 today: no store-legal fast path on iOS/tvOS. The honest options are (a) keep them out entirely (rule 3 intact), or (b) ship them on Android, Windows, Linux and macOS only, mark them "needs a computer or Android phone", and let iPhone/iPad/Apple TV players join through the Remote Seat browser guest. That breaks "same cores everywhere" on purpose, so it is the owner's call, not ours.

## Per-system detail

### Nintendo 3DS: YES

- **Core:** Azahar, the maintained Citra successor (Lime3DS is a sibling fork; Citra itself is discontinued). A libretro core exists and its docs page lists the licence as GPLv2+; the repository LICENSE is GPL-3.0 (the repo and libretro page disagree on the exact string, the GitHub LICENSE text is GPLv3, the libretro docs say GPLv2+). Both are compatible with our GPLv3-or-later app, but **confirm per-file headers before release** (UNVERIFIED which files are 2-only).
- **BIOS/firmware/keys:** The libretro docs require **decrypted ROMs** (.3ds, .cci, .cxi, .3dsx, .app and compressed variants) and say Mii data and some system files dumped from a 3DS are optional extras ("some games need Mii data"). Azahar ships the AES key material it needs itself (reported by Android Authority; the key-slot list is on the Citra wiki), so the user supplies **no key file and no firmware**. Two cautions: (1) the user must still obtain decrypted dumps, which is the "decrypted dumps allowed" case in the rule; (2) embedding keys is a legal risk surface for an App Store build, because Nintendo's prior actions against Yuzu and Citra were about circumvention. Counsel should review. System archives that are not dumped fall back to HLE; which games break without the optional files is UNVERIFIED.
- **No JIT:** Azahar 2127.0 release notes say a new interpreter ("FastInterp", replacing DynCom) "allows greatly improved performance on iOS and tvOS"; the release text claims iPhone XS-class devices exceed 200% on some titles. That is the project's own claim for unspecified games; treat as a best case, UNVERIFIED on our target for heavy titles (Super Mario 3D Land vs Pokemon Sun/Moon). GPU side is OpenGL ES/Vulkan (MoltenVK), same shape as our existing PPSSPP and N64 GL bridge.
- **Platforms:** Standalone builds: Windows, macOS, Linux, Android. iOS and tvOS are served by the libretro core per azahar-emu.org. Libretro host-platform list for desktop/Android is not on the docs page, UNVERIFIED but standard for Azahar's libretro build.
- **Netplay:** Libretro docs list save states yes, rewind no; netplay is not mentioned. Azahar has its own room-based multiplayer protocol and emulates local wireless between Azahar clients, which is not our lobby. Determinism of the savestate is UNVERIFIED and given NETPLAY.md's results for melonDS and PPSSPP, assume **no rollback**. **Play together = Remote Seat streaming**, with the 3DS two-screen layout streamed as one picture and the guest's touch mapped to the bottom screen.
- **What it unlocks for the owner's list:** the dual-screen/touch work overlaps the planned "use the iPhone as a touch surface for DS/3DS on tvOS" and the existing melonDS DS layout code.
- **Effort (weeks):** core recipe and framework for iOS/tvOS/macOS/Android/Win/Linux 2; dual-screen layout and touch/gyro mapping 2; licence audit and notices 1; Remote Seat check and QA on a device 2; slack 1. **6-8 weeks.**
- **Risks:** heavy New 3DS titles on iPhone interpreter; shader-cache stalls; Wi-Fi/StreetPass features absent; legal review of the embedded keys.

### GameCube and Wii: LATER (one core, Dolphin)

- **Core:** Dolphin, GPL-2.0-or-later per the project README. The libretro core page says "GPLv2" (UNVERIFIED whether the libretro wrapper adds only-2 terms; upstream is "or later", which is compatible).
- **BIOS/firmware/keys:** GameCube `IPL.bin` is **optional**: the libretro docs say it is not necessary for most games (HLE fallback), some titles are unplayable without it. Wii needs no NAND or keys to run most discs in Dolphin (HLE IOS), but I could not confirm this from a primary source in this pass, UNVERIFIED; Dolphin's own docs are the place to check. Dumps are plain ISO/RVZ discs, no key file.
- **JIT:** Dolphin's default CPU core is JIT64/JITARM64; interpreter and cached interpreter exist. The DolphiniOS developer's public write-up (oatmealdome.me) shows the interpreter on iPhone 15 Pro Max and calls it basically unplayable; third-party iOS forks claim JIT-less tweaks, self-described, no independent benchmarks. Verdict: **fails rule 3 on iOS/tvOS** for the store build. On macOS arm64, Android arm64, Windows, Linux it is viable (Dolphin lists Android 7+ 64-bit with OpenGL ES 3.0, desktop Windows/Linux/macOS).
- **Netplay:** the libretro core lists netplay unsupported; savestates and rewind yes. Dolphin's own netplay is lockstep with a separate protocol, and Dolphin savestates are known to be non-deterministic (bugs.dolphin-emu.org #10448 discussion, older experimental reports). Slippi proves rollback is possible for one title on Dolphin with heavy per-game work; not a general solution. **Play together = Remote Seat.** Hosting a GameCube/Wii game realistically needs a Mac, PC or a strong Android phone.
- **Wii extra:** Wiimote pointer, motion and Nunchuk need a mapped touch/gyro scheme for phones and tvOS remote; many Wii games are unplayable without it. Do GameCube first.
- **Effort:** GameCube core build and GL/Vulkan bridge 3, controller and QA 1-2; Wii adds 3-4 for motion/pointer mapping. Only after the owner exception.

### PlayStation 2: LATER (Play!, not PCSX2)

- **PCSX2/LRPS2 is out:** the libretro LRPS2 page says a real dumped PS2 BIOS is **required**, the core is x86_64 only (does not work natively on ARM hardware; Apple ARM Macs only through Rosetta). Fails rule 1 and rule 3.
- **Play! (jpd002/Play-):** HLE BIOS built in; "an external BIOS file is neither required nor supported" (repo README). Licence: the libretro page says MIT; other listings say BSD; the repo's License.txt was not read here, UNVERIFIED, but both are permissive and compatible. Platforms: Windows, macOS, UNIX, Android, iOS, web. **The README states that without JIT it crashes on game launch on iOS** and does not mention an interpreter, so it fails rule 3 for the store build. Compatibility is lower than PCSX2 (official list, not read in this pass). The libretro core lists netplay and rewind unsupported, savestates yes; needs OpenGL 3.0 or GLES 3.2.
- **Netplay:** none in core; **Remote Seat only**.
- **Effort:** 5-6 weeks after the owner exception, plus honest "works for these titles" compatibility list.

### Wii U: NO

Cemu (MPL-2.0) is the only real option. The libretro port (WizzardSK) lists Windows x64, Linux, macOS x86_64/arm64, Android arm64/x86_64 (Vulkan only on Android), requires a 64-bit CPU and Vulkan or OpenGL 4.5, offers CPU modes including interpreter, but the docs say save states "are not supported, and cannot be" and netplay is unsupported. Encrypted `.wud/.wux` discs need a `keys.txt`; decrypted `.wua`/installed titles do not, but getting them needs the owner's own console dump. Online files (otp.bin, seeprom.bin) only for online. It is heavy (PowerPC to ARM64 recompiler plus a Vulkan GPU renderer) and nothing suggests an interpreter fast enough for an iPhone. No savestate means no Parlor rewind, quick save or state sync, which our save UX relies on. Not credible on phones; skip.

### PS Vita: NO

Vita3K (GPLv2): the libretro docs say the PS Vita **system software (PSP2UPDAT.PUP and PSP2UPDAT_PREINST.PUP) is required** and not included. Fails rule 1 outright. Also no iOS port found, no libretro savestates, no netplay. Do not ship.

### PS3: NO

RPCS3 (GPLv2): the libretro core requires `PS3UPDAT.PUP` from Sony, installed on first load. Fails rule 1. Also LLVM/ASMJIT recompilers, "very demanding on the CPU", no savestates, no netplay, mobile builds listed as Android arm64 and Apple Silicon but nowhere near phone-class in practice (UNVERIFIED on real devices).

### PS4: NO

shadPS4 (GPL-2.0): needs about 40 `sys_modules` .sprx files "dumped from your legally owned PlayStation 4 console" (README). Fails rule 1. Desktop only (Windows, Linux, macOS 26+, no Intel Mac); no mobile path. Compatibility is partial and it is in active development; Wikipedia's November 2026 figures list roughly 167 playable and 300 in-game titles (UNVERIFIED secondary source).

### Xbox 360: NO (revisit)

Xenia Edge (libretro port is BSD, upstream Xenia/Canary BSD-3-Clause: LICENSE read for Canary) needs **no BIOS or firmware** per the libretro docs, the one genuinely rule-clean option among the heavy systems. But: the page calls it experimental, it needs Vulkan 1.1 or D3D12, the x64 CPU backend needs low addresses (no Intel Mac build), no savestates, no netplay. macOS support is "the newest port, less tested" per the Edge README, and an iOS build is impossible without JIT. Not credible on phones. Revisit as a desktop-only title if the owner ever wants an exception beyond GameCube/Wii/PS2.

## What every row means for play together

| System | Rollback | Remote Seat host | Remote Seat guest (browser, incl. Android and watch-class screens) |
|---|---|---|---|
| 3DS | not expected | any Parlor device that runs the core | yes |
| GameCube / Wii | no | Mac, PC, Android only (JIT) | yes (iPhone, iPad and Apple TV could join as guests) |
| PS2 (Play!) | no | Mac, PC, Android only | yes |

A watch cannot sensibly host or display these; a Wear OS/watchOS controller is a controller-only role (touch/buttons streamed to a host), not a core runner. That is orthogonal to this research and listed here so it is not mistaken for a core.

## Sources

- docs/CORES-LICENSING.md, docs/NETPLAY.md, docs/REMOTE-SEAT.md (this repo)
- Azahar libretro docs: https://docs.libretro.com/library/azahar/ ; site: https://azahar-emu.org/ ; repo: https://github.com/azahar-emu/azahar ; 2127.0 release notes: https://newreleases.io/project/github/azahar-emu/azahar/release/2127.0 ; key slots: https://citra.azahar-emu.org/wiki/aes-keys/
- Dolphin repo: https://github.com/dolphin-emu/dolphin ; libretro: https://docs.libretro.com/library/dolphin/ ; iOS write-up: https://oatmealdome.me/blog/why-dolphin-isnt-coming-to-the-app-store/ ; savestate determinism: https://bugs.dolphin-emu.org/issues/10448
- Play!: https://github.com/jpd002/Play- ; https://docs.libretro.com/library/play/ ; LRPS2: https://docs.libretro.com/library/lrps2/
- Cemu libretro: https://docs.libretro.com/library/cemu/
- Vita3K libretro: https://docs.libretro.com/library/vita3k/
- RPCS3 libretro: https://docs.libretro.com/library/rpcs3/
- shadPS4: https://github.com/shadps4-emu/shadPS4
- Xenia Edge libretro: https://docs.libretro.com/library/xenia_edge/ ; Edge README: https://raw.githubusercontent.com/has207/xenia-edge/HEAD/README.md ; Canary licence: https://raw.githubusercontent.com/xenia-canary/xenia-canary/canary_experimental/LICENSE

## Not verified in this pass

No device benchmarks of any core. Per-file licence headers (Azahar, Dolphin libretro wrapper, Play!). Whether Dolphin runs Wii discs with zero NAND files on our build. Azahar libretro on Android/Windows/Linux/macOS (only the iOS/tvOS claim was read). Play! compatibility list. Whether the Xenia libretro core really runs on a phone at a playable speed.
