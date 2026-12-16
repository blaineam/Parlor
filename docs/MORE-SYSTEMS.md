# More systems: 3DS, GameCube, Wii, Wii U, PS2, Vita, Xbox 360, PS3, PS4

First researched 2026-12-15, rewritten 2026-12-16 under two owner rules. Research only, no code. **None of this is legal advice**, and the point of rule 1 is that nothing Parlor adds should ever need any. Sources are listed per row; anything not read at source is tagged UNVERIFIED. Nobody has benchmarked any of these cores on our target devices, so every speed statement is an inference from upstream docs, not a measurement.

## Verdict

**None of the nine systems qualifies today.** Each one fails at least one of the two owner rules below, and most fail several. Do not build any of them. What would change the answer is in "What would change the answer"; the systems that do fit are in "Cheaper additions that do fit".

## The rules every system is judged by

**Owner rule 1: nothing that needs legal review.** A system or core is OUT if its licence, embedded keys, firmware, decryption keys or copyright posture is questionable or would need counsel. No "ship it and have a lawyer check first". This retires the earlier plan for 3DS via Azahar/Citra forks (embedded AES keys).

**Owner rule 2: every supported system runs natively on the device, on every platform Parlor ships on** (iOS, iPadOS, tvOS, macOS, Android, Windows, Linux). Streaming (Remote Seat, docs/REMOTE-SEAT.md) exists only for the play-together feature, never as the way a platform gets to play a system. A system only some platforms can run locally is not supported at all: no per-platform exceptions. This also retires the earlier suggestion of "Dolphin and Play! on some platforms only, other platforms join as Remote Seat guests".

Standing rules that still apply:

1. No BIOS, firmware or key file is ever required from the user.
2. Same cores on every platform (docs/CORES-LICENSING.md). iOS/tvOS apps cannot JIT (section 3 there), which already excluded Dolphin, Flycast and PCSX2-class cores.
3. Licence must be GPLv3-compatible (GPL-2.0-or-later, GPL-3, LGPL, MPL-2.0, MIT, BSD, ISC are fine; GPL-2.0-only is not).
4. Nothing about the owner's games goes to a server; Parlor never hosts, stores, serves, mirrors or indexes games.
5. Play together uses the lobby/rollback or lockstep path (docs/NETPLAY.md), with Remote Seat streaming as the fallback for cores that cannot roll back. That is the only place streaming appears.

## Verdict table

| System | Best core | Verdict | Rule 1 (no legal review, no BIOS/keys) | Rule 2 (native on all platforms, no JIT on iOS/tvOS) |
|---|---|---|---|---|
| Nintendo 3DS | Azahar | **Excluded** | Fails: embeds Nintendo AES key material; the same class of material Nintendo's actions against Yuzu and Citra were about; needs counsel | Would pass the CPU part (FastInterp interpreter claims speed on iOS/tvOS); moot |
| GameCube | Dolphin | **Excluded** | Passes (IPL optional, discs are plain images) | Fails: JIT-only for playable speed; interpreter on iPhone 15 Pro Max reported unplayable |
| Wii | Dolphin | **Excluded** | Not confirmed from a primary source (NAND/IOS needs UNVERIFIED) | Fails: same JIT problem, plus pointer/motion input unsolved on tvOS remote and phones |
| Wii U | Cemu | **Excluded** | Fails: encrypted discs need `keys.txt`; dumps need the owner's console | Fails: JIT, Vulkan, desktop-class demand, no savestates |
| PlayStation 2 | Play! | **Excluded** | Passes (HLE BIOS built in; PCSX2 would fail: needs a real BIOS) | Fails: README says it crashes on launch without JIT on iOS; no interpreter |
| PS Vita | Vita3K | **Excluded** | Fails: needs Sony system software (PSP2UPDAT.PUP) | Fails: no iOS port, JIT |
| Xbox 360 | Xenia Edge | **Excluded** | Passes per libretro docs (no BIOS) but copyright posture of the project is not something we can clear; experimental | Fails: x64 JIT backend, Vulkan 1.1/D3D12, no iOS path |
| PS3 | RPCS3 | **Excluded** | Fails: needs PS3UPDAT.PUP from Sony | Fails: LLVM/ASMJIT recompilers, far too heavy |
| PS4 | shadPS4 | **Excluded** | Fails: needs about 40 `sys_modules` dumped from a console | Fails: x86-64 desktop only |

## Excluded, reason (one line per system)

- **Nintendo 3DS: excluded.** Azahar (and Lime3DS/Citra forks) ship embedded decryption keys, so the build needs counsel; also users must still supply decrypted dumps. Rule 1.
- **GameCube: excluded.** Dolphin has no clean fast path without JIT on iOS/tvOS; a Mac/Android/desktop-only release would break rule 2. Rule 2.
- **Wii: excluded.** Same core and JIT wall as GameCube; also motion/pointer controls. Rule 2 (and unconfirmed rule 1).
- **Wii U: excluded.** Cemu needs keys for common dump formats, a JIT and Vulkan, and has no savestates. Rules 1 and 2.
- **PS2: excluded.** Play! is licence-clean (permissive, no BIOS) but cannot run on iOS/tvOS without JIT; PCSX2/LRPS2 needs a real BIOS and is x86_64 only. Rule 2 (PCSX2: rule 1).
- **PS Vita: excluded.** Vita3K needs Sony firmware PUP files and has no iOS port. Rules 1 and 2.
- **Xbox 360: excluded.** Xenia has no BIOS need but is experimental, x64 JIT, Vulkan/D3D12 only. Rule 2.
- **PS3: excluded.** RPCS3 needs PS3UPDAT.PUP and recompilers. Rules 1 and 2.
- **PS4: excluded.** shadPS4 needs console-dumped modules and is desktop x86-64 only. Rules 1 and 2.

## Evidence per system (condensed from the first pass, sources below)

- **3DS (Azahar).** libretro docs list GPLv2+, the repository LICENSE is GPL-3.0 (they disagree; either is compatible). Needs decrypted ROMs; Azahar ships the AES key slots it needs (Android Authority; Citra wiki key-slot list), so no key file from the user, but embedded keys are exactly the posture counsel would have to clear. The 2127.0 release notes say the new "FastInterp" interpreter greatly improves iOS/tvOS performance (project claim, unmeasured on our devices, UNVERIFIED). That is the best news in the whole list and still does not rescue it, because rule 1 is not a speed problem.
- **GameCube/Wii (Dolphin).** GPL-2.0-or-later upstream; libretro page says "GPLv2". IPL.bin is optional (HLE fallback). Dolphin's CPU cores are JIT64/JITARM64 plus interpreters; the DolphiniOS developer's write-up (oatmealdome.me) calls the iPhone 15 Pro Max interpreter basically unplayable. libretro core: no netplay; savestates yes.
- **PS2.** Play! (jpd002/Play-): HLE BIOS, "an external BIOS file is neither required nor supported"; libretro page says MIT, others say BSD (License.txt not read, UNVERIFIED); README: without JIT it crashes on game launch on iOS. LRPS2: BIOS required, x86_64 only.
- **Wii U.** Cemu MPL-2.0; libretro port lists no savestates ("cannot be") and no netplay; `.wud/.wux` need `keys.txt`.
- **Vita.** Vita3K GPLv2; libretro docs require PSP2UPDAT.PUP and PSP2UPDAT_PREINST.PUP.
- **PS3.** RPCS3 GPLv2; libretro core requires PS3UPDAT.PUP from Sony.
- **PS4.** shadPS4 GPL-2.0; README requires `sys_modules` .sprx files dumped from a console.
- **Xbox 360.** Xenia Edge/Canary BSD-3-Clause (Canary LICENSE read); libretro docs: no BIOS, experimental, Vulkan 1.1 or D3D12, x64 backend, no savestates, no netplay.

## What would change the answer

A system comes back onto the table when one core meets all of these at once, on all seven platform families:

1. A **fast enough interpreter or portable (non-JIT) core** on an iPhone/Apple TV class chip. Today the nearest is Azahar's FastInterp for 3DS; nothing exists for GameCube/Wii/PS2 that is fast enough.
2. A **clean licence** (GPL-2.0-or-later, GPL-3, LGPL, MPL, permissive) read at source, with no embedded keys, firmware or console-derived data in the build.
3. **No BIOS, firmware or key file** from the user, ever.
4. Runs on Windows and Linux (including handhelds) as well as Apple and Android, with the same core.

Practically: a Dolphin or Play! interpreter that holds playable speed on A-series chips, or a 3DS core that does not embed keys (for example a clean-room key-free build, if one ever exists and counsel is not needed). Neither is on any roadmap we can read.

## Cheaper additions that do fit the rules

From docs/CORES-LICENSING.md section 9 and fresh checks (2026-12-16). All are interpreter-class (8/16-bit or fantasy console), need no BIOS, and have a clean licence. None is shipped by this PR; each is a separate piece of work.

| Candidate | Core and licence | BIOS | Status and what is left |
|---|---|---|---|
| **WASM-4** (fantasy console, 160x160, 4 colours) | aduros/wasm4, ISC (GitHub licence read). `runtimes/native/src/backend/main_libretro.c` implements `retro_serialize`, `retro_serialize_size` and `retro_unserialize`; vendored interpreters (wasm3, toywasm; their licences not read here, UNVERIFIED but both are permissive from memory) | None | Best new candidate: tiny, save states exist, a bytecode interpreter so no JIT. Left: libretro build recipe for all platforms, replay/determinism test, an original test cart. Games are `.wasm` files the user brings. |
| **ZX Spectrum** | Fuse libretro, GPLv3 (libretro docs; per docs/CORES-LICENSING.md section 9, GPL-2.0-or-later headers, savestates and rewind supported) | The 48K/128K ROMs are Amstrad's and compiled in, so a shipped build must strip them and default to the GPL SE Basic ROMs (`se-0.rom`, `se-1.rom`, GPL v2 or later). Pentagon and Scorpion machines need user files (leave them out) | Already marked "best next candidate" there. Rule 1 needs care: build only the SE Basic machine and prove no Amstrad ROM bytes are linked. Keyboard-first, so it needs the core's own on-screen keyboard path (Select) and an original `.sna` game. |
| **TIC-80** (fantasy console) | nesbox/TIC-80, MIT (GitHub licence read) | None | Still blocked: `retro_serialize_size` returns `TIC_PERSISTENT_SIZE * sizeof(u32)`, i.e. only the cart's persistent memory, not full machine state, so rewind and replay cannot work (this matches the existing CORES-LICENSING.md block). Revisit if upstream serialises full state. |
| **Arduboy** | arduous (simavr), GPL-3.0 | None | Blocked in section 9: the save state omits timers, interrupts and peripherals, so replay after restore diverges. Revisit when upstream completes it. |

Honest summary: WASM-4 is a real, clean, buildable addition. ZX Spectrum is real but needs a careful ROM-stripped build. TIC-80 and Arduboy are blocked on upstream save states. Other 8-bit systems with a clean core (ColecoVision, Intellivision, Odyssey 2, Vectrex, C64, CPC, Amiga, MSX) stay blocked in section 9 for BIOS or licence reasons and do not fit rule 1.

## Separate future items (not part of this document's verdict)

- **Apple Watch / Wear OS as a controller or companion.** A watch cannot run these cores; as a controller-only role it is unrelated to system support.
- **Apple TV DS/3DS-style touch: use the iPhone as a touch surface.** Applies to melonDS (already shipped) on tvOS; the 3DS part is moot while 3DS is excluded. Tracked separately as a future input feature.

## What play together means for this list

Nothing here changes it: the supported systems (docs/CORES-LICENSING.md) play together through the lobby and rollback or lockstep, and Remote Seat is the fallback for cores that cannot roll back. No system is added because a streaming guest could view it.

## Sources

- docs/CORES-LICENSING.md, docs/NETPLAY.md, docs/REMOTE-SEAT.md (this repo)
- Azahar libretro docs: https://docs.libretro.com/library/azahar/ ; site: https://azahar-emu.org/ ; repo: https://github.com/azahar-emu/azahar ; 2127.0 notes: https://newreleases.io/project/github/azahar-emu/azahar/release/2127.0 ; key slots: https://citra.azahar-emu.org/wiki/aes-keys/
- Dolphin: https://github.com/dolphin-emu/dolphin ; https://docs.libretro.com/library/dolphin/ ; https://oatmealdome.me/blog/why-dolphin-isnt-coming-to-the-app-store/
- Play!: https://github.com/jpd002/Play- ; https://docs.libretro.com/library/play/ ; LRPS2: https://docs.libretro.com/library/lrps2/
- Cemu: https://docs.libretro.com/library/cemu/ ; Vita3K: https://docs.libretro.com/library/vita3k/ ; RPCS3: https://docs.libretro.com/library/rpcs3/ ; shadPS4: https://github.com/shadps4-emu/shadPS4
- Xenia Edge: https://docs.libretro.com/library/xenia_edge/ ; Canary licence: https://raw.githubusercontent.com/xenia-canary/xenia-canary/canary_experimental/LICENSE
- WASM-4: https://github.com/aduros/wasm4 (LICENSE ISC via GitHub API; `runtimes/native/src/backend/main_libretro.c`, `runtimes/native/vendor/{wasm3,toywasm}`)
- TIC-80: https://github.com/nesbox/TIC-80 (`src/system/libretro/tic80_libretro.c`, `retro_serialize_size`)
- Fuse libretro: https://docs.libretro.com/library/fuse/

## Not verified in this pass

No device benchmarks of any core. Per-file licence headers (Azahar, Dolphin wrapper, Play!, WASM-4's vendored wasm3/toywasm). Whether Dolphin runs Wii discs with no NAND files. Whether WASM-4's libretro core replays deterministically in our harness (needs the `more_systems` style test). Fuse build with Amstrad ROMs stripped has not been attempted. The libretro docs pages for WASM-4 and TIC-80 returned 404, so those rows rest on the GitHub repositories directly.
