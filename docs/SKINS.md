# Skins, touch controls and controllers

Code: `Apple/Parlor/Sources/Skins/` (format, store, overlay, picker UI) and `Apple/Parlor/Sources/Input/` (controllers, bindings, hotkeys). The pure logic lives in the `Core/` subfolders of each, has no UIKit/GameController dependency, and is covered by the `ParlorLogicTests` target (`xcodebuild -scheme ParlorLogicTests test`).

![Slate, portrait](assets/skins/slate-portrait.png) ![Paper, landscape](assets/skins/paper-landscape.png)

## Parlor skin format (v1)

A skin is a folder (or a ZIP named `*.parlorskin`) holding `skin.json` plus optional assets (PDF, PNG or JPEG, referenced by bare file name). Built-in skins are generated in code (`BuiltInSkins.swift`) as the same `Skin` value and round-trip through the same JSON.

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
    "background": {"color": "#0F1115", "asset": "bg.pdf"},   // asset optional, drawn over the mapping rect
    "screens": [{                       // 1 for most systems, 2 for dual-screen
      "index": 0, "frame": {"x":16,"y":60,"w":358,"h":268.5},
      "source": {"x":0,"y":0,"w":1,"h":0.5},                 // optional crop of the core output, 0...1
      "anchor": {"h":"center","v":"top"}
    }],
    "controls": [{
      "id": "a", "kind": "button",      // button | dpad | stick
      "inputs": ["a"],                  // pad: a b x y l r l2 r2 l3 r3 start select up down left right
                                        // actions: menu saveState loadState nextSlot previousSlot fastForward fastForwardToggle rewind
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
* **Dual screen.** `screens` may hold two entries with `source` crops. The model, geometry and tests are in place; the renderer currently places the first screen only (no DS core is built yet).
* **Settings** (`TouchSettings`): opacity, size, haptic on/off and strength, dead zone, sliding, "hide when a controller is connected" (off by default). Stored as sparse overrides at three levels, resolved game > system > global, with the same levels for the chosen skin (`Automatic`, `No skin`, or a specific id).
* **Storage:** `Application Support/Parlor/Skins/<id>/`. Import via Files (`fileImporter`), or `SkinStore.importSkin(from:)`.

### Original skins

Slate (dark), Paper (light) and Lagoon (deep teal), each in four layout families: two-button (NES, GB, GBC, Atari, PC Engine, Lynx), four-button + shoulders (SNES), GBA-style, and dual-stick (PS1). Each has phone/pad × portrait/landscape layouts. Plain geometry and RetroPad labels only: no console marks, no logos, no yellow or gold (enforced by a unit test over every colour).

## Importing `.deltaskin` files

**Decision: supported, import only, user-supplied files only.** Evidence and reasoning:

* The container is an ordinary ZIP with `info.json` plus PDF/PNG assets, publicly documented by its community (see `docs/DESIGN.md` §2.5). Reading a documented file layout for interoperability is low risk.
* The parser in the Delta project's own `DeltaCore` repository has no license (all rights reserved), and Delta is AGPL-3.0 elsewhere. We therefore wrote `DeltaSkinImporter.swift` clean-room from the layout alone and copied no code, names or test fixtures. Contributors must not read or port DeltaCore source into this file.
* We never bundle, mirror, index or link community skins (the public gallery states no license and that the maintainer owns none of them). Only files the user picks are read. Skin art stays the skin author's; imported skins are copied to the user's own container and never uploaded (CloudKit sync of skins, if added later, syncs only the user's private database).
* Nothing in the UI or metadata uses Delta's name or branding; the extension is the only mention, as a factual file type.

What is read: `name`, `identifier`, `gameTypeIdentifier` (only its last component: nes, snes, gb, gbc, gba), `translucent`, representations for iPhone/iPad × `standard`/`edgeToEdge` × portrait/landscape (split-view is skipped), `mappingSize`, `assets` (`resizable` PDF preferred, else PNG), `items` (button arrays, D-pad dictionaries, thumbsticks, `frame`, `extendedEdges`) and `screens[].outputFrame`. Unknown inputs are dropped, unknown keys ignored. Systems we do not support (N64, DS, Genesis, …) are refused with a clear message. Frames are authored against the whole mapping rectangle, so imported layouts are centre-anchored (they scale uniformly rather than stretching a resizable asset as the original app does). Not verified against real files in this session: the exact dictionary shape of thumbstick items and DS `inputFrame` crops; both are handled defensively.

**Untrusted input rules** (`ZipArchive`, enforced by tests): ≤ 512 entries, ≤ 64 MB total uncompressed, `info.json` ≤ 2 MB, assets ≤ 24 MB and only `pdf/png/jpg/jpeg`, entry names containing `..`, absolute paths or `__MACOSX` are ignored, assets are written flat under the skin folder with their base name only, ids that collide with a built-in are prefixed `user.`.

## Controllers

`ControllerHub` (GameController) discovers up to 8 pads with `extendedGamepad` (Switch Pro, DualSense, Xbox, MFi, Backbone). The Siri Remote (micro gamepad) is never a player; it only drives SwiftUI focus on tvOS. Pads are named by position (south/east/west/north, L1/R1/L2/R2, Start, Select, Home) so every vendor lines up with RetroPad.

* **Assignment** (`PortAssigner`): first free port on connect, remembered per controller model + index; hot-plug returns a pad to its remembered port if free; manual swap in *Controllers and buttons*.
* **Remapping** (`BindingStore`): standard map < controller model < system < game, each a sparse override (including "unbound"). UI in the pause menu and Settings.
* **Hotkeys** (`HotkeyEngine`): hold Select (configurable: Select, Start, Home or off) and press R1 fast-forward (hold), L1 rewind (hold), R2 save state, L2 load state, D-pad left/right previous/next slot, Start menu, North fast-forward toggle. Home alone opens the menu. Chord buttons are hidden from the game while the chord is down and until released. Save/load use slot 1–3 (`PlayerSession.hotkeySlot`). Rewind fires but the host has no rewind buffer yet, so it only toasts.
* **Keyboard** (macOS, iPad): arrows, Z/X = B/A, A/S = Y/X, Q/W = L/R, E/R = L2/R2, Return = Start, Shift = Select; F5/F7 save/load, F4/F6 slot, Tab fast-forward, Backspace rewind, Esc menu, F toggle.
* **Touch buttons** can also trigger hotkey actions (`menu`, `fastForwardToggle`, …); the built-in skins include Menu and Fast pills, replacing the old top bar when a skin is active.
