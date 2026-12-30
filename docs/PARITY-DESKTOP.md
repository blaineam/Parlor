# Windows and Linux parity with the Apple app

Owner request (2026-12-09): "the whole point of cross platform is to have the same app on all platforms." This file is the audit of
`crates/parlor-desktop` (egui, Windows and Linux) against the iOS, iPadOS and Mac app under `Apple/Parlor/Sources`, and the running
record of what has been ported. Branch `claude/desktop-parity`. Nothing here is built or run on the Mac: every claim marked
"CI" was checked on the GitHub runners (`desktop.yml`), and the screenshots are the workflow's artifacts.

Method: the Swift views were read side by side with the Rust screens, then the CI screenshots of the desktop app were compared with
`docs/assets/app/{iphone,ipad,mac}-library.jpg`. Reference screens: `LibraryView.swift`, `SettingsView.swift`, `Onboarding.swift`,
`SystemsView.swift`, `GameEditor.swift`, `PlayerView.swift` (pause menu), `Systems/SystemComponents.swift` (chips, era strip, shelf header),
`Cabinet.swift` (wall), `Backdrop.swift`.

## Where the desktop app already matches

Era-grouped media shelves drawn from the shared `data/system-looks.json` (cartridges, cards, discs, caddies with the game's cover on the
label), grid and list, search, sort, favorites, recent, per-system chips, drag and drop import with the full importer rules, starter pack
sheet, edit and delete sheets, pause menu (resume, reset, save and load state with slots (3 free, 12 with the Neon Club), rewind, fast forward, screenshot, core
options, controllers and remapping, picture filters, cheats, achievements, disc change), auto-resume, last-frame cover, netplay rooms,
remote seats, RetroAchievements, nine languages, controller-first navigation, keyboard shortcuts. The palette, type scale and the
no-yellow rule are shared with Apple (`theme.rs`).

## Gap table (status at the start of this branch)

Priority A is the visible polish of the first screen; B is whole screens that exist on Apple and not on the desktop; C is depth.

| # | Feature (Apple) | Desktop before | Prio | Plan / status |
|---|---|---|---|---|
| 1 | Backdrop: navy floor with a pink pool of light from above | flat fill | A | ported (`theme::paint_backdrop`) |
| 2 | Header: wordmark, round icon buttons (layout menu, add, starter gift, join a friend, settings), capsule search with clear | text buttons ("Account", "Add", "Shelf", "Grid", "List"), square search | A | ported |
| 3 | Chips: capsule, media icon and short name per system, selected = pink tint and ring, only shown when there is something to filter | plain text chips, clipped at the window edge with no hint, always shown | A | ported (icon chips, edge fade, chip row scrolls with the wheel) |
| 4 | Era strip (All, 8-bit, 16-bit, 32/64-bit, Handheld) | missing | A | ported |
| 5 | Shelf header: media icon, name in the system's voice, years, count, info button for About | accent bar, name, years; About is a tiny text button on the chip row | A | ported (icon, count, info button) |
| 6 | Continue playing: resume cards (cover, title, "Resume") | a row of full media tiles | A | ported |
| 7 | Parlor Arcade shelf: rounded cover tiles, not cartridges | cartridges | A | ported |
| 8 | Wall layout (upright arcade cabinets) | missing | A | ported (`cabinet.rs`; handhelds in `handheld.rs`) |
| 9 | Layout menu (Wall, Grid, List, Shelves) and sort in one menu | four loose buttons and a combo box | A | ported |
| 10 | Mac and iPad sidebar: All games, Recently played, Favorites, systems with counts, Join a friend, Settings, "Free and open source" | none | A | ported as a collapsible left panel in wide windows |
| 11 | Empty library: glyph, "The wall is empty", Add games, "Add the starter games" | text only | A | ported |
| 12 | Cover grid card: cover, title, system dot and short name; list row: cover, title, dot, year, publisher, favorite heart, chevron | grid used media tiles; list row had no cover | A | ported |
| 13 | Settings screen (Controls, Library, RetroAchievements, Look and feel, Saving, Friends, Game cards, About and licences) | only the pause menu's "Display and play" | B | ported (`settings.rs`) |
| 14 | Onboarding ("Pull up a chair. Play with friends.", three points, "Open the doors") | none | B | ported |
| 15 | About Parlor (free and open source, licences, attributions) | none | B | in Settings |
| 16 | System pages: Systems and cores list, per-system picture settings with preview, rewind per system, core settings | one About-this-system sheet | B | systems and cores list ported; per-system preview see 28 |
| 17 | Game editor: title, publisher, year, notes, favorite, core, cover from file or screenshot, reset to automatic art | title, cover file, core | B | notes, publisher, year, favorite, cover from last screenshot added |
| 18 | Identify unrecognized games, fetch missing artwork (libretro-database and libretro-thumbnails, only on request) | none | B | done: Edit sheet > Game database > Identify / Fetch artwork (`identify.rs`, parlor-import `identify`); libretro-database DATs and thumbnails fetched only on request, cached under `Databases/` |
| 19 | Pause menu as grouped sections (Game, Time, Change disc, Save states with slot rows, Extras, Picture) | one flat list | B | grouped, slot rows with a thumbnail time stamp |
| 20 | Toasts with icon and glass look | plain pill | C | restyled |
| 21 | Chip selection animation, focus lift on tiles, reduce-motion | hover lift only | C | selection fade and tile lift; reduce motion is honoured (egui animation time 0) |
| 22 | Cover shows: artwork or last frame (Settings > Game cards) | last frame only when the game has one | C | setting added |
| 23 | Back button jump distance (Settings > Saving) | fixed 10 s | C | setting added |
| 24 | Touch controls and skins | off on desktop by design (docs/DESKTOP.md, "Skins and touch") | n/a | not applicable: no touch overlay on a mouse and keyboard player; a skin's bezel art is a later option |
| 25 | iCloud sync, Keep downloaded, Available offline, offline strip | n/a | n/a | iCloud is Apple only. Enter Space / Mirror folder is the desktop route (`parlor-mirror`) |
| 26 | Capture: record video, clean window, stream (Mac) | screenshot only | C | clips done: "Record a clip" / F9 writes a looping GIF (built-in encoder, 15 fps, 480 px, 20 s) to `Captures/`. MP4 recording and clean-window capture are not done |
| 27 | Flash (.swf) through Ruffle | missing | C | done: `.swf` imports as "Flash Games" and Play runs the pinned Ruffle 0.8.0 desktop player (hash-checked, offline, saves in Parlor's data folder); Esc, Menu or closing its window returns to the library. Runs as its own window, so no pause menu or capture for Flash. docs/FLASH.md section 13 |
| 28 | Picture settings preview (test card through the shader) | filter picker only | C | done: Settings and each system page show a test card through the real shader; per-system filter |
| 29 | Accessibility: VoiceOver labels, Dynamic Type | AccessKit basics from egui; widgets drawn with the painter have no labels | C | labels added on the new icon buttons and tiles; UI scale setting added |
| 30 | Netplay screens (Apple's `NetplayFlow`) | functional but default egui window styling | C | restyled panel header and spacing |

## CI screenshots

The `desktop` workflow saves PNGs of the real window (Xvfb and Mesa on Linux, Mesa `opengl32.dll` on Windows):
`library-*.png`, `menu-*.png`, `account`, `join`, `room`, `crt`, `lcd`. This branch adds a window size flag (`--size WxH`) and more
screens (`--open settings|about|onboarding|systems|edit|wall`, `--layout`, `--era`, `--scope`), saved as `shots-*.png` artifacts, so every
slice can be looked at against the iOS images.

Review notes from the "before" images (Windows x64, 960x720, run 48293952314): the chip row clips "7800" with no hint that it
scrolls; the Continue row repeats full cartridges; the Arcade shelf is cartridges, not cover tiles; the room panel is an unstyled
window; the header has no icons and the layout choice looks like three loose labels.

## Slices

1. Library screen (rows 1 to 12, 20, 21) and the screenshot rig.
2. Settings, onboarding, About, systems list, game editor (rows 13 to 17, 22, 23).
3. Pause menu grouping, accessibility, remaining C rows.

Each slice lands as its own commit; the PR description carries the CI run links.

## Remaining gaps (kept current at the end of the branch)

Done on this branch beyond the library and settings look: game editor (publisher, year, notes, favorite, cover from last frame), grouped pause menu with slot rows, capsule toasts, identify and artwork fetching, per-system picture with test-card preview, GIF clips, and "Across platforms" sync (Settings) built on `parlor-mirror`.

Not done, honestly:
- **Flash (.swf)** is done (gap 27) with these limits: the movie is in Ruffle's own window (no Parlor pause menu, capture, rewind or last-frame cover), Windows on Arm runs the x64 player under emulation, the network is sealed by Ruffle's own switches rather than by the OS, and the Windows draw check on a GPU-less runner is tolerated, not gating.
- **Video recording** (MP4) and clean-window capture: only GIF clips exist.
- **Mirror**: saves, three state slots plus auto state and the library list sync; settings, skins, game files and thumbnails are not carried, remote library rows are only counted (not shown as "Available elsewhere" tiles), and sync runs every five minutes and after a game, not on file change. Verified by unit tests against a real folder, not yet against a live Apple or Android device.
- **Identify**: automatic by hash and file name; there is no manual search UI to pick a match.
- **Netplay panels** inherit the theme (colours, fonts, scrollbars) but keep their layout rather than Apple's `NetplayFlow` screens.
- **Accessibility**: labels are on the new buttons, rows and toggles; grid and list cells, shelf tiles and the wall are not yet fully labelled, and there is no Dynamic Type beyond the interface size setting.
- Visual verification is by CI screenshots (Linux xvfb, Windows Mesa software GL); no physical Windows or Linux GPU session was reviewed.
