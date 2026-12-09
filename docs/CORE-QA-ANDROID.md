# Core QA: Android (arm64-v8a)

Session B of the Android beta plan ([ANDROID-LAUNCH.md](ANDROID-LAUNCH.md) section 6). Run 2026-12-03 on an **arm64 Android 15 emulator** (AVD `haven_phone`, API 35, headless, swiftshader GPU, Apple Silicon host under heavy load: load average 250). The emulator executes arm64 natively, so these are core-CPU numbers for a loaded desktop CPU, **not phone numbers**; a real mid-range phone pass is still owed (ANDROID.md section 13).

## Build

```bash
scripts/build-core-android.sh <core-id> [arm64-v8a|x86_64]   # -> Android/Parlor/app/src/main/jniLibs/<abi>/lib<id>_libretro.so
scripts/check-android-16k.sh                                  # every .so: all LOAD segments aligned >= 0x4000
scripts/build-host-android.sh arm64-v8a && scripts/android-smoke/run.sh   # per-core smoke on a running emulator/device
```

* NDK r27.1 clang, `platform=unix` Makefiles through a flag-cleaning shim (drops `-lrt -lpthread -fopenmp --no-undefined`, adds `-fPIC -Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384 -static-libstdc++`), then `llvm-strip --unneeded`. mGBA: CMake (as in the spike). Parlor Arcade cores: `Cores/<id>/<id>.c` with `-Wall -Wextra -Werror`.
* **The script fails the build and deletes the `.so` if any LOAD segment is aligned below 16 KB.** All 14 pass; `check-android-16k.sh` agrees. (`zipalign -P 16 -c` needs the final APK; that stays in the android-shell CI job.)
* **Reproducible:** upstream commits are pinned in `scripts/android-core-pins.txt` (the Apple recipes still track `HEAD`; at the time of this run the macOS dylibs were built from the same SHAs). Only cores in `shippable-cores.txt` build.
* **C++ cores link libc++ statically** (`-static-libstdc++`). Without it five cores need `libc++_shared.so`, which the app would have to ship and which `dlopen` by absolute path does not find. Cost: well under 1 MB per C++ core (gearsystem 0.43 -> 1.14 MB is the worst case). No NEEDED entries other than `libc`, `libm`, `libdl`.
* PS1: `DYNAREC=0` (`DRC_DISABLE`), `HAVE_CHD=1` (libchdr + miniz compiled in, `-DHAVE_CHD`), `-DTVOS` from the Apple recipe kept (skips the ptrace hack), `GPU_UNAI`. Dynarec/lightrec is a later option (Android allows JIT; ANDROID.md section 13).
* Genesis default is **ClownMDEmu** per the registry (BlastEm is not built: 22 MB).

## Status and numbers

Smoke = `scripts/android-smoke/ph_smoke.c` linked to `libparlor_host.a` (the same Rust libretro frontend and C ABI as `parlor_jni.c`): `ph_open` (dlopen), `ph_load`, 600 frames with Start taps, then asserts a non-blank frame, audio produced, `serialize`/`unserialize` round trip. `x realtime` is emulated frames per wall second over the core's own fps, with no video/audio output and with the emulator host loaded, so it is a lower bound.

| Core | Systems | License | `.so` (MB, stripped) | ROM (freely licensed) | Base res | Core fps | Run fps | x realtime | State bytes | Result |
|---|---|---|---|---|---|---|---|---|---|---|
| fceumm | NES | GPL-2.0-or-later | 4.31 | Showcase `rhde.nes` | 256x240 | 60.10 | 2553 | 42.5 | 21,958 | PASS |
| stella | Atari 2600 | GPL-2.0-or-later + BSD-3 | 5.79 | Showcase `2048.bin` | 320x228 | 60.00 | 1041 | 17.4 | 1,216 | PASS |
| prosystem | Atari 7800 | GPL-2.0-or-later, **Pokey.c LGPL-2.0-only** | 0.19 | Homebrew `prism.a78` | 320x223 | 60.00 | 2103 | 35.0 | 49,221 | PASS (owner decision, below) |
| gearsystem | SMS, Game Gear | GPL-3.0-or-later | 1.14 | `gem-grotto.sms`; `waternet.gg` | 256x192; 160x144 | 59.92 | 5820; 5669 | 97; 95 | 169,134; 201,970 | PASS |
| clownmdemu | Genesis (registry default) | AGPL-3.0-or-later | 0.74 | Showcase `FIREBRAWL.bin` | 320x224 | 59.94 | 505 | 8.4 | 1,132,752 | PASS |
| handy | Lynx | zlib + LGPL-2.1+ | 1.09 | Homebrew `lantern.lnx` | 160x102 | 75.00 | 10123 | 135 | 134,422 | PASS |
| pce_fast | PC Engine | GPL-2.0-or-later | 4.11 | Homebrew `meteor-parade.pce` | 256x243 | 59.82 | 6910 | 115 | 80,586 | PASS |
| bsnes | SNES | GPL-3.0-only | 2.36 | Homebrew `aurora-veil.sfc` | 512x448 | 60.10 | 595 | **9.9** | 282,229 | PASS (lowest margin; see below) |
| pcsx_rearmed | PS1 | GPL-2.0-or-later | 1.49 | none free exists in the repo | n/a | n/a | n/a | n/a | n/a | LOAD ONLY: dlopen + `retro_init` + core info (`PCSX-ReARMed`, `bin cue img mdf pbp toc cbn m3u chd iso exe`, need_fullpath). **No game run**; first PS1 title needs an owner-supplied disc |
| mgba | GB, GBC, GBA | MPL-2.0 | 2.36 | `the-hat-chooses-the-wizard.gba`; `tobu.gb` | 240x160; 160x144 | 59.73 | 2651; 3142 | 44; 53 | 528,448; 202,816 | PASS |
| bumperbash | Parlor Arcade | AGPL-3.0-or-later (own) | 0.07 | none (no-game core) | 320x240 | 60.00 | 627 | 10.5 | 4,748 | PASS |
| sliceshowdown | Parlor Arcade | own | 0.05 | none | 320x240 | 60.00 | 3730 | 62 | 3,520 | PASS |
| pizzapuck | Parlor Arcade | own | 0.05 | none | 320x240 | 60.00 | 4310 | 72 | 3,612 | PASS |
| toppingpanic | Parlor Arcade | own | 0.06 | none | 320x240 | 60.00 | 7165 | 119 | 4,560 | PASS |

Host-side: the same cores built for macOS run through `cargo test -p parlor-host --test cores` (ROM matrix with rollback replay): 3 passed (fceumm, stella, prosystem, gearsystem, clownmdemu, handy, pce_fast, bsnes, mgba, bumperbash; PS1 not in the matrix).

### Size budget (arm64-v8a)

Total of all 14 `.so`: **23.8 MB** (stripped, uncompressed); an APK/AAB compresses ELF about 2.2x, so expect roughly 10-11 MB download for cores. One default core per system and shared cores (mGBA = 3 systems, gearsystem = 2) are already the shape. Heaviest: stella 5.8, fceumm 4.3, pce_fast 4.1 (large generated tables); trimming candidates if the budget ever bites: build with `-Os`, or LTO. x86_64 (emulator-only on Intel hosts) was not built: no x86_64 system image on this Mac and it is never shipped. `build-core-android.sh <core> x86_64` is wired.

### Findings

* **bsnes** runs ~10x realtime here on one loaded, emulated host core. The real risk is a little cores-only phone: use the "balanced" profile (ANDROID.md section 13) if a phone measures below ~3x. It also outputs 512x448 (hires interlace mode on this ROM): the renderer must scale by the frame's own size, not the first AV info.
* **ProSystem / Pokey.c LGPL-2.0-only:** unchanged from `CORE-QA-ATARI.md`. It builds and runs; shipping it in the Play beta is the owner decision already recorded in CORES-LICENSING section 7. Easiest drop-in if the answer is no: remove 7800 from the Android build list (no other libretro core runs 7800).
* Handy reports 75 fps (Lynx's real rate); the audio resampler must follow `core_fps`, not 60.
* pcsx_rearmed needs real content to be QA'd; there is no free PS1 homebrew in `Showcase/`. CHD support is compiled in (`HAVE_CHD`, 25 `chd` symbols) but untested with a disc.
* The hand-over the shell needs is in the section below.

## Second pass, 2026-12-07 (Android parity with main: 27 systems minus N64, PSP, DS)

AVD `parlor_phone` (Pixel 8 profile, API 35, arm64), same method as above. **Emulator speed is not device speed**: `x realtime` is a lower-bound, loaded-host number with no output devices; a real phone pass is still owed. Logs: `/tmp/android-parity-smoke.log`, `/tmp/android-parity-cores.log` (not committed); screenshots in `build/android/app-boot/`.

New cores (`scripts/android-smoke/run.sh`; 600 frames, non-blank picture, audio, serialize/unserialize round trip):

| Core | Systems | ROM | Base res | x realtime | State bytes | Result |
|---|---|---|---|---|---|---|
| gearsystem | SG-1000 | `dewdrop.sg` | 256x192 | 52.6 | 169,134 | PASS |
| jaxe | CHIP-8 | `dropcatch.ch8` | 128x64 | 279 | 82,952 | PASS |
| uzem | Uzebox | `zombienator.uze` | 720x448 | 6.8 | 8,664 | PASS |
| mednafen_supergrafx | SuperGrafx | `twinlayers.sgx` | 352x240 | 36.7 | 171,744 | PASS |
| mednafen_ngp | Neo Geo Pocket/Color | `pengu.ngp` | 160x152 | 25.3 | 31,743 | PASS |
| mednafen_wswan | WonderSwan/Color | `parallax.wsc` | 224x144 | 260 | 86,923 | PASS |
| mednafen_vb | Virtual Boy | `vuengine-platformer-demo.vb` | 384x224 | 38.8 | 395,675 | PASS |
| pokemini | Pokemon Mini | `mapview.min` | 384x256 | 120 | 44,014 | PASS |
| virtualjaguar | Atari Jaguar | `snake128.j64` | 320x240 | **2.1** | 2,621,440 | PASS (experimental, marginal on a phone) |
| atari800 | Atari 8-bit, 5200 | `lane-run.xex`, `comet-lanes.a52` | | | | First run failed to dlopen (`__android_log_write`); fixed by linking `-llog` (`ANDROID_LIBS` in `build-core-android.sh`). **The re-run that records numbers is pending** (blocked by the shared build lock). |

In-app boot (`scripts/android-smoke/app-boot.sh`, debug-only `--es playfile` intent, real touch Start tap, Menu then Save state): fceumm `rhde.nes` input 0x8, state saved (21,958 B); mgba `tobu.gb` and `the-hat-chooses-the-wizard.gba` input 0x8, state saved (202,816 B and 528,448 B), zero audio underruns. The other cases of that script have not been run yet. Bug found: fceumm opens its content by name, so the app now passes the absolute path.

N64, PSP and DS are still not built (they need the EGL hardware-render bridge in the plan above), so Android ships 24 systems, not 27.

## CI lane: arm64 app on a KVM emulator (2026-12-09, `.github/workflows/android-qa.yml`)

No QA runs on a developer Mac. The AAB is arm64-v8a only, and GitHub has no arm64 hardware with virtualization: `ubuntu-24.04-arm` has no `/dev/kvm`, and `macos-14/15/26` arm64 runners are M1 VMs with `kern.hv_support: 0` (no Hypervisor.framework). `ubuntu-latest` (x86_64) has KVM, and the Android 14/15 `google_apis` x86_64 images ship `libndk_translation` (`ro.product.cpu.abilist = x86_64,arm64-v8a`), so the shipped arm64 `.so` files and APK run unmodified. The lane (manual dispatch, or a push to `claude/android-qa`) builds the host, every core in `Android/cores.txt`, `ph_smoke`, the debug APK and the signed release APK/AAB, then runs four emulator jobs (API 35): `core` (headless `run.sh` over every case plus `app-boot.sh` in the debug app), `release` (installs the signed release APK, checks the library renders, plays one starter game per system family it can scroll to, relaunches), `tablet` (Pixel Tablet profile) and `foldable` (Pixel Fold unfolded profile): library portrait and landscape, two cores booted in both orientations.

Reading the numbers: the cores run through binary translation on a shared 4-vCPU VM, so `x_realtime` and HUD frame counts are lower bounds (Virtual Jaguar 0.6x here versus about 2x on a Mac; bsnes about 1x), and audio underruns are expected. Use the lane for pass/fail (boots, picture, audio produced, input reaches the core, state round trip), not for performance: a real-phone pass is still owed. `scripts/android-smoke/size-report.py` prints the AAB/APK size by component into the job summary.

## For `android-shell` (packaging)

* `jniLibs/arm64-v8a/lib<id>_libretro.so` files are gitignored build output (like the host lib): CI must run `scripts/build-core-android.sh` for every id in `scripts/shippable-cores.txt` that has a 2D recipe (`mgba fceumm bsnes stella prosystem handy pce_fast pcsx_rearmed bumperbash gearsystem clownmdemu sliceshowdown pizzapuck toppingpanic`) before `bundleRelease`. **Skip `melonds`** (HW/JIT, not built for Android yet).
* No extra runtime libraries: nothing needs `libc++_shared.so`.
* Keep `useLegacyPackaging = true` (cores are `dlopen`ed by path) and run `scripts/check-android-16k.sh` plus `zipalign -P 16 -c` on the output.
* Core id -> file name is `lib<id>_libretro.so`; the registry ids in `data/systems.json` (`defaultCore`) match.

## N64, PSP, DS on Android (plan, not built)

State on 2026-12-03: `parlor-3d-cores` (branch `claude/parlor-3d-cores-6e3f93`, not merged to main) has the host hardware-render bridge for CGL (macOS) and EAGL (iOS/tvOS) plus recipes/patches for mupen64plus_next, PPSSPP and DeSmuME; melonDS in the registry is software-only here. Nothing in it targets EGL, so none of the three is built for Android in this pass.

Plan once that branch lands:

1. **Bridge:** implement the same `RETRO_ENVIRONMENT_SET_HW_RENDER` handler with EGL: a pbuffer-less context on a dedicated emulation thread (`eglCreateContext` GLES 3.0/3.1, `EGL_KHR_surfaceless_context` or a 1x1 pbuffer), FBO with colour+depth(+stencil) as `get_current_framebuffer`, `eglGetProcAddress` as `get_proc_address`, `context_reset`/`context_destroy` on surface loss. The core renders into the FBO; the existing GLES3 presenter (shared EGL context or `glReadPixels` fallback on the emulation thread) composites it. Android needs no translation layer, so this is simpler than EAGL. The emulation thread must own the EGL context (GL on one thread, same rule as the Apple host).
2. **N64** (`mupen64plus_next`): `platform=android`/`GLES3=1 FORCE_GLES3=1` Makefile path (upstream already has Android blocks), GLideN64 + RSP HLE + cached interpreter first; **dynarec ARM64 is allowed on Android** and is the real speedup: enable `WITH_DYNAREC=aarch64` behind a runtime fallback (some OEM profiles deny `PROT_EXEC`). ES 3.1 is available on every device we target (image textures path in GLideN64). Expect heavy games to need a flagship phone.
3. **PSP** (`ppsspp`): libretro build with `HAVE_HW_RENDER=1` GLES3 backend, IR interpreter first, ARM64 JIT later (same fallback rule); Vulkan only if GLES proves too slow.
4. **DS** (`melonds`, registry default; DeSmuME fallback): software renderer needs no bridge and is the cheap one: build `melonds` with `HAVE_OPENGL=0` for Android once the Apple session confirms the core option names; JIT (`JIT_ARCH=arm64`) is available on Android. Dual screen layout belongs to the shell/skins.
5. Each gets the same gate: `build-core-android.sh <id>`, 16 KB check, `ph_smoke` with a Showcase ROM (`quina` for DS from that branch).

## Reproduce

```bash
export PATH="$HOME/.cargo/bin:$PATH"
scripts/build-host-android.sh arm64-v8a
for c in $(grep -v '^#' scripts/shippable-cores.txt | grep -v -e melonds); do scripts/build-core-android.sh $c; done
$ANDROID_HOME/emulator/emulator -avd <arm64 avd> -no-window -no-audio -no-snapshot &   # wait for sys.boot_completed
scripts/android-smoke/run.sh [core ...] ; adb emu kill
```
