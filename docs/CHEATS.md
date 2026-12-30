# Cheats in Parlor

Cheats are a Neon Club feature on every platform ([NEON-CLUB.md](NEON-CLUB.md)); the Google Play build does not have them.

## What works

| System | Code types parsed/validated | Applied by |
|---|---|---|
| NES | Game Genie (6/8 letters), raw `AAAA:VV` / `AAAA?CC:VV` | FCEUmm via `retro_cheat_set`; raw RAM codes also by memory poke |
| SNES | Game Genie (`XXXX-XXXX`), Pro Action Replay (`AAAAAAVV`) | bsnes via `retro_cheat_set`; PAR RAM codes (`7E/7F` banks) also by poke |
| Game Boy / Color | Game Genie (`XXX-XXX[-XXX]`), GameShark (`01VVLLHH`) | mGBA via `retro_cheat_set`; GameShark RAM writes also by poke |
| GBA | Action Replay / GameShark (16 hex digits) | mGBA (decrypts v1/v3 itself); unencrypted writes (types 0/1/2) also by poke |
| Genesis | Action Replay (`AAAAAA:VVVV`), Game Genie | poke (RAM only) once a Genesis core ships; Game Genie needs a core with cheat support |
| PS1 | GameShark (`30`/`80` writes, `D0/D1/E0/E1` conditionals) | PCSX-ReARMed via `retro_cheat_set`; poke fallback |
| N64 | GameShark (`80/81` writes, `D0–D3` conditionals) | poke only; **untested** (no N64 core yet; RDRAM byte order may need swapping) |

Two paths (`crates/parlor-host/src/cheats.rs`):

1. **Native**: for cores known to implement `retro_cheat_set` (`native_core`: mGBA, FCEUmm, bsnes, PCSX-ReARMed) the code string is passed straight through (`+` joins lines). Many cores export a *stub* `retro_cheat_set`, hence the allow-list rather than "try and see". **Only mGBA is verified by a test so far** (GameShark → RAM readback); FCEUmm, bsnes and PCSX-ReARMed are on the list from their upstream source and still need the same readback test (flip them to the poke path in `native_core` if one fails).
2. **Poke fallback**: for every other core, RAM-write codes are decoded and written after each frame (`ph_run`), the way the physical devices worked, through the core's memory map or `RETRO_MEMORY_SYSTEM_RAM`. ROM-patching codes (every Game Genie, ROM-address PAR) cannot be poked; they are reported as "Can't apply" in the UI.

`ph_cheat_set_poke` forces path 2 (for cores whose own cheat interface misbehaves, and for tests).

## `.cht` files

`parse_cht` reads libretro-database cheat files (`cheats = N`, `cheatN_desc`, `cheatN_code`, `cheatN_enable`; BOM, CRLF, stray whitespace, `$`-prefixed codes and entries without a code are handled). Tested with a verbatim entry from `cht/Nintendo - Game Boy/1942.cht`.

## Database download (user-initiated, never bundled)

* Source: https://github.com/libretro/libretro-database `cht/`. The repository is **CC BY-SA 4.0** (GitHub license metadata: `cc-by-sa-4.0`); the cheat files are community-scraped, individual entries have no recorded provenance.
* Because of the share-alike license and uncertain provenance Parlor **does not ship any codes**. The "Download codes" button fetches one game's file on request, stores it in the user's own `Cheats/<game>.json`, and records the attribution line shown in the cheat manager ("<file> — libretro-database cheats, CC BY-SA 4.0"). Downloaded codes are added **disabled**.
* Lookup: exact file name from the No-Intro database title, then the repository's directory listing (GitHub trees API, no auth) with fuzzy matching, up to 8 candidates. No Parlor server involved; nothing is sent but the file path and a generic User-Agent.
* Legality note (from `docs/DESIGN.md` §2.9): *Lewis Galoob Toys v. Nintendo* (9th Cir.) held private Game Genie use to be fair use. Parlor never distributes codes.

## UI

Pause menu → Game → Cheats, and the library's game editor: list with per-code toggle and "Core / Memory / Can't apply" badge for the running core, add/edit with live validation ("Recognised: GameShark" or the reason it fails), swipe to delete, download sheet. Hardcore RetroAchievements disables the screen and clears active cheats (see `ACHIEVEMENTS.md`).

## Known limits

* GBA encrypted/conditional types and every Game Genie variant are native-only. SNES/Genesis Game Genie decoding is **not** implemented (no way to poke ROM patches anyway); only the NES form is decoded (verified against the nesdev wiki vectors `GOSSIP` → `$D1DD:$14`, `SXIOPO` → `$91D9:$AD`).
* Poke mode ignores cartridge-RAM banks (GameShark `9x` bank codes are rejected).
* Genesis poke byte order and N64 RDRAM order are untested until those cores ship.
* Cheat slots are re-applied wholesale on every change (`ph_cheat_clear` + set), not incrementally.

## Tests

`cargo test -p parlor-host`: unit tests (`.cht` round trip and garbage, format detection per system, decoders, plans) plus `tests/cheevos.rs`, which on real mGBA applies a GB GameShark code natively and by poke and reads the result back from emulated RAM.
