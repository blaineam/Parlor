# Parlor brand and iconography

Placeholder name; nothing in the artwork depends on it (no lettering anywhere in the icon).

## The mark: "Gather"
Four overlapping discs (one per player seat) around a cream core: friends meeting at one spot. See `docs/assets/icon/concepts/RATIONALE.md` for the four concepts considered and why this won.

Sources live in `docs/assets/icon/src/` (`bg-*.svg`, `petals.svg`, `core.svg`, tinted variants, tv/social backgrounds). Everything else is generated:

```bash
scripts/build-icons.sh      # needs rsvg-convert + ImageMagick (brew install librsvg imagemagick)
```

| Output | Where |
|---|---|
| iPhone, iPad and Mac app icon: one Icon Composer file (light and dark; the system draws the shape, tint and clear looks) | `Apple/Parlor/Resources/AppIcon.icon` |
| tvOS brand assets: small 400x240 and large 1280x768 imagestacks (Back, Middle, Front), top shelf 1920x720 and wide 2320x720 | `Assets-tvOS.xcassets` |
| App Store 1024 (opaque, no alpha) and previews | `docs/assets/icon/export/` |
| favicon (svg, ico, 32), apple-touch-icon, icon-192, social card (1200x630, textless) | `docs/assets/` |
| Glyph set: SVG, template imageset catalog, PNG @1x/2x/3x, contact sheet | `docs/assets/icon/glyphs`, `Glyphs.xcassets`, `export/glyphs`, `glyph-sheet.png` |

The iPhone, iPad and Mac targets build `AppIcon.icon`; Xcode makes the older flat sizes from it for older systems. Apple TV keeps its layered image stacks, which Icon Composer does not cover.

The site pages link the favicon, apple-touch-icon and social card (via `scripts/build-site.py`). For og:image to unfurl on social networks it needs an absolute URL once the domain is known.

## Palette
| Role | Hex | Use |
|---|---|---|
| Ink | `#0B0720` | deepest background |
| Indigo | `#1C1056` | icon field |
| Glow | `#3A2490` | icon highlight |
| Coral (P1 / top) | `#FF5D6C` | |
| Teal (P2 / right) | `#2EE6C8` (`#1FCFB4` deep) | |
| Violet (P3 / bottom) | `#8658F2` (`#B595FF` light) | |
| Pink (P4 / left) | `#FF4D9D` | |
| Cream | `#FFF3EA` | core, text on dark |

**No yellow, gold or amber, anywhere** (icon, glyphs, site, tags). Cream is a very low-saturation warm white; keep it that way.

### Console-family tags
Families are shown by a generic shape glyph plus a tag colour, never by a console logo or silhouette:

| Shape glyph | Tag colour |
|---|---|
| circle | coral `#FF5D6C` |
| square | teal `#2EE6C8` |
| triangle | violet `#9A6BFF` |
| diamond | pink `#FF4D9D` |
| hexagon | sky `#4DB8FF` |
| pill | mint `#3DFFB0` |
| star | lilac `#D9C9FF` |
| arch | cream `#FFF3EA` |

The assignment of a family to a shape and colour is a user-facing choice in the library; ship defaults, allow override.

## Glyphs
24 px grid, 2 px safe margin, 1.75 px stroke, round caps and joins, outline only (small filled dots allowed). Author in `scripts/gen-glyphs.py`; the exported imagesets are template-rendered, so SwiftUI tints them (`Image("glyph-save-state")`). Prefer SF Symbols where one exists and fits; these cover the gaps (save/load state, cheats, netplay, skin, family tags, empty states). The controller glyph is deliberately a generic pebble (ring and two dots), not a pad silhouette.

## Usage rules
- Keep clear space of 1/4 mark width. Do not recolour discs, rotate the mark, add outlines, or put it on a yellow or busy field.
- On light backgrounds use the full tile (icon on indigo), not the bare discs.
- Minimum size: 16 px (favicon uses the tile).
- Do not add the app name inside the icon.

## Trademark-avoidance checklist
- [ ] The library wall draws each system's real console, controller and TV by shape, layout and colour (owner decision, 2026-12-22; sources in `docs/CONSOLE-SHAPES.md`), always without logos, wordmarks, badges or lettering. Nowhere else (icon, glyphs, site marks) a console or controller silhouette. Generic game-media objects (cartridge, card, disc) are allowed in the system presentation only, drawn from `data/system-looks.json` with no moulded product detail: see `docs/SYSTEMS-UX.md`
- [ ] Outside those wall pieces, no colour scheme tied to a platform holder (no red/blue pairing, no black-and-green, no grey+purple retro-console scheme)
- [ ] No logos, wordmarks, characters or lettering of third parties
- [ ] Family glyphs are abstract shapes; labels use the family's plain name
- [ ] All artwork authored in this repo as SVG; no traced or AI-copied references
- [ ] No yellow/gold/amber
- [ ] Reviewed again after any rename (a name can itself conflict)

Concept 3 (cartridge tile) was dropped for the app icon partly because it failed the first line; generic media objects are used inside the app (system shelves), never in the icon. The cross-shaped family glyph was replaced by a four-point star for the same reason.
