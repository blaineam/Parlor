# Parlor UX: the design system

Art direction: **a 1970s-80s pizza parlor with an arcade corner, at night.** Neon tube signs, a wall of arcade cabinets, diner booths and a checkered floor. Everything is drawn with SwiftUI shapes, gradients and one `Canvas` per texture; the only bundled asset is a 19 KB font subset. Code lives in `Apple/Parlor/Sources/Design/`.

Hard rules: **no yellow, gold or amber anywhere**; original artwork only (no console silhouettes or lookalike controllers); efficiency over bloat (no image or video assets, no per-frame blur stacks, nothing animates continuously).

## Palette (`Palette.swift`)

| Token | Hex | Use |
|---|---|---|
| `ink` / `navy` / `booth` / `boothHi` / `line` | `0B0720` `120B2E` `1C1245` `2A1C66` `3B2C8A` | night wall, panels, hairlines |
| `pink` `cyan` `red` `violet` `mint` `sky` `lilac` | `FF4D9D` `2EE6FF` `FF3B4E` `9A6BFF` `3DFFB0` `4DB8FF` `D9C9FF` | neon tubes, system tags, player colours |
| `cream` | `FFF3EA` | warm white text, QR tile, pizza cheese |
| `textMuted` / `textFaint` | `B9AEE6` / `9588CC` | secondary text (8.6:1 / 5.6:1 on navy) |
| `violetText` | `B595FF` | violet used as text (plain violet is only for fills and strokes) |

Contrast: all body and caption text is >= 4.5:1 on `navy` and `booth` (WCAG AA). Neon *lettering* uses a tinted-white core with a coloured bloom, so glow never carries legibility.

System colours: `SystemStyle.of(systemID)` returns a neon colour plus a family glyph (shape only). Use `GameSystem.neon` / `.neonGlyph`, never the old hue-derived `GameSystem.color` (it can land on amber). **Extension point:** a system registry replaces `SystemStyle.resolver`; unknown systems get a stable colour and shape from a hash of their id.

## Type (`Typography.swift`)

- Body and UI: system rounded (`PFont.display/title/headline/body/callout/caption/mono`), all Dynamic Type.
- Arcade labels: **Press Start 2P**, SIL OFL 1.1, subset to ASCII (19 KB; licence text in `Resources/Fonts/OFL-PressStart2P.txt`, credited in Settings > About). Registered at launch with CoreText. Only for short caps labels (section headers, badges, marquee tags), never paragraphs.
- Neon sign lettering: `PFont.sign(size)`, heavy rounded with tracking.
- tvOS: the `ten` factor (1.6) scales paddings and icons for 10-foot viewing.

## Neon and glow (`Neon.swift`)

- `neonGlow(color, radius, strength)`: exactly two shadow layers. Budget: radius <= 18; never inside scrolling cells unless selected or focused; Low Power Mode halves the radius; Reduce Transparency removes the halo.
- `NeonText`, `NeonTube` (outline around any shape), `NeonBadge` (OPEN / READY / LIVE pills).
- `NeonFlicker`: a rare (every 7-14 s) 0.3 s dim on one or two signs per screen. Off with Reduce Motion or Settings > Neon flicker.

## Surfaces and furniture

| Piece | File | Notes |
|---|---|---|
| `ParlorBackdrop`, `CheckerFloor`, `.parlorScreen()`, `.parlorList()`, `.parlorSheetStyle()` | `Backdrop.swift` | navy wall, two light pools, checker floor fading up from the bottom; drawn once |
| `CabinetView`, `CoverView`, `CoverCard` | `Cabinet.swift` | arcade cabinet: marquee with the system tag, cover on the screen with glare, control deck, coin door, side art in the system colour. Lights up when focused or hovered |
| `PizzaSlice`, `Avatar`, `parlorField()` | `Props.swift` | original pizza slice (cream cheese, red pepperoni, pink crust), player tokens, text fields |
| `MarqueeHeader`, `BulbBorder` | `Components.swift` | theatre-bulb sign board for sheet headers |
| `ParlorButtonStyle` (`.parlor(.primary/.secondary/.danger/.quiet)`), `.parlorIcon` | `Components.swift` | flat neon face with a lip that squashes on press (like the site's buttons); focus grows and glows on tvOS |
| `NeonChip`, `ParlorRow`, `ParlorSection`, `parlorCard` | `Components.swift` | filters, settings rows with tinted glyph tiles, arcade-font section headers with a neon rule, booth-leather cards |
| `ParlorToggleStyle` (`.parlor`) | `Components.swift` | tube-light switch; accessibility representation is a native Toggle |
| `EmptyState`, `ParlorToast` / `.parlorToast($text)` | `Components.swift` | glyph in a neon ring + one action; solid toasts (no materials) announced to VoiceOver |
| `Feedback` | `Feedback.swift` | haptics (on) and tiny system tick sounds (off by default), both in Settings > Look and feel |
| `Motion`, `OnboardingView` / `RootView` | `Motion.swift`, `Onboarding.swift` | motion rules; first-launch sign with opt-in starter games |

## Motion rules

1. Nothing animates continuously. Glow is static.
2. Ambient motion is limited to the rare sign flicker; Reduce Motion turns it off and replaces springs with a 0.15 s fade.
3. One spring (`Motion.press`) for press and focus feedback.

## Screens

| Screen | Where | Highlights |
|---|---|---|
| Onboarding | `Design/Onboarding.swift` | PARLOR sign + OPEN badge, three points, opt-in starter games toggle |
| Library | `UI/LibraryView.swift` | display modes **Wall** (cabinets), **Grid**, **List**, **Shelves**; system filter chips (iPhone, Apple TV) or sidebar (Mac, iPad regular width); search; sort; Continue row of recently played games; favourites |
| Game detail / editor | `UI/GameEditor.swift` | the game's own cabinet as hero, cover tools, details, play options |
| Settings, Systems and cores | `UI/SettingsView.swift`, `UI/SystemsView.swift` | marquee header, sectioned rows; cores screen reads `GameSystem.all` / `CoreInfo.all` |
| Player chrome and pause menu | `Player/PlayerView.swift` | icon buttons and a title tag over the game; pause menu as a marquee + sections |
| Controllers, skins, cheats, achievements | `Input/`, `Skins/`, `Cheats/`, `Achievements/` | same sections, rows, toggles and empty states |
| **Room (lobby)** | `Netplay/RoomView.swift` | the best-looking screen: a hanging neon **OPEN** sign (turns **LIVE** when playing and **BRB** while reconnecting) over a diner booth with four seats (avatar, name, READY / WAITING / AWAY, open seats show a dim pizza slice), a ticket with the table code and QR, your seat (rename, players on this device), ready and start buttons. Wide layouts put sign and ticket beside the booth. `RoomView` takes a plain `RoomState`, so it renders without a network |
| Join a booth | `Netplay/NetplayViews.swift` | code and name fields on a card |

## Platforms

- **iPhone**: custom header (sign, icon buttons, search, chips); no system nav bar on the library.
- **iPad / Mac**: `NavigationSplitView` with a sidebar (All, Favorites, one row per system with counts, Join, Settings), native toolbar and `.searchable`. iPad switches to the iPhone layout in compact width (Split View, Slide Over).
- **Apple TV**: stack layout, `ten` scaling, `FocusLiftStyle` (grow + glow on focus) on every cell and button, 220 pt cabinet columns.
- Dynamic Type: all text uses text styles; arcade labels use `relativeTo:`. VoiceOver: cabinets and rows combine into one element with a label; decorative art is hidden; selected chips and skins carry the selected trait.

## Extension points for other branches

- `SystemStyle.resolver`: map any system id to a colour and glyph.
- `Skins/SkinMakerEntry.swift` (`SkinMakerEntryRow`): sits in the skin picker's Skin section; replace its body with a `NavigationLink` to `SkinMakerView` (see the comment in the file).
- New screens: `.parlorScreen()` for the backdrop, `parlorList()` + `ParlorSection` / `ParlorRow` for lists, `.parlor` buttons and toggles, `EmptyState`, `.parlorToast`.
- `Theme` is a compatibility shim over `Palette`.

## Screenshots and test hooks

`scripts/ux-shots.sh <simulator UDID> <prefix> <Parlor.app>` (iOS, tvOS) and `scripts/ux-shots-mac.sh <Parlor.app>` write `docs/assets/ux/<platform>-<screen>.png`. Launch arguments: `--screen onboarding|room|settings|controllers|touch|cheats|achievements|systems|editor|join|pause`, `--layout wall|grid|list|shelf`, `--filter <systemID>`, `--sheet settings|editor|join`, `--seed-demo`, `--snapshot <png>` (Mac).

## Owner decisions

1. Press Start 2P as the arcade face (matches the site). Alternatives are a neon-script face for the sign; it would add another OFL font.
2. Haptics default on, sounds default off.
3. Library default display mode is **Wall**; Grid is one tap away.
4. Whether to keep the hue-derived `GameSystem.color` at all (nothing in the UI uses it any more).
