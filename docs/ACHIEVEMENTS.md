# RetroAchievements in Parlor

Status: implemented and tested against a scripted fake server and a real core (mGBA). **Not yet tested against the live RetroAchievements servers** (that needs the owner's account and registration, below).

## How it is built

```
Swift: RAService (state, toasts, Keychain, prefs) ── RANetwork (URLSession, cache, outbox)
          │ polls events                                   │ HTTP requests / responses
C shim:  crates/parlor-host/csrc/parlor_ra.{c,h}   (queue of plain-C events, plain-C getters)
          │
rcheevos v11.6.0 (MIT, vendored in crates/parlor-host/vendor/rcheevos): rc_client + rc_libretro + rhash
          │ reads emulated memory
Rust:    hostmem.rs  (retro_memory_map copied from the core + retro_get_memory_data)
```

* **rcheevos** is MIT (`vendor/rcheevos/LICENSE`, listed in `THIRD_PARTY_NOTICES.md`). It has no networking: our `RANetwork` performs every request. `libretro.h` (MIT) is vendored only so rcheevos' `rc_libretro.c` memory-map helper compiles.
* Memory: addresses in RA sets are *console* addresses. `rc_libretro_memory_init` maps them onto the core's memory descriptors (`RETRO_ENVIRONMENT_SET_MEMORY_MAPS`, copied by `hostmem.rs`), falling back to system RAM followed by save RAM. Verified on mGBA: an achievement on RA address `0xC000` triggers when work RAM changes.
* Hashing and game identification are rcheevos' own (`rc_client_begin_identify_and_load_game`) per console; Parlor passes the ROM bytes (or the path for disc images). Console ids come from `GameSystem.raConsoleID` (`Sources/Achievements/RAModels.swift`).
* The shim is the whole C ABI (`parlor_ra.h`, included by `parlor_host.h`): create/login/load/frame/idle/reset, event polling, achievement and leaderboard snapshots, rich presence, progress (de)serialisation, per-core rule queries. Events are copied into plain structs, so Swift (or Kotlin on Android later) never touches rcheevos structs.
* Cargo: `build.rs` compiles rcheevos and the shim with `cc` for every Apple target. Third-party C is built with warnings off; our shim with `-Wall -Wextra -Werror`.

## What the player gets

* Sign in once (Settings → RetroAchievements). The **password is passed to rcheevos once and never stored or logged**; the token it returns is stored in the **Keychain** (`RAKeychain`). The username is in UserDefaults.
* On game start Parlor hashes the ROM, identifies the game and starts a session. A toast says how many achievements are unlocked and whether it is Hardcore or Softcore.
* Unlock toasts (badge, title, description, points), leaderboard started/failed/submitted/rank toasts, challenge-indicator badges, progress pop-ups, leaderboard trackers. The palette is mint/cyan/violet/pink: **no yellow or gold anywhere**.
* Achievements screen per game (pause menu → Game → Achievements, and the library's game editor): progress, points, rarity, measured progress, missable/story tags, unlock times, rich presence line, leaderboards with top 10. After a session the list is saved so it can be viewed offline.
* Rich presence is sent by rcheevos' periodic ping; the shim exposes the current text.

## Hardcore and softcore

Hardcore is an opt-in switch (default off). While a game is running with RetroAchievements and hardcore on, Parlor:

| Rule | Implementation |
|---|---|
| No loading save states (saving is fine) | `PlayerSession.loadSlot` refuses; Load buttons disabled; automatic resume-from-autosave is skipped (`hardcoreLikely`, decided before the asynchronous game load finishes) |
| No cheats | `applyCheats` clears and refuses; the cheat manager is disabled with an explanation |
| No rewind / Back / slow motion | Rewind and Back (docs/REWIND.md) are blocked by `RewindPolicy.blocked` (`hardcoreLikely \|\| hardcoreActive`) and the host is told to stop recording (`ph_rewind_set_blocked`), re-checked every second. Slow motion does not exist yet and **must** check `RAService.shared.hardcoreActive` when it lands |
| Pause limits | `framesUntilPauseAllowed()` (rcheevos' `rc_client_can_pause`) gates the pause menu |
| Disallowed emulator settings | `isSettingAllowed(core:key:value:)` wraps rcheevos' per-core disallow list. **Not yet wired to the core-options UI**: do it when per-game core options exist |
| Disallowed cores/systems | checked at game start with `rc_libretro_is_system_allowed`; the game just plays without achievements |
| Switching hardcore on mid-game | rcheevos requests a reset; Parlor resets the game |

Softcore: everything is allowed. Achievement progress (measured values, hit counts) is written next to every save state (`slotN.state.ra`, `auto.state.ra`) and restored on load so progress stays consistent; a state without a sidecar re-arms achievements from scratch.

## Offline behavior (play is never blocked)

* All HTTP is asynchronous with 10 s timeouts; frames never wait for the network (tested: ten frames with the server offline take well under 2 s).
* Not signed in, or sign-in fails: the game simply plays without achievements.
* Last good answers for `login2`, `gameid`, `patch` and `startsession` are cached under `Application Support/Parlor/RetroAchievements/cache`. With no network, a game you have played online before still loads its achievements. The cached login response has the token blanked; the token is re-inserted from the Keychain.
* Unlocks and leaderboard submissions that fail are kept in `outbox.json` (the token is **not** stored in it; it is re-attached from the Keychain when sending) and sent when the next online sign-in succeeds. rcheevos also retries in-session and raises *Disconnected / Reconnected* events (shown as toasts). Entries the server rejects permanently (4xx) or already has are dropped.
* Offline unlocks are shown immediately and merged into the cached unlock list so a later offline session does not re-announce them.
* Known limit: RetroAchievements records the unlock time as the time the request reaches the server; the public API used by `rc_client` has no "unlocked N seconds ago" field. Leaderboard entries submitted late may be rejected by the server.

## What the owner must do

1. **Create a RetroAchievements account** for testing and read the current terms and the "emulator integration" guidance at retroachievements.org (docs.retroachievements.org). I could not verify the current registration process from here, so treat the steps below as the checklist to confirm with their staff:
2. **Contact RetroAchievements staff to register the emulator** (they run an approval process; hardcore recognition requires public availability and review; `docs/DESIGN.md` §2.10 records "public for six months, contact RAdmin"). Until approved, achievements work but may only be accepted as softcore/"unofficial emulator" per their policy.
3. **User-Agent.** RA requires every client to identify itself uniquely. Parlor sends `Parlor/<CFBundleShortVersionString> rcheevos/<version>` (see `RAService.client()`). If the app is renamed (the name is a placeholder), change the prefix there. Tell RA staff the string.
4. **No API key is needed or shipped**: login is username+password→token, per user. Do not add a developer API key to the app (it would be extractable from an open-source binary).
5. **App Store**: the privacy label must mention that the user's RetroAchievements username and activity (unlocks, rich presence) are sent to a third party, only when the user signs in. Add a line to the privacy policy. Review notes: achievements need a user-created account; offer a demo account only if RA staff agree.
6. **Branding**: use "RetroAchievements" only factually ("supports RetroAchievements"), keep the non-affiliation sentence in the About text, do not use their logo without permission. Badge images are loaded from RA's servers at runtime, not bundled.
7. **Live smoke test** with the real servers before release: sign in, load a hashed homebrew/known ROM, trigger an unlock in softcore, check it on the website, then test offline→online outbox.

## Not done / follow-ups

* **PS1**: rcheevos hashes `.cue/.bin` through its default CD reader; **CHD and PBP need a custom cdreader** (libchdr) and multi-disc `.m3u` needs `rc_client_begin_change_media`. Both are wired in rcheevos, not yet in Parlor.
* Systems the app does not have yet (Genesis, N64, DS, PSP) have console ids mapped but are untested.
* Encore mode, spectator mode and unofficial achievements are not exposed.
* No UI to browse a game's achievements before it has been played once online.
* Rewind/Back/slow motion hardcore guards: see the table above (`RewindPolicyTests`).
* `RAService` is a singleton because libretro cores are one-per-process; it needs a per-session instance if run-ahead/netplay second instances arrive (netplay: hardcore must be off in sessions).

## Tests

`cargo test -p parlor-host --test cheevos` (set `PARLOR_CORES_DIR` to a folder of `*_libretro.dylib` if cores are not in `build/cores/macosx`; skipped otherwise). It runs mGBA on a Showcase ROM against a scripted fake RA server and checks: login/token, ROM hash request, achievement list and badges, rich presence, an unlock caused by emulated memory and its submission, offline queue plus no-stall, hardcore flag.

## Windows and Linux

The desktop app uses the same rcheevos shim (`parlor_ra.c`) through `crates/parlor-desktop/src/ra.rs`: the HTTP callback is `ureq` on worker threads, memory comes from `ph_core_memory` over the attached `Host`, the token is in Windows Credential Manager or the Secret Service (never a file), hardcore refuses state loads, cheats and rewind in the emulation thread. The HTTP cache, the offline outbox and the `.ra` sidecars are not ported. Details in docs/DESKTOP.md.
