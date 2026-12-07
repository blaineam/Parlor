# Skins, touch controls and controllers

Code: `Apple/Parlor/Sources/Skins/` (format, store, overlay, picker UI) and `Apple/Parlor/Sources/Input/` (controllers, bindings, hotkeys). The pure logic lives in the `Core/` subfolders of each, has no UIKit/GameController dependency, and is covered by the `ParlorLogicTests` target (`xcodebuild -scheme ParlorLogicTests test`).

![Slate, portrait](assets/skins/slate-portrait.png) ![Paper, landscape](assets/skins/paper-landscape.png)

## Parlor skin format (v1)

A skin is a folder (or a ZIP named `*.parlorskin`, see [Sharing](#sharing-parlorskin)) holding `skin.json` plus optional assets (PDF, PNG or JPEG, referenced by bare file name). Built-in skins are generated in code (`BuiltInSkins.swift`) as the same `Skin` value and round-trip through the same JSON.

```jsonc
{
  "format": 1,
  "id": "parlor.slate.twoButton",      // unique; installed skins can never shadow built-ins
  "name": "Slate", "author": "Parlor",
  "systems": ["nes", "gb", "gbc"],     // Parlor system ids
  "translucent": true,
  "layouts": [{
    "device": "phone",                  // phone | pad
    "orientation": "portrait",          // portrait | landscape
    "mappingSize": {"w": 390, "h": 844},// coordinate space of every frame below
    "fit": "safeArea",                  // safeArea (notch/home-bar safe) | fullScreen (edge to edge)
    "background": {"color": "#0F1115", "color2": "#3A1B5C", "asset": "bg.pdf"},   // color2 (top-to-bottom fade) and asset optional; asset drawn over the mapping rect
    "screens": [{                       // 1 for most systems, 2 for dual-screen
      "index": 0, "frame": {"x":16,"y":60,"w":358,"h":268.5},
      "source": {"x":0,"y":0,"w":1,"h":0.5},                 // optional crop of the core output, 0...1
      "anchor": {"h":"center","v":"top"}
    }],
    "controls": [{
      "id": "a", "kind": "button",      // button | dpad | stick
      "inputs": ["a"],                  // pad: a b x y l r l2 r2 l3 r3 start select up down left right
                                        // actions: menu saveState loadState nextSlot previousSlot fastForward fastForwardToggle rewind jumpBack
      "frame": {"x":0,"y":0,"w":70,"h":70},
      "shape": "circle",                // circle | roundRect | capsule | rect (hit testing follows the shape)
      "hitExtend": {"top":7,"left":7,"bottom":7,"right":7},  // extra touch area in mapping units
      "haptic": "light",                // none light medium heavy soft rigid
      "anchor": {"h":"center","v":"bottom"},
      "style": {"label":"A","fill":"#2B2F3A99","pressedFill":"#6C9BFF","stroke":"#FFFFFF22","text":"#E9ECF4","hidden":false},
      "mapsToDpad": false, "rightStick": false   // sticks only
    }]
  }]
}
```

* **Geometry.** `SkinGeometry` fits the mapping rectangle into the container (the safe area for `fit: safeArea`) with a uniform scale. Each element's `anchor` decides where the leftover space goes (screens anchor top, controls bottom in portrait; left controls leading and right controls trailing in landscape), so one layout works from iPhone SE to Pro Max and iPad.
* **Hit testing** (`TouchRouter`): every finger is tracked; a finger that slides from one button to another releases the first and presses the second (switchable off). Overlapping hit areas go to the nearest centre. D-pad is 8-way with a centre dead zone. Sticks capture on touch-down, stay captured outside the base, clamp, rescale out the dead zone, and can also press the D-pad (`mapsToDpad`).
* **Picture region and overlay controls.** The skin's `screens[0].frame` is the picture's minimum frame. For skins without a background `asset`, the player grows it: portrait layouts to the full width and down to the first control below it; layouts with `"overlayControls": true` (optional, landscape; all built-in landscape layouts) to the whole screen with the controls drawn over it. Art skins keep their frame unless the player picks "Over the picture" in Picture options. See docs/UX.md, "Big picture".
* **Dual screen.** `screens` may hold two entries with `source` crops. The model, geometry and tests are in place; the renderer currently places the first screen only (no DS core is built yet).
* **Settings** (`TouchSettings`): opacity, size, haptic on/off and strength, dead zone, sliding, "hide controls a connected controller has" (on by default; hides the D-pad, face buttons, shoulders and sticks the pad on port 1 has, keeps the rest, and gives the picture the whole screen). Stored as sparse overrides at three levels, resolved game > system > global, with the same levels for the chosen skin (`Automatic`, `No skin`, or a specific id).
* **Storage:** `Application Support/Parlor/Skins/<id>/`. Import via Files (`fileImporter`), or `SkinStore.importSkin(from:)`.

### Original skins

Slate (dark), Paper (light) and Lagoon (deep teal), each in one layout family per button set (`BuiltInLayouts.swift`): two-button (NES, GB, GBC), four-button + shoulders (SNES), GBA, PlayStation (shoulders L1/R1/L2/R2 + two sticks), PSP (wide picture, nub), Genesis 6-button (default) and 3-button, SMS/Game Gear (1, 2, Start), Atari 2600 (Fire, Select, Reset), Atari 7800 (1, 2, Select, Pause), Lynx (A, B, Option 1/2, Pause), PC Engine (I, II, Select, Run), N64 (analog stick, D-pad, A, B, Z, L, R, C stick, Start) and DS (one tall picture). Each has phone/pad × portrait/landscape layouts. Plain geometry and neutral labels: no console marks, no logos, no yellow or gold (enforced by a unit test over every colour). The DS layout shows its two screens stacked (or side by side, per the display setting) and a finger on the lower screen drives the touch input.

### Classic skins (`ClassicSkins.swift`)

One per system, ids `parlor.classic.<system>` (Genesis has `genesis6` and `genesis3`), the Automatic default; Slate, Paper and Lagoon keep their ids (`parlor.<look>.<family>`), so saved choices never need migrating. A classic starts from the same generated layout as the palette skins, then restyles and moves controls (`Dresser`) and adds shell shapes (`decor`) behind the picture: NES plate with two red square-domed buttons, slanted Select/Start and grille; SNES violet diamond on a round-cornered grey shell, with L/R; N64 grey shell with an octagon stick, D-pad, A (blue), B (green), a silver C-button diamond (a digital right stick; the real pad's yellow is not used), Z and a red Start; PlayStation cross D-pad, triangle/circle/cross/square in their colours, L1/L2/R1/R2 and two sticks; PSP slab with a nub and recessed Select/Start; Genesis curved face pod; SMS square D-pad with captions printed under the buttons; Atari stick/Fire with a wood strip; Game Boy/Color with the slanted Select/Start row; DS in a pale shell with round Select/Start and speaker grille; PC Engine rounded buttons II and I. Portrait only: sideways the picture has the screen, so shell shapes and captions are dropped and the controls float with a light rim. Every small button keeps a touch area of at least 46 units (`hitExtend`).

Optional additions to the format, all ignored by older skins and validated by `SkinValidator`: style `look` (dome, rubber, cross, split, square, joystick, thumb, nub, octagon, cButtons), `caption`, `captionColor`; control `angle` (degrees, hit-tested rotated) and `digital` (a stick that reads as a full-deflection 8-way pad); layout `decor` (up to 128 shapes: shape, frame, fill, optional second colour for a gradient, stroke, angle, anchor), `pictureLimit` (lowest y the portrait picture may reach) and `pinnedPicture` (the picture is exactly the skin's screen). Colours in decor, captions and strokes go through the same yellow/gold check as everything else.

### Foldables (`SkinArranger.swift`, `SkinOverlay.swift`)

The player picks a layout from the room, not the device idiom. `SkinArranger.arrange` returns nil for ordinary iPhones and iPads (the skin's own four layouts apply) and otherwise handles a nearly square canvas (short side 420-719 pt, ratio under 1.7: an iPhone Duo folded or unfolded). Built-in skins are generated at the real size; **half open** (hinge across the middle, from `onHingeChange` / `reservedRegions`) puts the picture in the top half and a portrait-style layout in the bottom half, lifted clear of the hinge; **book** posture (vertical hinge) is a real two-page layout for built-in skins: the picture takes one page (centred, at its own shape) and the whole pad the other; a system whose picture is 3:2 or wider puts the picture over the left page with the pad split under it and across the right page, and the DS puts one screen on each page. Nothing is drawn across the crease (imported skins just have their controls moved off it). An unfolded upright DS keeps the skin's tall screen box (pinned), so the two screens stack instead of sitting side by side in a wide strip. The DS gets two screens: `ScreenRegion` maps each screen's source crop to its box, only the lower one is touch, and the picture view is see-through between the boxes so the shell stays visible. Imported skins use their sideways layout fitted to the lower half; skins with background art are left alone (no half-open split). Relayout never recreates the picture view, so a game survives folding. Checking: `Tests/SkinSheetTests.swift` renders every system for each posture, with the real layout and drawing code (`TEST_RUNNER_PARLOR_SKIN_SHEETS=<folder> xcodebuild test -scheme Parlor -only-testing:ParlorTests/SkinSheetTests`).

## Skin maker

![Skin maker on iPhone](assets/skins/maker-iphone.png) ![Skin maker on iPad, two-screen template](assets/skins/maker-ipad.png)

In **Touch controls and skins → Make a skin…** (iPhone and iPad). Code: `Sources/Skins/Maker/` (iOS-only UI) plus pure logic in `Sources/Skins/Core/` (`SkinEditing`, `MakerTemplates`, `SkinArchive`), covered by `MakerTests`.

* **Start from a template** per button family: two button (NES, GB, Atari, PC Engine, Lynx), three button (Genesis, SMS, Game Gear), four button and shoulders (SNES), GBA, two sticks (PS1), N64 (stick, D-pad, Z, C-stick), two screens (DS/3DS style), PSP, or blank, in the Slate, Paper or Lagoon look. Or **Edit** / **Duplicate** an installed skin, or **Customise a copy** of a built-in (long-press a skin in the list). System names come from one adapter, `MakerSystems.swift`, which reads `GameSystem.all` and adds ids that have no core yet (n64, ds, 3ds, psp).
* **Canvas**: drag to move, pull the corner dot to resize (round shapes, D-pads and sticks stay square), snap to a grid, the canvas edges and centre, and other controls (pink guides). Four layouts per skin: iPhone/iPad × portrait/landscape; *Copy this layout to the other three* re-fits it. Notch and home-bar areas are shaded. Anchors (where leftover space goes at other screen sizes) are chosen automatically from where a control sits, the same way the built-in skins do it.
* **Controls**: D-pad, A/B/X/Y, L/R/L2/R2, Start/Select, Menu, left/right stick, and hotkeys (save/load state, fast-forward hold/toggle, rewind (hold), back 10/30/60 s (`jumpBack`), slot ±). Per control: input, label (text or a glyph such as △ ○ ✕ □ ▶), shape, width/height/position (sliders, so it works without dragging), extra touch area, fill, opacity, pressed and label colours, outline, haptic style, hide-drawing. Also two screens with source crops, a solid or fading background colour, an optional background picture, safe-area vs edge-to-edge fit.
* **Pictures** are chosen from local files only, then shrunk (longest side 1600 px iPhone / 2000 px iPad, JPEG, about 1.2 MB). Use art you made or have the right to share; Parlor ships none and the maker never fetches any.
* **Test** (play button): the canvas becomes the real `TouchRouter` and haptics, with a readout of what is pressed. **Undo/redo**, bounded to 100 steps; edits that belong together (a drag, a slider) are one step.
* **Checks** tab: touch areas under 44 units, label contrast under 3:1, overlapping buttons, controls off the edge. Advice only. The canvas exposes every control to VoiceOver with its position, plus Move up/down/left/right actions; every slider has a non-gesture equivalent.
* **Save** validates and writes to `SkinStore` (so the skin is in the picker at once) and can set it as the skin for the systems it lists.

Not in v1 of the maker (the format has no field for them yet): control **rotation** and per-control haptic **strength** (strength stays a global setting), screen **bezel** styling, and SF Symbol icons (labels can be any short text or glyph). The runtime renderer still places only the first screen (see Dual screen above), so two-screen skins are authored and stored correctly but play with one screen until a DS core exists. Live preview is the test mode on the canvas; previewing inside a running game is a follow-up (save the skin, set it for the system, open any game).

### Sharing (`.parlorskin`)

**Share…** (long-press a skin, or after saving) sends one file through the system share sheet (AirDrop, Messages, Files, Mail). Opening a `.parlorskin` in Parlor, or **Import skin…**, installs it. The type is declared in `project.yml` as `com.blainemiller.parlor.skin` (extension `parlorskin`, a ZIP).

```
Name.parlorskin  (ZIP, flat)
  manifest.json   {"kind":"parlorskin","version":1,"skin":"skin.json","files":{name:sha256…},"hash":sha256-of-the-sorted-list}
  skin.json       the format above
  bg-phone-portrait.jpg …   only pictures the layouts reference
```

Output is deterministic. The manifest hash detects damage or tampering after export (it is not a signature: it does not say who made the skin). A file with no manifest (older, hand-made) is still accepted and validated the same way.

**Imports are never trusted** (`SkinArchive.unpack`, `SkinValidator`, enforced by tests): ZIP limits as below; `skin.json` ≤ 512 KB; every picture ≤ 4 MB and ≤ 12 MB together, ≤ 4096 px per side, PNG/JPEG/PDF only and the file signature must match the extension (no scripts or binaries); names are flat and match `[A-Za-z0-9._-]`, entries with `..`, `/` or absolute paths are never read; only pictures the layouts reference are kept; unlisted files are dropped. The JSON is schema-checked: format 1, ids, ≤ 8 layouts (no repeats), 1–2 screens, ≤ 64 controls per layout with unique ids, finite numbers inside sane ranges, colours must parse, labels ≤ 12 characters without control characters, buttons need an input, system ids lowercase alphanumerics. A skin whose id equals a built-in gets a `user.` prefix, and installing writes to a staging folder then swaps, so a bad file never leaves a half-installed skin.

**Send to a friend in my room** (through the Tether relay lobby) is **not done**: a skin is small, but the relay's lobby messages are for netplay state, and a safe path needs a consent prompt on the receiving side and a size-capped chunked transfer. Follow-up; the file route above works in the meantime, including over Messages.

## Importing `.deltaskin` files

**Decision: supported, import only, user-supplied files only.** Evidence and reasoning:

* The container is an ordinary ZIP with `info.json` plus PDF/PNG assets, publicly documented by its community (see `docs/DESIGN.md` §2.5). Reading a documented file layout for interoperability is low risk.
* The parser in the Delta project's own `DeltaCore` repository has no license (all rights reserved), and Delta is AGPL-3.0 elsewhere. We therefore wrote `DeltaSkinImporter.swift` clean-room from the layout alone and copied no code, names or test fixtures. Contributors must not read or port DeltaCore source into this file.
* We never bundle, mirror, index or link community skins (the public gallery states no license and that the maintainer owns none of them). Only files the user picks are read. Skin art stays the skin author's; imported skins are copied to the user's own container and never uploaded (CloudKit sync of skins, if added later, syncs only the user's private database).
* Nothing in the UI or metadata uses Delta's name or branding; the extension is the only mention, as a factual file type.

What is read: `name`, `identifier`, `gameTypeIdentifier` (only its last component: nes, snes, gb, gbc, gba), `translucent`, representations for iPhone/iPad × `standard`/`edgeToEdge` × portrait/landscape (split-view is skipped), `mappingSize`, `assets` (`resizable` PDF preferred, else PNG), `items` (button arrays, D-pad dictionaries, thumbsticks, `frame`, `extendedEdges`) and `screens[].outputFrame`. Unknown inputs are dropped, unknown keys ignored. Systems we do not support (N64, DS, Genesis, …) are refused with a clear message. Frames are authored against the whole mapping rectangle, so imported layouts are centre-anchored (they scale uniformly rather than stretching a resizable asset as the original app does). Not verified against real files in this session: the exact dictionary shape of thumbstick items and DS `inputFrame` crops; both are handled defensively.

**Untrusted input rules for any ZIP** (`ZipArchive`, enforced by tests): ≤ 512 entries, ≤ 64 MB total uncompressed, `info.json` ≤ 2 MB, assets ≤ 24 MB and only `pdf/png/jpg/jpeg`, entry names containing `..`, absolute paths or `__MACOSX` are ignored, assets are written flat under the skin folder with their base name only, ids that collide with a built-in are prefixed `user.`.

## Controllers

`ControllerHub` (GameController) discovers up to 8 pads with `extendedGamepad` (Switch Pro, DualSense, Xbox, MFi, Backbone). The Siri Remote (micro gamepad) is never a player; it only drives SwiftUI focus on tvOS. Pads are named by position (south/east/west/north, L1/R1/L2/R2, Start, Select, Home) so every vendor lines up with RetroPad.

* **Assignment** (`PortAssigner`): first free port on connect, remembered per controller model + index; hot-plug returns a pad to its remembered port if free; manual swap in *Controllers and buttons*.
* **Remapping** (`BindingStore`): standard map < controller model < system < game, each a sparse override (including "unbound"). UI in the pause menu and Settings.
* **Hotkeys** (`HotkeyEngine`): hold Select (configurable: Select, Start, Home or off) and press R1 fast-forward (hold), L1 rewind (hold), D-pad down back 10/30/60 s (`jumpBack`), R2 save state, L2 load state, D-pad left/right previous/next slot, Start menu, North fast-forward toggle. Home alone opens the menu. Chord buttons are hidden from the game while the chord is down and until released. Save/load use slot 1–3 (`PlayerSession.hotkeySlot`). Rewind and Back are real (docs/REWIND.md): the host keeps a compressed state history, hold steps the game backward with a "Rewinding" badge, Back jumps by the step in Settings > Saving; both are off in hardcore, remote play and while a remote seat is hosted. Touch-skin hold buttons (`fastForward`, `rewind`) now count as held.
* **Keyboard** (macOS, iPad): arrows, Z/X = B/A, A/S = Y/X, Q/W = L/R, E/R = L2/R2, Return = Start, Shift = Select; F5/F7 save/load, F4/F6 slot, Tab fast-forward, Backspace rewind, B back 10/30/60 s, Esc menu, F toggle.
* **Touch buttons** can also trigger hotkey actions (`menu`, `fastForwardToggle`, …); the built-in skins include Menu and Fast pills, replacing the old top bar when a skin is active.
