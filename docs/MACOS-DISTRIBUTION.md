# Parlor for Mac, direct download

The App Store build (iCloud sync, TestFlight) stays the main Mac channel. A second, direct build is a notarized DMG on GitHub Releases, made by `.github/workflows/release-macos.yml` on a `macos-26` runner. Nothing is built on a developer Mac.

## Cutting a release
1. Make sure the seven repository secrets exist (below).
2. Push a tag `macos-v<version>` (for example `macos-v1.0.1`). The workflow builds, signs, notarizes, staples, verifies and drafts a GitHub Release holding `Parlor-<version>-macos.dmg` and `SHA256SUMS`. Publishing the draft is a manual click.
3. Dry run, no secrets: Actions > release-macos > Run workflow with `dry_run` left on. It builds everything the same way, ad hoc signed and not notarized, and verifies the DMG. `dry_run=false` on a manual run does the signed and notarized build and keeps it as a workflow artifact only (no release).

Secrets (missing ones fail a non-dry run up front with their names): `MACOS_DEVELOPER_ID_P12_BASE64`, `MACOS_DEVELOPER_ID_P12_PASSWORD`, `MACOS_DEVELOPER_ID_IDENTITY` (the "Developer ID Application: ..." name), `ASC_KEY_P8_BASE64`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `APPLE_TEAM_ID`. Optional: `MILLER_SUITE_REGISTRY_JSON` (the contents of `_private/miller-suite-registry.json`, set with `gh secret set MILLER_SUITE_REGISTRY_JSON < _private/miller-suite-registry.json`); without it the DMG is built with an empty suite registry and has no Player Won. Notarization uses the App Store Connect API key through `notarytool`; no Apple ID password.

## What the build does
- Same scheme and sources as the App Store build (`ParlorMac`, Release): the Rust libretro host and every core in `scripts/shippable-cores.txt` are built on the runner (`scripts/build-host.sh macosx`, `scripts/build-all-cores.sh macosx`, cached on the recipes, pins and patches) and embedded by `scripts/embed-cores.sh`. Cores are bundled, never downloaded.
- Hardened runtime on the app and on every core framework, with a secure timestamp. `embed-cores.sh` signs cores without those, so `packaging/macos/build-dmg.sh` signs them again, inside out, before the app.
- The app is notarized and stapled, then put in a styled DMG (volume "Neon Parlor", background from `packaging/macos/generate-dmg-background.swift`, laid out through Finder), the DMG is signed, notarized and stapled.
- `packaging/macos/verify-dmg.sh` mounts the DMG and checks layout, background and Finder layout, bundle id, entitlements, hardened runtime and timestamps on every Mach-O, no embedded profile, and (real runs) the staple and Gatekeeper (`spctl`).

## Entitlements: what differs from the App Store build
`Apple/Parlor/Support/Parlor-mac-direct.entitlements` keeps the Mac App Sandbox, user-selected read-only files, network client, audio input and `disable-library-validation` (cores are separate frameworks). It drops what needs a provisioning profile, which a Developer ID build does not have and macOS would refuse to launch with: iCloud/CloudKit (`com.apple.developer.icloud-*`), iCloud key-value storage (`ubiquity-kvstore-identifier`) push (`aps-environment`) and the shared keychain groups. Effect: no plan sharing with the other apps, and the plans screen has nothing to sell, because there is no App Store behind it; no iCloud library or settings sync in the direct build; `SyncConfig` already stays local when the CloudKit entitlement is absent. Everything else matches.

## TetherKit
`project.yml` links the Tether relay client from `../../../Tether/swift/TetherKit`, a private local checkout. The runner cannot reach it, so a library-only copy of its five source files is kept in `packaging/macos/TetherKit` and placed at that path by the workflow. When Tether's `swift/TetherKit/Sources` changes, refresh the copy (or publish Tether and check it out instead).

## Not proven by the dry run
Developer ID signing, notarization acceptance, stapling and `spctl` assessment need the real certificate and API key; they first run on the first `macos-v*` tag. Launching the app on a Mac is not tested in CI.
