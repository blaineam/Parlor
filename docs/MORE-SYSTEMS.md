# More systems: 3DS, GameCube, Wii, Wii U, PS2, Vita, Xbox 360, PS3, PS4

First researched 2026-12-15, rewritten 2026-12-16 under two owner rules, then corrected the same day by an evidence pass that re-checked the headline claims. Research only, no code. **None of this is legal advice**, and the point of the first rule is that nothing Parlor adds should ever need any. Every claim carries a tag:

- **VERIFIED**: seen at source in the evidence pass.
- **CARRIED**: taken from the first-pass findings, not re-checked.
- **INFERRED**: reasoning from other facts, no source says it.
- **UNVERIFIED**: could not be confirmed; treat as unknown.

Nobody has benchmarked any of these cores on our target devices. Every speed statement below is CARRIED, INFERRED or UNVERIFIED, never a Parlor measurement.

## The owner's two rules (these come first)

1. **No legal review.** Nothing Parlor adds may need counsel: no questionable licence, embedded keys, firmware, decryption keys or copyright posture. "Ship it and have a lawyer check first" is not an option. (The evidence pass calls this "R2"; in this document it is owner rule 1.)
2. **Native on every platform; streaming only for play-together.** Every supported system runs locally on iOS, iPadOS, tvOS, macOS, Android, Windows and Linux. Remote Seat (docs/REMOTE-SEAT.md) exists only for the play-together feature, never as the way a platform gets to play a system. A system only some platforms can run is not supported: no per-platform exceptions.

Standing rules that still apply:

- No BIOS, firmware or key file is ever required from the user.
- Same cores on every platform (docs/CORES-LICENSING.md). Licence must be GPLv3-compatible (GPL-2.0-or-later, GPL-3, LGPL, MPL-2.0, MIT, BSD, ISC; GPL-2.0-only is not).
- Nothing about the owner's games goes to a server; Parlor never hosts, stores, serves, mirrors or indexes games.
- Play together uses the lobby with rollback or lockstep (docs/NETPLAY.md), with Remote Seat as the fallback for cores that cannot roll back.

## Verdict

**No system gets a clean YES today.** Eight of the nine are NO. **GameCube is LATER**: it is blocked by the no-legal-review rule (Nintendo's hostility to Dolphin) and by unmeasured no-JIT speed on Apple chips. Do not build anything on this list yet.

**The best use of time is measuring the already-shipping PSP, N64, PS1 and DS cores on A17/A18-class iPhones and on Apple TV.** That directly tests the owner's point that current Apple chips can do more, with data, and it costs no new core. docs/CORES-LICENSING.md still lists the PSP and N64 device numbers as unmeasured.

## Corrected verdict table

Confidence (H/M/L) is on the verdict.

| System | Core | Verdict | Why |
|---|---|---|---|
| GameCube | Dolphin (iCube/DolphiniOS no-JIT fork on iOS/tvOS) | **LATER** (M) | No-legal-review rule is the open risk (Nintendo acted against Dolphin's 2023 Steam launch, CARRIED from memory, treat as probable). Native rule depends on measuring a no-JIT mode. Licence GPL-2.0-or-later (CARRIED), IPL optional (HLE fallback, CARRIED), libretro wrapper licence UNVERIFIED |
| Wii | Dolphin | **NO** (M) | No user files, but Nintendo alleges Dolphin decrypts discs with Nintendo keys built in. That is an allegation from Nintendo's letter as reported, not confirmed at source (UNVERIFIED); it fails the no-legal-review rule on the allegation alone. No Wii benchmark exists on any Apple device (INFERRED slower than GameCube). Stays NO even if GameCube clears |
| PS2 | Play! (PCSX2 for comparison) | **NO** (H) | Play! has an HLE BIOS but its own README says it crashes on game launch without JIT on iOS (CARRIED); no no-JIT benchmark exists (INFERRED far below full speed); licence BSD-2 from memory (UNVERIFIED). PCSX2 is GPL-3.0-or-later but needs a user-dumped BIOS. Fails the native rule and play-together |
| Nintendo 3DS | Azahar | **NO** (M-H) | Nintendo AES/RSA key material is embedded in a blob (ENABLE_BUILTIN_KEYBLOB, default_keys.h, CARRIED, not re-checked this pass); users also need decrypted dumps. Fails the no-legal-review rule; stripping the blob pushes keys back onto the user and fails the no-keys rule. Best-performing no-JIT Nintendo target (see FastInterp below) but speed is not the blocker. This reverses the first pass's "3DS yes" |
| PS Vita | Vita3K | **NO** (H) | Needs Sony PSP2UPDAT.PUP firmware (CARRIED). GPLv2, "or later" UNVERIFIED (if only-2, out under CORES-LICENSING). No iOS port, no interpreter benchmark; the CPU backend is Dynarmic, a JIT. libretro core has no netplay or savestates. NoNpDrm/zRIF keys INFERRED |
| Wii U | Cemu | **NO** (M-H) | Encrypted discs need a user `keys.txt` (CARRIED); decrypted-only still fails the no-legal-review rule. MPL-2.0 is clean. Nothing at full speed no-JIT; MeloCafe's developer called JIT-less demos "extremely slow" (CARRIED). No savestates in libretro, so Remote Seat only. The Fin store listing (below) claims Wii U support; how is UNVERIFIED. The first pass's "no iOS port" line was too strong |
| Xbox 360 | Xenia Edge / XeniOS | **NO** (H) | BSD-3 (one outlier mirror says MIT; compatible). No firmware needed, but embedded XEX keys are INFERRED only. No no-JIT mode exists: XeniOS "will not start games" without JIT (CARRIED). With JIT, 37% of 340 tracked games playable and 17% great, from a secondary article. No netplay or savestates. Fails the native rule and play-together |
| PS3 | RPCS3 | **NO** (H) | Needs Sony firmware (PS3UPDAT.PUP, CARRIED). GPL-2.0-only per one third-party page, not re-read (CARRIED), so incompatible if true. RPCS3's own interpreters are for accuracy, not play; community iOS ports need JIT; the RPCS3 team has said no iOS or Android plans |
| PS4 | shadPS4 | **NO** (H) | GPL-2.0. Needs about 40 console-dumped `sys_modules`. CPU is x86-64, so a phone would need an x86-to-arm64 translator; none exists, no iOS port. "x86_64 under Rosetta 2 on macOS" is INFERRED from a build doc and the verdict does not depend on it |

## Spot-check corrections (evidence pass, 2026-12-16)

**JIT for store apps (VERIFIED, unchanged).** Apple DTS (https://developer.apple.com/forums/thread/858626) says `com.apple.security.cs.allow-jit` "is unrestricted on macOS, but not on iOS", and "unless you're building an alternative browser engine there's no way to create a profile that authorises its use"; it applies to iOS child platforms such as iPadOS. The thread is undated in what was readable. A search for an iOS 27 JIT change found no Apple note; that is UNVERIFIED for tvOS and for iOS 27 final ("found nothing" is not proof). No alternate mechanism (AOT-translation entitlement, mapping trick) was found. Sideload JIT is getting worse on iOS 26 (TXM), irrelevant to store builds. Conclusion stands: no JIT for Parlor on iOS/tvOS; Mac and Android are fine.

**A store app that claims Nintendo systems exists (VERIFIED listing, UNVERIFIED how it works).** "Fin - WiiU Wii GC 3DS TriForce" (https://apps.apple.com/us/app/-/id6758910777), developer Dylan Mathurin, free with in-app purchase, rated 4.0 from 547 ratings, iOS 17+, iPadOS and macOS (M1+), Premium required for Wii U and 3DS. The listing says no games, firmware or keys are included and does not mention JIT. Reviews are mixed: some report choppy Wii performance, others Wii U games running well on newer devices (as summarised by the fetch tool). What it shows: App Review has let a Nintendo-console emulator onto the store, so "Apple will never accept it" is unproven. What it does not show: its engine, whether it runs commercial games at full speed, or whether it keeps approval. A store listing is not a legal clearance, so it does not change the no-legal-review rule. Cheapest real evidence available: install it on a current iPhone and an iPad and record speeds.

**iCube / Dolphin no-JIT speed (VERIFIED figures, no independent measurement).** The only measured numbers are Held Games quoting Provenance's own performance doc: Wind Waker intro 0.591x to 0.608x of real time, no device named (https://heldgames.com/guides/icube-gamecube-wii-iphone-jitless). An older note in the first pass gave 0.47x to 0.61x (CARRIED). The "60 fps for most games" claim traces to a Nintendo Wire piece citing the developer's own video and names no iPhone model (https://nintendowire.com/news/2026/09/21/wii-and-gamecube-games-now-playable-at-60-fps-on-ios-devices-without-jit/). Provenance recommends iPhone 16+ or iPad 7th gen. The two figures need not conflict: read them as old-engine data versus new-engine marketing, with no independent measurement; the 17 versus 19 September timing is CARRIED. Do not claim "unplayable" or "60 fps" as fact. The earlier "interpreter on iPhone 15 Pro Max reported unplayable" line (oatmealdome.me) is about the stock Dolphin interpreter, not iCube's engine. Apple TV: no figures. The first pass's tvOS note "no sideload path (UNVERIFIED)" conflicts with a finding that iCube has a tvOS build installed through Sideloadly; the latter is better supported.

**Azahar FastInterp (partly verified).** Release notes 2127.0 and 2127.1 exist (2127.0 resets the shader cache). No FastInterp benchmark surfaced. The "over 200% playback speed" and "iPhone XS" claims are CARRIED from the 2127.0 notes, name no game or device, and are best-case project claims, not evidence for demanding titles. Folium (a store build) was reported acceptable only on iPhone 15 Pro-class in 2024, before FastInterp (CARRIED). The embedded-key claim is CARRIED and the 3DS verdict hangs on it; the logic "strip the blob and the user needs keys, which breaks the no-keys rule" is sound, so 3DS is unwinnable under the owner's rules unless the owner accepts a counsel-cleared posture. libretro docs say GPLv2+, the repository says GPL-3.0; both are compatible.

**Embedded-key claims on Dolphin and Xenia.** Dolphin "embeds Nintendo keys" comes from Nintendo's allegation as reported (GameSpot, TechRadar cited by the Wii finding), UNVERIFIED at source. Xenia embedding retail XEX keys is INFERRED only.

**Hardware framing.** The owner is right that A17 Pro, A18, A19 and M-series chips are fast, and that a purpose-built no-JIT engine changes the picture for GameCube-class systems. For the heavy systems (Vita, Wii U, PS3, PS4, Xbox 360) the problem is not speed: it is firmware, keys, licence and the lack of any port.

## Ranked next steps

1. **Measure what already ships (best use of time).** PSP, N64, PS1 and DS on A17/A18-class iPhones and Apple TV, recorded properly. No new core, answers the "Apple chips can do more" question with data, and sets the baseline any later GameCube speed claim must beat.
2. **GameCube measurement spike, about 3 to 5 days, only before any build commitment.** Install Fin on a recent iPhone and iPad and record speeds. Build iCube's GPL-2.0+ cached-interpreter engine and time Wind Waker, Melee and one heavy title on an iPhone 15 Pro Max or newer plus Apple TV 4K (A15 and A17 Pro). Parlor's own docs estimate Dolphin at 4 to 5 weeks plus 1 to 2 weeks for the no-JIT engine (INFERRED).
3. **GameCube build, 5 to 7 weeks (INFERRED), only if** the spike shows most titles hold full speed on iPhone and Apple TV **and** the owner accepts counsel review of Dolphin. Do not ship Wii.
4. **Counsel review request, parallel and cheap, only if the owner wants it:** the Dolphin/Nintendo posture (GameCube), and the Azahar key-blob posture (3DS, only if the owner wants it reopened). This conflicts with owner rule 1 as written, so it is the owner's call, not a default.
5. **Cheaper additions that do fit** (WASM-4, ZX Spectrum), below.
6. **Hold, no work:** Wii, 3DS, PS2, Vita, Wii U, Xbox 360, PS3, PS4.

## Open questions for the owner

1. Is a counsel review on Dolphin acceptable (Nintendo took action against Dolphin's 2023 Steam launch)? If not, GameCube is out.
2. Owner rule 1 as stated excludes Azahar (embedded keys) and probably Dolphin on Wii. Is that the intent, or is a counsel-cleared embedded-keys posture acceptable?
3. Does Windows on ARM and Linux arm64 count as "every platform"? Several cores have no arm64 builds.
4. Is the Fin store listing acceptable evidence that App Review will approve a Nintendo emulator, and is the owner comfortable relying on that?
5. Which devices should be measured: a specific iPhone, iPad, Apple TV model and OS version?
6. Is Remote Seat from a Mac/PC host enough for play-together on systems where the netplay lobby cannot work (no savestates, no determinism)?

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
- Evidence pass 2026-12-16: https://developer.apple.com/forums/thread/858626 ; https://apps.apple.com/us/app/-/id6758910777 ; https://heldgames.com/guides/icube-gamecube-wii-iphone-jitless ; https://nintendowire.com/news/2026/09/21/wii-and-gamecube-games-now-playable-at-60-fps-on-ios-devices-without-jit/ ; https://newreleases.io/project/github/azahar-emu/azahar/release/2127.1

## Not verified

- Any independent measured fps of a no-JIT Dolphin, Azahar or Cemu build on A17 Pro, A18, A19 or Apple TV.
- Any iOS 27 or tvOS 27 JIT change for store apps (none found; not proof of none).
- The libretro Dolphin, Play! and Vita3K wrapper licences, and per-file headers for all cores.
- Dolphin's and Xenia's embedded-key claims at source.
- How Fin runs, which engine it uses, and whether it keeps App Review approval.
- Whether Dolphin runs Wii discs with no NAND files.
- WASM-4's libretro replay determinism in our harness; Fuse with Amstrad ROMs stripped has not been attempted. The libretro docs pages for WASM-4 and TIC-80 returned 404, so those rows rest on the GitHub repositories.
- No device benchmarks of any core by Parlor.
