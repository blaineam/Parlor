# 3D-era cores (N64, Nintendo DS, PSP) without JIT: how Provenance and Manic EMU ship them, and what Parlor must do

Researched 2026-12-02. Method: shallow clones (read only, never built) of libretro/mupen64plus-libretro-nx (develop, 8623e49, 2026-11-24), libretro/melonDS (4081e83, 2026-11-15), libretro/desmume (95b4d79, 2026-09-20), hrydgard/ppsspp (a21c3f3, 2026-12-02), JesseTG/melonds-ds (f394adb, 2026-09-27), Provenance-Emu/Provenance, Manic-EMU/ManicEMU and Daiuno/RetroArch (branch `manicemu`, d08135f, 2026-10-26); the Xcode 27.2 SDK headers on this Mac; `gh api` for releases and licences. Anything I did not read at source is tagged UNVERIFIED. Performance numbers are estimates, not benchmarks. Not legal advice.

## 0. Decisions in short

1. **N64 (Mupen64Plus-Next)**: build with the upstream `platform=ios-arm64` / `tvos-arm64` / `osx` Makefile targets. Those already set `WITH_DYNAREC=` (empty), GLES3 via `-framework OpenGLES` (iOS/tvOS) and desktop GL core 3.3 (macOS). Override `HAVE_PARALLEL_RSP=0 HAVE_PARALLEL_RDP=0 HAVE_THR_AL=0` on the make command line: ParaLLEl-RSP is a GNU lightning JIT (needs JIT), ParaLLEl-RDP needs a Vulkan frontend (MoltenVK), and angrylion's licence is unclear (see 4). Use GLideN64 + RSP HLE + cached interpreter. Mark N64 "experimental" until measured on a real A17.
2. **DS**: use libretro/melonDS (no JIT compiled in on iOS/tvOS/osx, software renderer only, BSD FreeBIOS fallback) as the first choice; DeSmuME is a viable GPL-2.0-or-later alternative (interpreter only, software rasteriser, built-in HLE BIOS). melonDS DS (JesseTG, GPL-3.0-or-later) is the newer fork that explicitly supports iOS arm64, and is what both Provenance and Manic ship alongside the older core.
3. **PSP (PPSSPP)**: the libretro build has OpenGL, Vulkan and software backends only. There is no Metal backend in the libretro core (PPSSPP's own iOS/tvOS app has one, `docs/metal-backend.md`). Use GLES via EAGL. The core asks `RETRO_ENVIRONMENT_GET_JIT_CAPABLE` and falls back to the IR interpreter when told no. The libretro `Makefile` iOS/tvOS blocks are stale (set `TARGET_ARCH = arm`, ARMv5); build with `WITH_DYNAREC=0` or use libretro's buildbot recipe as the model.
4. **tvOS still has OpenGLES.framework + EAGL in the Xcode 27.2 SDK** (deprecated since tvOS 12, not removed). Max ES version in headers is 3.0. macOS SDK has OpenGL up to 4.1.
5. **Licences**: PPSSPP, DeSmuME, melonDS(-DS) headers read as "or later" and are fine as separate GPL frameworks next to an AGPL-3.0-or-later app. **Mupen64Plus-Next is the one to be careful with**: its bundled GLideN64 says "GNU General Public License version 2" with no "or later" (GPL-2.0-only). The core dylib as built is therefore effectively GPL-2.0-only. Keep it a separate dlopen'd framework, ship its source and licence text, never statically link it, and do not claim the core is "or later".
6. **Test content**: joyrider3774's MIT `*_embedded` games ship N64 `.z64`, NDS `.nds` and PSP `.PBP` builds in one GitHub release each (all 2D). For N64 3D-ish and hardware tests, meeq's Unlicense test ROMs are checked in. There is no redistributable 3D DS or PSP prebuilt that I could confirm; `hrydgard/pspautotests` has NO usable licence (its LICENSE.txt is a placeholder).

---

## 1. Per-system: what Provenance and Manic ship, GPU API, Makefile targets, no-JIT settings

### 1.0 How the two apps ship these cores (the headline finding)

| | Provenance (Provenance-Emu/Provenance, `LICENSE.md` is a BSD-style "Provenance License"; GitHub reports NOASSERTION) | Manic EMU (github.com/Manic-EMU/ManicEMU, AGPL-3.0) |
|---|---|---|
| Core delivery | Two paths. (a) "Thin"/RetroArch path: downloads **libretro buildbot nightlies** `https://buildbot.libretro.com/nightly/apple/{ios-arm64,tvos-arm64}/latest/<core>_libretro_{ios,tvos}.dylib.zip` and wraps them as frameworks (`CoresRetro/RetroArch/scripts/cores.yml`, `urls-appstore.txt`, `urls-appstore-tv.txt`, `make_frameworks_retroarch.sh`). (b) native cores built from forks (Mupen64Plus, PPSSPP). | Prebuilt **binary frameworks stored in Git LFS** (`Cores/*.libretro.framework`; in the clone they are LFS pointers, so no build recipe or commit pin is readable). README: "Some cores are integrated as binary frameworks, while most cores are built from upstream source code without modifications. Upstream core changes are tracked through the Daiuno repositories." |
| Frontend | own EAGL GL bridge `PVCoreBridgeRetro/Sources/PVLibRetro/PVLibRetroGLESCore.m`; RetroArch fork with Metal/Vulkan(MoltenVK) also present | **Fork of RetroArch**, `github.com/Daiuno/RetroArch` branch `manicemu`: `gfx/drivers_context/cocoa_gl_ctx.m` (EAGL ES3) and `cocoa_vk_ctx.m` (Vulkan/MoltenVK) |
| tvOS | Yes: separate tvOS output lists; `mupen64plus_next_libretro_tvos.dylib`, `melonds_libretro_tvos.dylib`, `melondsds_libretro.dylib`, `ppsspp_libretro.dylib`, `desmume_libretro_tvos.dylib`. PPSSPP native engine has distinct iOS and tvOS xcframework slices. | A `ManicEmuTV` target (SDKROOT appletvos) exists, but its build phases list no Embed Frameworks phase, so whether it runs cores is UNVERIFIED. |
| macOS | Not a target in what I read (UNVERIFIED) | iOS app; no macOS-native build seen |

Pins that are readable:

- **Provenance native Mupen64Plus**: `Cores/Mupen64Plus/VERSIONS` and `PATCHES.md`. Mupen64Plus-NX = Provenance-Emu/mupen64plus-libretro-nx branch `spm-2024` @ 388bd4bfb49 (2024-10-18), 72 commits behind libretro:develop as of 2026-03. mupen64plus-core pinned at upstream daae68e2cc (2.6.0+) with 1 patch; GLideN64 vendored from Provenance-Emu/GLideN64 `provenance` (2018 base cbf5821f8e, ~916 commits behind upstream).
- **Provenance native PPSSPP**: `Cores/PPSSPP/PATCHES.md`: fork Provenance-Emu/ppsspp branch `Provenance/develop`, gitlink 992efba2b3; engine releases v1.16.6 (upstream ba0ce34493) and **v1.20.4** (upstream fa50bb1976). Patches: load shared MoltenVK framework, stdint/Clang module fixes, rcheevos ABI adaptation. It is a **non-libretro** PPSSPP bridge using **MoltenVK** (Vulkan on Metal). FFmpeg is a bespoke LGPL xcframework (`SwiftPM/FFmpeg/PPSSPPFFmpeg.xcframework`, rebuilt by `Scripts/cores/build_ppsspp_ffmpeg.sh`; "no codecs with additional licensing options are enabled").
- **Provenance libretro-path cores**: buildbot `latest`, no commit pin (pins are tracked by `scripts/update-dylib-pins.sh` / `release-assets.sha256`, not read). libretro-super recipe `recipes/apple/cores-ios-arm64-generic`: `desmume ... master YES GENERIC Makefile.libretro desmume/src/frontend/libretro`, `melonds ... melonDS.git master NO GENERIC Makefile .`, `mupen64plus_next ... mupen64plus-libretro-nx.git ios YES GENERIC_GL Makefile .`, `ppsspp ... hrydgard/ppsspp.git master NO GENERIC_GL Makefile libretro`. Note: branch `ios` of mupen64plus-libretro-nx no longer exists on GitHub (branches: develop, master, angle, ...), and the tvOS recipe does not list mupen64plus_next, yet the buildbot URL for tvOS exists (HTTP 200, 2.2 MB zip, modified 2026-12-02; I did only HEAD requests, no downloads). So recipe and reality have drifted; treat `Makefile` platform targets as the ground truth.
- **Manic forks (Daiuno org)**: ppsspp (pushed 2026-04-15), melonds-ds (2026-04-16), melonDS (2026-04-15), desmume (2026-03-16), libretro-common, RetroArch (`manicemu`, 2026-11-02). **No fork of mupen64plus-libretro-nx**, consistent with "upstream without modifications". Manic's bundled `System.core/Libretro/info/mupen64plus_next_gles3_libretro.info` says `hw_render = "true"`, `required_hw_api = "OpenGL ES >= 3.0"`, `permissions = "dynarec_optional"`.

### 1.1 N64: libretro/mupen64plus-libretro-nx (Mupen64Plus-Next)

Source read: `Makefile`, `Makefile.common`, `libretro/libretro.c`, `libretro/libretro_core_options.h`, `libretro-common/glsm/glsm.c`, `GLideN64/src/Graphics/OpenGLContext/opengl_GLInfo.cpp`.

**Makefile targets already present** (`Makefile` lines ~399-515):

- `platform=osx`: `-framework OpenGL`, `-DOSX -DNO_ASM -DGL_SILENCE_DEPRECATION=1`, **`WITH_DYNAREC =` (empty, interpreter only even on Apple Silicon Macs)**, `HAVE_PARALLEL_RSP=1 HAVE_PARALLEL_RDP=1 HAVE_THR_AL=1 LLE=1`, cross-compile via `CROSS_COMPILE=1 LIBRETRO_APPLE_PLATFORM=<triple> LIBRETRO_APPLE_ISYSROOT=<sdk>`. Output `mupen64plus_next_libretro.dylib`. Because `GLES`/`GLES3` are unset, `Makefile.common` adds `-DCORE -DHAVE_OPENGL` and `glsym_gl.c`.
- `platform=ios-arm64`: `GLES=1 GLES3=1 FORCE_GLES3=1 EGL:=0`, `-framework OpenGLES`, `-framework AudioToolbox`, **`WITH_DYNAREC=`**, `-Ofast -ffast-math -funsafe-math-optimizations -DNO_ASM`, `HAVE_NEON=1`, `-DIOS -DOS_IOS`, `HAVE_PARALLEL_RSP=1 HAVE_PARALLEL_RDP=1 HAVE_THR_AL=1 LLE=1`, hard-coded `CC = clang -arch arm64 -isysroot $(IOSSDK)`; output `mupen64plus_next_libretro_ios.dylib`. `Makefile.common` line 494: for `ios-arm64 tvos-arm64` it uses `GLFLAGS += -DHAVE_OPENGLES -DHAVE_OPENGLES3 -DGLES3` (no `-DEGL`) and `glsym_es3.c`.
- `platform=tvos-arm64`: same as iOS plus `-DTVOS`, `-framework OpenGLES`, `-mappletvos-version-min=8.0`, `TVOSSDK := xcodebuild -version -sdk appletvos Path`.
- Old 32-bit `ios`/`ios9` fall through to `WITH_DYNAREC=arm`; ignore.
- Stale-looking bits to fix in our own build: `-miphoneos-version-min=8.0` / `-mappletvos-version-min=8.0` (far below any supported SDK minimum; override via the build harness, UNVERIFIED how Xcode 27 reacts), `-Ofast` (fine).

**What a no-JIT build must set** (exact flags I'd pass; none of this was built):

```
make -f Makefile platform=ios-arm64  HAVE_PARALLEL_RSP=0 HAVE_PARALLEL_RDP=0 HAVE_THR_AL=0   # iOS
make -f Makefile platform=tvos-arm64 HAVE_PARALLEL_RSP=0 HAVE_PARALLEL_RDP=0 HAVE_THR_AL=0   # tvOS
make -f Makefile platform=osx CROSS_COMPILE=1 LIBRETRO_APPLE_PLATFORM=arm64-apple-macos13 \
     LIBRETRO_APPLE_ISYSROOT=$(xcrun --sdk macosx --show-sdk-path) \
     HAVE_PARALLEL_RSP=0 HAVE_PARALLEL_RDP=0 HAVE_THR_AL=0                                   # macOS
```

Reasons (all read at source):

- `WITH_DYNAREC` empty means `DYNAREC` is undefined; `libretro_core_options.h` then offers only `pure_interpreter` and `cached_interpreter` and defaults to `cached_interpreter` (the key is `mupen64plus-cpucore`). `tlb.c`'s `using_tlb` reference is under `#ifdef NEW_DYNAREC`, so the old "undefined symbol `_using_tlb`" link failure (issue #219 comments) is gone in current develop.
- `HAVE_PARALLEL_RSP=1` compiles `mupen64plus-rsp-paraLLEl/rsp_jit.cpp` plus GNU lightning (`lightning/lib/*.c`). That is an RSP **JIT**; selecting `mupen64plus-rsp-plugin=parallel` needs executable memory. The option default is `hle`. Dropping it removes dead JIT code that App Review may also dislike.
- `HAVE_PARALLEL_RDP=1` adds the Vulkan ParaLLEl-RDP. `libretro.c:retro_init_vulkan()` sets `RETRO_HW_CONTEXT_VULKAN`, `version_major = VK_MAKE_VERSION(1,1,0)` and a context-negotiation interface; if the frontend refuses it logs "libretro frontend doesn't have Vulkan support" and `retro_load_game` returns false. Provenance and Manic can offer it via MoltenVK in their RetroArch-derived frontends. Parlor's host has no Vulkan interface, so leave it out (UNVERIFIED whether Parallel-RDP is playable on A17/A18 without JIT; it is compute-heavy but GPU-side).
- `HAVE_THR_AL=1` is the threaded **angrylion** software RDP (`-rdp-plugin=angrylion`). It is the most accurate and by far the slowest RDP and its licence is unclear (section 4). `LLE=1` keeps CXD4 (a C interpreter RSP, CC0) as the LLE RSP fallback.

**GPU API and GL context requested by the core** (`libretro-common/glsm/glsm.c` `glsm_state_ctx_init`, read):

| Platform | `context_type` | version | other fields |
|---|---|---|---|
| iOS/tvOS (`HAVE_OPENGLES3`) | `RETRO_HW_CONTEXT_OPENGLES3` | not set (core relies on 3.0) | `depth=true`, `stencil=false` (set from `params->stencil`, libretro.c sets false), `bottom_left_origin=true`, `cache_context=true`, `get_current_framebuffer` and `get_proc_address` used via `glsym_es3.c` |
| macOS (`CORE` defined) | `RETRO_HW_CONTEXT_OPENGL_CORE` | 3.3 | same flags |
| ES 3.1 builds (`HAVE_OPENGLES_3_1`) | `RETRO_HW_CONTEXT_OPENGLES_VERSION` 3.1 | not used by Apple targets | |

The core also uses `RETRO_ENVIRONMENT_SET_HW_RENDER`, and for Vulkan `GET_HW_RENDER_INTERFACE` and `SET_HW_RENDER_CONTEXT_NEGOTIATION_INTERFACE`. It does not use `SET_HW_SHARED_CONTEXT`. With the threaded GLideN64 renderer (`mupen64plus-ThreadedRenderer`), `libretro.c` spawns a libco coroutine (`co_create`) for GL command execution on the same OS thread; no second OS thread needs the GL context.

**Does it need features Apple lacks?** GLideN64 probes at runtime (`opengl_GLInfo.cpp`): `imageTextures = numericVersion >= 31` on GLES (and `>= 42` or `GL_ARB_shader_image_load_store` on desktop), `bufferStorage` needs desktop 4.4 or `GL_ARB_buffer_storage`, `texture_barrier` needs 4.5 or the ARB extension, framebuffer fetch needs `GL_EXT_shader_framebuffer_fetch`. On Apple ES 3.0 and macOS GL 4.1 the image-texture, buffer-storage and texture-barrier paths are simply off, so GLideN64 uses fallbacks (less accurate N64 depth/coverage emulation, slower colour-buffer readbacks). Nothing hard-requires ES 3.1. Whether Apple's ES3 driver exposes `GL_EXT_shader_framebuffer_fetch` is UNVERIFIED. Known upstream iOS issues: black textures from NPOT textures with `GL_REPEAT` (issues #196, #219). The current tree already contains the fix (`opengl_TextureManipulationObjectFactory.cpp:285` forces `GL_CLAMP_TO_EDGE` under `IOS`; Provenance carries the same patch). Our build must define `-DIOS` (the iOS/tvOS targets do via `DEFINES += -DIOS`).

**Settings that give the best no-JIT speed** (option keys are prefixed `mupen64plus-`; names read from `libretro_core_options.h`, the values chosen are my judgement, estimates):

- `mupen64plus-cpucore = cached_interpreter` (default when no dynarec). `pure_interpreter` is slower; use it only for compatibility problems (the option text says interpreter gives "best compability").
- `mupen64plus-rdp-plugin = gliden64` (default). `mupen64plus-rsp-plugin = hle` (default). Avoid `cxd4` (LLE) except for games that need it (e.g. some custom microcode titles).
- `mupen64plus-EnableNativeResFactor = 1` (or `0`, "Disabled" = N64 native size, upscale in the host). The CPU, not the GPU, is the bottleneck without JIT, so resolution scaling is nearly free on A17 but gains nothing.
- `mupen64plus-EnableFBEmulation`, `-EnableCopyColorToRDRAM`, `-EnableCopyDepthToRDRAM`, `-EnableLODEmulation`, `-EnableHWLighting`, `-MultiSampling`, `-FXAA`: turning FB emulation and RDRAM copies off trades compatibility for speed (option text: "Off will trade compatibility for Performance"). Keep a per-game profile.
- `mupen64plus-ThreadedRenderer = True`: "improves performance but increases input lag". The coroutine variant mostly helps CPU-bound titles.
- `mupen64plus-FrameDuping`, `mupen64plus-Framerate`, `mupen64plus-virefresh`: frame-pacing helpers; there is no true frameskip option in this core (UNVERIFIED beyond the key list I printed).
- `mupen64plus-EnableShadersStorage = True`, `-EnableTextureCache = True` (defaults, keep).
- Expansion pak: `mupen64plus-ForceDisableExtraMem` keep false.

**BIOS**: none required. 64DD IPL is optional.

**Expected perf (estimate, UNVERIFIED)**: the cached interpreter on an A17 Pro or A18 is probably full speed on light 2D/low-poly titles and sub-full-speed on Conker/Perfect Dark/Banjo class games. I found no measured numbers: the libretro forum threads I found are about jailbroken iOS 9 hardware, and Mupen64Plus-Next issue #542 states "iOS Dynarec not available... There are other issues that prevent the dynarec to be used in the foreseeable future." Provenance's own `DEVELOPER.md` lists Mupen64Plus as `.optional(fallback: "Interpreter")`.

### 1.2 Nintendo DS

#### libretro/melonDS (the old libretro port of melonDS 0.9.x, GPL-3.0-or-later)

Makefile (`Makefile` lines 98-170, read): `platform=osx`, `platform=ios-arm64`/`ios9` and `platform=tvos-arm64` all set `HAVE_THREADS=1`; `HAVE_OPENGL` is only set for `unix` x86 and some Linux/Android entries; **`JIT_ARCH` is only set for `unix` arm64/x86_64 and some Android/Linux entries**, so Apple builds compile no `ARMJIT*.cpp` and no `-DJIT_ENABLED`. tvOS min version `-mappletvos-version-min=11.0`; iOS `-miphoneos-version-min=8.0` (stale). Note: `HAVE_NEON` is not set in the Apple blocks (only set for ARM Linux/Android blocks), a small perf loss worth patching (UNVERIFIED effect).

Build flags: `make platform=ios-arm64`, `platform=tvos-arm64`, `platform=osx` with `CROSS_COMPILE=1 LIBRETRO_APPLE_PLATFORM=... LIBRETRO_APPLE_ISYSROOT=...` (osx block, line 98). Output `melonds_libretro_ios.dylib`, `..._tvos.dylib`, `melonds_libretro.dylib`. No GL needed.

Renderer: software only on Apple. Core option `melonds_threaded_renderer` ("Threaded Software Renderer", `#ifdef HAVE_THREADS`, default disabled) moves 3D scanline rendering to a second thread; recommended on for A-series (estimate). `melonds_opengl_renderer` is compiled out without `HAVE_OPENGL`; when present it asks for `RETRO_HW_CONTEXT_OPENGL_CORE` (`src/libretro/opengl.cpp:135`), i.e. not for iOS.

BIOS/firmware: README says `bios7.bin` (16 KB), `bios9.bin` (4 KB), `firmware.bin` required for firmware boot, but `libretro.cpp:819` prints "Missing bios/firmware in system directory. Using FreeBIOS." and boots games directly. FreeBIOS is `src/FreeBIOS.h` and `freebios/`: "Custom NDS ARM7/ARM9 BIOS replacement, Copyright (c) 2013, Gilead Kutnick", **BSD 2-clause** (text read). DSi mode needs real `dsi_bios7.bin`, `dsi_bios9.bin`, firmware and NAND, no free replacement.

#### JesseTG/melonds-ds (melonDS DS, GPL-3.0-or-later)

`CMakeLists.txt` lines 50-80, read: `if (IOS) message(STATUS "JIT is disabled by default in iOS builds.") set(DEFAULT_ENABLE_JIT OFF)`; `if (ANDROID OR IOS)` OpenGL off by default; `ENABLE_THREADED_RENDERER` ON by default; option `BUILD_AS_SHARED_LIBRARY` "iOS/tvOS want the library built SHARED"; README "Platforms" lists "iOS (arm64)" (no tvOS and no macOS-arm64-JIT promise, but macOS x86_64 and arm64 are listed). Compute-shader renderer needs GL 4.3 so is unavailable on macOS (4.1). It fetches a fork `JesseTG/melonDS` branch `jtg/fix-uninitialized-opengl` via FetchContent. Built-in BIOS/firmware replacement: "melonDS includes built-in BIOS and firmware replacements that work with most games." CMake invocation for iOS: not documented in the README (see `CONTRIBUTING.md`, not read), so exact iOS toolchain flags are UNVERIFIED; expect `-DCMAKE_SYSTEM_NAME=iOS -DENABLE_JIT=OFF -DENABLE_OPENGL=OFF -DBUILD_AS_SHARED_LIBRARY=ON`. Both Provenance (`melondsds_libretro.dylib`, iOS and tvOS) and Manic (`melondsds.libretro.framework`, Daiuno fork `melonds-ds`) ship it.

#### libretro/desmume (DeSmuME, GPL-2.0-or-later)

`desmume/src/frontend/libretro/Makefile.libretro` (read): `platform=ios-arm64` / `tvos-arm64` set `-DAPPLE_ATOMICS -D__IOS__ -D__RETRO_ARM__`, no `DESMUME_JIT*`, no `DESMUME_OPENGL` (macOS sets `DESMUME_OPENGL = 1` and `-framework OpenGL`; `archs=arm` there sets `DESMUME_JIT = 1`, so on a Mac set `archs` carefully). Build: `make -C desmume/src/frontend/libretro -f Makefile.libretro platform=ios-arm64` (and `tvos-arm64`). Option `desmume_cpu_mode` offers only `interpreter` unless `HAVE_JIT`; default `interpreter`. Other relevant keys: `desmume_num_cores` (1-4), `desmume_internal_resolution` (software rasteriser upscale up to 10x), `desmume_frameskip`, `desmume_opengl_mode` (only when `HAVE_OPENGL`), `desmume_use_external_bios`. DeSmuME has a built-in HLE BIOS/firmware path (BIOS is optional). Provenance marks its DS cores `.optional(fallback: "Interpreter")`; Provenance's changelog keeps `desmume2015` behind an "Unsupported Cores" gate and its TODO says "DesmUME2015: core code out of date".

**Expected perf (estimates)**: the DS ARM9 interpreter on A17/A18 is plausibly full speed for most 2D games with the software rasteriser; 3D-heavy games at 1x software rendering are the risk. Neither project documents numbers I could cite. The existing `docs/research/cores.md` already marks this as an estimate.

### 1.3 PSP: hrydgard/ppsspp libretro core

Source read: `libretro/Makefile`, `libretro/Makefile.common`, `libretro/libretro.cpp`, `libretro/LibretroGraphicsContext.cpp`, `LibretroGLContext.h`, `LibretroGLCoreContext.h`, `libretro_core_options.h`, `docs/metal-backend.md`, `ext/ffmpeg/README.md`.

**Makefile targets**: `platform=osx` (`-framework OpenGL`, `-D__MACOSX__`, `PLATFORM_EXT=darwin`), `platform=ios-arm64`, `platform=tvos-arm64` (`GLES=1`, `GL_LIB := -framework OpenGLES`, `HAVE_NEON=1`, `-DHAVE_POSIX_MEMALIGN`, `-DARMv5_ONLY -DARM`, **`TARGET_ARCH = arm`**, `MINVERSION -miphoneos-version-min=5.0/8.0`). `WITH_DYNAREC := 1` is the global default, so `Makefile.common:996` compiles the 32-bit ARM IR JIT backend (`MIPS/ARM/ArmIR*.cpp`, `ArmEmitter.cpp`) for an arm64 build. That looks wrong for arm64 (UNVERIFIED that it compiles); the buildbot builds exist (`ppsspp_libretro.dylib` for ios-arm64 and tvos-arm64: HTTP 200, ~6.4 MB zip; macOS arm64 ~7.1 MB; HEAD requests only) but I could not see their exact command line. Recommended no-JIT build: `make -C libretro platform=ios-arm64 WITH_DYNAREC=0` (and `platform=tvos-arm64`, `platform=osx`; on osx `TARGET_ARCH` comes from `uname -m`, which is arm64 on Apple Silicon, so pass `WITH_DYNAREC=0` there as well unless you want the ARM64 IR JIT on macOS). With `WITH_DYNAREC=0` the generic `MIPS/IR/IRInterpreter.cpp`, `IRJit.cpp`, `IRPassSimplify.cpp` are still compiled (Makefile.common lines 947-950), which is the "IR Interpreter" PSP uses on App Store iOS.

**JIT negotiation**: `libretro.cpp:592` and `:2118`: `SYSPROP_CAN_JIT` is `environ_cb(RETRO_ENVIRONMENT_GET_JIT_CAPABLE, &can_jit) && can_jit`. If false and the core option `ppsspp_cpu_core` is `JIT` (the default!), the core forces `CPUCore::IR_INTERPRETER`. Parlor's host should answer `GET_JIT_CAPABLE` (id 74) explicitly with `false` (it currently has no handler for it, so the call returns false, which has the same effect). Option values: `JIT` ("Dynarec (JIT)"), `IR JIT` ("IR Interpreter"), `Interpreter`; the core also sets `iCpuCore = INTERPRETER` first "to allow startup in platforms w/o JIT capability". Vertex decoder JIT is also tied to `SYSPROP_CAN_JIT`.

**GPU API (libretro build)**: backends compiled are OpenGL (GLES2 context request or desktop GL), Vulkan (`LibretroVulkanContext`) and a CPU-only software path. `ppsspp_backend` options: `auto`, `opengl`, `vulkan`, (`d3d11` on Windows), `none`. There is **no Metal** in libretro: `docs/metal-backend.md` states "The backend only exists where `PPSSPP_API(METAL)` is set: Mac and iOS, not the libretro cores", and that PPSSPP's own iOS/tvOS apps now ship Metal only (no MoltenVK). The `CMakeLists.txt` says "The iOS app is Metal only" (`if(IOS AND NOT LIBRETRO) set(NO_OPENGL ON)`).

**Software renderer**: yes, two meanings. (a) `ppsspp_software_rendering = enabled` ("Slow, accurate", default disabled) runs PPSSPP's SoftGPU rasteriser on the CPU but still presents through the chosen backend; with OpenGL it has an init hack (`softwareRenderInitHack`) because "OpenGL goes black when inited with software rendering". (b) `ppsspp_backend = none` maps to `RETRO_HW_CONTEXT_NONE`, and `CreateGraphicsContext` falls through to `LibretroSoftwareContext` (no GL at all; frames returned through `video_cb`). Without JIT the SoftGPU path is probably too slow for most games on phones (estimate, UNVERIFIED), but it is a useful fallback when the GL path misbehaves.

**What the libretro build needs from the frontend** (`LibretroGraphicsContext.cpp`, `LibretroGLContext.*`):

- GL (iOS/tvOS builds, `GLES=1` -> `-DGLES -DUSING_GLES2`): `SET_HW_RENDER` with `context_type = RETRO_HW_CONTEXT_OPENGLES2` (versions left 0), `depth = true`, `bottom_left_origin = true`, `cache_context = false` (`InitHW(false)`), `context_reset`/`context_destroy`; stores `get_proc_address` but on GLES it links symbols directly. The core detects ES3 from `glGetString(GL_VERSION)`, so an ES3 context returned for an ES2 request is fine and is what enables the ES3 paths (`GLFeatures.cpp`: `gl_extensions.GLES3`). Stencil is not requested; PPSSPP renders into its own FBOs.
- `NeedsSeparateEmuThread() == true` for GL (`useEmuThread = ctx->GetGPUCore() == GPUCORE_GLES`): the core runs GL on an internal emu thread rather than in `retro_run`'s thread, so the host must let a context (shared with the presenting context) be current on that thread. Provenance hit exactly this: `PVLibRetroGLESCore.m` creates an emu-thread `EAGLContext` in the same sharegroup and an IOSurface-backed FBO ("each EAGLContext must only be current on one thread"). Because `cache_context=false` the host must tolerate `context_destroy`/`context_reset` cycles.
- macOS: tries `RETRO_HW_CONTEXT_OPENGL_CORE` version 3.1 first (`LibretroGLCoreContext`), then plain `OPENGL`, then Vulkan, then software. Ask for a core-profile context and return what Apple gives (3.2 or 4.1 core). It uses glew (`GLEW_STATIC`), which must find GL symbols itself.
- Vulkan: needs `GET_HW_RENDER_INTERFACE` and context negotiation (MoltenVK). Not offered by Parlor today.
- Assets: needs `ppge_atlas.zim`, flash0 fonts etc. in `system/PPSSPP/` (Manic bundles `System.core/Libretro/system/PPSSPP/{compat.ini,lang/*.ini,...}`); no BIOS.
- Other env calls it uses include `GET_VFS_INTERFACE`, `GET_LANGUAGE`, `SET_CORE_OPTIONS_DISPLAY`, `GET_FASTFORWARDING` (UNVERIFIED completeness).

**Settings for best no-JIT speed** (keys read): `ppsspp_cpu_core = IR JIT` (set explicitly), `ppsspp_backend = opengl` (or `auto`), `ppsspp_software_rendering = disabled`, `ppsspp_internal_resolution = 480x272` or `960x544` (GPU-bound only), `ppsspp_frameskip` + `ppsspp_frameskiptype` + `ppsspp_auto_frameskip` for heavy titles, `ppsspp_inflight_frames`, `ppsspp_skip_buffer_effects`, `ppsspp_skip_gpu_readbacks` (speed vs correctness), `ppsspp_fast_memory` (marked "Unstable"; leave default), texture scaling/filter options off. Build ffmpeg in-tree: `Makefile` sets `COREFLAGS += -DUSE_FFMPEG` and `BUILD_FFMPEG := 1` from `ext/ffmpeg-build/sources.mk` (no configure; Provenance instead uses a bespoke xcframework).

**Expected perf**: PPSSPP's own docs (quoted in `docs/research/cores.md`, UNVERIFIED here because `ppsspp.org/docs/reference/ios/` returned 404) say PSP does not need JIT at full speed on modern iOS devices. The libretro GLES path is not the Metal path, so it is slower than the official app. Estimate: most 2D/early 3D titles full speed on A17+; God of War / Midnight Club-class titles borderline.

---

## 2. Summary table for the frontend (what Parlor's host must provide)

| Core | iOS/tvOS context | macOS context | Depth/stencil | Origin | cache_context | Threads | JIT |
|---|---|---|---|---|---|---|---|
| Mupen64Plus-Next + GLideN64 | `OPENGLES3` | `OPENGL_CORE` 3.3 | depth yes, stencil no | bottom-left | true | libco on caller thread | none (empty `WITH_DYNAREC`) |
| PPSSPP (GL) | `OPENGLES2` request, ES3 context fine | `OPENGL_CORE` 3.1 then `OPENGL` | depth yes | bottom-left | false | separate emu thread owns GL | `GET_JIT_CAPABLE` false -> IR interpreter |
| PPSSPP (software) | none (`ppsspp_backend=none`) | none | n/a | n/a | n/a | CPU only | same |
| melonDS (libretro) | none (software) | none | n/a | n/a | n/a | optional threaded software renderer | not compiled |
| melonDS DS | none by default (GL off on iOS) | OpenGL core optional | | | | threaded software renderer on | off by default on iOS |
| DeSmuME | none (software) | OpenGL optional (`DESMUME_OPENGL`) | | | | | not compiled |

Parlor's current host (`crates/parlor-host/src/host.rs`) already handles `SET_HW_RENDER` (id 14) and `GET_PREFERRED_HW_RENDER` (56) with GLES3 on iOS/tvOS and desktop core GL on macOS, with an FBO-based `get_current_framebuffer` and `get_proc_address`. Gaps against this research: no `GET_JIT_CAPABLE` (74) answer, no `SET_HW_SHARED_CONTEXT`/multi-thread context handoff (PPSSPP GL), no Vulkan negotiation (ParaLLEl-RDP, PPSSPP Vulkan), and the macOS request for GL core 3.1/3.3 must be satisfied by a 3.2+ core context (Apple gives 3.2 or 4.1).

---

## 3. Does tvOS still ship OpenGLES.framework / EAGL?

Checked on this Mac (Xcode 27.2):

- `AppleTVOS27.2.sdk/System/Library/Frameworks/OpenGLES.framework`: present, with `OpenGLES.tbd`, headers `EAGL.h`, `EAGLDrawable.h`, `EAGLIOSurface.h`, `ES1/`, `ES2/`, `ES3/` (`gl.h`, `glext.h`; `GL_ES_VERSION_3_0` only, there is no `gl31.h`). Also `GLKit.framework`. Same layout in `iPhoneOS27.2.sdk`.
- Deprecation: `OpenGLESAvailability.h` defines `OPENGLES_DEPRECATED(...)` as `API_DEPRECATED("OpenGLES API deprecated. (Define GLES_SILENCE_DEPRECATION to silence these warnings)", ...)`; `EAGL.h` marks the API `ios(2.0, 12.0), tvos(9.0, 12.0)`; `EAGLIOSurface.h` marks `EAGLContext(IOSurface)` `ios(11.0, 12.0), tvos(11.0, 12.0)`. So: deprecated, still shipped, still usable; define `GLES_SILENCE_DEPRECATION`.
- **`-[EAGLContext texImageIOSurface:target:internalFormat:width:height:format:type:plane:]` is declared in the public SDK header** (`NS_AVAILABLE_IOS(11_0)`). Provenance's `PVLibRetroGLESCore.m` redeclares it with a comment calling it "Private SPI"; that comment is outdated, the header is public. Runtime presence on a real tvOS 27 device is UNVERIFIED (I cannot test).
- macOS SDK 27.2: `OpenGL.framework` with `gl3.h` (defines `GL_VERSION_4_1` and nothing higher) and `CGLIOSurface.h` declaring `CGLTexImageIOSurface2D`. Deprecated unless `GL_SILENCE_DEPRECATION`.
- **Provenance** relies on EAGL for iOS and tvOS (`PVLibRetroGLESCore.m` uses `EAGLContext initWithAPI:kEAGLRenderingAPIOpenGLES3` with ES2 fallback, shares the render delegate's sharegroup, binds an IOSurface texture, `dlsym(RTLD_DEFAULT, ...)` for `get_proc_address`) and also supports Vulkan via MoltenVK (`dlsym "vkGetInstanceProcAddr"`). **Manic** relies on EAGL in its RetroArch fork (`cocoa_gl_ctx.m`: `kEAGLRenderingAPIOpenGLES3`, a second `g_hw_ctx` context in the same sharegroup for HW-rendered cores). Neither uses ANGLE or MetalANGLE for these cores (searched `angle` in both trees; only an unrelated `angle` branch on mupen64plus-libretro-nx).
- Risk to track: Apple has deprecated GL since 2018 and may remove it from a future OS. The libretro cores here have no Metal path except by routing GL through a translation layer (ANGLE or MoltenGL, UNVERIFIED), or Vulkan through MoltenVK.

---

## 4. Licences

All texts below read in the cloned trees unless tagged UNVERIFIED.

| Component | Where | Exact licence text | "or later"? |
|---|---|---|---|
| Mupen64Plus-Next repo | `LICENSE` | GNU GPL "Version 2, June 1991" text only | repo-level file is GPL-2.0 text; individual headers vary |
| Mupen64Plus-Next glue | `libretro/libretro.c` header | "either version 2 of the License, or (at your option) any later version" | **or later** |
| mupen64plus-core | `src/main/main.c` header | "either version 2 of the License, or (at your option) any later version" | **or later** (`LICENSES` dir also present) |
| mupen64plus-rsp-hle | `src/hle.c` header | same sentence | **or later** |
| GLideN64 | `GLideN64/LICENSE` | "GLideN64 is licensed under the GNU General Public License version 2." | **no "or later": GPL-2.0-only** |
| GLideN64 `CRC32_ARMV8.cpp` | file header | "dual-licensed under GNU General Public License version 2 ("GPL") and the Apache License version 2 ("ASL")" | GPL-2.0-only or Apache-2.0 |
| CXD4 RSP | `mupen64plus-rsp-cxd4/rsp.c` | "License: CC0 Public Domain Dedication" | n/a (public domain) |
| ParaLLEl-RDP (Vulkan) | `mupen64plus-video-paraLLEl/parallel-rdp/LICENSE` | "Copyright (c) 2020 Themaister. Permission is hereby granted, free of charge..." | MIT |
| ParaLLEl-RSP | `mupen64plus-rsp-paraLLEl/LICENSE` | "This project is dual licensed under MIT (LICENSE.MIT) ... LGPL" (`LICENSE.LESSER` is LGPL v3) | MIT or LGPL-3.0 |
| GNU lightning (inside ParaLLEl-RSP) | `lightning/lib/lightning.c` | "GNU Lesser General Public License ... either version 3, or (at your option) any later version" | LGPL-3.0-or-later |
| angrylion RDP (`mupen64plus-video-angrylion`) | tree has **no per-file licence header**; plugin string "MAME/Angrylion/HatCat/ata4 video Plugin" | upstream licence for ata4/angrylion-rdp-plus: UNVERIFIED. A web search result (AUR package metadata, 2019) lists it as `custom:MAME`; `gh api` for the repo returned 404 | **unknown: do not ship** (`HAVE_THR_AL=0`) |
| libretro-common / libretro.h | `libretro-common/include/libretro.h` | "Permission is hereby granted, free of charge, to any person obtaining a copy ... to deal in the Software without restriction" | MIT |
| Provenance's blanket claim | `LICENSES.md` | lists Mupen64Plus-Next as "GPL-2.0-or-later" | overstates, given GLideN64 |
| melonDS (libretro/melonDS) | `LICENSE` + `src/NDS.cpp` header | "either version 3 of the License, or (at your option) any later version" | **GPL-3.0-or-later** |
| FreeBIOS in melonDS | `src/FreeBIOS.h`, `freebios/drastic_bios_readme.txt` | "Copyright (c) 2013, Gilead Kutnick... Redistribution and use in source and binary forms, with or without modification, are permitted provided that the following conditions are met..." (2 conditions) | BSD-2-Clause |
| melonDS DS | `LICENSE` (GPL v3 text), `src/libretro/core/core.cpp` header | "either version 3 of the License, or (at your option) any later version" | **GPL-3.0-or-later** |
| DeSmuME | `desmume/COPYING` (GPL v2 text), `armcpu.cpp` and `NDSSystem.cpp` headers | "either version 2 of the License, or (at your option) any later version" | **GPL-2.0-or-later** (libretro frontend file `libretro.cpp` has no header in what I read: UNVERIFIED) |
| PPSSPP | `LICENSE.TXT` (PSPSDK BSD notice + GPL v2 text), `Core/System.cpp` | "the Free Software Foundation, version 2.0 or later versions." | **GPL-2.0-or-later** |
| PPSSPP FFmpeg | `ext/ffmpeg/README.md` | "It's LGPL 2.1 or later ... nothing GPL or nonfree is enabled"; `ext/ffmpeg-build/config.h`: `CONFIG_GPL 0`, `CONFIG_NONFREE 0`, `CONFIG_VERSION3 0` | LGPL-2.1-or-later |
| PPSSPP other bundled libs (zstd, glslang, SPIRV-Cross, libpng, miniupnp, glew, rcheevos...) | `ext/` | not read | UNVERIFIED |

**Can these be separate frameworks inside an AGPL-3.0-or-later app?** My reading (not legal advice):

- AGPL-3.0 §13 only adds a network-use source obligation for modified versions; it does not change how AGPL code combines with GPL code. GPLv3 §13 and AGPLv3 §13 explicitly permit linking or combining a GPLv3 work with an AGPLv3 work ("Notwithstanding any other provision of this License, you have permission to link or combine any covered work licensed under version 3 of the GNU General Public License with any work licensed under version 3 of the GNU Affero General Public License into a single combined work"; each part keeps its own terms). GPL-2.0-or-later code can be used under GPLv3 and then falls under that permission; so PPSSPP, DeSmuME, melonDS and melonDS DS pose no incompatibility with an AGPL-3.0-or-later host even if treated as one combined work. (Upstream FFmpeg config LGPL-2.1+ is also fine.)
- **GPL-2.0-only is the care point.** GPLv2-only code cannot be combined with GPLv3/AGPLv3 code into a single work conveyed under one licence (FSF position). GLideN64 is GPL-2.0-only per its LICENSE, and it is compiled into the same dylib as the "or later" parts, so the **whole `mupen64plus_next` dylib can only be conveyed under GPL-2.0** (the strictest common term). That is fine on its own. The question is whether Parlor plus the dylib is "one combined work" or an "aggregate".
- Why I think the aggregate reading is defensible: the core is a separate, separately-built, dlopen'd framework (own Mach-O, own licence file); the interface is the published MIT-licensed libretro C ABI; Parlor's host does not include any GPL-2.0-only source and works without that core (GPLv3 §5 last paragraph: "A compilation of a covered work with other separate and independent works ... is called an 'aggregate' if the compilation and its resulting copyright are not used to limit the access or legal rights of the compilation's users"). Counter-risk: FSF's FAQ says two programs may be one when "intimate" (shared address space, complex data structures); libretro cores run in-process and share GL contexts and function-pointer callbacks, so a GPLv2-only licensor could argue combination. Libretro itself (RetroArch GPL-3.0) ships GPL-2.0-only cores (Flycast `GPL-2.0-only` is listed in Provenance's table too), so this is established industry practice but not a legal safe harbour.
- Mitigations that cost little: (1) ship the N64 core as its own framework with its own `LICENSE`/`COPYING` inside the bundle, never statically link it; (2) publish the exact corresponding source and build scripts for each core (GPLv2 §3(a)/(b), GPLv3 §6; a link in the app plus a pinned tag in the repo meets the written offer pattern; for AGPL §13 users interact with the app locally, so no network obligation arises unless Parlor adds a network service that exposes modified code); (3) do not describe Parlor + Mupen as "GPL-3 or later" anywhere; (4) consider a build with GLideN64 removed is not practical (it is the main renderer), so accept the aggregate argument or ask the Mupen64Plus-Next/GLideN64 authors; (5) drop angrylion (`HAVE_THR_AL=0`) and ParaLLEl-RSP/lightning to shrink the licence surface.
- App Store terms vs GPL source offers: unaffected by the cores; Parlor already has to handle this for the AGPL app itself.

**What Parlor should show (Settings > Licenses / About)**, per core: name, version or git SHA, copyright holders, licence name and full text, link to the exact source at that commit, "no warranty" notice. Concretely:

- Mupen64Plus-Next (GPL-2.0-or-later glue, GPL-2.0-only GLideN64): credits from `GLideN64/LICENSE` ("The author of GLideN64 is Sergey Lipskiy (c) 2014-2015", glN64 by Orkin, gles2n64, GlideHQ by Hiroshi Morii, GLSL-FXAA, etc.), Mupen64Plus Team (Hacktarux, Richard Goedeken, Bobby Smiles, CasualJames...), M64 "Mupen64Plus-Next" m4xw, xxHash (BSD-2-Clause, UNVERIFIED which licence), CXD4 (CC0, no attribution needed but credit Iconoclast).
- melonDS (melonDS Team, Arisotura, GPL-3.0-or-later), melonDS DS (Jesse Talavera-Greenberg), **FreeBIOS BSD-2-Clause notice reproduced verbatim** (binary redistribution requires it), DeSmuME Team, PPSSPP (Henrik Rydgard and contributors; PSPSDK BSD notice from `LICENSE.TXT`; FFmpeg LGPL-2.1+ with source offer), libretro-common (MIT).
- Licence texts bundled in the app as text resources; do not paraphrase GPL notices ("Appropriate Legal Notices" under AGPL §0 is satisfied by a prominent menu item).

---

## 5. Compatibility and performance expectations without JIT (A17 / A18 / A19, Apple TV 4K)

I found no first-party benchmark for any of the three on current hardware. What is documented:

- **Mupen64Plus-Next**: upstream issue #542 (maintainers, quote): "There are other issues that prevent the dynarec to be used in the foreseeable future." Libretro forum reports on iOS interpreter performance are on old devices (jailbroken iOS 9). Provenance classes it `.optional(fallback: "Interpreter")` (`DEVELOPER.md`). Estimate: interpreter-only N64 on A17 Pro / A18 Pro: full speed on a minority of games, "playable with frameskip" for many, heavy 3D titles below speed. Newer chips (A19) raise the ceiling modestly. Apple TV 4K (A15 / A17 Pro generation) is similar or slightly slower, with more thermal headroom. All UNVERIFIED.
- **DS**: interpreter melonDS/DeSmuME; estimate full speed for most games on A17+, risky for 3D-heavy ones (software 3D). UNVERIFIED. Provenance changelog lists melonDS core fixes and DS skin work but no speed numbers.
- **PSP**: PPSSPP docs say JIT is not needed for full speed on modern iOS; the libretro GLES path is slower than the Metal-based official app (estimate). UNVERIFIED for A17-class numbers.
- Manic EMU README: "Compatibility and performance vary by device, iOS version, emulator core, game, and JIT availability. App Store builds and sideloaded builds may differ where Apple services, signing, or JIT workflows are involved." Its UI string `DolphinCoreWraning` warns about JITless Dolphin heat and frame drops, implying the app is open about JITless limits; it also bundles a `flycast-jitless` variant, i.e. it builds dedicated JIT-less cores where a JIT would otherwise be required.
- Recommendation: add a per-core "measured" gate (frame-time histogram on first boot, auto-suggest frameskip or lower res) and ship N64/PSP/DS as "experimental" until Blaine measures on real devices. Test content in section 6 is for correctness smoke tests, not benchmarks (all 2D).

---

## 6. Free homebrew test content (legal to ship in the repo)

I did not download anything; sizes come from the GitHub release/tree API. Check each repo's licence file again before committing.

**Best single candidate: `joyrider3774/mazethingie_embedded`** (https://github.com/joyrider3774/mazethingie_embedded, release v1.0, https://github.com/joyrider3774/mazethingie_embedded/releases/tag/v1.0)
- Licence: `LICENSE` begins "MIT License / Copyright (c) 2026 Willems Davy / Permission is hereby granted, free of charge, to any person obtaining a copy of this software..." README Credits: only "Mazethingie was created by Willems Davy." (no third-party asset list).
- Prebuilt in the release: `N64_Mazethingie.z64` (196,608 B), `NDS_Mazethingie.nds` (246,784 B), `PSP_Mazethingie.PBP` (976,644 B; rename to `EBOOT.PBP`, PPSSPP also opens `.PBP`). Also GBA, PSX etc.
- Caveat: these are framebuffer-style 2D games, so they test boot, input, audio, saving (N64 EEPROM, DS `.sav`) but not the 3D pipelines. N64 build draws via RDP, so GLideN64 gets exercised lightly. Same author, same layout: `sokoban_embedded` (README credits an opengameart CC-BY-SA 3.0 wall graphic, so avoid for redistribution), `znax_embedded`, `rubido_embedded`, `blockdude_embedded`, `waternet_embedded`, `puzzleland_embedded` (all MIT licence files; I did not read their asset credits, so check before use).

**N64 extras**
- `meeq/SaveTest-N64` (https://github.com/meeq/SaveTest-N64): GitHub licence Unlicense. `savetest.z64` is checked in (1,064,960 B). Tests EEPROM/SRAM/FlashRAM detection, useful for save-type handling.
- `meeq/JoypadTest-N64` (https://github.com/meeq/JoypadTest-N64): Unlicense; checked-in `JoypadTest.z64`, `RumbleShortTest.z64`, `ControllerPakDump.z64` etc. (each 1,064,960 B). Good input and pak smoke tests.
- `vrgl117-games/sblobber64` (https://github.com/vrgl117-games/sblobber64): MIT ("MIT License / Copyright (c) 2020 vrgl117.games"), release `n64brew-jam-1` asset `sblobber64.z64` (5,819,136 B), N64brew Jam #1 entry made with libdragon, with graphics so a better GLideN64 test; asset licensing not separately documented in what I read.
- `vrgl117-games/minesweeper-N64`: Unlicense, checked-in `minesweeper-64.z64` (4,198,400 B).
- `meeq/flappybird-n64`: licence is a BSD-style text ("BSD License, Copyright (c) 2017-2022 Christopher Bonhage"; 2-clause style conditions read), release v1.7 `FlappyBird-v1.7.z64` (458,752 B). Name and sprites resemble a trademarked game, so I would skip it.
- `DragonMinded/libdragon` (https://github.com/DragonMinded/libdragon, Unlicense, text read: "This is free and unencumbered software released into the public domain"): `examples/` has 20+ examples (`rdpqdemo`, `spriteanim`, `fontdemo`, `mixertest`, `rspqdemo` ...) but **no prebuilt ROMs** in releases (only toolchain packages), and we have no mips64 toolchain. Build needs `libdragon` toolchain or its Docker image.

**Nintendo DS extras**
- `Coimbrice/quina-ds` (https://github.com/Coimbrice/quina-ds): MIT, release v1.0 `quina.nds` (2,551,808 B), Portuguese word game, 2D.
- `moltony/ds-craft` (https://github.com/moltony/ds-craft): MIT ("Copyright (c) 2024 moltony"), releases `ds-craft-beta1.7.1.nds` (2,464,768 B), unmaintained, Minecraft-inspired naming (trademark risk), 2D.
- `RocketRobz/RocketVideoPlayer`: MIT, `RocketVideoPlayer.nds` (279,552 B) but plays `.rvid` files; no standalone content.
- 3D DS tests: `AntonioND/nitro-engine` (3D engine with examples; GitHub mirror releases carry no binaries; licence not read) and `blocksds/sdk` (`examples/graphics_3d` etc.; licence folder has `cc0-1.0.txt`, `mit.txt`, `zlib.txt`, per-example licence UNVERIFIED; no prebuilt binaries in releases). Needs BlocksDS toolchain (not installed). DS 3D smoke tests will therefore need a local build.

**PSP extras**
- `pspdev/pspsdk` (https://github.com/pspdev/pspsdk) licence file: BSD 3-clause style ("Copyright (c) 2005 adresd, Marcus R. Brown, James Forshaw, John Kelley, Jesper Svennevid... 3. The names of the authors may not be used to endorse or promote products..."). Samples build with the pspdev toolchain; no prebuilt binaries seen.
- **`hrydgard/pspautotests` should NOT be redistributed**: its `LICENSE.txt` literally reads "TO FILL WITH THE LEAST RESTRICTIVE COMPATIBLE LICENSE" (no licence granted), GitHub reports NOASSERTION. It contains prebuilt `.prx`, `.elf` and `EBOOT.PBP` (e.g. `demos/3dstudio.prx` 109,682 B, `demos/cube.pbp`, `common/EBOOT.PBP` 554,355 B), which would be excellent 3D tests, but use them locally only (git submodule or a documented download step, not committed). PPSSPP's own `unittest/` directory is C++ unit tests, not ROMs.
- 3D-capable open PSP prebuilts with permissive licences: none confirmed. Candidates to re-check: `Hauntlight/psp-forge` (MIT, a toolkit), `suicvne/psp-game` (MIT, source only).

Recommended repo layout for test content: `Homebrew/<system>/` with the `LICENSE` text and a `SOURCE.md` (URL, commit/tag, SHA-256) next to each binary, and the MIT/Unlicense notice added to `THIRD_PARTY_NOTICES.md`.

---

## 7. Open items / what to verify on hardware

1. Build the three no-JIT cores for `ios-arm64`, `tvos-arm64` and `osx` with the flags in section 1 and confirm they link (stale `-miphoneos-version-min` values, PPSSPP `TARGET_ARCH=arm`, `HAVE_NEON` on melonDS).
2. Measure on a real A17/A18 iPhone and an Apple TV 4K: Mupen64Plus-Next (cached interpreter, GLideN64, FB emulation on/off), melonDS (threaded software renderer), PPSSPP (IR interpreter, GLES).
3. Check that Apple's ES3 driver exposes `GL_EXT_shader_framebuffer_fetch` (affects GLideN64 depth/coverage path).
4. Resolve angrylion's licence (or leave it out), and the unread PPSSPP `ext/` licences before App Store submission.
5. Decide the PPSSPP thread model for GL (emu thread needs its own shared EAGLContext), or use `ppsspp_backend=none` as a fallback.
6. Read Provenance `update-dylib-pins.sh` / `release-assets.sha256` if exact buildbot-pinned core versions are wanted.

## Sources actually read

- Clones: github.com/libretro/mupen64plus-libretro-nx (Makefile, Makefile.common, libretro/libretro.c, libretro/libretro_core_options.h, libretro-common/glsm/glsm.c, GLideN64/LICENSE, GLideN64/src/Graphics/OpenGLContext/opengl_GLInfo.cpp, opengl_TextureManipulationObjectFactory.cpp, mupen64plus-rsp-paraLLEl/LICENSE*, mupen64plus-video-paraLLEl/parallel-rdp/LICENSE); github.com/libretro/melonDS (Makefile, Makefile.common, src/libretro/libretro.cpp, freebios/drastic_bios_readme.txt); github.com/JesseTG/melonds-ds (CMakeLists.txt, README.md, CHANGELOG.md); github.com/libretro/desmume (Makefile.libretro, libretro_core_options.h, COPYING); github.com/hrydgard/ppsspp (libretro/*, docs/metal-backend.md, ext/ffmpeg/README.md, ext/ffmpeg-build/config.h, LICENSE.TXT, Core/System.cpp); github.com/Provenance-Emu/Provenance (README.md, LICENSES.md, DEVELOPER.md, CHANGELOG.md, Cores/Mupen64Plus/{VERSIONS,PATCHES.md}, Cores/PPSSPP/{PATCHES.md,README.md}, CoresRetro/RetroArch/scripts/{cores.yml,urls-appstore*.txt}, PVCoreBridgeRetro/Sources/PVLibRetro/PVLibRetroGLESCore.m); github.com/Manic-EMU/ManicEMU (README.md, .gitmodules, THIRD_PARTY_NOTICES.md, Cores/, System.core/Libretro/info/mupen64plus_next_gles3_libretro.info, ManicEmu.xcodeproj/project.pbxproj); github.com/Daiuno/RetroArch branch manicemu (gfx/drivers_context/cocoa_gl_ctx.m).
- libretro-super recipes via `gh api`: recipes/apple/cores-ios-arm64-generic, cores-tvos-arm64-generic.
- Xcode 27.2 SDK headers: AppleTVOS27.2.sdk and iPhoneOS27.2.sdk `OpenGLES.framework/Headers/{EAGL.h,EAGLIOSurface.h,OpenGLESAvailability.h,ES3/gl.h}`; MacOSX27.2.sdk `OpenGL.framework/Versions/A/Headers/{gl3.h,CGLIOSurface.h}`.
- Issues: https://github.com/libretro/mupen64plus-libretro-nx/issues/196, /219, /542.
- Buildbot HEAD requests only: https://buildbot.libretro.com/nightly/apple/{ios-arm64,tvos-arm64}/latest/ and `.../osx/arm64/latest/`.
- Test content repos: github.com/joyrider3774/mazethingie_embedded, sokoban_embedded (README + release assets), meeq/SaveTest-N64, meeq/JoypadTest-N64, vrgl117-games/sblobber64, meeq/flappybird-n64, DragonMinded/libdragon, Coimbrice/quina-ds, moltony/ds-craft, RocketRobz/RocketVideoPlayer, blocksds/sdk, hrydgard/pspautotests (LICENSE.txt, README), pspdev/pspsdk (LICENSE).
- Web search results only (not opened): libretro forum threads on parallel-n64 on jailbroken iOS 9; AUR listing for angrylion-plus (MAME licence tag).
