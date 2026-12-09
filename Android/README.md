# Parlor for Android (beta shell)

Kotlin + Jetpack Compose app that runs the shared Rust libretro host (`crates/parlor-host`) and an Android build of the mGBA core, rendering through GLES3 with a sharp-bilinear shader, audio through `AudioTrack`, touch skin overlay (the Parlor skin JSON from `docs/SKINS.md`) and gamepad/keyboard input. It opens on a **library shelf**: the free homebrew starter pack (built from `Showcase/` and `Homebrew/` through `Showcase/starter-pack.json`, about 8 MB, credits and licences screen under About) plus anything the user adds with **Add games** (several files at once, or a whole folder, through the Storage Access Framework; zips are extracted, cue/m3u/CHD sets become one game). Systems come from the shared `data/systems.json`; a game whose core is not in this build says so on its card. Architecture and plan: [`docs/ANDROID.md`](../docs/ANDROID.md).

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

## Library and import

| Piece | What |
|---|---|
| `library/Systems.kt` | loads `assets/systems.json` (copied from `data/systems.json` at build), header sniff + extension detection, core lookup in `nativeLibraryDir` |
| `library/Importer.kt` | SAF files/tree -> staged copy -> zip extract (zip-slip, entry-count and inflate-ratio guards) -> cue/m3u grouping -> CRC-32 (streamed) -> duplicate check -> `files/games/<id>/` |
| `library/Library.kt` | JSON index, last-played, starter-pack seeding, title cleanup |
| `library/LibraryUi.kt` | shelf grid, system chips (only systems you have games for), Continue row, About (Beta badge, version), Credits |

No storage permission is requested. Hash-database identification (No-Intro DATs, as on Apple) downloads data, so it waits for the online milestone; until then titles come from the file name. The Apple reference is `Apple/Parlor/Sources/Library/Importer.swift` and `docs/IMPORT.md` (parlor-import).

## Release builds, signing, versions

* **Version policy:** `versionName` is `0.x.y` (beta); release candidates are tagged `android-v0.x.y-rc.N` and go to Play's closed track (`alpha`), `android-v0.x.y` is a beta refresh; `1.0.0` only when production is wanted. `versionCode` is the CI run number (`-PparlorVersionCode`), local builds use 1.
* **Outputs:** `./gradlew bundleRelease` -> `app/build/outputs/bundle/release/app-release.aab` (upload this); `./gradlew assembleRelease` -> APK for sideloading. Without the signing env vars both are produced unsigned (CI never does this; unsigned cannot be uploaded or installed).
* **targetSdk 36** (Play requires 36 for new apps and updates since 2026-08-31, [source](https://developer.android.com/google/play/requirements/target-sdk)), minSdk 26, arm64-v8a only, R8 + resource shrinking, JNI keep rules in `proguard-rules.pro`.
* **16 KB pages:** `scripts/check-android-16k.sh` checks every `.so` (jniLibs, CMake output, or the APK/AAB you pass: `scripts/check-android-16k.sh Android/Parlor/app/build/outputs/bundle/release/app-release.aab`). It runs in CI before upload.
* **Permissions:** `INTERNET` only, for Play with friends (the relay); Data safety is answered in `docs/PLAY-DATA-SAFETY.md`. No camera permission: scanning a friend's code uses Google's code scanner. No storage permission, ever: the Storage Access Framework hands over exactly what the user picks.

### Upload key and the five GitHub secrets (owner, once)

The key is created by you; nothing in the repo or this session created or read one. Use a dedicated Parlor key (Play App Signing keeps the real signing key, this is only the upload key):

```bash
mkdir -p ~/.android-keys/parlor && chmod 700 ~/.android-keys/parlor
openssl rand -base64 24 | tr -d '\n' > ~/.android-keys/parlor/password.txt && chmod 600 ~/.android-keys/parlor/password.txt
keytool -genkeypair -v -keystore ~/.android-keys/parlor/parlor-upload.jks -alias parlor -keyalg RSA -keysize 4096 -validity 9125 \
  -storepass "$(cat ~/.android-keys/parlor/password.txt)" -keypass "$(cat ~/.android-keys/parlor/password.txt)" \
  -dname "CN=Parlor Upload, O=Apps By Blaine, C=US"
```

Back the `.jks` and `password.txt` up somewhere safe (losing the upload key means a Play support reset). Then, on the Parlor GitHub repo (`gh secret set` reads the value from stdin, nothing is printed):

```bash
cd ~/.android-keys/parlor
base64 < parlor-upload.jks | gh secret set ANDROID_KEYSTORE_BASE64 -R blaineam/Parlor
gh secret set ANDROID_KEYSTORE_PASSWORD -R blaineam/Parlor < password.txt
printf parlor | gh secret set ANDROID_KEY_ALIAS -R blaineam/Parlor
gh secret set ANDROID_KEY_PASSWORD -R blaineam/Parlor < password.txt
gh secret set PLAY_SERVICE_ACCOUNT_JSON -R blaineam/Parlor < /path/to/the-existing-play-service-account.json
```

| Secret | What |
|---|---|
| `ANDROID_KEYSTORE_BASE64` | base64 of `parlor-upload.jks` |
| `ANDROID_KEYSTORE_PASSWORD` | store password |
| `ANDROID_KEY_ALIAS` | `parlor` |
| `ANDROID_KEY_PASSWORD` | key password (same as store above) |
| `PLAY_SERVICE_ACCOUNT_JSON` | JSON of the service account used for Haven/Blip; grant it *Release* on Neon Parlor in Console > Users and permissions |

Repo variables (optional): `PLAY_TRACK` pins every tag to one track, `PLAY_RELEASE_STATUS=draft` until the first release exists (the API only accepts draft before the first published release), `PLAY_ALLOW_PRODUCTION=true` for production tags.

Local signed build (same env names CI uses):

```bash
export PARLOR_KEYSTORE_FILE=~/.android-keys/parlor/parlor-upload.jks PARLOR_KEY_ALIAS=parlor
export PARLOR_KEYSTORE_PASSWORD="$(cat ~/.android-keys/parlor/password.txt)" PARLOR_KEY_PASSWORD="$PARLOR_KEYSTORE_PASSWORD"
cd Android/Parlor && JAVA_HOME=/opt/homebrew/opt/openjdk@17 ./gradlew bundleRelease assembleRelease -PparlorVersionCode=1 -PparlorVersionName=0.1.0
```

## Not in the beta shell yet

Multiple cores beyond what `Android/cores.txt` lists, shader presets, Oboe, netplay, RetroAchievements UI, cheats UI, skin import, sync bundle, localisation (see `docs/ANDROID-LAUNCH.md`).
