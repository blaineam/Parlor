# Microsoft Store assets (RETIRED)

**The Microsoft Store listing is retired.** Store policy 10.13.10 bans game-system emulators on any device family (checked against policy document v7.20), and Parlor is a retro game player, so it will not be submitted there. Windows is distributed directly instead, with the full app and all emulator cores: GitHub Releases and winget, signed (see `docs/WINDOWS-DISTRIBUTION.md`). `.github/workflows/ms-store.yml` is switched off and `desktop.yml` no longer calls it. Everything below is kept only as the record of the Store route (the listing text, the localized copy and the screenshot composer are reusable for other pages); do not submit it. The reserved name (Neon Parlor, Store ID 9NRDGWL77KZH) can be released in Partner Center whenever the owner likes.


- `listings/<language>.json`: the Store listing in the nine listing languages (en-us, de-de, es-es, fr-fr, it-it, ja-jp, ko-kr, pt-br, zh-hans): `title`, `short`, `description`, `features`, `terms` (search terms) and `release` (release notes). English is the source; the other eight are written by hand in each language, with the product words of the iOS listings (`appstore-metadata.<locale>.md`: Controller/mando/manette/コントローラー/컨트롤러/手柄, cheat codes, save states, core). Product names (Parlor, Neon Parlor, Bumper Bash) are never translated.
- `headlines.json` and `compose.mjs`: the screenshot headlines and the tool that composes `shots/<language>/*.jpg` (1920x1080) from real Bumper Bash frames (`docs/assets/shots/bumperbash-*.png`) on the brand's violet gradient. `ms-submit.mjs` converts them to PNG on upload (the Store takes PNG, 1366x768 or larger, up to 10 per language).
- `ms-submit.mjs`: builds the draft with Microsoft's `msstore` CLI: category, nine listings with screenshots and release notes, the package, and the certification notes. It never commits; pressing Submit in Partner Center (or `msstore submission publish 9NRDGWL77KZH`) is a separate step.

## Limits (checked by `ms-submit.mjs` before it sends anything)

| Field | Limit |
|---|---|
| title | 100 characters here (the Store allows more) |
| short description | 1000 |
| description | 10000 |
| release notes | 1500 |
| features | 20 items |
| search terms | 7 terms (keep each under 30 characters) |
| screenshots | PNG, at least 1366x768, up to 10 |

The listings stay far under these. Keep the copy honest: it describes what the Windows package does today (opens into Bumper Bash, keyboard and up to eight controllers, full screen, pause, restart) and marks everything else as still to come. Update `description`, `features` and `release` in all nine files when the Windows build gains a feature.

## Use

```
node crates/parlor-desktop/msix/store/compose.mjs            # remake shots/ (needs Monkr's Playwright, MONKR_DIR)
node crates/parlor-desktop/msix/store/ms-submit.mjs Parlor-0.1.0.msixbundle --dry-run
node crates/parlor-desktop/msix/store/ms-submit.mjs Parlor-0.1.0.msixbundle
```

`msstore` must be configured (`msstore reconfigure ...`) and the draft must have been made by the API (`msstore publish <bundle> -id 9NRDGWL77KZH --noCommit`); a draft made in Partner Center cannot be changed by the tool. `STORE_APP_ID` and `STORE_CATEGORY` (default `Games_ActionAndAdventure`) override the defaults. The screenshot step uses macOS `sips` and `zip`.
