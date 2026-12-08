# Parlor for Windows and Linux (ADR)

Status: **accepted for a first beta**, spike working. Written 2026-12-03. Branch `claude/parlor-desktop`; spike code in `crates/parlor-desktop`, CI in `.github/workflows/desktop.yml`.

Parlor is free and AGPL. Windows and Linux builds follow the same rules as the other platforms: no accounts, no logs, no infrastructure of ours, no games shipped (`ANTI_PIRACY.md`), cores bundled and never downloaded (`CORES-LICENSING.md`).

## Decision

**One Rust binary: an egui (eframe, OpenGL) shell that links `parlor-host` directly as a Rust library**, with `cpal` for audio, `gilrs` for gamepads and `rfd` for file dialogs. Libretro cores are built as `.so` / `.dll` next to the executable. Everything is built and tested on GitHub-hosted runners; the Mac is never used for these builds.

Why, in one paragraph: `parlor-host` is already Rust and already runs the cores, so a Rust shell needs no FFI layer, no second runtime and no second UI language. It is the same stack as Blip, Glint and ES Light (egui through eframe, same CI shapes, same packaging and Store flow), so the CI, MSIX and Linux packaging work is reuse, not research. A single native GL context gives the N64 and PSP cores somewhere to draw. The result is a single small binary with no webview and no bundled JVM.

## Options weighed

| Option | Verdict | Reason |
|---|---|---|
| **egui / eframe (glow) on `parlor-host`** | **Chosen** | Pure Rust, links the host as a crate, one process, GL context available for hardware-rendered cores, same toolchain and CI as three other portfolio apps, about 10 MB binary. Weaknesses (native widget feel, IME, screen-reader depth) are acceptable for a full-screen, controller-first app and are covered in the risks. |
| Slint | Rejected for now | Good declarative UI and licensing is fine for AGPL, but a second UI stack beside egui for no gain in the portfolio, and its GL-texture interop for a core-owned context is more work than egui's paint callback. Revisit only if egui's accessibility or text input proves too weak. |
| iced | Rejected | wgpu-first. The N64/PSP cores need OpenGL, and sharing a GL context with a wgpu renderer is the hard way round. |
| Tauri / Electron (web UI) | Rejected | Adds a webview and a second language; picture presentation and audio would cross a JS boundary; the browser Gamepad API is poorer than gilrs/XInput (no rumble parity, 4-pad quirks); latency and size cost with no benefit to a player whose UI is small. |
| Compose Multiplatform Desktop (reuse Android UI) | Rejected | Would reuse screens but needs a JVM runtime (large, slow cold start), JNI into the host, and Skia/GL interop for the picture. The Android UI is touch-first; desktop wants a controller-first full-screen shell. |
| Qt (C++/QML) | Rejected | LGPL dynamic-link obligations, large runtime, MSIX and Flatpak both heavier, and a new C++ toolchain for CI. |
| SDL2 + Dear ImGui (RetroArch style) | Rejected | Fine technically, but it means C++ glue or bindings beside a Rust host, and the portfolio already has a better-fitting Rust path. SDL stays an option for gamepad support behind `gilrs` if mapping coverage disappoints. |
| Native per app (WinUI 3 + GTK4) | Rejected | Two UIs to build and test, and the owner's capacity is one UI per platform family. |

## Architecture

```
parlor (eframe/egui window)            emulation thread (owns the core; cores are process-global C)
  UI thread: input, library, menus  ->  atomics/mutex: pad masks for 8 ports
                                    <-  latest frame (BGRA) + counters
  cpal output callback  <------------  audio ring (f32, resampled from the core's rate)
```

* **One emulation thread owns the `Host`.** The window never calls into the core. Input goes in through a small shared array; frames come out through a double buffer. This is the same threading model as the Apple and Android hosts (`docs/ANDROID.md` section 3).
* **Audio is the master clock.** The thread runs a frame whenever the ring holds less than about 80 ms; with no audio device (CI, headless) it paces on the core's frame period. The spike's mutex-guarded `VecDeque` ring is replaced by a lock-free ring plus +/-0.5 % dynamic rate control in phase 1.
* **Host changes are small and already landed in the spike:** core loading goes through a three-function `dl` module (`dlopen` on Unix, `LoadLibrary` on Windows, no new dependency), the one `gettimeofday` call became `std::time`, and `build.rs` picks MSVC-safe warning flags. Nothing else in `parlor-host`, `parlor-netplay` or `parlor-mirror` needed changes to compile and pass on Windows.

### Rendering

* **Software-framebuffer cores (every wave-1 core):** the host hands over BGRA; the shell uploads it to a texture with nearest filtering and presents it letterboxed at a whole-number scale when it fits, otherwise fitted. Phase 1 swaps this for the same sharp-bilinear / scanline / LCD / CRT passes as the Metal and GLES presenters, reading the same preset JSON, as a GLSL pass chain in an egui paint callback.
* **Hardware-render cores (N64 GLideN64, PSP, melonDS GL):** implement the existing nine-function GL bridge (`parlor_gl_supports/create/make_current/release/resize/fbo/proc/read_bgra/renderer/destroy`, declared in `host.rs`) for desktop. Linux: EGL with a surfaceless or pbuffer context; Windows: a hidden WGL window (`glutin` can supply both). The core draws into an FBO and the existing read-back path produces the BGRA frame, so the presenter, shader chain, capture and netplay need no change. The cost of read-back at 640x480 is negligible; a zero-copy shared-texture path is a later optimisation, not a requirement. This is exactly how the Apple bridge works today.
* OpenGL 3.3 core is the floor (Windows 10+, Mesa on Linux, llvmpipe in CI). Vulkan is not planned. Windows machines with only the generic Microsoft OpenGL driver (no GPU driver) show a clear message instead of a blank window; the spike's CI confirms the window path on Linux with Mesa software GL.

### Audio

`cpal`: WASAPI on Windows, ALSA on Linux (PulseAudio and PipeWire both expose an ALSA device, so no extra packages for users). Linear resampler from the core's rate (32 040, 44 100, 48 000 Hz and so on) to the device rate, device channel count handled (extra channels silent). Muting and the run-ahead / netplay "resimulated frames are muted" rule are already in the host.

### Gamepads (eight ports)

`gilrs` (XInput/WGI on Windows, evdev on Linux, SDL controller database built in, hot-plug). The first pad to connect takes port 0 and keeps its port until unplugged; up to eight pads map to ports 0-7. The mapping is positional like RetroArch auto-config: the bottom face button is libretro B, the right one A, left Y, top X; triggers, thumbs, start, select and the d-pad map one to one, sticks map to the analog axes with a 12 % dead zone. The keyboard is OR-ed into port 0 (arrows, Z/X/A/S, Q/W, Enter, Backspace). Phase 2 adds rebinding, per-pad profiles, rumble and stick-to-d-pad.

### Importing games

Same rules as `docs/IMPORT.md`, implemented once in Rust as a new crate **`parlor-import`**, ported from `Apple/Parlor/Sources/Library/Import/ImportPlanner.swift` and `ImportFiles.swift`:

* single ROMs, zip extraction (dependency-free reader: Store and Deflate, ZIP64, zip-slip, password, entry-count and inflate-ratio limits), `.cue/.bin` repair, `.chd` v3/4/5 header SHA-1 without decompression and the parent-CHD refusal, `.iso/.img/.pbp` volume-header sniffing (PS1, PSP, Saturn, Sega CD), `.m3u`, "(Disc 1)" grouping into one game with a generated `.m3u`;
* **`.md` is ambiguous** (Mega Drive and Markdown): `looksLikeGameData` is ported verbatim (`SEGA` at 0x100 or 0x101, interleaved `.smd` header bytes `AA BB` at 8-9, binary without a header accepted only if at least 0x104 bytes, mostly-printable text rejected), with the same table-driven tests and the same `ignorable` and `ambiguousExtensions` sets. A shared fixture list keeps the Swift and Rust planners honest until the Apple app can call the Rust one over the C ABI;
* the importer reads only what the user picks (files, folders, drag and drop through `rfd` and egui), copies into the library folder, CRC-32 streamed in 1 MiB chunks, and reports added / duplicate / not imported with a reason per file. Reports never name games anywhere but the user's own screen; CI uses only the bundled homebrew starter pack, never any private library.

### Skins and touch

Off on desktop. The touch overlay and skin art are not drawn; the picture fills the window (the same "no controls over the picture" rule as the Mac player). Skin files still import and sync so a library is portable, but only the artwork that makes sense without touch (bezel or border image) is a later, optional phase.

### Save states, auto-resume, cover, library

Same behaviour and the same on-disk layout as Apple and Android so the mirror folder works across all platforms: per-game save RAM, four state slots, an automatic state written on exit and on window close and restored on launch (auto-resume is per-core in `data/systems.json`, `autoResume`), and the **last frame saved as the game's cover** while loading shows that cover instead of black. **Recently played** is the library's first row. The library is a plain folder tree in the user's data directory (`%LOCALAPPDATA%\Parlor` on Windows, `$XDG_DATA_HOME/parlor` on Linux) plus the JSON the other apps already use.

### Full screen and window

Borderless full screen on F11 and Alt+Enter; the cursor hides after 2 seconds idle; Esc opens the pause menu in full screen. The picture fills the window and never has chrome over it. Controller-first navigation of the library and pause menu is a phase 1 requirement.

### Netplay

`parlor-netplay` is sans-IO, so desktop adds only the relay socket: a WebSocket to the Tether relay (`tungstenite` with rustls, the same TLS choice as Blip so one Linux binary runs on any distro) driven from a worker thread that calls `pn_*`. The same per-core allow-list and cross-platform rules apply (`docs/NETPLAY.md`); desktop's cross-play claim is limited to cores marked `verified`, and a golden-vector run for Linux x64 and Windows x64 is added to the allow-list evidence before desktop joins cross-play. Cheats and RetroAchievements already live in the host (`cheats.rs`, rcheevos); desktop supplies the HTTP callback with `ureq` on a worker thread.

## Cores for Windows and Linux

* Cores are libretro shared libraries built **from the pinned recipes in `scripts/core-recipes.sh`** by `scripts/build-core-desktop.sh <id> <linux|windows>` on GitHub runners: Linux with gcc and each core's libretro makefile (`platform=unix`), Windows with the runner's MinGW-w64 (`platform=win`), CMake and Ninja for the cores that use them (mGBA, PPSSPP). Our own original cores (`Cores/*`) build with one `gcc` line on both platforms.
* **Only ids in `scripts/shippable-cores.txt` are packaged.** The packaging step fails if a core is not in that list, exactly like `android.yml`. Licence rules are unchanged: GPL-2.0-only, non-commercial and unclear-licence cores are out, the N64 GPL-2.0-only question in `CORES-LICENSING.md` section 8 stays the owner's decision and gates the N64 core on desktop too. The spike builds FCEUmm (GPL-2.0-or-later) from the upstream pin purely as a CI fixture and never uploads it.
* Cores sit in a `cores/` folder beside the executable and are loaded only from there, never from a user-supplied or downloaded path (same "no downloading code" rule as the stores). The only user-visible core controls are the ones in the pause menu.
* **JIT:** desktop x86-64 has no store restriction, so dynamic recompilers (Mupen64Plus-Next, PPSSPP, melonDS) can be enabled for speed. The first beta keeps the interpreter builds the Apple and Android apps use, so netplay determinism, save-state compatibility and bug reports are comparable across platforms. Enabling JIT is a phase 3 per-core option, measured.
* **Architectures:** x86-64 for both platforms first. arm64 (Windows on Arm, Linux arm64) follows in phase 2 using GitHub's free arm64 runners (`windows-11-arm`, `ubuntu-24.04-arm`); only the core recipes need arm64 flags, the shell is portable Rust.
* **Core pins** are recorded once per release in a `cores.lock` (the recipes currently float on `HEAD`); desktop CI refuses an unpinned core on a release tag.

### Desktop cores, as built (2026-12)

* **Every core in `scripts/shippable-cores.txt` (26) builds for win-x64 (MinGW-w64 gcc), win-arm64 (MSYS2 CLANGARM64: clang, libc++, lld) and linux-x64** in `desktop.yml`, from the commits in `scripts/cores.lock` (22 pins; `PARLOR_REQUIRE_PIN=1` in CI refuses a floating core). Recipe: `scripts/build-core-desktop.sh <id> <linux|windows> <outdir>`. The build copies the pinned checkout out of tree, applies `scripts/patches/*.sh`, and compiles through a shim that strips flags a PE/ELF build rejects and links the C/C++ runtime statically, so a Windows core imports only system DLLs (`scripts/check-core-imports.sh` fails on any `lib*`, `msys*` or `cyg*` import). Interpreters only, no JIT. melonDS DS is built software-rendered, direct Wi-Fi compiled out.
* **Workflow shape:** `plan` (`scripts/desktop-plan.py`) makes the matrix. Heavy cores (PPSSPP, Mupen64Plus-Next) run only on tags, `workflow_dispatch`, or a commit message containing `[heavy]`; `[cores: a,b]` and `[targets: ...]` narrow a run. Each core x target is cached by pin plus a hash of the recipe, patches and checker. `boot` runs per target, then `package` and `package-linux` build the MSIX bundle and the zips; the Store job runs only on tags.
* **Packaging:** cores are copied to `cores/` beside the exe and loaded only from there (`parlor_host::bundled`). `msix/pack.ps1 -Expect <ids>` fails on a missing expected core, on any file in `cores/` that is not `<id>_libretro.dll`, and on any id not in `shippable-cores.txt`.
* **GL bridge** (`crates/parlor-host/csrc/parlor_gl_desktop.c`): same offscreen contract as Apple's `parlor_gl.m` (one context, an FBO owned by the bridge, top-left BGRA read-back, current on one thread at a time, so the emulation thread owns it). WGL on a hidden window on Windows (core profile 4.6 down to 3.3), EGL via `dlopen` (surfaceless or pbuffer) on Linux. Nothing needs wiring in the shell. CI has no GPU, so Windows tests use Mesa llvmpipe's `opengl32.dll` (pinned by SHA256); real machines use their driver. A machine with no OpenGL 3.3 driver falls back to the same Mesa DLL if it is shipped beside the exe (not yet bundled).
* **Boot tests** (`crates/parlor-host/tests/desktop_cores.rs`, one test per core): picture not blank, more than 10000 audio frames, input changes the picture, save state restores and replays to the same hash. Options come from `parlor_host::core_defaults` (a port of `CoreDefaults.swift`).
* **Known boot failures** are listed in `scripts/desktop-known-failures.txt` with the reason. The boot job reports them as KNOWN FAIL (not red) and the packaging jobs leave them out of that target's package, so a core that crashes never ships. At the time of writing: bsnes and PPSSPP on Windows on Arm, and Beetle SuperGrafx and Uzem on Linux (boots on Windows). Everything else passes on all three targets.
* **Microsoft Store policy 7.20, 10.13.10:** "Products that emulate a game system or game platform are not allowed on any device family." Parlor with emulator cores is a rejection risk in the Store; GitHub Releases, winget, Flatpak and AppImage are unaffected. Owner decision. Policy 10.2.2 (no dynamic code download) is met: cores are bundled and never fetched.

## Packaging and distribution (all free)

| Channel | What | Notes |
|---|---|---|
| **GitHub Releases** (the Windows channel) | Windows `Parlor-<v>-x64.msix` and `-arm64.msix` (signed when signing is configured), `.appinstaller` update files, `Parlor-<v>-windows-x64.zip` (portable, runs from any folder), Linux `Parlor-<v>-linux-x64.tar.xz` (AppImage later), `SHA256SUMS` | Tags `desktop-v*` (beta: `desktop-v0.x.y-rc.N`, prerelease), same convention as Blip's `linux-v*` / `windows-v*`, so they never collide with Apple `v*` or `android-v*` tags. `desktop.yml` drafts the release; the owner publishes it. Details, signing and owner steps: [WINDOWS-DISTRIBUTION.md](WINDOWS-DISTRIBUTION.md). |
| **Microsoft Store (retired)** | Not a channel. Store policy 10.13.10 bans game-system emulators on every device family, so Parlor ships its full app, all emulator cores, directly instead of a reduced Store build. `ms-store.yml` is switched off. | The old listing material stays under `crates/parlor-desktop/msix/store/` for the record. |
| **Flatpak** | A `.flatpak` bundle attached to each release now, a static OSTree repo on GitHub Pages later, Flathub submission once stable | Flathub builds from source on its own infrastructure; the manifest builds the shell and the shippable cores from the pinned recipes. Sandbox: `--device=all` is not needed for gamepads in current Flatpak (`--device=input`), audio via PulseAudio/PipeWire socket, files through the portal (matches `rfd`). |
| **AppImage** | Built on the oldest supported Ubuntu runner (glibc floor), x64 and arm64 | Same glibc-floor approach as Blip's Linux build (zig/cargo-zigbuild if a lower floor is wanted). |
| **winget** | A manifest for the signed MSIX (or the portable zip while unsigned), generated from the release by `scripts/release-manifests.py` | Free; a pull request to the community repository per stable release, by the owner. |
| **Scoop** | `parlor.json` generated per release, for a bucket the owner creates | Free. |
| Optional later | `.deb`, AUR | Community-maintained is fine; none is required. |

**Signing.** Release MSIX and `parlor.exe` are signed through SignPath Foundation (free for open source) once the owner has applied and set the repo secrets; until then releases are unsigned and Windows shows "unknown publisher". Options, the recommendation and the exact owner steps are in [WINDOWS-DISTRIBUTION.md](WINDOWS-DISTRIBUTION.md). Never buy a certificate for this.

## CI (GitHub runners only)

* One workflow, `desktop.yml`: **a Linux lane (`ubuntu-24.04`) and a Windows lane (`windows-latest`)**, one run per branch at a time (`concurrency`, cancel-in-progress), triggered only by changes under `crates/`, `Cores/`, the desktop scripts and the workflow. Nothing here runs on the Mac, and the Apple and Android workflows are untouched.
* Each lane: build the shell, run its unit tests (gamepad mapping, resampler), build cores, **boot them headlessly** (`parlor --smoke`: picture not blank, audio reaches the resampler and ring with the right frame count, input changes the picture), launch the **real window** and save a PNG of it. Linux adds a virtual gamepad (`/dev/uinput`, `scripts/virtual-pad.py`) so the whole gilrs-to-port-0 path runs with no hardware, a PulseAudio null sink so an audio device exists, and Xvfb with Mesa software GL.
* Heavy builds are the cores (PPSSPP, Mupen64Plus-Next): they build only on release tags and in a manual `workflow_dispatch`, cached by core pin, one lane at a time. Per-push CI builds only the small cores. This matches the "one heavy lane" rule.
* QA: the Soren desktop QA route (GitHub runners plus containers, then the NAS VMs) applies as for Blip and Glint: a release-candidate pass on Windows 11 and a spread of Linux distros, not a daily run.

## Spike results (2026-12-03)

What `desktop.yml` proves on GitHub's runners (not the Mac):

| Check | Linux x64 (Ubuntu 24.04) | Windows x64 (windows-latest, MSVC) |
|---|---|---|
| Build shell + unit tests (6) | pass | pass |
| Core as `.so` / `.dll` | Bumper Bash and FCEUmm built | Bumper Bash built with the runner's MinGW gcc |
| Boot, picture | 320x240, 61 colours; NES 256x224 on bundled homebrew | 320x240, 61 colours (identical frame hash to Linux and the Mac) |
| Audio path | 4.0 s of audio resampled to 48 kHz with the exact frame count | same |
| Input reaches the game | picture differs with START held (both cores) | same hashes as Linux |
| Gamepad | virtual Xbox-class pad created through uinput; its START arrives on port 0 | subsystem initialises, 0 pads on a runner; mapping covered by unit tests (a virtual pad needs a driver on Windows) |
| Window | real eframe window under Xvfb with Mesa software GL; PNG of the window saved and checked | **fails on the runner: "egui_glow requires opengl 2.0+"** (no GPU driver, only the generic Microsoft OpenGL 1.1). Confirms risk 1. The step is non-gating; a window proof on Windows needs a software OpenGL (Mesa llvmpipe `opengl32.dll`) fixture, planned for phase 1 together with the fallback |
| Audio device | PulseAudio null sink so cpal opens a stream | runners have no output device; the headless ring path is what is gated |

The frame hashes matching across macOS, Linux and Windows for the same core and input is a useful side result: the picture path is deterministic across all three.

Also verified on the owner's Mac with the same crate (macOS is not a target, but the code is portable): window opened, game rendered with whole-number scaling, NES core smoke green.

## Risks and open questions

1. **GL on machines without a GPU driver** (RDP sessions, bare VMs): the generic Windows OpenGL 1.1 driver cannot run glow. Mitigation: detect, show a plain message, and offer a software-render fallback via ANGLE or Mesa llvmpipe bundled only if beta feedback shows it matters.
2. **egui accessibility and IME.** AccessKit covers screen readers on Windows and Linux at a basic level; CJK text input in the (few) text fields is the weak spot. Acceptable for a controller-first player; track it.
3. **Core builds on Windows** (MinGW makefiles are the least-maintained path in several cores). Each core is added to the Windows lane only after its smoke boot passes; a core that will not build stays Linux-only until it does and the listing says so.
4. **N64 licence decision** (GPL-2.0-only GLideN64) blocks N64 on desktop exactly as on Apple and Android.
5. **Flathub / Store policy review** of an emulator frontend: both accept emulators with no bundled games; the listing copy must stay in the quiet-legal style already agreed, with no console logos or trade dress and no mention of other platforms.
6. **Determinism across OS/architecture for netplay** is unproven until the golden-vector runs for Linux and Windows exist (phase 2).

## Phased plan

| Phase | Scope | Exit |
|---|---|---|
| **0 - spike (done)** | Host builds on Windows, egui shell plays a core with picture, audio and gamepad, CI on both OSes | This document, green `desktop.yml` |
| **1 - first beta (target `desktop-v0.1.0-rc.1`)** | Library screen with Recently played and the bundled homebrew starter pack; `parlor-import` (zip, CHD, cue/bin, m3u, multi-disc, `.md` sniffing); sharp-bilinear/scanline passes; save RAM, four state slots, auto-resume, last-frame cover; pause menu; full screen; keyboard + 8 pads with remapping; cores: mGBA (GB/GBC/GBA), FCEUmm, bsnes, Stella, ProSystem, Handy, PCE-Fast, Mega Drive core, PCSX-ReARMed, melonDS, our own arcade cores; Windows x64 zip + MSIX, Linux x64 tarball + AppImage; lock-free audio | Soren QA pass on Win 11 and three Linux distros, GitHub prerelease (draft until the owner publishes) |
| **2 - parity** | Netplay (Tether relay) with the same allow-list; cheats UI; RetroAchievements; mirror/Enter Space sync; arm64 for both OSes; Flatpak bundle and winget; rumble; shader presets from the JSON | Golden-vector netplay evidence for Linux and Windows; Flatpak and winget live |
| **3 - 3D and polish** | Desktop GL bridge (EGL/WGL) for N64 and PSP (and melonDS GL); optional JIT per core, measured; per-pad profiles; Flathub submission; signing programme; Store listing in nine languages | N64 and PSP homebrew boot with picture and audio in CI on a software-GL runner |

**First beta scope in one line:** 2D systems, the starter pack, the full import rules, save states and auto-resume, eight pads, full screen, on Windows x64 and Linux x64; netplay and the 3D cores follow in phases 2 and 3.

## Languages (Windows and Linux)

The window's own text lives in `crates/parlor-desktop/src/strings.rs` in the nine Parlor languages (en, de, es, fr, it, ja, ko, pt-BR, zh-Hans). The language is chosen from `--lang <tag>`, then `PARLOR_LANG`, then the system's preferred languages (Windows UI languages via `sys-locale`, `LC_ALL`/`LANG` on Linux); any Chinese maps to Simplified, Portuguese to Brazilian, and anything else to English. Japanese, Korean and Chinese need glyphs egui's built-in fonts lack, so `fonts.rs` adds an installed system font as a fallback (Yu Gothic or Meiryo, Malgun Gothic, Microsoft YaHei; Noto Sans CJK on Linux; `PARLOR_FONT` names a file to use instead). Tests: every language defines every key, tags match, English is the fallback. The Store listing is localized separately in `crates/parlor-desktop/msix/store/` (see its README). The manifest's `DisplayName` stays "Neon Parlor" in every language (a product name); its Description is English only, because per-language manifest strings need a `resources.pri` that `pack.ps1` does not build yet.

## The app on Windows and Linux (library, player, importer)

Status 2026-12-07: the Windows and Linux app is the same app as Apple's in structure. What is built:

- **`crates/parlor-import`**: the importer and the library on disk. Pure Rust, no platform code, tested on every platform (`cargo test -p parlor-import`). It reads `data/systems.json` (embedded) for extensions, cores and BIOS notes, and keeps Apple's folder layout (`ROMs`, `Covers`, `Saves/<UUID>.srm`, `States/<UUID>/...`, `Databases`, `System`) with the Game rows in `library.json` (Apple keeps them in SwiftData; the fields and upper-case UUIDs are the same). The data root is `PARLOR_DATA_ROOT`, else `%LOCALAPPDATA%\Parlor`, `$XDG_DATA_HOME/parlor`, or `~/Library/Application Support/Parlor`; `--data <dir>` overrides.
- **Library** (`library.rs`, `media.rs`, `looks.rs`, `theme.rs`): era-grouped shelf with media drawn from `data/system-looks.json` and the same outline tables as `MediaArt.swift` (`media_geom.rs` is generated from it), grid and list, search, system chips, favorites, recent, sort, edit and delete sheets, system pages, starter pack sheet. Navigation is controller first: d-pad or left stick moves, A plays, X edits, Y favorites, LB and RB change shelf; the keyboard mirrors it.
- **Player** (`emu.rs`, `player.rs`, `pad.rs`): core chosen by system (or the game's override) and found as `<core id>_libretro.dll|so` in `PARLOR_CORES`, `<exe>/cores`, `<exe>/../cores` or `build/cores/<os>`. Battery saves every 20 s and on exit, `auto.state` every 30 s and on exit with the `.loading`/`.earlier` crash guard, four slots, rewind and fast forward, `lastframe.jpg`. Hotkeys match Apple: F5 save, F7 load, F6/F4 slot, hold Tab fast forward, hold Backspace rewind, B jump back, F fast-forward toggle, F11 full screen, F12 screenshot, Esc the pause menu. The menu has resume, reset, states, rewind, fast forward, change disc, screenshot, core options (the core's own declarations), controllers (press-to-remap, per-model layouts in `settings.json`) and display (sharp, CRT, LCD, whole-number scaling, resume, rewind length).
- **Starter pack**: found through `PARLOR_STARTER`, a `starter` folder beside or above the program (the CI stage puts it at `<install>/starter`), or `Apple/Parlor/Resources/StarterPack` in a checkout.

Developer flags: `--data <dir>`, `--seed` (install the whole starter pack first), `--play <title or starter id>`, `--open menu|options|controls|display|info|edit|starter`, `--shot out.png --shot-after N` (frames when playing, UI ticks otherwise), and the older `--core C --rom R` bare mode. CI screenshots: `library-*.png` and `menu-*.png` in the `desktop` workflow artifacts.

**Integration with the cores lane**: the app needs only the `cores/<id>_libretro.dll|so` layout beside the program (ids from `data/systems.json`), the `starter/` folder in the package, and the existing host GL bridge for cores that render in hardware (the app calls `parlor_host::Host` exactly as the spike did).

**Round two (2026-12-08)**: cheats (`cheat.rs`; the host exposes `set_slot`, `clear_all`, `supported_system`; codes come from libretro-database on request through `http.rs`, which uses the rustls via `ureq` (bundled web roots; the Windows runner's Schannel could not verify the relay)), wording in nine languages (`i18n.rs`; add a screen's text by adding a row), keyboard blocks for players 1 to 4 (`player.rs`: P1 arrows Z X A S Q W E R, Enter, Shift; P2 I J K L M N , . U O Y P; P3 T D G H V C ; 1 2 3; P4 the digits 8 5 4 6 9 7 0 - ` =), a disc list, `neonparlor://seat` links (`link.rs`; the MSIX manifest registers the scheme and the Linux package ships `linux/parlor.desktop`; other neonparlor links are recognised and answered with a notice). Windows screenshots need a software OpenGL: the workflow drops MSYS2's Mesa `opengl32.dll` (llvmpipe) beside a copy of `parlor.exe` for the screenshot steps only.

**Round three**: RetroAchievements, netplay rooms and the shader pass are in the app.

- **RetroAchievements** (`ra.rs`, `achievements.rs`): the rcheevos shim already compiled into `parlor-host` (`parlor_ra.c`, no networking) is driven through `extern "C"` from the desktop; the HTTP callback runs on `ureq` worker threads and answers with `phra_http_complete`. Core memory is served to rcheevos through `ph_core_memory`, which accepts the desktop's sentinel core pointer and the attached `Host` (`ffi_cheevos::attach_desktop_host`). Sign-in is on the library's **Account** button: the password goes to rcheevos once and is never stored; the token is kept in the OS credential store (`keyring`: Windows Credential Manager, the Secret Service on Linux through the pure-Rust zbus backend, so there is no libdbus dependency) and the user name in prefs. Hardcore is a pref; while a game with a set is loaded it refuses loading states, cheats and rewind in the emulation thread (`Handle::hardcore_active`), skips auto-resume and resets the game when it turns on. Unlocks, leaderboard submissions and completion are toasts with the badge picture; the pause menu has an **Achievements** page with the set, points and rich presence. Not ported from Apple: the HTTP response cache, the offline outbox, and the `.ra` state sidecars (an offline unlock is retried by rcheevos itself until the app closes).
- **Netplay rooms** (`relay.rs`, `roster.rs`, `room.rs`, `netcode.rs`, `friends.rs`): a `tungstenite` WebSocket (rustls with ring, webpki roots) on its own thread speaks the Tether relay protocol (welcome, join, rename, leave, msg; reconnect with backoff). `roster.rs` is the host-owned roster and the `k:"pl"` control messages ported field for field from `NetplayWire.swift` and `RosterLogic.swift`; `room.rs` is `NetplayModel.swift` without the window (host or join, hello, ready, couch seats, start, refusals, reconnect keeps the seat); `netcode.rs` steps the core on the emulation thread with `parlor_netplay::Session` over `HostSim`, so the pad, rewind, save and cheat commands are refused during a match (no save file is read or written, game id empty, resume and rewind off). The window has **Play with friends** in a game's menu (greyed with the reason when the core is not allowed), **Join a friend's game** in the library, the room sheet (code, invite link, `neonparlor://room?c=CODE` link, QR via `qrcode`, roster with seats and ready marks, couch seats, rename, Start) and a ping and "waiting" chip over the game. `neonparlor://room?c=CODE` (and `join`) and a pasted `https://.../parlor/?c=CODE` open the join flow; the relay is `PARLOR_RELAY` or the shared Worker.
  - **Which cores**: only cores the allow-list marks `verified` (today Bumper Bash) are offered on desktop, because the golden vectors for the other cores were produced on Apple builds and nothing proves the MinGW and gcc builds of the Windows and Linux cores identical to them. A table of mixed devices follows `Allowlist::check_peers` as on Apple; the platform strings are `windows-x64`, `windows-arm64`, `linux-x64`, `linux-arm64`.
  - **Tests**: `room::tests::two_peers_play_a_match_through_the_relay_protocol` runs host and guest through a local relay (`testrelay.rs`, the real wire frames over a real WebSocket) with the real room, roster and session and a toy game, 300 frames with rollbacks, and compares the confirmed-frame hashes. `parlor --net-selftest host|join` plus `scripts/ci-netplay-selftest.sh` run the same through the **deployed relay with the original Bumper Bash core**, one process per peer (cores are process-global); the CI step compares both peers' hashes.
  - **Not done**: hosting and joining **remote seats** (`parlor-remote`, a browser or phone driving the host's picture over WebRTC with encoded video). The desktop has no video encoder or WebRTC glue yet, so `neonparlor://seat` still opens the seat page in the browser as a guest only and nothing in the app hosts a seat. Cross-play with Apple, Android and browser guests relies on the shared wire format and the `verified` rule; it was exercised only desktop to desktop here.
- **Shader chain** (`shader.rs`): CRT glow and LCD grid are a fragment shader drawn by an egui paint callback over the game's own texture (CRT: horizontal bloom, scanline beam profile, aperture-grille triads when the output is dense enough, vignette; LCD: cell gutters with a faint floor). It needs OpenGL 3.3; when the program cannot be built the first callback turns the chain off and the old overlay shapes are drawn instead. `--filter crt|lcd|sharp` sets the filter for one run (CI screenshots `crt-*.png`, `lcd-*.png`).

**Still to do on Windows and Linux**: remote-seat hosting (above), the Flash system when it lands (nothing in the app hard-codes the system list: shelves, chips, importer and core choice all read `data/systems.json` and `data/system-looks.json`), golden-vector evidence for Windows and Linux builds of the other cores (so they can leave the `verified`-only rule), RetroAchievements' offline outbox and HTTP cache, and a native-speaker pass over every string added in rounds two and three (all translations in `i18n.rs` are machine-written).
