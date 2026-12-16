# Android parity with the Apple app

Audit date 2026-12-09, branch `claude/android-parity-polish`. Reference: `Apple/Parlor/Sources` (31 k lines of SwiftUI) against
`Android/Parlor` (Kotlin + Compose, about 3 k lines before this work) and the Apple screenshots in `docs/assets/ux` and `docs/assets/app`.
Gap size: S = hours, M = a day, L = several days, XL = a milestone of its own. "Done" means on this branch and compiled by CI; nothing here
was run on a Mac (owner rule): visual checks come from the emulator lane `android-qa.yml` (phone, tablet, foldable screenshots).

Honesty rules that stay: Android lists only systems whose core is in `Android/cores.txt` (23 cores, plus Flash, whose Ruffle web runtime ships in the assets; N64, PSP and DS are not built for
Android), no commercial games, no network except what a feature below declares.

## What the owner's screenshot showed, and why

| Defect | Cause | Fix |
|---|---|---|
| "About" wrapped to A-b-o-u-t | a weighted title squeezed fixed-text pills | main already stops pills wrapping (`softWrap = false`); the header is now four fixed 44 dp round icon buttons, so no label can wrap at any font scale |
| Flat generic cartridges | `MediaTile` drew a rounded rectangle plus 3 grip lines; the traced outlines (`MediaGeometry`, `MediaDetails`) were Swift only | outlines and moulded details ported vertex for vertex (24 shapes) |
| Bare "All 46 NES 7 ..." chips | text-only chips with counts | iOS chips: pill with system dot, selected = pink outline; counts moved to the shelf's system rows |
| No polish: flat colour, no search, no hierarchy | Android library was a first milestone | iOS night palette and backdrop, Yellowtail neon wordmark, search, Continue playing cards, era scrubber, era and system headers, planks, empty state |

## Feature by feature

| Area | iOS has | Android has (after this branch) | Gap |
|---|---|---|---|
| Palette, backdrop, type | night palette, pooled pink light, Yellowtail wordmark | same palette, backdrop, wordmark | done |
| Library header | wordmark + layout / add / gifts / profile / settings round buttons | layout, add, join friends, about round buttons | S (no gifts/profile: iCloud and tip features that Android does not have) |
| Search | search field, title and publisher | title search | done (publisher: Android keeps none) |
| System chips | All, Recent, Favorites, Parlor Arcade, system chips with pixel tags | All, Favorites, Recent, Parlor Arcade, system chips with accent dot, a Sort chip | done |
| Continue playing | cards with cover + Resume | cards with media art + Resume | done |
| Era scrubber | All / 8-bit / 16-bit / 32/64-bit / Handheld | same, filters the shelf | done |
| Shelves | era header with years, system row (name, count, info), media on planks | era header with years, system row (accent, name, count), planks | S (system info sheet: M) |
| Media art | 25 traced outlines, moulded details, materials, printed labels from covers | 25 outlines + details + gloss/translucent + generated label; discs and caddies plain | M: disc and caddy construction, covers (no cover store on Android) |
| Layouts | Wall (cabinets), Grid, List, Shelves | Shelves, Covers (grid) and List, chosen from the layout button and remembered | M: Wall (no wall yet, so no handheld pieces either: `WallPiece` in `Core/WallPiece.swift` is the table to port) |
| Sort, favorites, per-game editor, identify, cover chooser | yes | Sort (Title, Recently played, Recently added, System, remembered); favorites (long press, heart on the tile, Favorites chip); editor (title, cover from the device picker, cover lookup in libretro-thumbnails by file name then title when asked, remove cover; a cover the player chose is never replaced); covers shown on shelf, grid, list and Continue; game identification from the libretro-database DATs as on the Apple app: No-Intro lists for cartridges, Redump for discs, matched by SHA-1 / CRC-32 of the clean dump (iNES, SNES, PC Engine, Lynx and A7800 headers skipped, Mega Drive .smd de-interleaved, N64 byte orders normalised), then PlayStation disc serial read from SYSTEM.CNF, then the file name (exact, then another region of the same title); the list for a system is downloaded when games of it are imported or when the player taps Identify / searches in the editor, cached under files/databases and then read offline; the editor can also search the list by title and pick, or mark a game Not in the list (the choice is pinned so automatic identification leaves it alone); an identified game gets the database title, region and year, a title the player typed is kept, and the database name leads the cover lookup (then the file name, the title and other regions of the same title) | L: no cover crop/shape chooser; no ScreenScraper lookup (the Apple app's media scan); no bulk Identify over the whole library (identification runs on import and per game from the editor) |
| Layouts | Wall (cabinets), Grid, List, Shelves | Shelves, Wall, Covers (grid) and List, chosen from the layout button and remembered. The Wall draws an upright arcade cabinet per game, and for Handheld-era systems the handheld itself (ten original bodies from the Apple table: Game Boy, Game Boy Color, Game Boy Advance, DS clamshell, PSP, Game Gear, Lynx, WonderSwan, Neo Geo Pocket Color, Pokemon mini; an unknown handheld falls back by its screen), with the cover on the screen and the system colour on buttons and stripe; no logos | L: no hover glow (a focus outline stands in); not run on a physical device |
| Sort, favorites, per-game editor, identify, cover chooser | yes | Sort (Title, Recently played, Recently added, System, remembered); favorites (long press, heart on the tile, Favorites chip); editor (title, cover from the device picker, cover lookup in libretro-thumbnails by file name then title when asked, remove cover; a cover the player chose is never replaced); covers shown on shelf, grid, list and Continue | L: no identification from a database (no DAT index, no ScreenScraper, no disc serials), so titles stay as the file name gives them and the cover lookup works only when the file name or title matches a libretro name; no cover crop/shape chooser |
| Starter pack onboarding | first-run offer sheet | starter games seeded silently | M |
| Empty state | illustration, text, Add | glyph, text, Add | done |
| Grid / tablet layouts | sidebar on iPad/Mac, readable column | readable column (max 1100 dp) on phones; a sidebar at 720 dp x 480 dp and up | done |
| Pause menu | sheet with states, cheats, rewind, options, screenshots | dim overlay with 7 pills | L |
| Save states | 3 slots + auto, thumbnails | 3 slots with save/load and when saved, autosave; no thumbnails, no "bring back my earlier spot", no iCloud slots | S |
| Rewind | per-system policy | hold to rewind (a pill on the game) and "Go back 30 seconds" in the pause menu, per-system policy ported (`RewindPolicy.kt`); Off/Short/Long per system and a 10/30/60 s "go back" length in Settings; off during remote play | S |
| Fast forward | hold / toggle | toggle, Tab key | done |
| Cheats | manager, libretro-database lookup | cheat manager from the pause menu (add/edit with live validation by the Rust engine, switch per code with how it is applied, delete, download community codes when asked); saved per game and re-applied at start; NES, SNES, GB, GBC, GBA, Genesis, PSX, N64; off in remote play | S (hardcore lock is in; lookup uses the game's file name, not the identified title) |
| RetroAchievements | sign in, hardcore, toasts | sign-in (token sealed by the Android Keystore, never logged), hardcore with the cheats / state-load / rewind lock, unlock toasts with badges, per-game achievements page, offline outbox and cache, rich presence, leaderboards tab with the top 10 (needs a connection), Your games (saved lists and badge pictures open outside a game, offline); same rcheevos core rules as Apple | done |
| Skins / touch controls | 40 Classic skins, skin maker, import | Classic skins exported from Swift, no maker | XL for the maker |
| Controller settings | remap, per-model layouts, rumble | same (`ControllersUi`) | done |
| Core options | per-core settings | Settings > Systems and cores > a system > Core options: the core's own declared options (read by opening the core, or from the catalog the last game declared), search, pick a value, reset; saved per core and pushed before every game loads; renderer, JIT and BIOS options Parlor manages are hidden with a count. In a game, pause menu > Game options shows the running core's own list; "Use for this game only" keeps a change for that game over the core-wide value (marked This game, with a reset for the game's own values); changes reach the running core at once, and an option the core reads only at start lists under Restart needed with a Restart game button (reopens the core, resumes from the autosave) | M: not run against every core by hand (CI covers fceumm); hidden from remote play |
| Netplay / remote seats | rooms, invite link, QR, roster, couch seats, HUD | invite links open the app; join screen with Play here (the seat page in an in-app view, as a controller) or the browser | XL: in-app rooms (see "Netplay" below) |
| Flash | Ruffle in a web view | Ruffle 0.6.0 in a sealed web view in its own process (`flash/FlashActivity`), same pinned build as Apple | done 2026-12-16 (docs/FLASH-ANDROID.md) |
| Capture / stream | record, RTMP | none | XL, no Android counterpart planned |
| iCloud sync, mirror folder | yes | none (Android backup disabled by design) | not applicable |
| Settings screen | 9 sections | About, Settings (go back length, systems and cores), Controllers, RetroAchievements, Credits | M: no resume / sync / display sections yet |
| Haptics | pad rumble, UI feedback | touch rumble toggle, pad rumble | S |
| Accessibility | labels, Dynamic Type, Reduce Motion/Transparency | content descriptions, selected state on chips; fonts in sp | M: reduce-motion, talkback pass |
| Languages | 9 | every screen, the pause menu, the game screen's control names, import messages and the reasons remote play is off for a core, in 9 (audited for hard-coded English; the phone-settings lane checks the pause menu in German); console print marks, brand names and the default player name stay as they are | done |
| Foldable / tablet | Duo layouts, iPad | tabletop and book layouts in the player; the library shows a sidebar (All, Favorites, Recent, Arcade, systems by era) at 720 dp x 480 dp and up | S |
| App icon | Parlor icon | same adaptive icon | done |
| Wear OS | no iOS watch counterpart in `android/wear` | n/a | n/a |

## Netplay (owner requirement: join and host from inside the app)

Built on branch `claude/android-netplay` (stacked on the polish PR). The pieces, each mirroring the Apple one:

| Apple | Android |
|---|---|
| TetherKit `RelayClient` | `netplay/Relay.kt`: OkHttp WebSocket, `GET /api/new`, ping 20 s, reconnect 0.5 s doubling to 8 s, 12 tries |
| `NetplayModel` + `RosterLogic` + `NetplayWire` | `netplay/NetplayModel.kt`, `netplay/Roster.kt` (unit-tested in `RosterTest`) |
| `NetplayDriver` over `pn_*` | `netplay/NetplayDriver.kt` over new JNI in `parlor_jni.c`; `Emulator` steps the core with `pn_tick` while a match runs |
| `RoomView`, `NetplayFlow`, `NetplayHUD` | `netplay/NetplayScreens.kt` (join, connecting, room with booth seats, ticket with QR and code, share, ready/start, couch count, HUD) |
| `Lobby.inviteQR` | `netplay/Qr.kt` (ZXing core, drawn as vector squares) |
| "Play with friends" on a game | long-press a game: Play with friends, or the plain reason the allow-list gives |

Remote play turns off what would put players out of step: save states, reset, fast-forward, pause, battery save and autosave restore, rumble.
All strings are in the 9 languages; the room, seats, code and HUD carry TalkBack labels. Scan a code uses Google's code scanner (no camera
permission in this app) and is **not verified on a physical device**.

Honest gaps: (1) the **platform vocabulary** has no `android-arm64` evidence in `crates/parlor-netplay/data/allowlist.json`, so a core with
status `same_build` plays Android-with-Android only, and a table mixing Android with Apple or desktop is refused with the allow-list's own
reason; `verified` cores (Bumper Bash) play across all platforms. Adding Android to a `platforms` list needs golden-hash evidence from the
Rust side. (2) The allow-list's reasons are matched in Kotlin and shown from translated text; a reason for a core this build does not ship falls back to the engine's English. (3) Remote **seat** invites (`/seat/`, a friend's
phone as a controller) play inside the app through the relay's seat page; the page is the same one a browser gets, so the video path against a real host is unproven on Android hardware, and Android cannot be the seat host. (4) A locked phone suspends the app and
stalls the others (the screen is kept awake during a match, as on iPhone).

## Verification

CI `android-qa.yml` (KVM emulator): lanes `phone-core`, `phone-release`, `phone-link` (invite links), `tablet`, `foldable`, and `netplay`: the app hosts a room and a stand-in guest (the desktop build, headless, original Bumper Bash) joins through the deployed relay; then the stand-in hosts and the app joins from a `neonparlor://join` link; each match must end with no desync (peer exit 0). Screenshots are
artifacts (`qa-out-*`). Local builds are not run on the Mac.
