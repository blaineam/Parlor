# Android parity with the Apple app

Audit date 2026-12-09, branch `claude/android-parity-polish`. Reference: `Apple/Parlor/Sources` (31 k lines of SwiftUI) against
`Android/Parlor` (Kotlin + Compose, about 3 k lines before this work) and the Apple screenshots in `docs/assets/ux` and `docs/assets/app`.
Gap size: S = hours, M = a day, L = several days, XL = a milestone of its own. "Done" means on this branch and compiled by CI; nothing here
was run on a Mac (owner rule): visual checks come from the emulator lane `android-qa.yml` (phone, tablet, foldable screenshots).

Honesty rules that stay: Android lists only systems whose core is in `Android/cores.txt` (23 cores; N64, PSP, DS and Flash are not built for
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
| System chips | All, Recent, Favorites, Parlor Arcade, system chips with pixel tags | All, Recent, Parlor Arcade, system chips with accent dot | S: Favorites (needs a favorite flag in the store) |
| Continue playing | cards with cover + Resume | cards with media art + Resume | done |
| Era scrubber | All / 8-bit / 16-bit / 32/64-bit / Handheld | same, filters the shelf | done |
| Shelves | era header with years, system row (name, count, info), media on planks | era header with years, system row (accent, name, count), planks | S (system info sheet: M) |
| Media art | 25 traced outlines, moulded details, materials, printed labels from covers | 25 outlines + details + gloss/translucent + generated label; discs and caddies plain | M: disc and caddy construction, covers (no cover store on Android) |
| Layouts | Wall (cabinets), Grid, List, Shelves | Shelf and Grid | M: List, Wall |
| Sort, favorites, per-game editor, identify, cover chooser | yes | none | L |
| Starter pack onboarding | first-run offer sheet | starter games seeded silently | M |
| Empty state | illustration, text, Add | glyph, text, Add | done |
| Grid / tablet layouts | sidebar on iPad/Mac, readable column | readable column (max 1100 dp); no sidebar | M |
| Pause menu | sheet with states, cheats, rewind, options, screenshots | dim overlay with 7 pills | L |
| Save states | 4 slots + auto, thumbnails | one quick slot + autosave | M |
| Rewind | per-system policy | none | L (host supports it; needs UI and the policy table) |
| Fast forward | hold / toggle | toggle, Tab key | done |
| Cheats | manager, libretro-database lookup | none | L (needs network permission and the cheat engine JNI) |
| RetroAchievements | sign in, hardcore, toasts | none | XL |
| Skins / touch controls | 40 Classic skins, skin maker, import | Classic skins exported from Swift, no maker | XL for the maker |
| Controller settings | remap, per-model layouts, rumble | same (`ControllersUi`) | done |
| Core options | per-core settings | none | M |
| Netplay / remote seats | rooms, invite link, QR, roster, couch seats, HUD | invite links open the app; join screen with browser guest page | XL: in-app rooms (see "Netplay" below) |
| Flash | Ruffle in a web view | not offered | by design (honesty rule) |
| Capture / stream | record, RTMP | none | XL, no Android counterpart planned |
| iCloud sync, mirror folder | yes | none (Android backup disabled by design) | not applicable |
| Settings screen | 9 sections | About, Controllers | L |
| Haptics | pad rumble, UI feedback | touch rumble toggle, pad rumble | S |
| Accessibility | labels, Dynamic Type, Reduce Motion/Transparency | content descriptions, selected state on chips; fonts in sp | M: reduce-motion, talkback pass |
| Languages | 9 | library, join and invite screens in 9; About, Pause, Controllers, Credits still English | M, tracked below |
| Foldable / tablet | Duo layouts, iPad | tabletop and book layouts in the player; library centred column | S |
| App icon | Parlor icon | same adaptive icon | done |
| Wear OS | no iOS watch counterpart in `android/wear` | n/a | n/a |

## Netplay (owner requirement: join and host from inside the app)

The Apple app's lobby, roster, ready/start and seat logic is `Apple/Parlor/Sources/Netplay` over TetherKit (Swift); the rollback engine is the
Rust crate `parlor-netplay` with the `pn_*` C ABI in `parlor-host`, and the desktop apps already drive that ABI. Android has none of the
three pieces: no `INTERNET` permission, no relay client, no `pn_*` JNI. This branch ships the entry points (invite links open the app, a
join screen, a Join button in the header). The in-app room needs a Kotlin relay client (OkHttp WebSocket, the Tether message format),
`parlor_jni.c` additions for `pn_*`, the lobby UI, QR (ZXing core, no camera permission for showing a QR; scanning needs CameraX and was
not built), and an emulator test against the deployed relay. It is the next slice and is not done.

## Verification

CI `android-qa.yml` (KVM emulator): lanes `phone-core`, `phone-release`, `phone-link` (invite links), `tablet`, `foldable`. Screenshots are
artifacts (`qa-out-*`). Local builds are not run on the Mac.
