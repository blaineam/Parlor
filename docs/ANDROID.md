# Parlor on Android: architecture decision record

Status: **Phase 0 spike running** (see "Spike results"); everything else below is the plan. Context: [DESIGN.md](DESIGN.md) section 2 (architecture), phase 6 (Android and web guests), [CORES-LICENSING.md](CORES-LICENSING.md), [NETPLAY.md](NETPLAY.md), [SKINS.md](SKINS.md), [BRAND.md](BRAND.md). Build steps: [../Android/README.md](../Android/README.md).

Constraints carried over from the Apple app and the owner: free, open source (AGPL-3.0-or-later), **no infrastructure of ours**, no accounts, no analytics, offline first, no bundled commercial content, no yellow/gold accents, original name until the placeholder is settled.

## Decisions at a glance

| Area | Decision |
|---|---|
| UI | Kotlin + Jetpack Compose (Material 3 only as a component base; the look follows BRAND.md, not stock Material). Single-activity app, `minSdk 26`, `targetSdk` current. |
| Core host | The **same Rust crate** `crates/parlor-host` (libretro frontend, rcheevos, cheats, netplay adapter), cross-compiled to `aarch64-linux-android`. Spike: C JNI shim over the existing C ABI (`parlor_host.h`). Target: UniFFI (Kotlin bindings) generated from the same Rust API the Swift side uses. |
| Cores | One `lib<id>_libretro.so` per core per ABI in `jniLibs/`, `dlopen`ed from `nativeLibraryDir`. `arm64-v8a` is the only shipping ABI. `x86_64` only for CI/emulator images on Intel hosts, never shipped. |
| Video | GLES 3.0 presenter for software-framebuffer cores (texture + fragment shader), shader presets as GLSL ports of the Metal passes. HW-render cores (N64, PSP, melonDS GL) get an EGL/GLES context handed to the core, Vulkan later. |
| Audio | Spike: `AudioTrack` low-latency, blocking writes pace the emulation thread. Target: AAudio through Oboe (exclusive/low-latency, MMAP) with the Rust resampler and dynamic rate control shared with Apple. |
| Input | `InputDevice`/`KeyEvent`/`MotionEvent` for up to 8 pads mapped to libretro ports, Compose touch overlay rendering the **same `.parlorskin` JSON** as Apple (spike has a parser and renderer for the v1 subset), hotkeys by keyboard and pad chords. |
| Storage and import | Storage Access Framework only (`OpenDocument`, `OpenDocumentTree`, persisted URI grants). No `READ/WRITE_EXTERNAL_STORAGE`, no `MANAGE_EXTERNAL_STORAGE`. |
| Netplay | Reuse `crates/parlor-netplay` unchanged. New small **Kotlin `RelayClient`** speaking the Tether relay protocol over OkHttp WebSocket; transport option A from NETPLAY.md (batched inputs through the relay) first, WebRTC later. |
| Sync | **No CloudKit.** v1: export/import a bundle (ZIP of saves, states, library JSON) through SAF (works with Drive, Nextcloud, any DocumentsProvider), plus optional "sync folder" mode that mirrors saves into a user-chosen SAF folder. Own-cloud sync is out of scope for v1. |
| Distribution | GitHub Releases signed APK (primary), F-Droid, optionally Google Play as a free app. No paid listing, no Play Console account is required for the first two. See "Distribution". |

## 1. UI: Kotlin + Compose

Reasons: the owner ships Compose elsewhere (build cache already warm on this Mac), Compose draws the touch skin and library grid naturally, and it is the only UI stack that gets TV and foldable layouts cheaply. Alternatives rejected: Flutter/KMP-Compose-Multiplatform for the player (extra renderer between us and the GL surface, and the Apple UI is already SwiftUI), a C++/NDK-only app (no store-quality UI), web-view shells (latency, input).

Shape of the app (mirrors the Swift layers in DESIGN.md section 2):

```
Compose UI: Library · Player · Skins/Touch · Controllers · Settings · Netplay · Achievements
Kotlin services: LibraryStore (Room or flat JSON) · SaveStore · ArtworkService · SkinStore · CheatStore
                 RAClient (HTTP only; hashing and rc_client are in Rust) · RelayClient · SyncBundle
Rust ParlorHost (parlor-host) via JNI/UniFFI: libretro frontend, rcheevos, cheats, netplay Session, resampler
Cores: lib<id>_libretro.so (C/C++ libretro, one per core)
GLSurfaceView/EGL presenter · AAudio/Oboe · InputDevice
```

Leanback/Android TV (`LEANBACK_LAUNCHER` is already in the manifest) is a stretch goal that falls out of controller-only play; not a v1 gate.

## 2. Rust host over JNI / UniFFI

* `parlor-host` already exposes a C ABI (`ph_*`, `pn_*`, `ra_*`). It compiles for Android with only the NDK's clang (the `cc` crate builds rcheevos); `scripts/build-host-android.sh` produces `libparlor_host.a`, and the NDK CMake build links it into `libparlor_jni.so` together with `parlor_jni.c`.
* **Spike choice: hand-written C JNI shim** (about 100 lines). It proves the ABI works unchanged and keeps the loop in one place. **Target choice: UniFFI** (Mozilla, MPL-2.0 tooling, output is ours) generating Kotlin from a `#[uniffi::export]` surface that the Swift app can adopt at the same time (the design doc already names "UniFFI/cbindgen"). Reasons to move: typed errors, callbacks for events (achievement unlocked, netplay roster), no hand-maintained header drift. Until then `parlor_host.h` stays the source of truth and the shim must be updated with it.
* Threading: one **emulation thread** owns the `PHCore` (cores are process-global C with callbacks lacking user data, as the host crate documents). The GL thread only sees frames through a double buffer; the UI thread sends input masks through atomics. Same model as the Apple host.
* Panics: the host builds with `panic = "abort"`; JNI never unwinds through Rust. (Note: the host crate's `[profile.release]` is declared in the member crate, which Cargo ignores with a warning; moving it to the workspace root would turn LTO and `codegen-units = 1` on. That is a repo-wide change, listed in the owner decisions below, not made here.)
* No JIT/W^X impact on the host itself.

## 3. Cores per ABI

* Built from the same pinned sources as Apple (`scripts/core-recipes.sh`, `shippable-cores.txt`), with `scripts/build-core-android.sh` as the Android driver (CMake with the NDK toolchain file for mGBA; Makefile cores use the NDK clang through `CC`/`CXX` and `platform=android`-style targets, which libretro's Makefiles mostly already have). Only cores in `shippable-cores.txt` may be packaged (same rule as `embed-cores.sh`).
* Packaging: `app/src/main/jniLibs/arm64-v8a/lib<id>_libretro.so`, `packaging.jniLibs.useLegacyPackaging = true` so the files are **extracted** to `nativeLibraryDir` and can be `dlopen`ed by absolute path (the host's API takes a path). Without extraction (the default since AGP 3.6 / Android 6 when `extractNativeLibs=false`) libraries are mapped from the APK and have no path; we can switch later by loading by soname if APK size or install time matters. APK size budget: each core is 0.5-6 MB stripped; wave 1 is roughly 25-30 MB per ABI.
* Android requires apps targeting API 35+ on 15+ devices to support **16 KB pages**: the JNI library is linked with `-Wl,-z,max-page-size=16384`; cores built with NDK r27+ and `-DANDROID_SUPPORT_FLEXIBLE_PAGE_SIZES=ON` (r27 flag) are 16 KB-aligned too. The spike's cores use r27 defaults; verify with `zipalign -P 16 -c` in CI.
* Play delivers cores inside the AAB (base split, or Play Feature Delivery install-time modules if the size cap ever bites). F-Droid builds everything from source (the recipes already pin commits, which suits reproducible builds).
* **No downloaded executable code.** Cores ship in the APK; this is both the iOS rule and Google Play's policy against loading code from outside the app.

## 4. Rendering: GLES3 first

* Software-framebuffer cores (every wave-1 core except possibly PS1 hardware paths) hand the host a BGRA frame. The spike uploads it with `glTexSubImage2D` (RGBA, swizzled in the shader because GLES has no portable BGRA format) and draws a full-screen triangle strip with a **sharp-bilinear** fragment shader (the GLSL twin of the Metal pass). At 160x144 to 1920x1080 this is far under a millisecond on any GLES3 phone. Presented through `GLSurfaceView`, vsync-driven.
* Shader pipeline: port the Metal passes (integer/sharp-bilinear, scanlines, LCD grid, CRT mask, colour correction) to GLSL ES 3.0. Presets are the same JSON as Apple. A pass chain renders into FBOs; run through `AGSL` (`RuntimeShader`, API 33+) only for UI effects (it cannot sample a core texture at game rate as cheaply as a plain GL pass, and it is not available below 33).
* HW-render cores (libretro `RETRO_HW_CONTEXT_OPENGLES3`/`VULKAN`): create a shared EGL context, give the core the `get_current_framebuffer`/`get_proc_address` callbacks, composite its FBO through the same pass chain. This is the Phase 5 item, same as Apple, and Android is the easier platform here (native GLES/Vulkan, no translation layer).
* **Vulkan later:** `ANativeWindow`/`AHardwareBuffer` swapchain only when a core needs Vulkan (PPSSPP, Dolphin-class). Not on the v1 path.
* Frame pacing: audio clock drives emulation (below); `Choreographer`/vsync presents the newest frame. 90/120 Hz panels: present at refresh, emulate at core rate; optional `Surface.setFrameRate()` hint to 60 Hz for exact-rate cores to avoid judder.

## 5. Audio

| Option | Latency | Notes |
|---|---|---|
| `AudioTrack` (Java) `PERFORMANCE_MODE_LOW_LATENCY` | ~40-80 ms typical on mid-range, better on Pixel | Simple, works everywhere, what the spike uses |
| **AAudio via Oboe** (Apache-2.0) | ~10-30 ms (MMAP path on supported devices) | Target. Oboe falls back to OpenSL ES on API 26 devices with AAudio quirks. Callback-driven, so the resampler pulls from the host ring buffer |

Decision: spike on `AudioTrack` (zero native deps), move to Oboe in the polish phase. The Rust ring buffer, resampler and dynamic-rate-control from DESIGN.md 2.3 are shared, so Oboe only provides the output callback. Bluetooth sinks add 100-200 ms regardless; the Bluetooth latency-compensation option from Apple applies unchanged.

## 6. Input

* **Controllers:** `KeyEvent` + `MotionEvent` from `InputDevice` (the framework `GameController` equivalent). Up to **8 pads** are assigned to libretro ports in connection order, with per-port override UI. The spike maps the RetroPad layout (Android's bottom button `BUTTON_A` is RetroPad B), hat/left stick to the D-pad, triggers to L2/R2, and a keyboard fallback (arrows, Z/X, Enter, Right Shift; F5/F7 save/load state, Tab fast-forward). Rumble: `VibratorManager` per device (API 31+). Motion: `SensorManager` for cores that ask.
* **Touch overlay = the same skin format.** `Skin.kt` parses `skin.json` v1 and `SkinGeometry` reproduces the uniform-fit + anchor rules of SKINS.md; the overlay draws and hit-tests the controls (circle/roundRect/capsule, D-pad with centre dead zone, per-finger tracking so sliding from button to button works). A built-in Slate skin ships as `assets/skins/slate-gb.json`. Remaining v1 work: `hitExtend`, sticks, asset layers (PDF is not decodable on Android: convert to vector drawable/PNG at import, or accept PNG/SVG-only skins on Android), haptics via `HapticFeedbackConstants`, the dual-screen layout, `.deltaskin` import (clean-room parser, same legal posture as DESIGN.md 2.5).
* **Hotkeys:** physical keyboard keys and a controller chord (Select + a face button) for save/load/FF/menu; touch skins already carry action inputs.
* Android TV / Chromebooks: keyboard and pad paths cover them; mouse as pointer for DS touch is a later add.

## 7. Saves, states, resume

Identical model to DESIGN.md 2.6, stored under `Context.filesDir/saves/<game>/` (internal storage: no permission, removed on uninstall, included in none of Android's backups because `allowBackup="false"`; users export through the sync bundle below).

* Battery saves (SRAM/memory cards) are written on pause/exit and every N minutes; the host's `ph_sram_read/write` is already wired in the spike (`<rom>.srm`).
* **Save states**: slots plus an **automatic state on background** (`onPause`) and on stop, restored on next launch ("resume where you left off"). The spike writes `<rom>.auto.state` and slot files; the state header with core build version from the Apple design still needs adding so states are refused/migrated across core updates.
* Process death: Android can kill a backgrounded process any time; the autosave in `onPause` is the contract (never rely on `onDestroy`).

## 8. Library and import (SAF)

* Import with `ACTION_OPEN_DOCUMENT` (single and multiple) and `ACTION_OPEN_DOCUMENT_TREE` for a ROM folder; **persist the URI grant** (`takePersistableUriPermission`) and rescan the tree with `DocumentsContract` (the `DocumentFile` helpers are too slow for large trees). Copy-in is the default for portability (small files); "keep in place" for big discs/CHD, reading through `ParcelFileDescriptor` and `/proc/self/fd/N` for cores that need a path (`need_fullpath`; mGBA and most 8/16-bit cores load from memory).
* No broad storage permission is requested, which keeps the Play data-safety form trivial and F-Droid clean.
* Detection, hashing, RDB identification and `.m3u`/CHD handling are the shared Rust pieces from DESIGN.md 2.8; zip/7z extraction in Rust (no Java zip for 7z).
* Library UI: grid/list/shelf from DESIGN.md 2.8, with Compose lazy grids, and a generated placeholder cover for every game so offline looks designed.

## 9. Metadata and artwork

Same policy as Apple: libretro-database RDBs (CC-BY-SA, attributed) fetched on demand, thumbnails fetched on user action from libretro-thumbnails, never bundled, optional ScreenScraper account, user replace-art from the system photo picker (`PickVisualMedia`, no permission). The only Android-specific part is the HTTP client (`HttpURLConnection` or OkHttp) and adding the `INTERNET` permission, which the spike omits on purpose.

## 10. RetroAchievements and cheats

Both are shared Rust (`ffi_cheevos.rs`, `cheats.rs`, rcheevos vendored and compiled by `build.rs`; verified to cross-compile for `aarch64-linux-android` in this spike). Android supplies what the host asks for: HTTP (the shim's `ra_http` callback through OkHttp on a background executor), a secure place for the token (Android Keystore + `EncryptedFile`/DataStore), and the UI (Compose). Hardcore mode rules are enforced in Rust, so they cannot drift between platforms. The user-agent rule from DESIGN.md 2.10 applies (`Parlor/<ver> (Android) rcheevos/<ver>`).

## 11. Netplay via Tether

* **TetherKit has no Android client**, and does not need one: the relay protocol is small JSON over a WebSocket (`Tether/relay/README.md`): `GET /api/new` for a code, `/ws/<CODE>`, server messages `welcome/join/rename/leave/msg`, client messages `name` and `msg {data, to?}`, limits 8 peers, 16 KB per message, 40 msg/s per peer.
* Write a `RelayClient` in Kotlin (about 150 lines on OkHttp's `WebSocket`, `kotlinx.serialization` or `org.json`) exposing a `Flow` of events and `send(text, to)`. The **Session engine is `crates/parlor-netplay`** through the existing `pn_*` ABI: Kotlin shuttles the opaque strings between `drain_out`/`handle` and the socket, exactly like the Swift `Netplay` layer and the browser guest. Result: an Android phone is a normal Parlor peer in a lobby with iOS, macOS and web players.
* Invite links `https://tether-relay.wemiller.workers.dev/...#secret` open the app through **Android App Links** (`intent-filter` with `autoVerify` and an `assetlinks.json` hosted on the relay Worker, which is free and already ours) or fall back to the browser guest page.
* Determinism: cross-platform play is limited to the allow-list (`allowlist.json`); `verified` cores only when an Android peer meets a non-Android one. The Android CI job runs the same synctest and golden-hash vectors on `aarch64-linux-android` (an arm64 emulator or device is enough) before a core is marked verified for Android; AArch64 Android and AArch64 Apple share FP semantics at the ISA level, but the libm differences (bionic vs Apple libm) are exactly the `pow` 1-ulp trap DESIGN.md warns about, so nothing is assumed.
* Needs the `INTERNET` permission only; no `ACCESS_NETWORK_STATE` required. Optional Wi-Fi LAN mode later via `NsdManager`.
* WebRTC (NETPLAY.md option B) on Android: libdatachannel (MPL-2.0) builds with the NDK, or the prebuilt `org.webrtc` AAR; decide with the Phase 3 spike results, not now.

## 12. Sync without CloudKit

| Need | v1 | Later |
|---|---|---|
| Move saves/states/library to a new phone or another platform | **Export bundle / import bundle** (ZIP: `saves/`, `states/`, `library.json`, `settings.json`) through `ACTION_CREATE_DOCUMENT` / `OPEN_DOCUMENT`; the user picks Google Drive, Nextcloud, Files, USB, whatever has a DocumentsProvider | Same bundle format shared with the Apple app so iOS to Android moves work |
| Ongoing backup | Optional **sync folder** (`OpenDocumentTree`): the app mirrors SRAM and the auto-state there on exit, newest-wins, keep both for SRAM conflicts (same policy as Apple) | Syncthing/Nextcloud users get real sync for free by pointing the folder at their client |
| ROMs | The user's own folder (SAF) | -- |
| Cross-platform live sync with Apple | **Not v1.** CloudKit has no Android client of ours worth building (CloudKit JS needs a web sign-in and an API token); do not promise it | A user-owned WebDAV/S3 endpoint is the only no-infrastructure candidate |

Android's own Auto Backup is disabled (`allowBackup="false"`): save data can include user-owned ROMs' state and should leave the device only by explicit user action. Say plainly in the UI that v1 sync is manual.

## 13. JIT, W^X and which cores run

* Android **allows anonymous executable memory** for normal apps (ART itself does it), so dynarec cores can work, unlike iOS. The restrictions are different: since `targetSdk 29` an app cannot `exec` or `dlopen` files from its **writable** data directories (W^X on app-private storage), which is why cores are packaged as JNI libs and loaded from the read-only `nativeLibraryDir`. Anything downloaded at runtime (core updater, "Online Updater") is therefore a non-starter and also violates Play policy; the app never does it.
* Hardened devices and some OEM profiles may deny `PROT_EXEC` mappings (rare on phones, seen on a few kiosk/enterprise builds): the host must fall back to the interpreter, and every dynarec core needs a runtime switch. Build cores with both paths; default to dynarec on Android where measured faster and verified.
* Estimates for a **mid-range arm64 phone** (Snapdragon 6/7-series or Dimensity 7000-8000 class, 2022+). These are expectations from the cores' own performance profiles and the Apple measurements, not Android measurements; each row is checked in Phase 1 on a real device:

| Core | Expectation | Notes |
|---|---|---|
| fceumm, stella, prosystem, handy, pce_fast, gearsystem, clownmdemu | full speed with huge headroom | all software, trivial CPU |
| bsnes (balanced), mgba | full speed | bsnes performance profile may need `balanced`; mGBA 3-8% of one big core |
| pcsx_rearmed (PS1) | full speed with dynarec ARM64 or NEON GPU; interpreter marginal on little cores | GL renderers optional |
| melonDS (DS) | 60 fps most titles with JIT on a 7-series or better; interpreter not recommended | dual-screen skin layout needed |
| mupen64plus-next / PPSSPP | GPU-bound; mid-range is mixed, upper mid and flagship fine | HW-render path (Phase 5) |
| BlastEm | clean-license Genesis; cycle-accurate but fine on arm64 | needs the licence validation noted in DESIGN.md |

Thermals and big.LITTLE: pin the emulation thread to the big cores where permitted (`sched_setaffinity` is restricted; use `PerformanceHintManager` on API 31+/`setThreadPriority`) and offer a "sustained performance" window mode (`Window.setSustainedPerformanceMode`).

## 14. Distribution

The owner does **not** want a Play Console account listing a public address for a paid-app/trader profile, and the app is free and open source, so:

1. **GitHub Releases (primary).** A signed release APK (and AAB for anyone who wants one) from a GitHub Actions run, with SHA-256 and a SLSA-style provenance note. Users sideload, or install through **Obtainium** (points at the Releases feed and auto-updates; no store needed). Signing key: a release keystore owned by the owner and kept off the repo; document the APK signing-certificate fingerprint in the README so users can verify it.
2. **F-Droid.** AGPL app, no proprietary dependencies, no tracking, permissions: none dangerous. Needs a metadata file in `fdroiddata` and a reproducible build recipe; F-Droid builds from source with its own signing key unless the project opts into reproducible builds with the upstream signature. Constraints to respect: no non-free dependencies (Oboe, OkHttp, UniFFI, Compose are all FOSS), no Google Play Services, anti-features flags (`NonFreeNet` does not apply to our own Worker relay; RetroAchievements is a third-party service the user opts into: declare it). The cores are built from source in the same recipe, which F-Droid wants.
3. **Google Play (optional, owner decides).** Possible as a **free app**; during registration the developer must answer the DSA trader question. A free, non-commercial app can be declared **non-trader**, in which case the public address and phone shown on the listing are not required (the owner must be a person not acting for a trade/business purpose; this is the owner's call and declaration, not ours). Personal developer accounts also have a closed-testing requirement before production (a set number of testers for a set period; check current numbers when/if the owner decides). Emulators are allowed on Play, but the policy does not allow downloading executable code and expects the same hygiene as the App Store (no ROM search or sharing, copyright takedown contact). This is optional and last.
4. **Other free channels:** IzzyOnDroid (F-Droid-compatible repo that tracks GitHub Releases, quick to add), a self-hosted F-Droid repo on GitHub Pages (static files, still no infrastructure of ours).

**Developer verification (needs checking before release).** Google announced in 2025 that Android would require apps on **certified devices** to come from **verified developers** (identity registered, package name + signing key registered), phased in from 2026 (first in a handful of countries, wider in 2027), with an "advanced flow" for experienced users to install unverified apps and a free limited-distribution path for students/hobbyists. This affects sideloaded and third-party-store APKs; F-Droid has publicly opposed it. ⚠ I could not re-read the final rules from here (no network research was done in this session); before first release, read the current Android Developers Verification page and decide whether the owner registers (free account, identity check, no public listing) so GitHub Release APKs keep installing normally. This is an owner decision and a documentation task; it does not change the architecture.

## 15. Quality bar and CI

* Same bar as Apple: designed empty states, no yellow/gold, TalkBack labels for every control (the touch overlay needs semantics per button), reduce-motion and font scale respected, localization in the same 9 languages (Android string resources, generated from the shared catalog when one exists).
* CI (GitHub Actions, free for public repos): `cargo test` on host, cross-compile `aarch64-linux-android`, build cores, `./gradlew assembleRelease lintRelease`, `zipalign -P 16 -c`, instrumented smoke test on an arm64 emulator (launch, load the bundled homebrew, assert frames > N and audio underruns == 0), then the netplay synctest/golden vectors as a job on the same emulator.

## 16. Risks

1. **Fragmentation:** thousands of GPU/driver combos. Mitigation: GLES3-only shader subset, a "safe renderer" switch (nearest sampling, no FBO passes), and keeping HW-render cores to Phase 5.
2. **Audio latency/glitches on cheap devices:** Oboe, adjustable buffer, underrun counter in the HUD (the spike already logs it).
3. **Sideload policy drift** (developer verification, Play Protect warnings for unknown APKs): GitHub Releases + F-Droid + verification registration option; track Google's rollout.
4. **Cores on Android bionic:** a few cores assume glibc extensions (`fmemopen`, `iconv`, threads). The shim approach used on Apple (patch-free) has to be re-proven per core; mGBA works unchanged.
5. **AGPL + Play:** AGPL is compatible with Play distribution for first-party code; the Apple-style "distribution grant" in CONTRIBUTING.md should be extended to cover Play if the owner opts in (lawyer pass, same as the App Store).
6. **16 KB page sizes** and `targetSdk` bumps arrive yearly; CI must pin NDK and check alignment.

## Spike results

Run on 2026-12-02 on an **arm64 Android 15 emulator** (AVD `google_apis/arm64-v8a`, API 35, headless, `-gpu host`) on Apple Silicon; no physical device was attached, so there are **no phone performance numbers yet** (the emulator runs arm64 code natively, so core CPU cost is representative but GPU/audio-latency are not).

![Tobu Tobu Girl running on the Android spike](assets/android/spike-portrait.png) ![Resume after force-stop](assets/android/spike-resume.png)

| Check | Result |
|---|---|
| Rust host cross-compiles (`aarch64-linux-android`, NDK r27, includes rcheevos C and netplay crate) | Pass, 6 s incremental; `libparlor_host.a` linked into `libparlor_jni.so` |
| mGBA (libretro pin `1cf9aba`) built as an Android `.so` | Pass, unmodified source, CMake + NDK toolchain, stripped |
| `./gradlew assembleDebug` | Pass, 59 s cold; APK about 10 MB (arm64-v8a only, one core) |
| Core load, AV info | Loads from `nativeLibraryDir`; 160x144, 59.73 fps, core audio 131072 Hz (the host's resampled rate), aspect 1.111 |
| Video | GLES3 sharp-bilinear shader draws frames; correct colours (BGRA swizzle) |
| Audio | `AudioTrack` low-latency, blocking writes pace the loop; **0 underruns** over several minutes of play (sound output on a headless emulator is a null sink, so audibility was not verified by ear) |
| Pacing | 1113 frames in the first ~19 s of play (about 60 emulated fps); presented frames lag emulated frames (about 75 %) because the emulator's virtual GPU, not the core, is the bottleneck: the GL thread only presents on vsync |
| Touch | Start and A on the Slate skin (parsed from `skin.json`) took the game from the title to gameplay |
| Gamepad | Code path written (`Controllers.kt`), **not exercised**: no pad was attached to the emulator |
| Save state size | 202,816 B for a GB game, identical to the iOS measurement |
| SRAM + auto-state + resume | Pass: after Home + force-stop the app relaunched into the same gameplay (`resume rc=1`) |
| SAF "Open" | Wired (`OpenDocument`), not exercised on the emulator |
| Permissions requested | None (no INTERNET yet) |
| Adaptive icon | Gather mark (petals + cream core) on the dark indigo field; no yellow/gold |

Blocked / not done in the spike: physical device run, gamepad test, x86_64 build (only arm64 emulator images exist on this host), Oboe, any second core, netplay client, shader presets, release signing, F-Droid metadata, 16 KB page-size verification with `zipalign -P 16`.

## Owner decisions (Android)

| # | Decision | Recommendation |
|---|---|---|
| A1 | Distribution order and whether to ever list on Google Play | GitHub Releases + F-Droid/IzzyOnDroid first; Play only if friends ask, as free + non-trader |
| A2 | Register with Google developer verification (free) so sideloaded APKs keep installing | Yes once the rules are final; costs nothing, no public listing |
| A3 | Release signing key: create and store (offline backup) | Create a dedicated Parlor Android key; never reuse the Scripture Alone upload key |
| A4 | Application id | `com.blainemiller.parlor` (matches Apple); change together with the app name |
| A5 | Move `[profile.release]` to the workspace `Cargo.toml` (turns on LTO for every platform) | Yes, as a separate repo-wide change |
| A6 | Cross-play between native Android and Apple before mGBA/stella/genesis cores pass the sync-test | Keep blocked per allow-list; Android adds no new exception |
