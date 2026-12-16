# Flash on Android (built 2026-12-16, branch `android-flash-ruffle`)

Owner decision (2026-12-16): everything runs on the device; nothing in this feature needs legal review; Android plays Flash with Ruffle.
This replaces the 2026-12-15 research note (the answer then was "no, not in Parlor"). The design below is the WebView plan from that note,
now built. Parity target: Apple (`Apple/Parlor/Sources/Flash`, docs/FLASH.md) and Windows/Linux (docs/FLASH.md section 13).

## What ships

| Part | Where |
|---|---|
| Ruffle 0.6.0 web build (MIT OR Apache-2.0, taken under MIT, as on Apple) | The one copy in the repo, `Apple/Parlor/Resources/Flash/ruffle/`. The Gradle task `generateParlorAssets` reads it, **fails the build if any of the five files differs from `scripts/ruffle-web-pin.txt`** (SHA-256), and packages the same bytes under `assets/flash/ruffle/`. No second copy in the Android tree, no download at build or run time. |
| Player page | `Apple/Parlor/Resources/Flash/player.html`, shared and platform-neutral. Its `post()` now has two transports: the Apple script message handler and Android's `window.ParlorFlash.post(json)`. Packaged as `assets/flash/player.html`. |
| Player | `flash/FlashActivity.kt` (the web view, the bridge, pause menu, touch keys, pad input), in its own process (`android:process=":flash"`). |
| Pure logic (JVM-tested) | `FlashSwf` (header sniff, stage size), `FlashAssets` (route allow-list, MIME, CSP, path containment), `FlashSaves` (save file name, validation, storage), `FlashInputMap` (pad to keys and pointer), `FlashRuntime` (is it in this build). |
| Library | `Systems.kt` now keeps web-runtime systems (Flash Games, `.swf`, `isWeb`); `Systems.detect` accepts a `.swf` only with a real header; `MainActivity.startGame` opens `FlashActivity` for them; the importer never asks the network about a Flash game; deleting a game deletes its saves. |
| Credits and licences | The Credits screen lists "Ruffle 0.6.0: MIT" (generated from `data/systems.json`); `LICENSE_MIT` and `LICENSE_APACHE` ship in `assets/flash/ruffle/`; `THIRD_PARTY_NOTICES.md` names the Android use. No Adobe, Macromedia or Flash logo. |
| Starter pack | Unchanged: no other platform lists a Flash game in its starter pack (Burrow Pop, `Homebrew/flash/`, is a test movie). |

Neon Club: Flash is not gated on Apple or Windows/Linux (no Flash entry in any club feature list), so it is not gated here. The Play build
compiles no licence code; `PlayBuildPurityTest` and `scripts/check-android-play-purity.sh` still pass (the bundled Ruffle files were
grep-checked for the guard's markers).

## Sealed room

A movie's script can ask for any URL. Layers, so that one mistake is not a hole (same five as docs/FLASH.md section 2, adapted):

1. **Own process.** `FlashActivity` runs in `:flash` with `WebView.setDataDirectorySuffix("flash")` (API 28+), so its web data never mixes with the
   app's own web views (the remote seat page). Not exported; only the library starts it, with a path that must be inside `files/games/` and a
   movie that must pass the header sniff, both re-checked in the activity.
2. **One internal origin.** The page is `https://appassets.androidplatform.net/index.html`. `shouldInterceptRequest` answers every request;
   `FlashAssets.route` allows exactly `GET` `https` `appassets.androidplatform.net` (port 443 or none) and the paths `/`, `/index.html`,
   `/movie.swf` and `/ruffle/<one of the five pinned names>`. Encoded characters, backslashes, `//`, dot segments, case changes and any
   other name are refused (403). Nothing is resolved from a path. `.wasm` is served as `application/wasm`.
3. **Policy on the page** (`FlashAssets.contentSecurityPolicy`): `default-src 'none'`; script, style, image, media, font and worker from `'self'`
   (and `blob:`/`data:` where Ruffle needs them); `connect-src 'self' blob: data:`; no frames, objects, forms or `<base>`.
4. **WebView settings:** `blockNetworkLoads`, no file or content access, no mixed content, no multiple windows, no cache, no geolocation, no
   zoom; `shouldOverrideUrlLoading` refuses every navigation; permission requests are denied; file choosers are cancelled.
5. **Ruffle:** `allowNetworking: "none"`, `openUrlMode: "deny"` (the page's own options, shared with Apple). There is no per-game "Allow network"
   on Android: the owner wants everything on device.
6. **One bridge.** `@JavascriptInterface post(String)` on the object `ParlorFlash`, kept by R8, takes JSON text and acts on four message
   types only: `page` (start the movie), `ready`, `error`, `saves` (written to this game's save file, size-capped and validated as an object
   of strings). Screenshot and recording messages exist in the shared page but nothing here asks for them; any other message is ignored.
   It can touch nothing except the activity and `files/flash-saves/<game>.json`.

Honest limit: `addJavascriptInterface` is visible to every frame of the web view. The CSP and navigation lock mean there is only the one
page; `WebViewCompat.addWebMessageListener` (origin-scoped) would need the androidx.webkit dependency and was not added.

## Play

- **Start:** tap a Flash game in the library; it opens full screen, immersive, landscape (`userLandscape`), keeps the screen on.
- **Touch:** the movie is the mouse (Ruffle takes pointer events from the touch). On-screen keys (on by default when no gamepad is connected,
  toggle in the menu): arrows on the left; Z, X, C and Space on the right; Esc and Enter at the bottom. Keys can be held together.
- **Hardware keyboard:** goes to the movie natively (Ruffle listens on the player).
- **Gamepad:** `FlashInputMap`, the same table as Apple. D-pad and left stick: arrows and W A S D. A is Space, B is X, X is Z, Y is C (RetroPad
  names, as in every Parlor game), Start is Enter, Select is Escape, L2 is Shift. The right stick always moves a pointer; R and R2 click; L
  toggles pointer mode (D-pad and left stick move the pointer, A clicks). The Guide button opens the menu.
- **Menu:** Back (or the Menu button, or Guide) pauses the movie and opens: Resume, Restart, Touch controls, Sound, Picture (fit, fill,
  stretch: Ruffle's `showAll`, `noBorder`, `exactFit`), Erase saved data, Quit. Leaving the app (Home, lock, switching) pauses, flushes saves
  and opens the menu, as on Apple. No rewind, save states, fast forward or netplay: they cannot apply to a web runtime, so they are not shown.
- **Saves:** Ruffle keeps shared objects in `localStorage`; the page reports changes (every 3 s, on pause, hide and quit); the app keeps them
  per game in `files/flash-saves/<id>.json` (`FlashSaves.fileName`: plain ids as is, anything odd reduced to safe characters plus a CRC) and
  hands them back before the movie loads. The web view's storage is wiped before and after every session so games never see each other's data.
  "Erase saved data" deletes the file and restarts the movie; removing the game from the library deletes its saves.
- **Covers:** none grabbed on Android (no screenshot bridge); the library draws the generated "web card" label, as on Windows and Linux.
- **Performance:** same engine and WASM as iPhone, Ruffle renders through WebGL in the WebView (the page falls back to Ruffle's canvas renderer
  on a GPU panic). Heavy movies on low-end phones are the risk. Needs WebView 91+ for the wasm features (a stock Android 8 device with an
  un-updated WebView will show the error screen).

## Size

Measured from the repo files, not from a built APK (no Gradle on the owner's Mac): the assets are 14.5 MB uncompressed (14.2 MB `.wasm`, 465 KB
`ruffle.js`, 108 KB core, licences, 17 KB page) and **about 5.2 MB deflated** (`zip -6` of the same folder: 5,159,027 bytes), which is what the
APK and the AAB download grow by. The APK is arm64 only. No native library added, no new dependency. CI should confirm with
`unzip -l app-debug.apk | grep assets/flash`.

## Tests

JVM (`Android/Parlor/app/src/test/kotlin/.../flash/`): `FlashSwfTest` (signatures, version and length bounds, stage size of Burrow Pop),
`FlashAssetsTest` (allow-list, traversal and encoding refusals, host, scheme, port and method refusals, MIME, CSP text, folder containment),
`FlashSavesTest` (file names cannot escape or collide, validation, per-game round trip, erase), `FlashInputMapTest` (the full mapping, pointer
mode, dead zone, bounds), `FlashPinTest` (bundled files equal the pin, the allow-list equals the pinned list, the version matches
`data/systems.json`, the shared page speaks to both hosts). `scripts/check-ruffle-web-pin.sh` runs in `android.yml` before anything is built.

## Not verified

Nobody has run this on a device or emulator (owner rule: no emulator on the host Mac; the CI Android job builds and runs the JVM tests only).
Unverified: that Ruffle 0.6.0 starts under the Android System WebView and plays Burrow Pop; touch becoming mouse input in Ruffle; WebGL
performance; `userLandscape` and immersive behaviour on foldables and Quest; the `:flash` process with `setDataDirectorySuffix` next to the
seat WebView; pad input timing; that `deleteAllData` leaves the app's other web views alone (they are in the other process). A CI emulator
smoke (Burrow Pop draws and answers a tap) is the next step and would live with the other Android emulator lanes.
