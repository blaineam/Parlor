# Atari core QA: 2600, 7800, Lynx (and 5200 / 8-bit smoke)

Run 2026-12-02. Cores built locally for macOS arm64 under `build/src` and `build/cores/macosx` (untracked, `make -j4`, one at a time). Harness: `tools/capture/qa.c` (`build/qa`), driver `tools/capture/qa-atari.sh`. **None of this is legal advice.** Header findings below close the "header check" items for these cores in [CORES-LICENSING.md](CORES-LICENSING.md); that file was not edited here.

**Timing caveat:** every ms/frame number was measured on one machine only: **Apple M4 Pro, macOS 27.2.1, `-O2` clang, plain C harness, no video/audio output, interpreter-only cores**. It is `retro_run` wall time averaged over 3,000 frames (hashing off). It is not an iPhone number. The "worst" spikes seen in the raw logs (up to ~100 ms) are one-off scheduler noise on a busy Mac and are not reported.

## 1. The original test ROMs (made because no license-verified homebrew exists for 7800 or Lynx)

All source is AGPL-3.0-or-later with SPDX headers; all art, lettering and sound are original; no yellow, gold or amber. RAM is cleared at boot, nothing is read uninitialised, no RNG outside a fixed-seed LCG (Lynx).

| ROM | System | Players | Built with | Size | What it does |
|---|---|---|---|---|---|
| `Homebrew/atari2600/ripple.bin` (Ripple Duel) | 2600, NTSC 262 lines, 4K | 1-2 | dasm | 4096 B | Complete arena duel: diamond (joystick 1) versus ring (joystick 2 or the CPU), wobbling ripples, first to 7, SELECT sets speed, win screen and restart, music and effects. Title: left fire = 1 player, right fire = 2 players. RESET returns to title. The per-core QA rows below were measured on the earlier toy ROM and need re-running with `tools/capture/qa-atari.sh`. |
| `Homebrew/atari7800/prism.a78` (Prism Chase) | 7800, NTSC, 32K, 128-byte A78 header | 1-2 | dasm + python generator | 32,896 B | A complete game: MARIA 160A title (PRISM / CHASE, PAD 1 SOLO / PAD 2 TEAM), then collect gems on a rainbow field while orbs hunt you; power gems let you pop them; levels, 3 shared lives, dash on fire, session high score, GAME OVER and restart, TIA effects and a music loop; pad 1 or pad 2 fire starts, RESET returns to title. |
| `Homebrew/lynx/lantern.lnx` (Lantern Drift) | Lynx, 160x102 at 75 Hz | 1 (hardware has one pad) | cc65 (`cl65 -t lynx`) | 14,600 B | Full game: title, scrolling cavern, D-pad lantern gathers motes to keep the fuel up, dodges wisps, A = light burst, B = pause, game over then A restarts, music loop plus effects. |

Rebuild: `Homebrew/<system>/build.sh` (needs `brew install cc65 dasm`). Screenshots: `tools/capture/shots-atari.sh` into `docs/assets/shots/{ripple-duel,prism-chase,lantern-drift}-{1,2}.png`.

### BIOS findings (verified by running)

- **7800 (ProSystem):** the BIOS is optional. The core looks for `7800 BIOS (U).rom` / `(E).rom` in the system directory, logs that it is missing, and runs the cartridge straight from its reset vector. Prism Chase ran with **no BIOS** present (3,000 frames, video and audio fine). A 7800 BIOS must never be added to the repo and none is. Caveat, not tested because we have no BIOS: a real 7800 (and the real BIOS inside an emulator) verifies a cartridge signature, which an unsigned homebrew cannot have, so this ROM is a BIOS-less emulator test cart.
- **Lynx (Handy):** the boot ROM is optional. libretro-handy has an HLE boot (`HLE_BIOS_*` in `lynx/system.cpp`); Lantern Drift ran with no `lynxboot.img`. **Beetle Lynx is different: it hard-requires `lynxboot.img` (no HLE) and shows a black screen without it**, so it cannot ship (the BIOS is proprietary).
- **2600 (Stella):** no BIOS exists. **5200 (a5200):** built-in Altirra OS replacement, ran a hand-made cart without 5200.rom. **Atari 8-bit (Atari800):** replacement OS built in, ran a hand-made XEX with no ROM files.

## 2. Licenses (source read, not metadata)

| Core | Commit | Top-level file | Per-file headers read | SPDX (effective) | AGPL-3.0-or-later App Store app? |
|---|---|---|---|---|---|
| **stella2023** (2600) | `ba52c43` | `License.txt` = GPL-2.0 text; `Copyright.txt` says "GPL version 2 **or any later version**" | Source files carry a copyright banner only; the or-later grant is in `Copyright.txt`. Contains MAME-derived files under **BSD-3-Clause** (listed in `Copyright.txt`). | `GPL-2.0-or-later AND BSD-3-Clause` | **Compatible** on the GPLv3 route. Same standing as the other GPL cores (rule 4 in CORES-LICENSING: the App Store/GPL question is not resolved by this). |
| **prosystem-libretro** (7800) | `8a88014` | `License.txt` = GPL-2.0 text | 31 of 35 `core/` files say "version 2 ... or (at your option) any later version" (Greg Stanton). `libretro.c`, `boolean.h`, two option headers have **no header**. **`core/Pokey.c` is Ron Fries' PokeySound: "version 2 of the GNU Library General Public License" with no "or later" = LGPL-2.0-only.** `bupboop/coretone` is zlib. | `GPL-2.0-or-later AND LGPL-2.0-only AND Zlib` | **Likely compatible, one open item.** The LGPL-2.0-only file can be taken under GPL-2.0 (LGPL s.3), which is the GPLv2-only trap. Fix before shipping: drop `Pokey.c` (only used by POKEY carts) or swap in Atari800's `mzpokeysnd.c` (GPL-2.0-or-later). Ask the owner/lawyer. The four header-less files are libretro glue; confirm authorship. |
| **libretro-handy** (Lynx) | `bc55d46` | only `lynx/license.txt` (**zlib**, (c) 2004 K. Wilkins); no repo-level LICENSE | All `lynx/*.cpp/h` core files read as zlib. `blip/` is **LGPL-2.1-or-later**. **No header:** `lynx/lynxdec.cpp` (credits "Wookie", AtariAge, Lynx cart decryption constants), `eeprom.cpp`, `cart_db.h`, `libretro/libretro.cpp`. | `Zlib AND LGPL-2.1-or-later` (+ unlicensed glue) | **Compatible** (zlib and LGPL-2.1+ both fold into GPLv3). Open item: the four header-less files and the public RSA modulus in `lynxdec.cpp`; confirm provenance. |
| **beetle-lynx-libretro** | `fcdefcf` | `COPYING` = GPL-2.0 | Handy files are zlib (same text); `mednafen/{endian,mempatcher,settings,state}.cpp`, `Stereo_Buffer.cpp` say GPL/LGPL "or any later version". `libretro.cpp`, `md5.cpp` no header. | `GPL-2.0-or-later AND Zlib` | Compatible, **but unusable: needs the proprietary boot ROM** (see BIOS findings). |
| **a5200** (5200) | `40c6f2f` | `License.txt` = GPL-2.0 | 20 emu files "or later"; **`emu/pokeysnd.h` (Ron Fries) = LGPL-2.0-only** (same issue as ProSystem); `altirra_5200_os.c` is all-permissive (Avery Lee). | `GPL-2.0-or-later AND LGPL-2.0-only` | Same open item as ProSystem (Pokey). |
| **libretro-atari800** | `87ed799` | `atari800/COPYING` = GPL-2.0; info says GPLv2 | ~205 source files; core files "or any later version"; some headers (`.h`, `ide.c`, `votrax.c`, ...) have none; `pokeysnd.h` is the same LGPL-2.0-only Fries header (the `.c` files say "any later version"). | `GPL-2.0-or-later` mostly, `LGPL-2.0-only` header | Probably compatible; header audit needed on the unmarked files. Did not build on the stock tree: bundled zlib's `fdopen` macro clashes with the macOS SDK; built with `-Dfdopen=fdopen`. |

Net for the app: **Stella and Handy are the clean picks for 2600 and Lynx. ProSystem is the pick for 7800 once `Pokey.c` is dealt with.** Beetle Lynx, a5200 and Atari800 are comparison/smoke only.

## 3. Test results

Method per core x ROM: 3,000 frames, scripted input on both ports, buttons pressed (so sound plays); video non-blank and animated; audio non-silent; `retro_serialize_size`; two cold processes with per-frame hashes of video, audio and the serialized state; save at frame 500, run 200 frames, restore, rerun 200, compare. "Video replay" and "audio replay" are reported separately because audio is output-only; only video and emulated state matter for rollback.

| Core | ROM | Builds | BIOS needed | Serialize size | Cold-run determinism (3000 frames) | Rollback: video replay | Rollback: audio replay | Rollback: state bytes | ms/frame (M4 Pro) | Video / audio |
|---|---|---|---|---|---|---|---|---|---|---|
| stella2023 `ba52c43` | Ripple Duel | yes | no | 1,216 B | **video PASS, audio PASS**, state hash differs every frame (3 bytes at offsets 1170-1172) | PASS (0/200 differ) | FAIL (47/200 frames) | FAIL: 1 byte at 565; save/load/save differs 4 bytes | 0.42 | live / live (peak 20851) |
| stella2023 `ba52c43` | 2048-2600 (verified homebrew) | yes | no | 1,216 B | video PASS, audio PASS, state differs (same bytes) | PASS | PASS | FAIL (1 byte) | 0.36 | live / live |
| stella (8.0_pre `c6517ab`, from `build/src/stella`) | Ripple Duel | yes | no | 1,001 B | video PASS, audio PASS, state differs every frame | PASS | FAIL (45/200) | FAIL (13 bytes) | 0.83 | live / live |
| stella (8.0_pre) | 2048-2600 | yes | no | 1,001 B | video PASS, audio PASS, state differs | **FAIL (11/200)** | FAIL (6/200) | FAIL (22 bytes) | 0.38 | live / live |
| prosystem-libretro `8a88014` | Prism Chase | yes | **no** (optional) | 49,221 B | **PASS** (video, audio, state all identical) | PASS (0/200) | FAIL (30/200) | FAIL: `prosystem_cycles` is a static not in the save, CPU X/PC bytes differ in 151/200 frames | 0.29 | live / live (peak 18432) |
| libretro-handy `bc55d46` | Lantern Drift | yes | **no** (HLE boot) | 134,422 B | **PASS** (video, audio, state) | FAIL: 1 frame (the first after restore) | FAIL (85/200) | **PASS** (0 bytes) | **0.09** | live / live (peak 3351) |
| beetle-lynx `fcdefcf` | Lantern Drift | yes | **yes, lynxboot.img** | 138,099 B | identical but blank | n/a | n/a | PASS | 0.29 | **blank / silent without BIOS** |
| a5200 `40c6f2f` | throwaway cart (not shipped) | yes | no (Altirra OS) | 262,722 B | PASS | PASS | PASS | PASS | 0.07 | live / silent (cart makes no sound) |
| libretro-atari800 `87ed799` | throwaway XEX (not shipped) | yes, with the zlib workaround | no | 188,744 B | PASS | PASS | FAIL (155/200) | PASS | 0.10 (49.86 fps, PAL default) | live / silent |

### Reading the results

- **Cold-run determinism is the important one for netplay and it passes everywhere on video and audio.** Stella's serialized image is not byte-canonical (a few bytes of internal timing/RNG state), so any state-checksum desync detector must hash video/emulated RAM, not the raw savestate.
- **ProSystem** loses `prosystem_cycles` across a restore (declared `static` in `ProSystem.c`, not serialized), shifting the CPU a few cycles against the scanline. Output was identical for this WSYNC-locked ROM but a cycle-sensitive game could diverge after a rollback. Small upstream-style fix: serialize it.
- **Handy** state is complete (zero byte diff) but the first video frame after a load differs and the audio buffer is not part of the state; both are presentation, not emulation.
- Audio mismatches after restore are the resampler/sound-buffer state living outside the savestate (Stella, ProSystem, Handy, Atari800). Harmless for gameplay, and a frontend that discards audio during rollback re-simulation does not care.
- Stella 8.0_pre (`build/src/stella`) showed 11 differing video frames on 2048 after a restore, which `stella2023` did not. Prefer `stella2023` for rollback.
- Serialize sizes are tiny for 2600 (about 1 KB) and 7800 (48 KB), moderate for Lynx (131 KB, mostly 64 KB RAM). All fine for per-frame rollback snapshots.
- The 2600 title uses the 262-line NTSC timing; Stella reports a 160x228 frame at 60 Hz. Handy reports 75 Hz (hardware native); ProSystem 60 Hz.
- A mid-project gotcha for the host: Handy's `retro_init` assigns the `GET_LOG_INTERFACE` result without checking the return, so a host that answers 0 for that command crashes the core. `capture` and `qa` now answer it.

## 4. Reproduce

```
make -C tools/capture                      # build/capture, build/qa
tools/capture/qa-atari.sh                  # writes build/qa-out/atari/summary.txt
tools/capture/shots-atari.sh               # regenerates the screenshots
```
