# Flash movies (.swf)

Parlor plays `.swf` files as a system of their own ("Flash Games", short name "SWF") on iPhone, iPad and Mac, with the
[Ruffle](https://ruffle.rs) web runtime bundled in the app. It is not a libretro core: there is no frame buffer to pull, so the
player is a sealed web view inside Parlor's usual player chrome. Windows and Linux play it with Ruffle's desktop player in its own
window (section 13). Android plays it in a sealed web view too (docs/FLASH-ANDROID.md). Apple TV does not have it yet (sections 8 to 11).

## 1. What ships

| Part | Where | Notes |
|---|---|---|
| Ruffle 0.6.0 web build (self-hosted) | `Apple/Parlor/Resources/Flash/ruffle/` | `ruffle.js` 465 KB, `core.ruffle.*.js` 108 KB, one `.wasm` 14.2 MB (about 5.0 MB compressed in the IPA), `LICENSE_MIT`, `LICENSE_APACHE`. Byte-identical to the copy vendored in the Lathe package. MIT OR Apache-2.0, used under MIT. |
| Player page | `Resources/Flash/player.html` | Original Parlor work. Options, input injection, saves bridge, screenshots, recording. |
| Registry | `Core/SystemRegistry.swift` (`flash`, core `ruffle`), `Core/SystemLooks.swift`, `Design/Systems/MediaArt.swift` | An original "web card" drawing, era "Web", accent violet. No Adobe, Macromedia or Flash logo anywhere. |
| Library | `Library/Import/FlashFormat.swift`, `Library/Importer.swift` | Header sniffing and import (section 3). |
| Player | `Sources/Flash/*` | `FlashHost` (web view), `FlashSchemeHandler`, `FlashSession`, `FlashViews`, `FlashRuntime`. |
| Input | `Input/Core/FlashInputMap.swift` | Pad to keys and cursor (section 5). |
| Skin | `Skins/Core/BuiltInLayouts.swift`, `ClassicSkins.swift` | A `flash` Classic layout. |
| Test game | `Homebrew/flash/` | "Burrow Pop", original, AGPL-3.0-or-later. |

The runtime is in the app bundle and is never downloaded (App Review 2.5.2). It is added to the iOS and Mac targets only
(`project.yml`: `Resources/Flash` is a resource of `Parlor` and `ParlorMac`, not `ParlorTV`).

## 2. Network: sealed by default

A Flash movie's script can ask for any URL. A downloaded game has no business doing that unasked, so the default is **none**,
enforced in five layers so that one mistake in one of them is not a hole:

1. The web view loads `parlor-flash://player/index.html`. Its scheme handler serves exactly three things: the page, the
   runtime files under `/ruffle/` (resolved by whole path components inside the runtime folder; `..`, absolute paths and a
   sibling folder with the same prefix are refused) and the movie at `/movie.swf`. Every response carries the CSP below.
2. The CSP (`FlashSchemeHandler.contentSecurityPolicy`): `default-src 'none'`; scripts, styles, images, media and fonts
   from the scheme only; `connect-src` the scheme, `blob:` and `data:` only; no frames, objects, forms or `<base>`.
3. A `WKContentRuleList` blocks `http`, `https`, `ws`, `wss` and `ftp` requests.
4. The navigation delegate cancels any navigation to another scheme; `createWebViewWith` returns nil (no popups).
5. Ruffle itself runs with `allowNetworking: "none"` and `openUrlMode: "deny"`.

The web view also uses a non-persistent data store (no cookies, cache or storage on disk).

Per game, the pause menu has "Allow network" (Privacy). It is off by default, is remembered per game
(`UserDefaults` key `flash.network.<game id>`) and takes effect the next time the game starts. When on, the CSP and rule list
are relaxed to `connect-src https: http: wss: ws:` only; frames, objects and popups stay refused, and opening a link still asks.
`FlashRuntimeTests` covers the handler, the CSP text and the rule list.

## 3. Import and covers

- Detection: a file with extension `.swf` is a Flash movie only if its first bytes are `FWS`, `CWS` or `ZWS`, a version
  1 to 50 and a declared length of at least 12 (`FlashFormat.sniff`). A `.swf` that fails this is not imported as Flash (the
  generic fallback treats it as unknown), and the extension alone never decides.
- Folders and zips go through the normal importer planner; every `.swf` inside is a candidate.
- The stage size (width, height from the RECT) is read for plain and zlib movies (`FlashFormat.stageSize`); LZMA movies are
  accepted but report no size. The system's default aspect is 550:400 (Flash's default stage).
- Cover art: there is no online database for Flash movies, so identify and "Fetch artwork" are hidden for Flash and the
  importer never uses the network for it. After the game starts the session grabs the canvas at 1.5 s, 3 s and 5 s and keeps the
  first frame that is not blank or flat (`FlashCover.isInteresting`), scaled down, as the game's cover; until then the library
  draws the generated label. Pausing also stores a `LastFrame` picture for the library.

## 4. Player

`FlashPlayerView` (iPhone, iPad, Mac) mirrors the console player: on iOS the skin stage with the movie in the picture box, on
Mac the top bar and the movie. The pause menu has Game (resume, full screen on Mac, restart, quit), Sound and picture (mute,
scale fit/fill/stretch, safe areas, touch controls), Controls (cursor mode, D-pad sends arrows/WASD/both, controllers, touch
control layout), Capture (screenshot, record, share) and Privacy (network, erase saves). There are no rewind or save-state
rows and no fast-forward: they cannot apply to a web runtime, so they are not shown (rather than shown dead). Netplay is
unavailable for Flash.

- Drawing modes: Ruffle's own first choice (wgpu over WebGL), then its older WebGL renderer, then canvas (`RENDERERS` in `player.html`).
  A player counts as failed on Ruffle's panic screen, a panic line in the console (a crash inside a start shows nothing else), an error, a
  `webglcontextlost` on its canvas, at the start or later, or 30 seconds with nothing drawn. After a panic
  Ruffle refuses every new player in the same page, so the next mode gets a fresh page (`location.reload()`, state in `sessionStorage`).
  A loss after 20 seconds starts the same mode again. GitHub's iOS simulators always lose the WebGL context, so they end up on canvas;
  a run there says nothing about a real phone's first choice. The mode in use and the reasons are in the log (category `flash`).
- Scale modes map to Ruffle's `showAll`, `noBorder` and `exactFit`.
- Mute drops the gain on the page's audio taps to zero; recording taps the audio before the mute, so a muted game can still be recorded with sound.
- Pause calls Ruffle's `pause()` and suspends the page's audio contexts; the app resigning active opens the pause menu.
- Screenshots read the canvas (`preserveDrawingBuffer` is patched on); recording uses `MediaRecorder` in the page and sends
  chunks to Swift as base64. Clips and pictures land in the usual capture library.

## 5. Input

| Source | Result |
|---|---|
| Touch (anywhere the skin does not draw a control) | Mouse: move, press, release at that point. |
| Keyboard and mouse (Mac, iPad) | Delivered to the web view natively. Parlor's own keyboard layer is off for Flash (otherwise keys would arrive twice). |
| D-pad, left stick | Arrow keys (or WASD, or both: "D-pad sends"). In cursor mode they move the cursor instead. |
| A | Space (a click in cursor mode) |
| B, X, Y | X, Z, C |
| Start, Select | Enter, Escape |
| L | Toggles cursor mode (a Cursor button on the touch skin) |
| R, R2 | Click |
| L2 | Left Shift |
| Right stick | Always moves the cursor (speed 0.9 stage widths per second; the D-pad moves it at 0.5 when in cursor mode; dead zone 0.18) |

The cursor is drawn as an SVG pointer over the movie while cursor mode or the right stick is in use. The touch skin
("Classic" for Flash) has the D-pad on the left; Z, X, C and Space (labelled Spc, to fit its key) on the right; Cursor and Click on the shoulders; Esc and Enter in
the middle. `touch.global hideWithController=false` shows it with a controller connected (the iOS simulator presents a virtual
pad that otherwise hides it). `FlashInputMap` is pure and tested.

Ruffle's own UI is off: no unmute overlay, no context menu, no top menu, no play button (`autoplay: on`).

## 6. Saves

Flash games save through `SharedObject` (local storage). Ruffle keeps those in the page's `localStorage`. Because the web
view's store is not persistent, the page snapshots `localStorage` and posts it to Swift (every 3 seconds when it changed, and when the game pauses, hides or quits), Swift writes `flash-saves.json` in the game's state folder (`LibraryPaths.stateDir(game.id)`), and the next launch restores
it into the page before the movie loads. "Erase saves" in Privacy deletes the file. The saves are part of the game's folder,
so they go with the library's backup and sync handling like any other state.

## 7. What Flash content is not covered

Ruffle's own compatibility notes apply: ActionScript 1 and 2 movies are well supported; ActionScript 3 is mostly supported;
some movies that rely on removed browser features, DRM or network services will not run, and with the network sealed any movie
that needs a server (online scores, a loader that fetches level files over HTTP) can only run if the user turns the network on.
Movies are ordinary files the user brings: Parlor ships no commercial Flash games and nothing from Adobe or Macromedia.

## 8. Apple TV (tvOS): investigation

tvOS has **no WKWebView** (`WebKit` is not available to apps on Apple TV), so the web path cannot run there. `FlashRuntime.isInstalled`
is false on tvOS, `Resources/Flash` is not in the tvOS target, the registry marks Flash "Not on Apple TV yet" and the
shelf does not offer it. The alternative is `ruffle_core` (Rust) as a native Parlor core. The evidence from the source and
a build attempt is in section 11 below; the short version is that it is possible in principle and large in practice.

## 9. Android and Windows

Both consume `data/systems.json`, which now has a `flash` system with no core on those platforms (Android lists it as "core not
packaged yet"). To add it:

- **Android**: the same architecture works. A `WebView` with `WebViewAssetLoader` or a `shouldInterceptRequest` handler for
  `https://appassets.androidplatform.net/` serving the same `player.html`, the Ruffle files and the movie, the same
  CSP, `setBlockNetworkLoads(true)` plus an interceptor that fails every other request, `javaScriptEnabled`, no file or content
  access, and the same `window.parlorPlayer` API (the page is platform-neutral; only the bridge differs:
  `window.webkit.messageHandlers.parlor.postMessage` becomes `addJavascriptInterface`). Ruffle's wasm needs WebView 91+ (current
  devices have it). Controllers map with the same `FlashInputMap` table.
- **Windows**: WebView2 (Evergreen runtime is on Windows 11 and recent Windows 10) is the equivalent: a virtual host name mapped to
  the app folder with `SetVirtualHostNameToFolderMapping`, `WebResourceRequested` to deny everything else, the same CSP, and
  `window.chrome.webview.postMessage` for the bridge. A native `ruffle_core` plus `wgpu` would also work on Windows (it is Ruffle's
  own desktop build) but is a much larger integration for no gain.
- Both can share `player.html` unchanged if the `post()` helper is given a second transport.

(Windows was done differently from the plan above: section 13.)

## 10. Store copy

The description lists "`.swf` movies" in the supported-systems paragraph only. No name, subtitle, keyword, screenshot or
headline mentions Flash, Adobe or Macromedia. The trademark and no-affiliation line stays. Translations of the description were not
changed: add the line when a release that contains the feature is cut. The Apple TV listing shares the description, and
Flash is not on Apple TV, so the line should be dropped from the tvOS listing if the store lets the two differ.

## 11. Native Ruffle (ruffle_core + ruffle_render_wgpu): spike

Question: can Ruffle be embedded as a native Parlor core (wgpu on Metal) instead of the web view, to give hardware rendering,
Parlor-owned audio and input, and Flash on Apple TV, Windows and Android? Spike run 2026-12-09 against Ruffle master
`f2d2d4d9` (not the 0.6.0 web build; the `ruffle_core` API moves between releases, so a native build would pin a commit).

| Check | Result |
|---|---|
| `cargo check -p ruffle_core -p ruffle_render_wgpu` (features `audio`, `mp3`, `aac`), `aarch64-apple-ios` | Clean, 27 s |
| Same, `aarch64-apple-tvos` | Clean, 36 s. The rustup toolchain carries a prebuilt tvOS std, so no nightly or `-Zbuild-std` was needed here. |
| Offscreen render through wgpu on Metal | Works. Ruffle's own `exporter` (a `PlayerBuilder` with `WgpuRenderBackend<TextureTarget>`, `run_frame`, `render`, `capture_frame`) rendered Burrow Pop correctly on the host Mac: text, vector shapes, colours match the web player. |
| Size: spike static library for tvOS (a Player, a wgpu Metal device, an offscreen target, one captured frame), release, LTO, `opt-level=s`, stripped | 18.3 MB `.a`; the linked and dead-stripped contribution is expected to be around 10 to 14 MB (not measured: it needs the Xcode link step). The web build's wasm is 14.2 MB (5.0 MB compressed), for comparison. Builds in 1 min 38 s. |
| Windows `x86_64-pc-windows-msvc`, Android `aarch64-linux-android` | Not run on the host. `flash-verify.yml` (workflow_dispatch) checks both on GitHub runners. Ruffle's own desktop build already ships on Windows, and `ruffle_render_wgpu` supports Vulkan, which Android has, so no blocker is expected. |

What a native core is made of (the exporter is the template): a wgpu `Instance`, adapter and device; `TextureTarget` as the render
target; `PlayerBuilder` with the movie; `run_frame` at the movie's frame rate, `render`, then `capture_frame` (a GPU readback
to RGBA); input through `Player::handle_event` (mouse, key); audio through a small `AudioBackend` of our own (ruffle_core's
`audio` feature has the mixer; the desktop frontend feeds it from cpal, we would feed Parlor's audio queue instead); a null
navigator (network sealed by construction), a memory or file storage backend for the SharedObject saves; the null UI backend.
The core is then a libretro-shaped wrapper: `retro_run` ticks the player and hands the frame to the same video path as every other
core. That is the attraction: the player chrome, skins, capture, pause and controllers need no Flash-specific code.

Blockers and costs, honestly:

- **Not libretro, not a core we build from a recipe**: it is a new Rust crate in this repo that pins a Ruffle commit (edition 2024,
  about 450 crates, Rust 1.85+), new CI, and a patch policy. Ruffle's native frontends are less exercised than its web build.
- **Frame path**: readback per frame costs a GPU to CPU copy (550x400 is trivial; large stages less so). A zero-copy path
  (a `CAMetalLayer` surface) is possible with wgpu but means a second video path in Parlor.
- **Audio and A/V sync, video (FLV, VP6, H.263), fonts**: the web build gets the browser's audio stack, `MediaRecorder` and text
  rendering for free; native needs our own audio backend and the `default_font` or device fonts.
- **Save states and rewind**: still not possible (the AVM state is not serialisable), so the same hidden UI applies.
- **Verification**: tvOS cannot be run on the host Mac (owner rule); it needs a GitHub runner or a Hank/Tart guest, plus a real Apple TV
  for performance (Apple TV 4K GPU is strong; CPU is the limit for heavy AS3 movies, since there is no JIT in Ruffle anyway).
- **Binary and licence**: about 10 to 14 MB per app; MIT OR Apache-2.0, the same notices.

Recommendation: keep the web runtime as the product on iPhone, iPad and Mac now (it is built, small, and Safari's
WebAssembly is fast). Build the native path next, as one shared Rust crate (`parlor-ruffle`) behind a libretro-style ABI, for
**Apple TV first** (the only place the web view cannot go), then use the same crate on Windows and Android, where it replaces
two bridge implementations (WebView2, Android WebView) with one core that Parlor's existing player, input and capture already
drive. That work is a few days, not an hour (audio backend, input mapping, storage, a CI target per platform and a tvOS run in a
guest); it was not started here because the spike is clean but the first working tvOS frame needs a platform we may not
test on from this Mac. Once it exists, the web path can stay on Apple platforms (hardware text, no readback) or be retired for
a single code path; that is a product call.

Reproduce: `rustup` toolchain with the tvOS std, then in a Ruffle checkout at the pinned commit
`cargo check -p ruffle_core -p ruffle_render_wgpu --features ruffle_core/audio,ruffle_core/mp3,ruffle_core/aac --target aarch64-apple-tvos`.

## 13. Windows and Linux: the Ruffle desktop player

Done on `claude/desktop-flash` (owner decision 2026-12-12: ship Flash on desktop; the size and the licence are accepted).

**Approach: Ruffle's own desktop player, pinned and run as a child process.** Parlor (egui) starts `ruffle(.exe)` on the game's `.swf` and
shows a "Playing in the Ruffle window" screen of its own while it runs. The alternatives, and why not:

| Option | Verdict |
|---|---|
| The same bundled web build in a web view (wry: WebView2 on Windows, WebKitGTK on Linux) | Rejected. WebKitGTK is a large runtime dependency that many distros do not install, and it needs GTK's main loop beside winit's, so the one Linux tarball would no longer run on any distro. A wry child window inside egui is not supported on Wayland. WebGL and WebAssembly inside WebKitGTK on a headless CI runner is the least reliable path of all. |
| `ruffle_core` + `ruffle_render_wgpu` linked into Parlor (section 11) | Rejected for now: a second wgpu next to glow, about 450 more crates, our own audio and input backends, a pinned Ruffle commit with no upstream binary to hash. It stays the plan for Apple TV. |
| **Ruffle's official desktop release, run as a process** | **Chosen.** One self-contained executable per OS with no system dependency beyond a GPU API. The same file Ruffle's own CI built and signed off, so its behaviour is upstream's, and a pinned SHA-256 pins exactly it. Builds and runs on the Windows and Linux runners with software rendering (Xvfb with Mesa Vulkan or GL). |

Price of the choice, stated plainly: the movie is in Ruffle's window, not inside Parlor's. Parlor's pause menu, capture, rewind and
overlays do not apply to it, and Parlor cannot read a frame for a cover or a last-frame picture (Flash games use the generated label).

**What ships.** The pinned release `v0.8.0` (`scripts/ruffle-pin.txt`: archive and player SHA-256 for `win-x64`, `win-arm64` and
`linux-x64`), unpacked by `scripts/fetch-ruffle-desktop.sh` to `ruffle/` beside `parlor(.exe)` with `LICENSE.md` (Ruffle's licence and its
dependencies'), `LICENSE_MIT`, `LICENSE_APACHE` and `VERSION`. Windows on Arm gets the x64 player (Ruffle publishes no Windows arm64
desktop build; Windows runs it under its own emulation). The script refuses a download whose hash is not the pinned one, before unpacking.
The app checks the player's SHA-256 again on every start (`flash::verify`, cached per run); a player that does not match is never run.
The fetch script runs in every CI job that builds, tests or packages the app, so the tests, the screenshots and the installer all use the
same file. Upstream names the build `ruffle-0.8.0-*`; the Apple app still carries the 0.6.0 web build (a different artifact, bumped
separately).

**Size added.** Installed: 36.7 MB (Linux `ruffle`), 27.4 MB (Windows `ruffle.exe`) plus 0.1 MB of licence text. In the download
(measured on the CI packages): about 10.0 MB more in the Linux `.tar.xz` (28.8 MB in all, of which `ruffle` is 10.0 MB xz-compressed), and about 11.7 MB more in
the Windows MSIX and zip (the x64 MSIX is 35.7 MB, the arm64 one 31.7 MB with the same x64 player; deflate).

**Import.** `.swf` is a system (`flash`, "Flash Games", short name SWF, default core `ruffle`) on the desktop like on iOS:
`parlor_import::flash` (port of `FlashFormat.swift`) accepts only a file whose first bytes are `FWS`, `CWS` or `ZWS` with a version
of 1 to 50, whatever the extension says; folders and zips go through the normal planner. Identify and artwork lookup do not apply (no
database), the library tile is the generated label.

**Play.** Play on a Flash game runs `ruffle` with: the window sized from the movie's stage (`--width`, `--height`, scaled to fit a
laptop screen), no menu bar (`--no-gui`), the controller mapped to the keys a Flash game reads (D-pad to the arrow keys, A to Space,
B to X, X to Z, Y to C, Select to Enter; Start and Guide are Parlor's Menu), and saves and settings inside Parlor's data folder
(`Saves/flash/<game id>/` for `SharedObject`s, `Flash/` for Ruffle's own configuration and cache), so the person's own Ruffle, if any,
is never touched. Keyboard and mouse go to the movie natively. Time played is booked like any other game.

**Coming back.** Parlor's window stays on its "Playing" screen and returns to the library when: the movie's window is closed; **Esc**
is tapped while the movie's window has the keyboard (Windows: `GetAsyncKeyState` plus the foreground window's process; Linux: Xlib
`XQueryKeymap` plus the focus window's `_NET_WM_PID`, with Xlib opened at run time, so no new link-time dependency; the player is held
to X11 or XWayland on Linux so this works on a Wayland desktop too); **Menu** (Start or Guide) is pressed on a controller; Esc,
Menu or Back to library is pressed in Parlor's own window. The player is then stopped and waited for, so a save is on disk first. A
quick Esc in a movie that itself uses Esc therefore leaves the movie: that is the price of "Esc returns"; the Menu button is the other way.
If Parlor is killed without running its cleanup (a crash, `kill -9`), the player is left running: it is a normal window the person can close.

**When it cannot draw.** Ruffle picks the first graphics API that names a device and ends when that device then refuses it. A player that ends
with an error in its first 20 seconds is started again with the next entry of `flash::WAYS` (its own choice, then on Windows Direct3D 12, then
OpenGL), each once, the desktop's version of the "Drawing modes" above. When none is left, or the player crashes later in the movie, the
library says so; before, the "Playing" screen just went away. Ruffle's own error box, when it shows one, has to be closed first. A player that
opens its window and draws nothing cannot be told from one that works, so the web page's 30 second limit has no desktop equivalent.

**Network: sealed, no per-game switch.** Ruffle starts with `--tcp-connections deny`, `--open-url-mode deny`, `--filesystem-access-mode deny`
and `--proxy http://127.0.0.1:9` (a proxy nothing listens on; the proxy variables of the environment are removed so none can route
around it), so HTTP(S), sockets, links out and files outside the saves all fail. `flash::tests` pins the argument list, and the Linux CI job proves it
(`scripts/ci-flash-smoke.sh`): the movie is served from a local web server; with Parlor's arguments the server sees no request, and
the same player with the proxy argument removed does fetch (the control that keeps the check from being vacuous). Gap: this is Ruffle's
own switch set, not an operating-system sandbox; there is no firewall rule. The Apple app's "Allow network for this game" does not exist here.

**Licence and credits.** Ruffle is MIT OR Apache-2.0, taken under MIT. The text is in Settings, About, Flash games (both licences, from
`Apple/Parlor/Resources/Flash/ruffle/LICENSE_*`), in `ruffle/` next to the player in every package, and in `THIRD_PARTY_NOTICES.md`.

**CI coverage** (`desktop.yml`):
- every job: the pin file's hashes are enforced when the player is fetched; unit tests read the argument list, the pin, the search
  order, the stage-to-window maths, the lifecycle (a finished player is noticed, a running one is stopped and waited for), the refusal of
  a player with the wrong hash, the SWF header and stage-size readers, import of a real movie and rejection of a renamed file.
- Linux, under Xvfb with Mesa software Vulkan: `scripts/ci-flash-smoke.sh` imports Burrow Pop (an original movie built by
  `Homebrew/flash/burrowpop.py`, AGPL-3.0-or-later), presses Play, waits for the player's window, checks that it drew (colour count), clicks in
  it and checks the picture changed, taps Esc in it with `xdotool` and checks the player goes and Parlor stays, and runs the network proof.
  The screenshots are the `parlor-flash-linux` artifact.
- Windows x64: `scripts/ci-flash-smoke.ps1` does the same on a real desktop session (screenshot, Esc); a runner has no GPU, so a failure to
  draw there is reported and tolerated like the Parlor window itself. The hash check (`parlor --flash-check`) gates on both Windows architectures.
- Packaging: the Linux tarball, the MSIX and the portable zips carry `ruffle/`; `pack.ps1` fails without it.

**Not done, honestly:** a physical Windows or Linux GPU session was not reviewed; no in-window pause menu, capture or last-frame cover
for Flash; no Windows arm64 native player; the movie keeps Ruffle's own window chrome; the Apple per-game "Allow network" has no desktop
equivalent; the Windows `ruffle.exe` is upstream's unsigned build (re-signing would change the hash the app checks).

## 12. Verifying in the QA guest

Never on the owner's Mac. Copy the repo and `Tether/swift/TetherKit` (the sibling path `project.yml` expects; `packaging/macos/TetherKit` works) into the Tart guest, build with `PARLOR_SKIP_HOST=1` against prebuilt `build/host/<sdk>/libparlor_host.a`, then run `ParlorFlashUI` (scheme) with `TEST_RUNNER_FLASHQA_ROOT=<dir>` holding `games/*.swf` and `probe-*.js` from `Apple/Parlor/Tests/FlashQA`. Debug builds take `--flash-probe-js/--flash-probe-out` to run a script inside the player page. The guest has no Simulator.app, so iOS input is XCUITest only.
