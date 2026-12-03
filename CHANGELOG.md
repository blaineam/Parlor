# Changelog

## Unreleased
- Remote play (docs/NETPLAY.md): `parlor-netplay` rollback/lockstep netcode on libretro serialize (up to 4 players, spectators, hash desync detection, host resync, per-core allow-list with test evidence), batched-input transport over the Tether relay with a latency/bandwidth harness, "Play with friends" lobby (invite link/QR, roster, rename, ready/start, couch seats), and a WASM browser guest for Bumper Bash.
- Phase 1 skeleton: Rust `parlor-host` libretro frontend with C ABI (crates/parlor-host), cores as embedded frameworks, SwiftData library (grid/list/shelves, search, filter, favorites), import by Files/drag-drop/open-in with hash + No-Intro DAT identification, on-demand artwork, metadata editor, Metal renderer with scaling/CRT/LCD options, 8-controller + keyboard + touch input, auto-resume save states, 3 manual slots, battery saves. iOS Simulator verified; macOS and tvOS targets generated.
- scripts/build-core.sh builds Makefile-based libretro cores for any Apple SDK through a compiler shim.
- License decided: AGPL-3.0-or-later (Manic EMU-style) with third-party notices, anti-piracy policy and contribution terms.
- Design + core-licensing docs with source research (docs/).
- Phase 0 spike: mGBA libretro core rendering through Metal on iOS Simulator with touch input and audio (docs/PHASE0.md).
