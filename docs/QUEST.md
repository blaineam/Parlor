# Parlor on Meta Quest (exploratory)

Status 2026-12-03: **untested on hardware.** The Quest runs Horizon OS, an Android fork, so the existing Android APK (`Android/Parlor`, arm64-v8a, 16 KB aligned, targetSdk 36) installs as a **2D panel app**: a floating window in the headset, like a tablet. Nothing is forked. Quest-specific code is limited to a manifest block and `Quest.kt`. Statements below marked *(unverified)* come from Meta's public docs or general knowledge, not from a run on a headset.

## 1. What works today (2D panel app)

| Area | Expectation |
|---|---|
| Install | `adb install` of the CI `app-release.apk` (or debug APK). Needs Developer Mode on the Quest. |
| Rendering | GLES 3 `GLSurfaceView` inside the panel; Horizon composites the panel. Fine for 2D emulation. *(unverified)* |
| Audio | Normal Android audio output; plays through the headset. |
| Library / import | Storage Access Framework picker (Horizon's Files app). Easiest: `adb push` ROMs to `/sdcard/Download/` and pick them there. |
| Pointer | Touch controller ray + trigger arrives as a single touch. Library, About and the in-game Save/Load/Reset buttons work. The on-screen touch skin is single-finger only, so it is poor for play. |
| Bluetooth pads | Xbox / PlayStation / 8BitDo pads paired in Quest settings arrive as normal Android gamepads. Existing `Controllers.kt` mapping applies (RetroPad layout, up to 8 ports). **Best option today.** |
| Touch controllers as gamepad | Meta documents controller buttons reaching 2D apps as gamepad key events *(unverified)*; if so, A/B/X/Y, thumbstick, triggers, grips and Menu map through the existing code unchanged. Checklist item below tells us. |
| Keyboard | Paired Bluetooth keyboard drives port 0 (arrows/WASD, Z/X, Enter, Right Shift; F5/F7 quick save/load; Tab fast-forward). |
| Hand tracking | Off for 2D apps beyond Horizon's system pointer; not used. |

## 2. What changed in this branch (the smallest set)

* `AndroidManifest.xml`: `com.oculus.supportedDevices` = `quest2|questpro|quest3|quest3s`; `resizeableActivity=true`; a `<layout>` default of 1024x640 dp with a 480x320 minimum so the panel opens roomy and landscape. Other devices ignore all of it. No VR category and no `vr.headtracking` feature: those are for immersive apps.
* `Quest.kt`: detects Horizon OS (manufacturer Oculus/Meta or the `oculus.hardware.standalone_vr` feature).
* `MainActivity.kt`: on Quest the in-game toolbar and HUD are larger (panel is viewed from arm's length through a pointer), and the **touch skin is hidden once a pad or controller is connected**. With no pad, the skin still shows so pointer play remains possible.

Not changed (decide after hardware testing): rebinding UI, a controller-specific default map, library grid density, CRT/scanline filter (the Apple CRT look is separate work and would be shared with Android first).

## 3. Sideload steps (owner)

1. Quest phone app (Meta Horizon) > Devices > Headset settings > Developer Mode on. A developer organization is required once (free, developers.meta.com/horizon/manage). Reboot the headset.
2. USB-C to the Mac, put the headset on, **Allow USB debugging** (tick "Always allow").
3. Get the APK: the `android` workflow artifact `app-release.apk` for this branch (or the GitHub Release once a clean `android-v*` tag exists).
4. ```bash
   adb devices            # should list the Quest as "device"
   adb install -r app-release.apk
   adb push ~/path/to/your/games/ /sdcard/Download/parlor-games   # optional: your own files
   ```
   Wireless: `adb tcpip 5555`, then `adb connect <quest-ip>:5555`.
5. In the headset: Library (grid icon) > Apps > filter **Unknown Sources** > Neon Parlor.

### Test checklist (please report each as pass/fail/notes)
- [ ] Installs; app appears under Unknown Sources; opens as a panel at a sensible size and is resizable.
- [ ] Library readable at arm's length; pointer + trigger selects a game; the starter pack launches.
- [ ] Video is smooth, correct aspect, no tearing; audio has no crackle (HUD line shows `underruns`).
- [ ] **No pad connected:** do Touch controller buttons do anything in a game? Which? (decides the default map)
- [ ] Pair a Bluetooth pad in Quest settings: does the HUD show `pads 1` and the touch skin disappear? Does it play?
- [ ] Bluetooth keyboard drives the game; F5/F7 save/load.
- [ ] Save, leave to Library, relaunch: Continue row resumes.
- [ ] Take the headset off and put it on: game pauses/resumes without a crash.
- [ ] Import: `Add games` can see `/sdcard/Download/parlor-games`.

## 4. Options for a nicer experience

| Option | What you get | Cost |
|---|---|---|
| **A. Stay a 2D panel (now)** | Floating window you can scale in the room; pad/keyboard input; one APK for phones, tablets, Quest. | Done. |
| **B. Immersive screen via Meta Spatial SDK** (Kotlin, Android Studio, Compose-friendly) | Same app process; add a spatial Activity that places the existing GL texture on a big curved/flat quad in a passthrough room, adjustable size and distance, optional CRT shader and room glow. Reuses `Emulator`/`GameRenderer`. Kotlin-only. | Medium. New activity + SDK dependency, only in a Quest flavour, so phone builds stay unchanged. |
| **C. OpenXR native** (Rust or C++) | Full control, lowest latency, single code path with the Rust host. | High. Separate native renderer, own input and UI. Not worth it for a 2D emulator. |

Recommendation: ship A to the owner via sideload, then spike B (below) for a Quest-only product flavour. Skip C.

Spike status (task step 3): **not started.** It needs the Spatial SDK plus a headset to judge it, and the Mac is overloaded; revisit once the checklist above says the panel path is solid.

## 5. Distribution

* **Now: sideload.** GitHub Releases already attaches the APK on clean `android-v*` tags (ANDROID-LAUNCH.md). The Quest needs no store for that. Owner-only, no review.
* **Later: Meta Horizon Store.** Requires a Meta developer account and a developer organization (data-use checkups, a verified payout/identity setup is only needed for paid apps), an app record, **Horizon-specific packaging**: a release APK signed with the app's own key and the supported-devices metadata above, plus store art (icon, cover, hero, screenshots), a privacy policy URL, age rating, and the Data Use Checkup. A free app needs no payment setup. Submissions go through Meta's review for VRC (technical requirements; 2D apps have their own, lighter checks) and content policy. **Emulators are a policy question**: Meta's store rules on emulators and third-party IP were not confirmed here; read the live Horizon developer policy and ask before investing. Release channels (Alpha/Beta) allow invite-only testing without public review, which fits the beta stance. *(All of this is from general knowledge; verify against developers.meta.com/horizon before acting.)*
* Play's closed-test build is unaffected: the extra manifest meta-data is inert on phones.

## 6. Style notes
No console logos or trade dress in the Quest listing or any screenshots; use only the bundled homebrew starter pack for captures.
