# Flash on Android: findings (no implementation yet)

Question from the owner (2026-12-15): "Android has Flash support, right?" Short answer: **no, not in Parlor, and not in Android.**

## What exists today

- Android itself dropped Adobe's Flash plug-in in 2012 (Android 4.1 onward cannot install it, and Adobe ended Flash on 2020-12-31). No
  current WebView or browser plays `.swf`.
- Parlor for Android has no Flash code. `grep -ril "flash\|ruffle" Android/` finds only the systems table: `Systems.kt` lists the
  `flash` system from `data/systems.json` and, because the core is a web runtime rather than a libretro core, does not offer it
  ("Cores that are a web runtime (Ruffle for Flash) have no Android player yet", `Systems.kt`). The identify database and rewind policy
  mention "flash" only as a word (save flash memory). Nothing loads a `.swf`.
- Where Flash does work today:
  - iPhone, iPad, Mac: Ruffle 0.6.0's self-hosted **web build** inside a sealed web view (`Apple/Parlor/Sources/Flash/*`: `FlashHost`,
    `FlashSchemeHandler` serving only the page, the runtime and the movie under CSP `default-src 'none'`, `FlashRuntime`, `FlashSession`;
    runtime in `Apple/Parlor/Resources/Flash/ruffle/`, 14.2 MB wasm). Details in `docs/FLASH.md` sections 1 to 5.
  - Windows and Linux: Ruffle's own **desktop player** (pinned v0.8.0, SHA-256 checked on every start) run as a child process with the network
    off (`crates/parlor-desktop/src/flash.rs`, `flash_play.rs`; `docs/FLASH.md` section 13).
  - Apple TV: no (no web view); native `ruffle_core` is the open plan (section 11).

## What a Ruffle-in-WebView port to Android takes

`docs/FLASH.md` section 9 already sketches it; this fills in the sizes and traps.

Licence: Ruffle is MIT OR Apache-2.0 (taken under MIT, as on Apple and desktop). Ship `LICENSE_MIT` and `LICENSE_APACHE` in the app and in
the in-app credits (`assets/credits.txt`) and add Ruffle to the third-party notices. No Adobe, Macromedia or Flash logo anywhere; the store
copy rule in section 10 applies unchanged.

Size: the same 0.6.0 web build is about 14.2 MB wasm + 465 KB `ruffle.js` + 108 KB core, roughly 5 MB compressed in the APK/AAB. Put the
`.wasm` under `assets/flash/ruffle/` and add `androidResources { noCompress += "wasm" }` only if streaming instantiation needs it (it does not;
compressed is fine). Play's base-module limit is not a concern.

Parts:
1. `assets/flash/` with `player.html` (the platform-neutral page already used on Apple; only its `post()` transport differs) and `ruffle/`.
2. A sealed `WebView` on `https://appassets.androidplatform.net/` through `androidx.webkit.WebViewAssetLoader` (or a `shouldInterceptRequest`
   handler). Serve exactly: the page, files under `/ruffle/` resolved by whole path components, and the movie at `/movie.swf` from the
   game folder. Trap: `AssetsPathHandler` guesses MIME types by extension and does not know `.wasm`; wrap it so `.wasm` is
   `application/wasm`, or `WebAssembly.instantiateStreaming` fails and Ruffle falls back to slow compile or fails to start.
3. The same five network layers as `docs/FLASH.md` section 2: CSP on every response, `settings.blockNetworkLoads = true` plus an interceptor
   that fails every other request, `shouldOverrideUrlLoading` refusing everything, no multiple windows, no file/content access, no
   permission grants, Ruffle `allowNetworking: "none"` and `openUrlMode: "deny"`. Android WebView storage is shared by the app, so use
   a dedicated profile (`androidx.webkit.WebViewCompat` profiles on recent WebView, else `clearCache`/`clearStorage` per session).
4. The bridge: `window.webkit.messageHandlers.parlor.postMessage` becomes `addJavascriptInterface` on this sealed WebView only (movie
   screenshots, saves). This is the one place a JS bridge exists, which the seat WebView deliberately does not have; restrict it to
   `@JavascriptInterface` methods that take plain strings, only ever attached to the Flash player page.
5. Input: the existing `FlashInputMap` table (pad to arrows/Space/X/Z/C/Enter and cursor) ported to Kotlin, plus touch as mouse (Flash
   games are mouse and keyboard games; a virtual cursor for controller play).
6. Saves: Ruffle's `SharedObject`s through the bridge into the game's folder, as on Apple.
7. Library: `Systems.kt` stops hiding `flash` when the runtime is present; importer reuses the header sniff (`FWS`/`CWS`/`ZWS`, version 1 to 50)
   already ported for desktop (`parlor_import::flash`); covers by canvas grab as on Apple.
8. Minimum: wasm and the needed WebView features want WebView 91 or newer (current devices have it; Android 8 devices with an old
   un-updated WebView would show "needs a newer Android System WebView").
9. Tests: unit-test the asset path resolver and MIME map (pure), CI emulator test that Burrow Pop (`Homebrew/flash/`) draws and responds.

Performance is the risk, not licensing: Ruffle's web build renders through WebGL in the WebView, and several Flash games are heavy.
It is the same engine path that already plays on iPhone, so expect parity but check on a mid-range Android before promising it.

Alternative: native `ruffle_core` + wgpu as a Parlor core (section 11) would cover Android, Apple TV and Windows at once, with
Parlor-owned audio and input, at a much larger integration cost. A web-view port is days; the native core is weeks.

Recommendation: do the WebView port after the 2026-12-17 playtest; the Android release is not blocked by it.
