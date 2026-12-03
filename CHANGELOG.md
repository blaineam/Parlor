# Changelog

## Unreleased
- RetroAchievements (rcheevos rc_client): sign-in with Keychain token, ROM hashing/identification, unlock/leaderboard/progress notifications, per-game achievements screen, hardcore rules, offline cache and outbox (docs/ACHIEVEMENTS.md).
- Cheats: libretro `.cht` parser, Game Genie/GameShark/Action Replay/PAR validation and decoding, native `retro_cheat_set` plus memory-poke fallback, cheat manager, on-demand libretro-database download (docs/CHEATS.md).
- Remote play (docs/NETPLAY.md): `parlor-netplay` rollback/lockstep netcode on libretro serialize (up to 4 players, spectators, hash desync detection, host resync, per-core allow-list with test evidence), batched-input transport over the Tether relay with a latency/bandwidth harness, "Play with friends" lobby (invite link/QR, roster, rename, ready/start, couch seats), and a WASM browser guest for Bumper Bash.
- Phase 1 skeleton: Rust `parlor-host` libretro frontend with C ABI (crates/parlor-host), cores as embedded frameworks, SwiftData library (grid/list/shelves, search, filter, favorites), import by Files/drag-drop/open-in with hash + No-Intro DAT identification, on-demand artwork, metadata editor, Metal renderer with scaling/CRT/LCD options, 8-controller + keyboard + touch input, auto-resume save states, 3 manual slots, battery saves. iOS Simulator verified; macOS and tvOS targets generated.
- Host fixes: libretro log interface, no frame duplication, controller port devices, one-frame warm-up before restoring autosaves; Genesis default core is BlastEm (macOS) with ClownMDEmu fallback; library inbox import from the Documents folder; landscape player layout; Swift unit/integration tests.
- scripts/build-core.sh builds Makefile-based libretro cores for any Apple SDK through a compiler shim.
- License decided: AGPL-3.0-or-later (Manic EMU-style) with third-party notices, anti-piracy policy and contribution terms.
- Design + core-licensing docs with source research (docs/).
- Phase 0 spike: mGBA libretro core rendering through Metal on iOS Simulator with touch input and audio (docs/PHASE0.md).
