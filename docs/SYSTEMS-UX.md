# System identity: how Parlor presents game systems

Owner feedback that started this: *"the system iconography is lackluster, none of it feels like the original systems at all."*
A coloured dot and a generic glyph said nothing about a Game Boy versus a PlayStation. This document is the replacement:
what it is, why it is legally safe, what each element costs, and what we cut.

Code: `Apple/Parlor/Sources/Design/Systems/` (drawing), `Apple/Parlor/Sources/Core/SystemLooks.swift` (data),
`data/system-looks.json` (the same data for Android and the web). Screenshots: `docs/assets/systems/`.

## The idea in one paragraph

**A system is the object you held, not a logo.** Every system is represented by its game media (cartridge, card, disc, disc in a
caddy) drawn as an original, era-proportioned object in that era's plastic colour and material. Your games sit on shelves *as that
media*, with their own cover on the label, grouped under era headers (8-bit, 16-bit, 32/64-bit, handheld). Tapping the (i) on a
shelf opens the system page: a boot screen drawn at the machine's real pixel grid and aspect ratio, and one-line facts from the
registry. Lettering for each system uses an era voice (pixel capitals, soft 80s italic, early-3D extrusion, 2000s tracked caps) built
from our own pixel font and system fonts. Nothing is a logo, and no object is a copy of any product.

## Three concept directions (all running; Debug builds, `--systems-concept media|screen|spine`)

| | A. Media shelf (recommended) | B. Native screen | C. Spines |
|---|---|---|---|
| Idea | Each game is its cartridge, card or disc, standing on a shelf | Each game is a window at the system's real aspect, with scanlines or an LCD grid | Each game is a spine on a video-store shelf |
| Chip / icon | Flat media silhouette (reads at 20 px) | Tiny native-aspect screen swatch | Spine bar |
| Strength | Most tactile, closest to "feels like the original machine", cover art stays big and legible | Most honest about pixels; cheap | Densest; great for big libraries |
| Weakness | Needs one object drawing per kind (4 shapes, 1 data table) | Looks the same across 8-bit systems; no era material | Cover art becomes a thin strip; titles rotated; poor on tvOS |
| Legal exposure | Lowest-medium (generic objects, see below) | Lowest | Lowest |

Screenshots: `*-wall-media.png`, `*-wall-screen.png`, `*-wall-spine.png`, `*-chips-*.png` (iPhone, iPad, Mac, tvOS).

**Recommendation: A, with B's boot card on the system page, and C kept as a debug experiment only.** A is the only direction where
a system is recognisable *before* you read its name, it keeps the cover art as the hero (the label), and its objects are the same
four generic shapes, so it is cheap to draw, cheap to keep consistent, and cheap to port. B's idea (native resolution truth) is
too good to drop, so it lives on the system page as the boot card. C fails the 10-foot test (thin spines).

Release builds contain only A: the B and C code is `#if DEBUG`.

## What shipped (direction A)

1. **Media objects** (`MediaObject.swift`). One drawing per media kind driven by `SystemLook.media` (aspect, shoulders, one cut
   corner, grip style, label rectangle, relative physical size) and `SystemLook.shell` (body, shade, label plate, ink, material:
   matte, gloss, translucent, metal). Games' covers are clipped into the label; without a cover a generated label is printed.
2. **Colour story and material per system.** Plastic greys, matte blacks, translucent violets and indigos, a pearl white card, a smoky
   caddy, a silver disc. Taken from the *feel* of each era, never a maker's exact scheme (rules in the legal section). No yellow or
   gold anywhere (a test enforces it).
3. **Era lettering voices** (`SystemVoice.swift`). `bitmap` (our own 3x5 pixel font, `PixelFont.swift`), `round` (heavy rounded
   italic), `chunk` (heavy expanded italic with a stacked shadow), `clean` (light tracked caps). Only system fonts and our own
   glyph table, so there are **no font files and no font licences to carry**.
4. **Native-resolution truth.** The boot card uses the real aspect ratio, a pixel density proportional to the original grid, and a
   palette whose length matches the era's colour budget (4 shades for Game Boy, 6 for 16-bit, 8 for 3D). The system page lists the
   native resolution (DS shows two stacked screens).
5. **Boot animation** per family (`BootPlayer`): `crt` warm-up and one scanline roll, `insert` cartridge slides in, `spin` disc
   spin-up, `drop` handheld screen drop. One-shot, plays on tap, no timers while idle, Reduce Motion shows the last frame.
6. **Optional chime** (`BootChime`): short arpeggio synthesised in code (square, triangle or sine, decaying), about 50 KB of
   transient PCM while playing. **Off by default** (Settings toggle on the system page, key `systems.chime`). iOS and tvOS use
   the *ambient* audio session category, so the ring/silent switch silences it and it mixes with other audio.
7. **Library structure.** Shelves layout = era header, system header (icon, name in era voice, years, count, info button), a row of
   media standing on a shelf board. An **era timeline** strip (All, 8-bit, 16-bit, 32/64-bit, Handheld) filters every layout. The
   Mac/iPad sidebar groups systems by era with the media icon. The Arcade stays a plain collection shelf.
8. **System page** (`SystemDetailView`): boot screen, media object, and facts composed from the registry (`SystemFacts`): era and
   years, native screen and displayed aspect, core and licence, performance in plain words per device class, BIOS policy, file
   types, and the honest status line for planned systems.
9. **Icons that read at 20 px** (`SystemIcon`): the same outline data, flat, one tone, with a one-line grip hint (ridges, lip,
   grooves) so cartridge families stay apart. tvOS scales marks by `ten` (1.6x) and uses focus lift; chips are 44 pt high.
10. **tvOS / Mac.** tvOS: larger shelf, focus lift on tiles and chips, system page as a full-screen sheet. Mac/iPad: era-grouped
    sidebar, hover-less (no extra effects).

## Efficiency

No images, no new fonts, no per-frame effects. Everything is SwiftUI shapes and `Canvas` drawn once; the only animations are
one-shot transitions on the system page. The data table is ~7 KB of JSON. Shadows on shelf tiles are single static layers.
The chime allocates audio only when played and is off by default.

## Portable rendering (Android, web)

`data/system-looks.json` is the contract; `scripts/gen-systems-json.sh` regenerates it from `SystemLooks.swift`, and a logic test
fails when it drifts. A Compose or canvas renderer needs only these steps, all geometry in fractions of the object box:

1. Body: the named `outline` (vertex tables in `MediaGeometry.vertices` in `MediaArt.swift`: x, y in millimetres of the real object (`sizeMM`) and a corner radius
   in mm; divide by the size to get box fractions; the table at the top of the file lists each format's real size and features). Without an outline: polygon from `aspect`, `shoulder` and `notch`.
   Construction details per outline are in `MediaDetails.draw` (ribs, grooves, label bay, contact strip positions). Then: Fill a vertical gradient `body` lightened 10% to `body` to `body` darkened
   12%; stroke `shade`.
2. Material: `gloss` adds a white top-half gradient; `translucent` a diagonal sheen and a darker "board" rectangle at 0.62 width x 0.2
   height near the bottom; `matte` none.
3. Grip: `ridges` five dark lines (with a faint highlight below) in the top 25%; `lip` a darker band over the top 11%; `grooves`
   two vertical slots at the left and right edges.
4. Label: rounded rectangle at `label = [x, y, w, h]`, filled `plate`, the cover clipped inside.
5. Contacts: a 7.5% dark strip at the bottom with 18 pins (cartridges and cards).
6. `disc`: ring with a 11% radius hole (even-odd), conic gradient from `body`/`shade`, circular label from `label`. `caddy`: a body
   with one cut corner, a black disc window at 0.8 width, a silver disc inside.
7. Boot card: grid of `clamp(native.width/4, 40, 120)` columns; banded sky from `palette` (one band per step), checker floor,
   9x9 sparkle sprite, label in the 3x5 font (glyphs in `PixelFont.swift`; the table is plain strings), then scanlines (TV) or a
   pixel grid (`boot == drop`).
8. Voices: `bitmap` pixel font, `round` heavy italic rounded sans, `chunk` heavy expanded italic with three offset dark copies,
   `clean` light tracked caps.
9. Chime: `notes` as MIDI numbers, `stepMs` apart, waveform `wave`, exponential decay, then play through the platform's
   ambient/"respect silent" stream.

The facts sentences are built from `data/systems.json` (see `SystemFacts` in `SystemDetail.swift`).

## Legal reasoning, element by element

Frame: `ANTI_PIRACY.md`, `docs/research/homebrew-and-review.md`, `docs/BRAND.md`, App Review 4.7 (emulators) and 5.2
(intellectual property). Console names appear only as plain nominative text (as in the registry), under the non-affiliation
footer (`SystemArt.footer`, shown on every system page). This is design reasoning, not legal advice; the last column is our own risk call.

| Element | What it is | Why it is original / generic | Residual risk |
|---|---|---|---|
| System names | Plain text in system fonts or our own pixel font | Nominative use to identify what a core plays; no logo, no wordmark, no maker lettering. The pixel font is ours, a 3x5 grid that matches no company lettering | Low |
| Cartridge / card / disc / caddy shapes | One named, hand-drawn silhouette per format (`MediaArt.swift`): real-world proportion, grip ribs, corner shoulders and clipped corners, shell seams, sunken label bay, edge-connector strip | **Owner decision (2026-12-03): each system's media must be recognisable as the real object**, so silhouettes follow the real formats. Still original vector art: no logos, lettering, embossed marks, screws or maker colour schemes; the label is a plain panel carrying the game's own cover | **Medium for the cart shapes; the owner has accepted shape fidelity.** See "cut list" |
| Disc and caddy | Silver disc with a hole; smoky square caddy with a window | Optical discs are generic. The caddy has no UMD-specific shutter or marks | Low |
| Colour per system | Era mood: stone grey, cool grey, smoky translucent, matte black, translucent violet and indigo, pearl white | Chosen so no system uses its maker's brand pairing (no red-and-white Famicom, no grey-and-purple SNES, no black-and-green, no red-blue). Colour alone is not protectable, but combined with a shape it can read as trade dress, so shape and colour are never both copied | Low |
| Material (gloss, translucent, matte, metal) | Gradient overlays | Generic rendering effects | None |
| Boot card | Original sparkle sprite, original star field, our pixel capitals of the *short* name | Nothing recreates a console's boot logo. We deliberately avoid any copied start-up screen | None |
| Boot animation | CRT warm-up, slide-in, spin, screen drop | Generic physical metaphors | None |
| Chime | Four-note synthesised arpeggio per system | Original notes written for Parlor, deliberately in plain major/open intervals; **no notes or rhythm from any real start-up sound**. Off by default | Low |
| Generated label | Hash-seeded circle, band, title | Our art, no characters | None |
| Cover art on the label | The user's own artwork, or what Parlor fetches from libretro thumbnails (existing behaviour) | Unchanged from before; the new media frame is only a frame | Unchanged |
| Facts text | Years, resolution, core, BIOS policy | Facts | None |
| `SystemIcon` | Same outlines, flat | Silhouettes of generic media, never of consoles or pads | Low |

### Cut list (owner decisions)

1. **Recommended to keep as is:** disc, caddy, card, and every cartridge. Their shapes are generic by construction.
2. **If you want the lowest possible exposure, cut the cut-corner notch** (`notch` in `data/system-looks.json`, set to `none`) on GB, GBC and
   DS media. It is the one moulded cue on those objects that a rights holder could point at. One-line data change, no code.
3. **Do not add** real boot jingles. Console and controller silhouettes were on this list until 2026-12-22, when the owner asked for the library
   wall to be far more accurate to the real systems: the wall pieces now follow real shapes, layouts and colours (`docs/CONSOLE-SHAPES.md`), still
   with no logos, wordmarks, badges or lettering.
4. **Atari 2600 / 7800 label colour** is a brick red and a teal: if anyone objects to a particular hue pairing, change `shell.plate` in the JSON.
5. The Android and web renderers must keep the footer text.

### Yellow and gold

No yellow, gold or amber appears anywhere (UI, media, palettes). A test (`testNoColourIsYellowOrGold`) checks every colour in the
table. Where an original system is associated with a yellow-ish plastic (the early Game Boy's yellow-green LCD, some brown/tan carts) we substituted:
- **Game Boy LCD palette** is four teal-green tones (`#0B2E2A` to `#B7E4D2`) instead of the original yellow-green.
- **Atari 2600** woodgrain/brown becomes matte black with a brick-red plate.
- **NES** beige becomes stone grey. **PC Engine** cream becomes a cool pearl white.

## Assets and licences

| Asset | Source | Licence |
|---|---|---|
| Every shape, gradient, icon, sprite | Drawn in code for Parlor | AGPL-3.0-or-later (this repo) |
| 3x5 pixel alphabet | Authored for Parlor (`PixelFont.swift`, glyphs written by hand as strings) | AGPL-3.0-or-later |
| Voices `round`, `chunk`, `clean` | Apple system fonts (SF) rendered by the OS; **not bundled or redistributed** | Apple system licence; nothing shipped |
| Chime waveforms | Generated at runtime from the note table | AGPL-3.0-or-later |
| `data/system-looks.json` | Generated from `SystemLooks.swift` | AGPL-3.0-or-later |

**Bundled fonts: none added.** (The design system's Yellowtail wordmark font is separate and unchanged.) Should a later pass want a
real era display face, pick an OFL font, subset it, and add its licence text to `THIRD_PARTY_NOTICES.md` in the same commit.

## Media shapes: sources

Round 4 of the shape work (owner: "you're still a ways off from reality"). Rounds 1 to 3 drew from memory; this round traced every outline from
reference photographs and measured it in millimetres. The photos were used for measurement only: none is in the repo, none of their artwork,
labels, logos or lettering is copied. Tools: Python + OpenCV (threshold the background, largest contour, deskew, normalise to the real mm aspect,
Douglas-Peucker), then the polygon was hand-checked and hand-cleaned where shadows or perspective polluted the mask. Pixel proportions win
over published sizes where they disagreed. `MediaGeometry.sizeMM` and the table at the top of `MediaArt.swift` hold the numbers.

| Format | Drawn size (W x H mm) | What the photo showed (and what changed from the memory drawing) | Source |
|---|---|---|---|
| NES Game Pak | 120 x 134 (Wikipedia: 13.3 x 12 cm) | Plain rectangle, tiny corner tabs, one step to the neck at 81% of the height; the 19-rib grip column is on the LEFT, label panel right, arrow mark below the label. There is NO side divot (the old drawing was wrong). | commons.wikimedia.org/wiki/File:NES-Cartridge.jpg |
| SNES / Super Famicom | 130 x 91 (PAL measured 127.75 x 87, retropie.org.uk/forum/post/27635) | Plain rounded rectangle: no stepped top, no chamfered lower corners. Vent slits on both flanks, two plate seams, low contact-cover slot, two screw holes. | commons.wikimedia.org/wiki/File:Super-Famicom-Angelique-1994-Cartridge.jpg; File:SNES-SFAM-Cartridges.jpg; File:SNES_Cartridge_PAL.jpg |
| N64 Game Pak | 116 x 79 (Wikipedia: 116 x 76.6; iFixit 117 x 89, rejected by the photo) | One circular arch (rise 13.9 mm) across the whole top, straight sides, flat foot; seams under the arch ends; L-shaped step grooves low on both sides. The old 115 x 100 proportion was far too tall. | commons.wikimedia.org/wiki/File:NUS-006.jpg; File:N64-Game-Cartridge.jpg; admin.retrorgb.com N64USvsJPcarts.jpg |
| Game Boy / Color | 57 x 64.5 (Wikipedia 57 x 65.5) | Nameplate capsule across the top, ribbed shoulders on BOTH sides, right top corner chamfered, 1 mm step below the shoulders, arrow mark. | File:Nintendo_Game_Cartridge_Size_Comparison.jpg; File:Nintendo-Game-Boy-Cartridge(-Black).jpg; File:Gb-cartridge.png |
| Game Boy Advance | 58.5 x 35 (Wikipedia 57 x 35) | Wide, raised ears on the top band, body inset, narrower neck. | same size-comparison photo; sellbrite.com HQGBACRTP-3 |
| Mega Drive / Genesis | 108 x 75 | Wide rectangle, big rounded top corners, dark side lips round the label. **Least certain**, see below. | pricecharting.com cartridge photo (storage.googleapis.com/images.pricecharting.com/fbaedcc4...); the-liberator.net Genesis back views |
| Master System (Sega Card) | 54 x 85.5 (Wikipedia: Sega Card) | Credit-card (ISO 7810 ID-1) outline, 3.2 mm corners, two rows of gold contacts on the face at the foot. No clipped corner. | File:Sega-Master-System-Super-Tennis-Card.jpg; en.wikipedia.org/wiki/Sega_Card |
| Game Gear | 70 x 71 (proportion from the photo) | Near-square, small radii, raised U-shaped hood round the label, oval plate at the foot, row of dots on the top edge. The old 76 x 56 was wrong. | thevideogamecompany.com Sonic Labyrinth Game Gear photo; File:Game_gear_cartridge.jpg |
| Atari 2600 | 82 x 98 (ConsoleMods: 98 x 82) | Rounded top corners, body inset 1.8 mm, serrated ears flaring out over the lowest 13%, long side slots, label panel nearly full face. The old hooded rib stack was wrong. | File:Cartucho_de_Atari_2600_del_juego_Pitfall.jpg; File:...Combat_sin_arte.jpg |
| Atari 7800 | 81 x 96 (proportion from the photo; ConsoleMods lists 87 x 81) | Rounded rectangle with a thick black frame round a near-full-face label plate. | the-liberator.net atari-7800-meltdown.jpg; atariage.com/7800/carts/c_Galaga_front.jpg |
| Atari Lynx | 60 x 62.5 (proportion from the photo; no published size found) | Squarish card, label nearly edge to edge, contact strip across the foot, rounded lower corners. The old wedge-cut top-left corner was wrong. | the-liberator.net atari-lynx-rampart.JPG; atariage.com/Lynx/carts/c_APB_front.jpg |
| PC Engine HuCard | 53.5 x 84 (ConsoleMods 84 x 53) | Credit-card rectangle, 2.4 mm corners, ridged grip tab at the top centre. No clipped corner. | commons.wikimedia.org/wiki/File:PC_Engine_HuCARD.jpg |
| Nintendo DS card | 33 x 35 | Rounded top corners, square lower right, notch in the lower left, arrow mark. | commons.wikimedia.org/wiki/File:Nintendo_DS_game_card.jpg; File:Nintendo_game_cards.jpg |
| PSP UMD | 64 x 64 | NOT a rounded square: a semicircular dome top over straight sides with a flat foot and rounded foot corners; round clear window onto the mini disc. | File:UMD_front.JPG; File:Universal_Media_Disc_plastic_shell.jpg |
| PlayStation disc | 120 x 120 | Plain CD: 15 mm hole (was drawn 26 mm), 33 mm clear hub ring. Dimensions are the CD standard. | n/a |

Uncertain, in order: **Mega Drive** (the only clean photo was tilted, so proportion 1.44 and the top-corner radius are estimates; the
Liberator back view suggests a squarer body); **GBC** (shares the Game Boy outline, but the clear-shell colour carts have a clipped top-right
corner); **SNES** (traced from a Super Famicom; the North American shell has stepped side ribs and slightly different lower corners);
**Atari 7800 and Lynx** sizes (proportion from one photo each); **N64** (US shells have one small notch at a lower corner that the front
silhouette here omits); **Game Gear** size (proportion only). Commons has no usable straight-on front photo for the Genesis, Lynx or 7800.

## Per-system spec

Generated from `data/system-looks.json`. Media aspect is body width : height. "Native" is the original machine's output (DS: two stacked screens);
Parlor shows the aspect in `data/systems.json`.

| System | Era | Years | Native | Media | Body / plate | Material | Voice | Boot | Chime |
|---|---|---|---|---|---|---|---|---|---|
| NES | bit8 | 1983–1995 | 256×240 | cartridge 0.9:1, ridges | `#9C9C96` / `#34343A` | matte | bitmap | insert | square ×4 |
| SNES | bit16 | 1990–2003 | 256×224 | cartridge 1.43:1 | `#B6B8BE` / `#4A4670` | matte | round | crt | triangle ×5 |
| N64 | bit3d | 1996–2002 | 320×240 | cartridge 1.47:1, lip | `#6E6F78` / `#23232B` | translucent | chunk | insert | triangle ×4 |
| PS1 | bit3d | 1994–2006 | 320×240 | disc 1:1 | `#C9CDD6` / `#20242E` | metal | chunk | spin | sine ×5 |
| PSP | handheld | 2004–2014 | 480×272 | disc in caddy 1:1 | `#4A4E5A` / `#1E2128` | translucent | clean | spin | sine ×4 |
| MD | bit16 | 1988–1997 | 320×224 | cartridge 1.44:1, ridges | `#24252B` / `#3A4A66` | matte | round | crt | square ×4 |
| SMS | bit8 | 1985–1992 | 256×192 | card 0.63:1 | `#3B3F4B` / `#6A2F3A` | matte | bitmap | insert | square ×4 |
| GG | handheld | 1990–1997 | 160×144 | cartridge 0.99:1, lip | `#1F2228` / `#3E5A4A` | matte | bitmap | drop | square ×3 |
| 2600 | bit8 | 1977–1992 | 160×192 | cartridge 0.84:1, grooves | `#2B2A2E` / `#6D3F3A` | matte | bitmap | insert | square ×3 |
| 7800 | bit8 | 1986–1992 | 320×192 | cartridge 0.84:1, grooves | `#232329` / `#3E6B73` | matte | bitmap | insert | square ×4 |
| Lynx | handheld | 1989–1995 | 160×102 | card 0.96:1 | `#3C3F46` / `#2E5E57` | matte | bitmap | drop | triangle ×3 |
| GB | handheld | 1989–2003 | 160×144 | cartridge 0.88:1, ridges | `#A7A9A8` / `#4E6A60` | matte | bitmap | drop | square ×2 |
| GBC | handheld | 1998–2003 | 160×144 | cartridge 0.88:1, ridges | `#7A5DB8` / `#2F2354` | translucent | bitmap | drop | square ×4 |
| GBA | handheld | 2001–2010 | 240×160 | cartridge 1.67:1, ridges | `#4F5FC9` / `#1E2766` | translucent | round | drop | triangle ×4 |
| DS | handheld | 2004–2013 | 256×192 ×2 | card 0.94:1 | `#5E636E` / `#252932` | gloss | clean | drop | sine ×4 |
| PCE | bit16 | 1987–1994 | 256×224 | card 0.64:1 | `#E1E3EA` / `#2F5D8A` | gloss | round | crt | square ×4 |

Boot kinds: `crt` warm-up and scanline roll; `insert` cartridge slides in; `spin` disc spin-up; `drop` handheld screen drop.
Substitutions for the no-yellow rule are listed above. Systems with no strong physical identity (Master System, Game Gear, Lynx, PC Engine)
lean on card/cartridge proportion, plate colour and voice.

## Screenshots

All in `docs/assets/systems/` (`<device>-<screen>[-concept].png`; devices: `iphone`, `ipad`, `mac`, `tv`):

- `*-wall-media|screen|spine.png`: library wall for each concept (era strip, headers, shelves)
- `*-chips-media|screen|spine.png`: system chips, 20 and 40 pt icons, badges, shelf headers
- `*-detail-<system>.png`: system page for nes, snes, n64, psx, psp, genesis, atari7800, gb, gba, nds
- `*-sheet.png`: every system's media object side by side
- `*-sidebar.png`: era-grouped sidebar (iPad, Mac)
- `*-library-media.png`: the real library in the Shelves layout (demo data)

Regenerate: `scripts/systems-shots.sh sim <udid> <prefix> <Parlor.app> [full|lite]` and `scripts/systems-shots.sh mac <Parlor.app>`.
Debug launch arguments: `--systems-gallery wall|chips|detail|sidebar|sheet`, `--systems-concept media|screen|spine`, `--systems-id <system>`, `--systems-era <era>`.

## Integration notes

- `LibraryView`: Shelves is now the default layout and uses `MediaShelves` (new installs only; existing users keep their saved layout). The era strip appears above the
  content when more than one era is present and filters every layout. The sidebar uses `SystemSidebarSections`. The (i) button opens `SystemDetailView`.
- `Design/SystemViews.swift`: `SystemBadge`, `SystemChip`, `SystemShelfHeader` moved to `Design/Systems/SystemComponents.swift`; `SystemPresentation.mediaFrame` is
  left `nil` on purpose: a cartridge frame around a cabinet screen would be a second metaphor on one screen.
- `data/system-looks.json` and `scripts/gen-systems-json.sh` (regenerates both JSON files). `scripts/build-host.sh` gained `PARLOR_SKIP_HOST=1` (reuse the Rust host library when only UI changes).
- Tests: `SystemLooksTests` (every system has one look, JSON mirror not stale, no yellow in any colour, label rectangles inside the body).

## Owner decisions

1. **Which concept?** Recommended A (media shelf). B and C stay as Debug-only experiments and can be deleted with no effect on A (remove the `#if DEBUG` blocks).
2. **Default library layout** is now Shelves (the design session's cabinet Wall remains one tap away). Say if the wall should stay the default.
3. **Cut the cut-corner notch** on GB, GBC and DS media? Recommended if you want the lowest legal exposure; one data change.
4. **Boot chime**: ship it (off by default) or cut it. It is the only audio and the only element a rights holder could compare to a real start-up sound; ours are original notes.
5. **Fonts**: none bundled. If you want an OFL display face per era later, it is a licence-text and subset task, not a design change.
6. Not built: a boot animation when launching a game (the player flow belongs to another session). `BootPlayer` is ready to drop in; it is off by default as a product choice.
