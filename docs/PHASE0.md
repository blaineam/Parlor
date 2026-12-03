# Phase 0 spike results (2026-12-02)

Goal: one libretro core rendering through Metal on iOS with controller/touch input.

**Result: working in the iOS Simulator** (iPhone 17 Pro Max, iOS 27.0, arm64). mGBA (libretro, MPL-2.0, pinned `1cf9aba`) built via CMake as a dylib, wrapped in a signed `.framework` inside the app bundle, `dlopen`ed by a Swift libretro frontend, software frame converted to BGRA and drawn by a Metal sharp-bilinear (+optional scanline) shader, audio through `AVAudioSourceNode`, input from GameController + on-screen touch pad. Bundled content: Tobu Tobu Girl (MIT code, CC BY 4.0 assets; see `Apple/Parlor/Resources/Homebrew/ATTRIBUTION.md`). Tapping Start on the touch pad advanced from the title to gameplay.

Measured (simulator, not a device): 59.4-60.4 fps steady, ~56 presented frames/s, audio underruns only during startup (235, then flat).

**Real number that corrects an estimate:** `retro_serialize_size()` for mGBA running a GB ROM is **202,816 bytes**, not the ~30-60 KB estimated in the netplay research. Rollback is still cheap (200 KB x 9 frames), but all size estimates in `research/netplay.md` should be treated as lower bounds until each core is measured.

Not done yet: on-device run (needs the device build and team signing), physical controller test, save/load state round-trip hash check, tvOS/macOS targets, Rust host (the spike frontend is Swift; the design moves it to Rust in Phase 1), 8-controller port mapping, any other core.

## Build
```
scripts/build-core-mgba.sh iphonesimulator   # also: iphoneos, macosx
cd Apple/Parlor && xcodegen generate
xcodebuild -project Parlor.xcodeproj -scheme Parlor -destination 'generic/platform=iOS Simulator' -derivedDataPath ../../build/dd CODE_SIGNING_ALLOWED=NO build
```
Launch with `--autotest` to print fps/underrun lines.
