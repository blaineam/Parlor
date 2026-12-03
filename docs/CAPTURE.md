# Clean capture and streaming

Players can record, clip and stream their play. "Clean" means **only the game's picture and sound**. Parlor's menus, touch controls, toasts, achievement pop-ups, controller HUD and the player's name are never in it.

There is no Parlor server and no account. Video goes from the device to a file, or straight to the streaming service the player chooses.

## How it works

```
core frame ──► GameRenderer texture ──► on-screen pass (+ SwiftUI UI on top)
                      │
                      ├──► capture tap: same shader, own pixel buffer ──► VideoToolbox (HEVC / H.264) ──┐
                      └──► external / clean-window mirror view                                        │
core audio ──► AudioOut ring ──► speakers                                                             ├─► replay ring · .mp4 file · RTMP(S)
              └─ capture tap (Int16, before the mixer) ──► 48 kHz ──► AAC ────────────────────────────┘
mic (opt-in) ─────────────────────────────────────────────────────► mixed in before AAC
```

* **The tap is below the UI.** `GameRenderer` calls `CaptureRenderTap.afterDraw` with the finished *game texture*. The tap draws that texture again with the same fragment shader into an encoder-owned `CVPixelBuffer`. SwiftUI overlays are never rendered into a texture the tap can read, so they cannot leak in. `CleanCaptureTests` puts a green view over the game and asserts no green pixel reaches the capture.
* **Audio is the core's own samples**, copied in `AudioOut`'s render callback before the system mixer, so UI sounds, other apps and notifications are never in it.
* **Zero-copy video.** Pixel buffers come from an IOSurface-backed pool; Metal draws straight into them and VideoToolbox reads them. Nothing is copied on the CPU.
* **One encoder pair per session**, shared by all outputs (replay ring, file, stream). Encoded samples are fanned out; the picture is never encoded twice.
* **Emulation never waits for capture.** The tap runs on the render thread after the on-screen frame. The pixel-buffer pool refuses (instead of growing) when the encoder holds three frames; that capture frame is dropped and counted. Audio crosses the real-time thread through a lock-try ring that drops, never blocks. The emulation thread does not touch capture at all.
* **Frame pacing** follows the core: a capture frame is made only for a new core frame, never faster than the core's fps (or the stream preset's fps if lower), plus a slow keep-alive (2 fps) while the game is paused so a live stream stays up.
* **A/V sync.** Video is stamped from the host clock when rendered; audio from its sample count anchored to the same clock and re-anchored if the two drift more than 80 ms (`CaptureTimeline`, unit-tested).
* **Thermal / power.** `AdaptivePolicy`: warm → CRT/LCD look off in the capture; serious → at most 720p and 60 % bitrate (changed live on the encoder); critical → capture stops with a message; Low Power Mode → at most 1080p.

## Features

| | |
|---|---|
| Record | Pause menu, a top-bar button, a controller hotkey ("Start / stop recording", map it under Controllers) or ⇧⌘R-style key on a keyboard. H.265 (default) or H.264, 4–20 Mbps. Saved to `Documents/Captures` (visible in the Files app on iOS; `Captures` in the app container on macOS). Share sheet, Save to Photos (iOS; add-only permission asked when tapped). |
| Resolution | Native (the core's own picture), 720p, 1080p, 1440p, 4K. "Whole-number scaling" letterboxes at the largest integer multiple for crisp pixels. The CRT/LCD look can be included or left out. |
| Instant replay | Opt-in. Keeps 15–120 s of *encoded* video+audio in a memory-bounded ring (48 MB cap, always starts on a keyframe). "Save the last N seconds" writes an `.mp4` without re-encoding. Costs a little battery while on, so it is off by default. |
| Screenshots | Clean PNG at the capture resolution. |
| GIF | From the last clip: last 6 s, 15 fps, 480 px wide. |
| Streamer mode | Hides the RetroAchievements name and avatar in the app; the capture is already UI-free. Optional capture-safe achievement banner (title and points only, never who earned it). Cannot hide system notification banners: apps can't. The sheet says to turn on Do Not Disturb. Capture-safe pause: opening the Parlor menu pauses the game; the capture keeps showing the last game frame, never the menu. |
| Live stream | RTMP and RTMPS to any service (Twitch, YouTube, custom servers). Stream key stored in the Keychain (`WhenUnlockedThisDeviceOnly`). Presets 480p30 to 1080p60, low-latency mode (VideoToolbox low-latency rate control, 2 s keyframes). Health HUD (bitrate, dropped frames, thermal, errors) is app UI, outside the capture. If the network can't keep up, P-frames are dropped until the next keyframe; audio keeps flowing. |
| Commentary | Microphone mixed into the recording/stream. Off by default; the permission is requested only when commentary is on and a recording or stream starts. Use headphones so the game doesn't bleed into the mic. |
| Game-only second screen | iPhone/iPad: AirPlay or a USB-C/HDMI display opens a separate scene that shows only the game (letterboxed or whole-number scaled); the device keeps its controls. macOS: **Second window for OBS** (borderless, always on top optional); in OBS use *Window Capture*. |

## Live-stream transport: what was evaluated

* **RTMP/RTMPS (implemented).** Accepted by every big service. Implemented in about 600 lines of Swift (`RTMPProtocol.swift`, `RTMPPublisher.swift`, Network.framework for TCP/TLS, no dependency): handshake, connect, createStream, publish, FLV muxing of H.264 (avcC) and AAC-LC. HEVC is sent as "enhanced RTMP" (`hvc1`) and is only selected when the player picks HEVC for a custom server; the stream presets use H.264, which everything accepts.
* **HaishinKit** (BSD-3-Clause when last checked: **not re-verified, no network check was done in this work**) would also work, but it is a large dependency for a feature that needs a few hundred lines. Re-check the license before adopting it.
* **SRT** needs libsrt (MPL-2.0, C++) built for iOS, macOS and tvOS plus bonding it into the Rust host or Swift. Big services mostly don't take SRT. Deferred.
* **WHIP/WebRTC** needs a WebRTC stack (tens of MB) and few services accept it yet. Deferred.
* **NDI** is proprietary; not used. **Virtual camera / Syphon**: a macOS camera extension is a separate signed system extension and Syphon is a third-party framework; neither is "lean", so the documented path is the game-only window plus OBS Window Capture.
* **ReplayKit** captures the whole screen (all UI), so it is not used and not relied on. It is the only way to capture *another* app's output, which Parlor doesn't need.

## What each platform can and cannot do

| | iOS / iPadOS | macOS | tvOS |
|---|---|---|---|
| Clean record, replay, screenshots, GIF | yes | yes | recording works in the app's cache folder only (tvOS keeps no user files; the app can't share them, so recordings there are mostly useful for streaming). No Photos/Files. |
| RTMP(S) stream | yes | yes | yes in code (Network.framework, VideoToolbox); **not run on a device** |
| Game-only second screen | AirPlay / USB-C scene | clean window | the TV *is* the display, so a clean AirPlay-out is not needed; AirPlay *mirroring from* Apple TV is the system's |
| Microphone commentary | yes (permission) | yes (permission; entitlement `audio-input`) | no mic API |
| Hide system banners | no (Do Not Disturb) | no | no |

## Last-frame covers (library)

`session.capture.writeLastFrameThumbnail(to: url, maxEdge: 480)` (async; `.jpg` or `.png`) and `lastCleanFrame(maxEdge:)` return the last game picture at thumbnail size: game texture only, correct aspect, no letterbox, no CRT/LCD look, drawn on the GPU at the small size (no full-size readback, nothing on the emulation thread). A dual-screen core's single framebuffer already contains both screens. While streamer mode is on they write nothing and return nil, so call them at pause/background/exit and treat `false`/nil as "keep the old cover".

## Rights, App Review and privacy

* The first time the player records or goes live Parlor shows: *"You are responsible for streaming and sharing only games and content you have the rights to…"*. The stream sheet repeats it. The bundled homebrew games are free to stream; the docs and onboarding examples favour them.
* Nothing in capture changes what App Review guideline 4.7 looks at: Parlor still ships no commercial content, runs bundled cores, and loads only content the user brings.
* A red/pink recording indicator ("REC m:ss", "LIVE") is always on screen while anything is captured. The microphone permission string is shown only when commentary is used; Photos permission is *add-only* and only asked on "Save to Photos".
* The stream key never leaves the Keychain except to be sent to the server the player typed in. No analytics, no accounts.
* Tether's invite lobby "spectate" link is **not** video. The free relay carries game inputs only; video streaming is this separate feature, direct to a streaming service.

## Testing

* `Tests/Logic/CaptureTests.swift` (no app host): ring buffer bounds and keyframe starts, timestamps and drift re-anchoring, geometry, thermal policy, AMF and chunk framing, a real VideoToolbox/AAC/AVAssetWriter record validated with AVAsset (duration, tracks, size, fps, A/V overlap), replay save, pool back-pressure, and RTMP publishing to an **in-process RTMP sink** (also refusal and unreachable server).
* `Tests/CaptureHostTests.swift` (app host): clean-capture exclusion (a UI layer over the game never reaches the capture), shader look only when asked, and a headless run of the bundled homebrew through the real core, tap and encoder to an `.mp4` validated with AVAsset.
* `scripts/capture-rtmp-test.sh` runs a throw-away local ingest with `ffmpeg -listen 1` (no external service) so a real build can be checked end to end.

## Not verified here

External-display scenes (AirPlay / USB-C) and the microphone need real hardware; tvOS recording and streaming were built, not run on a device. The scene manifest that declares the external-display role is in `project.yml` (`UIApplicationSupportsMultipleScenes` stays `false`: Parlor runs one core per process, so no extra app windows). Whether iOS delivers the external scene with that flag false has to be checked on a device with AirPlay or a USB-C display; if it doesn't connect, the system falls back to ordinary mirroring (which would show the whole app) and the flag needs to be `true` with multi-window handling.

On the simulator HEVC is used by the tests: its software H.264 encoder only emits frames when flushed. Macs and devices use the hardware H.264/HEVC encoders. Thresholds in the throughput tests are loose because they ran on a heavily loaded machine; the frame counts, drops and timestamps are what they assert.
