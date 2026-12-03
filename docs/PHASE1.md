# Phase 1 status (2026-12-03)

Scope from DESIGN.md: multi-system library app on iOS/iPadOS/macOS/tvOS over a Rust libretro host.

## Built
- **`crates/parlor-host`** (Rust, static lib, C ABI in `include/parlor_host.h`): dlopen's a libretro core, implements the environment/video/audio/input callbacks, converts RGB565/XRGB8888/0RGB1555 to BGRA, audio ring, joypad+analog for 16 ports, core options defaults, serialize/unserialize, battery RAM, no-game cores, need-fullpath cores. One core per process (libretro global state). `cargo test -p parlor-host` runs real cores on the freely licensed ROMs in `Showcase/roms`.
- **Cores as frameworks**: `scripts/build-core.sh <id> <sdk>` builds Makefile-based cores for iOS, tvOS or macOS with a compiler shim (retargets clang, strips Linux linker flags). `scripts/embed-cores.sh` wraps each dylib in a signed framework and **only embeds ids listed in `scripts/shippable-cores.txt`** (non-commercial cores can never ship by accident). Wave-1 cores that build for the iOS Simulator: mGBA, FCEUmm, bsnes, Stella, ProSystem, Handy, Beetle PCE Fast, PCSX-ReARMed (interpreter), plus the original Bumper Bash.
- **App** (`Apple/Parlor`, xcodegen; targets Parlor iOS/iPadOS, ParlorMac, ParlorTV): SwiftData `Game` library (every property defaulted, CloudKit-ready), import via Files picker, drag and drop, Open In, and the Documents folder (Files app / Finder sharing); system detection by extension and header; CRC32 identification against the libretro-database No-Intro DATs (downloaded on demand, cached, offline-safe); on-demand cover fetch from libretro-thumbnails; metadata editor with custom cover from Photos; grid, list and shelf layouts with search, system filter chips, sort and favorites; first-run demo content (Bumper Bash and Tobu Tobu Girl).
- **Player**: Metal renderer (integer/fit/fill scaling; sharp, smooth or nearest filter; clean, CRT or LCD look), Rust host on a dedicated emulation thread, audio, GameController for up to 8 pads plus keyboard plus on-screen touch, auto-save on pause/quit and every 30 s with automatic resume, 3 manual slots, battery saves, fast-forward, pause menu with per-system picture settings.
- Verified: iOS Simulator (library, Tobu Tobu Girl runs with sound and touch input, pause menu); macOS app launches; tvOS target compiles; unit and integration tests in `Apple/Parlor/Tests`.

## Findings that change the netplay plan
- mGBA **stamps wall-clock time into savestates**, so hashing raw `retro_serialize` bytes is not a valid desync hash for it. The ROM matrix test therefore replays and compares video; raw state bytes were identical on GB, NES and 2600 and differed on GBA. Netplay needs per-core hash strategies (RAM regions or a normalized state).
- Audio output after a restore differs from the original run on GBA and NES (resampler state is not in savestates). Harmless for game logic; resimulated frames must be muted anyway.
- Measured savestate sizes: GB 202,816 B, GBA 528,448 B, NES 13-22 KB, Atari 2600 1,001 B.

## Host and core findings (all fixed or recorded)
- libretro **log interface is mandatory in practice**: Handy dereferences its log callback and crashed (SIGBUS) without one. The host now returns a sink callback (variadic `printf`-style functions cannot be defined in stable Rust; on arm64 a callee that declares only the fixed parameters is ABI-safe).
- **`GET_CAN_DUPE` is answered false.** With true, cores send NULL "repeat the last frame" pictures, which shows black after a state restore or when the renderer is recreated.
- **ClownMDEmu savestates do not restore into a fresh process** (picture stays black; same-process restore works). Reproduced with `PARLOR_XP=save:/load:` in `crates/parlor-host/tests/cores.rs`. Every other core tested restores across processes (NES, GB, SNES, SMS). ClownMDEmu therefore has `autoResume: false` (manual slots only) and **BlastEm is the default Genesis core** (restores fine, 141 KB states). BlastEm builds for macOS only so far: its Makefile compiles host tools, which the cross-compile shim cannot run. iOS/tvOS Genesis uses ClownMDEmu until BlastEm gets a cross recipe.
- Cores that need a controller type chosen (Beetle PCE) get `retro_set_controller_port_device(JOYPAD)` for ports 0 and 1.
- Cores restore correctly only after one `retro_run`; the player runs one frame before applying an autosave.
- bsnes may show the pre-restore picture for the first frame after a restore; the replay test skips frame 0.
- Desktop-only cores built for macOS during QA (Genesis Plus GX, PicoDrive-class, FBNeo-class, Mesen-S for comparison) are filtered out of app bundles by `scripts/shippable-cores.txt`.
- Core builds per SDK: iOS Simulator and iPhone: all wave-1 cores plus Gearsystem and ClownMDEmu; macOS: all plus BlastEm; tvOS: mGBA, FCEUmm, bsnes, Stella, ProSystem, Handy, Beetle PCE Fast, Bumper Bash (PCSX-ReARMed and the Sega cores not built for tvOS yet).
- 11 core/ROM pairs pass the host test (run, audio, video replay after restore): mGBA GB+GBA, FCEUmm x2, Stella, bsnes, Gearsystem, Beetle PCE Fast, ProSystem, Handy, ClownMDEmu.

## Not done in this pass (assigned to parallel sessions or later)
CloudKit sync/continuity, Delta-format skins and richer touch controls, RetroAchievements and cheats, Tether netplay, shader presets beyond the built-in looks, M3U/CUE multi-file disc import and BIOS import UI, rewind and run-ahead, zip archives, tvOS Top Shelf, on-device performance measurements, localization.
