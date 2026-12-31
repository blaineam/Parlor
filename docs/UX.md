# Parlor UX: design system

**Idea: the app is a quiet room at night, and neon is light, not decoration.** A 1970s-80s pizzeria with an arcade corner: the walls are dark and calm, the game art is the brightest thing in the room, and colour appears only to say something. Three signature moments carry the theme (the **Parlor** script wordmark, the library **wall of cabinets**, the room's **OPEN sign and booth**); everything else is quiet, typographic and native-feeling.

Hard rules: **no yellow, gold or amber anywhere**; original artwork only; efficiency over bloat (no image/video assets, no per-frame effects, nothing animates on its own). Code: `Apple/Parlor/Sources/Design/`.

## Why each choice

**Palette** (`Palette.swift`). Three dark elevations (wall `ink`/`navy` < surface `booth` < raised `boothHi`) plus one hairline. Warm white text (`cream`, `FFF3EA`; low saturation so it never reads yellow). Neon has a *meaning*, so it can be rationed:

| Colour | Means | Where |
|---|---|---|
| pink `FF4D9D` | the brand, **selected**, **now playing** | wordmark, selected chip, "Resume", selected skin |
| cyan `2EE6FF` | **focus** and interactive tint, "this seat is you" | tvOS focus ring, text cursor accents, your seat, the OPEN sign's border |
| mint `3DFFB0` | **ready / live / on** | READY pill, switches, LIVE sign |
| red `FF3B4E` | the **OPEN sign** (real OPEN signs are red) and destructive actions | OPEN letters, delete rows |
| system tints | identity only, always small | a 7 pt dot on chips and rows, thin side art on a cabinet |

Contrast: text is >= 4.5:1 on navy and surface (muted `B4ABDC` is 8.2:1, faint `9489C8` 5.5:1, captions only). Primary buttons are cream on ink (>= 14:1).

**Type** (`Typography.swift`). Everything is system rounded with Dynamic Type, in a small set of roles (display, title, headline, body, callout, caption, label). One display face for one job: the wordmark is set in **Yellowtail** (Apache-2.0, subset to ASCII, 17 KB, licence bundled), the brush script that mid-century pizzeria neon is actually bent from. The OPEN/LIVE sign uses heavy rounded caps, as tube-lettering in signs is monoline and rounded. No pixel fonts: they read as costume.

**Light** (`Neon.swift`). A neon element has a hot tube colour, a near-white core, a tight bright halo and a wide soft falloff (two shadow layers, radius <= 18). It appears on the wordmark, the OPEN sign and focus, nowhere else. No flicker, no pulsing. Low Power Mode halves the glow; Reduce Transparency removes it.

**Surfaces and shape** (`Metrics`). One corner system (10 thumbnails and fields, 16 cards, 24 signs and sheets, all continuous), 16 pt gutters, one elevation step between wall and surface. No gradients on chrome, no borders on borders, no textures. Lists are real SwiftUI `List`s (native selection, swipe, accessibility) with a surface row colour and small-caps section labels.

**Controls** (`Components.swift`). Primary button: cream pill; secondary: hairline pill. Chips: a pink selection capsule that slides between chips with matched geometry. Switches are the native switch tinted mint. Press = spring scale plus a light haptic (iOS); sounds exist but are off by default. tvOS: a cyan focus ring and a 4% lift, never the system's white card. Reduce Motion: springs become a 0.12 s fade.

**The wall** (`Cabinet.swift`). The library's signature. A real-proportioned upright cabinet (100:168): black body with the system colour as thin side art, a backlit marquee naming the system, a black bezel around the cover (the cover is the star), an angled control panel with one stick and two buttons, a coin door with two small red lamps. One flat colour per part; a glow only on the focused or hovered cabinet. **Handhelds** (every system whose era is Handheld: Game Boy family, GBA, DS, PSP, Game Gear, Lynx, WonderSwan, Neo Geo Pocket, Pokemon mini) are not arcade cabinets, so the wall draws them as a handheld in the same flat vector style (`Handheld.swift`, shapes chosen by `WallPiece` in `Core/WallPiece.swift`): bezel and screen holding the cover, a plain d-pad, two buttons in the system colour, speaker dots, a system-colour stripe, ten bodies, one per device family, each with its own proportions and control layout (brick, colour brick, advance, two-screen clamshell, psp-style wide, game-gear, lynx, swan, pocket colour, mini). They stand on the bottom edge of the cabinet's cell, so a mixed row stays aligned, with the same glow and floor shadow. The other layouts are flat on purpose: **Grid** is covers with a title and a system dot, **List** is a native-feeling row with a hairline, **Shelves** is a horizontal row per system.

**The room** (`Netplay/RoomView.swift`). The other signature. A red OPEN sign in a cyan tube frame (LIVE in mint while playing, BRB in violet while reconnecting), the table code and QR on a cream tile (QR needs a light background), four seat tiles (avatar in the player colour, name, READY / WAITING / AWAY, open seats dashed), your name and players-on-this-device, then Ready and Start. Wide layouts put sign and code beside the booth. `RoomView` takes plain `RoomState`, so it renders without a network.

**Cards can show the last frame** (`LastFrame.swift`, Settings > Game cards). Display side of "show the last frame instead of the artwork": a small JPEG stored in the game's state folder (deleted with it), global default plus per-game override, falls back to artwork when no frame exists, never synced, with a "Clear saved last frames" action. The capture seam is `LastFrame.save(jpeg:for:)`, to be called on every autosave once the clean-frame tap from `parlor-capture` lands.

## Layout and picture preview

All list screens use `.parlorList()` plus `ParlorSection`/`ParlorRow`: a centred column capped at `Metrics.readable` (700 pt; 1100 on Apple TV), 16 pt row padding, 22 pt between cards, system safe areas untouched. Never use a plain `Section` or `Form` on a Parlor screen. Problems are shown with `ParlorNotice` (short summary, raw text under "Details", selectable), never as raw red text. `PicturePreview` (`Player/PicturePreview.swift`) draws a sample frame through `GameRenderer`, so the CRT, LCD, filter and scaling previews are the game's own shader path; Settings > Systems > a system uses a generated test card, and the pause menu's Picture screen keeps the live game visible behind a compact sheet on iOS (preview on Mac and Apple TV). Debug hook: `--screen picture --look crt|lcd`.

## Screens

Onboarding (wordmark, three lines, opt-in starter games toggle) · Library (Wall / Grid / List / Shelves, Continue playing, search, sort, system chips on iPhone and Apple TV, sidebar on Mac and iPad) · Game editor (its own cabinet as hero) · Settings · Systems and cores · Player chrome and pause menu · Controllers · Skins · Cheats · Achievements · Join a booth · Room.

## Platforms

- **iPhone:** custom header (wordmark, four icon buttons, search, chips).
- **iPad / Mac:** `NavigationSplitView` with a sidebar (All, Favorites, one row per system with counts, Join, Settings), native toolbar and `.searchable`; iPad uses the iPhone layout in compact width.
- **Apple TV:** stack layout, 1.6x scale (`ten`), focus ring on every cell and button, 220 pt cabinet columns.
- Dynamic Type, VoiceOver (cabinets and rows are single labelled elements, decorative art hidden, selected traits), Reduce Motion and Reduce Transparency are honoured.

## Extension points

`SystemStyle.resolver` (system id to colour and glyph); `Skins/SkinMakerEntry.swift` (`SkinMakerEntryRow`, replace its body with a link to `SkinMakerView`); `.parlorScreen()`, `parlorList()`, `ParlorSection` / `ParlorRow`, `.parlor()` buttons, `EmptyState`, `.parlorToast` for new screens; `Theme` is a shim over `Palette`.

## Before and after (course correction)

The first pass was a costume. Removed, and why:

| Removed | Why |
|---|---|
| Checkerboard floor on every screen | texture as wallpaper; the wall and the sign are enough |
| Bulb-bordered marquee headers (Settings, Pause) | a gimmick on utility screens; native titles are calmer |
| Press Start 2P everywhere | generic "arcade" shorthand and tiny text; replaced by rounded system type plus one real script wordmark |
| Pizza-slice icons, ticket cut-outs, stitched booth, hanging chains | cartoon literalism |
| Neon rule under every section, neon glow on buttons, badges, toasts, chips | glow stopped meaning anything; now it is only wordmark, OPEN sign and focus |
| Rainbow per-row icon tiles | colour without a reason; icons are monochrome |
| Flicker and its Settings switch | motion for its own sake |
| 3D squash buttons, custom toggle | replaced by flat pills and the native switch |
| Cabinet frames around every cover | only the wall uses cabinets; grid, list and shelves are flat covers |

## Screenshots and test hooks

`scripts/ux-shots.sh <simulator UDID> <prefix> <Parlor.app>` and `scripts/ux-shots-mac.sh <Parlor.app>` write `docs/assets/ux/<platform>-<screen>.png`. Launch arguments: `--screen onboarding|room|settings|controllers|touch|cheats|achievements|systems|editor|join|pause`, `--layout wall|grid|list|shelf`, `--filter <systemID>`, `--sheet settings|editor|join`, `--seed-demo`, `--snapshot <png>` (Mac).

## Owner decisions

1. Yellowtail for the wordmark (alternatives: a monoline neon script, or the Gather mark alone).
2. Haptics on, sounds off by default.
3. Wall as the default library layout.
4. Last-frame covers: capture, "Resume where I left off" wiring and streamer-mode handling are still to do (needs `parlor-capture`'s frame tap and a streamer-mode setting that does not exist yet).

## Printed labels and real scans (cartridge and disc art)

Media objects no longer carry a bare cover. `PrintedLabel` (cartridges and cards) and `PrintedDiscLabel` (discs, UMD) print the cover into a label in the system's own style: an accent band along the top (tall and near-square labels) or left edge (wide labels), a stripe pattern chosen by the system's lettering voice (stepped pixels, slants, a thick bar, hairlines), the cover in a framed window, and on tall labels the title in that voice. The accent is the cover's dominant hue (`LabelColors`, 24 px sample, cached per cover file), clamped to a label-safe brightness and never yellow or gold. Everything is original vector drawing: no logos, no maker marks. Without a cover the old generated label is unchanged.

With Settings > Cartridge and disc art on, a scan of the real cartridge or disc replaces the whole drawn object on shelves (`MediaObject(scan:)`, scaled to fit, same shadow); games without a scan keep the printed label. See docs/MEDIA-SCANS.md.

## Big picture: scaling, borders, safe areas

The game picture takes all the room there is. Settings live in Picture options (`DisplayOptions`, per system, saved in `DisplaySettings`; all new fields are optional so older saves decode).

* **Scaling** (`PictureScaling`, math in `Player/Core/PictureGeometry.swift`): *Fit* (whole picture, centred), *Fill width* (edge to edge sideways, aspect kept, nothing cut, pinned to the top; if the area is too short for the width it shrinks instead of cropping, so in landscape it equals Fit), *Fill screen* (covers the area, the overflow is cut evenly on both sides; the row says the edges are cut), *Integer*, *Stretch* (non-uniform; this is the old "Fill", same saved value). iPhone and iPad default to Fill width for every system (handhelds no longer default to Integer there; Sharp pixels keeps non-integer scales crisp). Mac and Apple TV keep Fit / Integer.
* **Crop borders** (`CropMode`): *Off*, *Auto* (default) or *Overscan*. Auto (`BorderDetector` + `BorderTracker`) measures the black bands at the frame edges on the emulation thread every 3rd frame (only the bands are scanned). A band is trimmed only after it stayed black on 100 samples in a row (about 5 s), using the smallest band seen; light inside a trimmed band releases it at once, then a cool-down of 100 samples applies before anything is trimmed again, so scenes never flicker. A band wider than the system's limit (14% of a side; 8% for handhelds; Auto is off for the DS) is treated as a dark scene and left alone, a fully black frame is ignored, black areas that do not reach an edge are never touched, and a new resolution starts over. Overscan applies fixed per-system trims (NES and SNES 8 rows top and bottom, PS1, N64, Genesis, SMS, PC Engine, 2600; none for handhelds). The cropped picture keeps pixel shape: its aspect is the core's frame aspect times the kept fraction of width over height, so NES 8:7 stays 8:7.
* **Capture, recording and the last-frame cover use the clean, uncropped frame** (the capture path reads the game texture and `renderer.aspect`, which never change with cropping). Only the on-screen picture, the touch mapping and the Picture preview are cropped.
* **Safe areas** (iPhone, iPad): *Respect safe areas* (default on) keeps the picture and skin out of the notch, Dynamic Island and home indicator. Off lets the picture and the skin layout reach the screen edges; it is the player's call, the app does not guess whether the content allows it.
* **Skinned screens** (`SkinPictureRegion`): portrait skins drawn from plain shapes let the picture grow edge to edge, from just under the menu/fast-forward buttons down to the first control below it (no gap above the pad). Where the picture is not the shape of that room (a 4:3 game on a tall phone), the skin's shell shows in what is left (`showsShell`; the game view is see-through there, a Flash movie's view is cut to the movie's shape), never a dark band. Sideways the picture has the whole screen and stays opaque. Landscape built-in skins set `overlayControls`, so the picture has the whole screen (inside the safe area when respected) and the controls are drawn over it, translucent, never reserving space. Skins with background art keep their authored screen frame. *Touch controls* in Picture options overrides this: Skin default, Over the picture, or the skin's own frame. DS gets the whole region, so Automatic stacked / side by side compares the real available room.
* **Controller connected**: the picture takes the whole screen; the top bar floats over it and fades after 3 s (tap the picture to bring it back). DS keeps its bar row because the picture is a touch surface.


## Controllers (iPhone, iPad, Mac, Apple TV)

- **What counts** (`Input/ControllerElements.swift`): any extended gamepad the system reports, plus smaller ones with a D-pad and at least two face buttons (a pad without a right-hand face button gets A on its second button). Remotes are never players. Which hardware appears as what is the system's decision.
- **Names and symbols** come from the system's own `localizedName` / `sfSymbolsName` per element, so they follow the pad's family and system-level remapping. Maker logo symbols are not used.
- **Extras**: back buttons and paddles, Share/Capture and the touchpad click appear only when the controller reports them, and do nothing until given a job. A bound Share button stops triggering the system's capture gesture while a game runs.
- **Remapping**: by picker, or "set by pressing" (`Input/Core/Remap.swift` swaps the two buttons). Layers are unchanged: controller model, system, game. Dead zone and trigger press point are per model.
- **Rumble** (`parlor-host` offers `GET_RUMBLE_INTERFACE`; `Input/RumbleDriver.swift` plays it through CoreHaptics): the player's controller, or the iPhone for player 1 when no controller is there. Silent while paused or rewinding. N64 needs the Rumble Pak core option; PlayStation needs the DualShock pad (Controllers > PlayStation pad, applied when the game resumes; remote play always uses the standard pad).
- **Keyboard** (`Input/Core/KeyboardMap.swift`): four seats, keys stored by HID position (labels are US). A key given to a button stops being a shortcut; Esc always opens the menu.
- **Disconnect**: a seated controller dropping out opens the pause menu, except in shared (netplay or remote seat) games.
- **Checking without hardware** (debug builds): `--screen controllers|remap|keyboard`, plus `--virtual-pad` on iPhone and iPad.

## Apple TV focus and remote

- **One focus look** (`Design/Focus.swift`, used by `ParlorButtonStyle`, `IconButtonStyle`, `NeonChip`, `ParlorRowStyle`, `FocusLiftStyle`, the tvOS switch row): 6% lift, 4 pt cyan ring, cyan glow. Controls that sit on a dark fill turn cream with dark text while focused (icon buttons, chips, pills); rows get a raised surface and keep cream text. The system's white focus card is off (`focusEffectDisabled`). Never put same-lightness text on a focus fill.
- **Reachability.** The header row and the chip row are focus sections, so moving up from anywhere on the shelves lands on the top buttons; the library tracks the last focused tile (`@FocusState`, `tileFocus`) and moving down returns to it. Checked by `Tests/TVUI` (XCUIRemote).
- **Pages scroll only to follow focus.** Text and pictures with nothing focusable near them can never be brought into view, and a page whose first button is far below the fold does not move at all. So on Apple TV: put the first control in the first screenful and give it focus; make text cards focusable with `parlorReadable()`; or keep the page fixed and scroll only a list inside it (the room). Controls out of line with each other go in focus sections.
- **Full screen, not a sheet.** `.sheet` is a narrow box in the middle of the TV. Screens made for the couch open with `parlorSheet`, which covers the screen on Apple TV and is an ordinary sheet elsewhere.
- **Neon Club** (`Store/PlansViewTV.swift`): the sign, the club's plans side by side with focus on the chosen one, the buy button with its terms, the six benefits as readable cards, then Player Won, Ultimate and the color packs the same way, the small print, then Restore, Privacy Policy and Terms of Use. Apple TV has no browser, so the two legal pages show a code to scan and the address.
- **The room** on Apple TV is one fixed page in three columns (sign and code, games, booth and buttons); only the games scroll.
- `Tests/TVUI/TVScreensUITests.swift` walks each screen down and back up with the remote and fails when something on it was never in view.
- **Siri Remote as controller** (`Input/Core/RemotePad.swift`, `Input/SiriRemote.swift`): only while no game controller is paired. Swipe on the touch surface or click a clickpad edge = D-pad, centre click = A, Play/Pause = Start, Menu = pause menu (it never leaves the game). The pause menu and Controllers settings show a hint while it is active. The game screen is a `GCEventViewController` so swipes go to the game, not to focus movement.
