# Parlor for Android (Phase 0 spike)

Kotlin + Jetpack Compose app that runs the shared Rust libretro host (`crates/parlor-host`) and an Android build of the mGBA core, rendering through GLES3 with a sharp-bilinear shader, audio through `AudioTrack`, touch skin overlay (the Parlor skin JSON from `docs/SKINS.md`) and gamepad/keyboard input. It boots straight into the bundled homebrew **Tobu Tobu Girl** (MIT code, CC BY 4.0 assets, see `assets/homebrew/ATTRIBUTION.md`); **Open** loads any ROM through the Storage Access Framework. Architecture and plan: [`docs/ANDROID.md`](../docs/ANDROID.md).

## Requirements (macOS)

* Android SDK with platform 35, build-tools 34+, **NDK 27.1.12297006**, CMake 3.22.1 (`brew install --cask android-commandlinetools`, then `sdkmanager "platforms;android-35" "ndk;27.1.12297006" "cmake;3.22.1"`). `scripts/android-env.sh` finds the SDK in `ANDROID_HOME`, `~/Library/Android/sdk` or the Homebrew location.
* Rust with the Android target: `rustup target add aarch64-linux-android` (and `export PATH="$HOME/.cargo/bin:$PATH"`).
* JDK 17 (`brew install openjdk@17`); the Gradle wrapper (8.11.1) is checked in.

## Build

```bash
Android/build-apk.sh        # host (Rust) -> mGBA core -> ./gradlew assembleDebug
```

or step by step (serial; each step is a heavy build):

```bash
scripts/build-host-android.sh arm64-v8a    # build/android/host/arm64-v8a/libparlor_host.a
scripts/build-core-android.sh mgba arm64-v8a   # Android/Parlor/app/src/main/jniLibs/arm64-v8a/libmgba_libretro.so
cd Android/Parlor && JAVA_HOME=/opt/homebrew/opt/openjdk@17 ./gradlew assembleDebug
```

Output: `Android/Parlor/app/build/outputs/apk/debug/app-debug.apk` (arm64-v8a only).

## Run

```bash
adb install -r Android/Parlor/app/build/outputs/apk/debug/app-debug.apk
adb shell am start -n com.blainemiller.parlor/.MainActivity
adb logcat -s Parlor            # core load, AV info, resume state
```

An arm64 AVD (Apple Silicon) works; the repo's cores are arm64-only. The top-right HUD shows frames run, frames presented, audio underruns and connected pads.

Controls: touch skin; gamepad (RetroPad layout, up to 8 pads to ports 0-7); keyboard arrows, Z/X = B/A, Enter = Start, Right Shift = Select, F5/F7 = save/load state, Tab = fast-forward. Backgrounding writes the SRAM and an auto-state; relaunch resumes.

## Layout

| Path | What |
|---|---|
| `Parlor/app/src/main/cpp/` | `parlor_jni.c` JNI shim over `parlor_host.h`, CMake linking `libparlor_host.a` |
| `.../kotlin/.../Emulator.kt` | emulation thread, audio-paced loop, frame handoff, SRAM/auto-state |
| `.../GameRenderer.kt` | GLES3 texture upload + sharp-bilinear shader |
| `.../Skin.kt`, `MainActivity.kt` | skin parser + geometry, Compose touch overlay, SAF open |
| `.../Controllers.kt` | `InputDevice` pads to libretro ports |
| `.../assets/` | Slate skin JSON, Tobu Tobu Girl ROM + licence |
| `.../res/drawable/ic_launcher_*.png` | adaptive icon (Gather mark from `docs/assets/icon/src`, cream core on indigo) |

## Not in the spike

Library UI, multiple cores, shader presets, Oboe, netplay (`RelayClient`), RetroAchievements UI, cheats UI, sync bundle, release signing: all planned in `docs/ANDROID.md`.
