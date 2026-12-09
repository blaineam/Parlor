# Flash movies (.swf)

Parlor plays `.swf` files as a system of their own ("Flash Games", short name "SWF") on iPhone, iPad and Mac, with the
[Ruffle](https://ruffle.rs) web runtime bundled in the app. It is not a libretro core: there is no frame buffer to pull, so the
player is a sealed web view inside Parlor's usual player chrome. Apple TV, Android and Windows do not have it yet (sections 9 and 10).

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
("Classic" for Flash) has the D-pad on the left; Z, X, C and Space on the right; Cursor and Click on the shoulders; Esc and Enter in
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

## 10. Store copy

The description lists "`.swf` movies" in the supported-systems paragraph only. No name, subtitle, keyword, screenshot or
headline mentions Flash, Adobe or Macromedia. The trademark and no-affiliation line stays. Translations of the description were not
changed: add the line when a release that contains the feature is cut. The Apple TV listing shares the description, and
Flash is not on Apple TV, so the line should be dropped from the tvOS listing if the store lets the two differ.

## 11. tvOS native-core feasibility (evidence)

See the section appended below by the tvOS check.
