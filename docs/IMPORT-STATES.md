# Importing save states (and saves) from other emulators: feasibility

Status: research only, no code written, no core built or run. Dated 2026-12-04.
Owner request: "support for loading a save state from another emulator".

## 0. Bottom line

1. A Parlor state is the raw output of the core's `retro_serialize` (see `PlayerSession.saveSlot`, `CoreRunner.serialize`), stored as `States/<game>/slotN.state` with the core tag kept in sync metadata. There is no Parlor container to unwrap.
2. So "another emulator's state" is loadable only when it is, byte for byte, what the same libretro core would have serialized, optionally wrapped in a container that Parlor can strip. In practice that means:
   * **RetroArch** states (RASTATE wrapper, maybe rzip-compressed) made by the same core at a compatible version. Feasible and the real prize.
   * A small set of **standalone emulators whose state format is the libretro core's format** (Stella `.stN`, Handy `.lss`, Gearsystem `.state`, mGBA `.ss#`, melonDS `.mln`, FCEUX `.fc#` after inflate, Mednafen PCE after gunzip, PCSX-ReARMed `.gz`). Most of these are "plausible, needs a fixture to prove", not "proven".
   * Everything else (Snes9x, DuckStation, Project64, Mesen, standalone PPSSPP with a different revision, Genesis Plus GX, etc.) is a different machine model and cannot be converted. Say so in the UI.
3. Ship **battery-save import first** (v1a), then **RetroArch state import for a short allow-list of cores** (v1b), with export-to-RetroArch alongside. Both are small. Generic "any emulator" state import is not realistic and should not be promised.
4. Two risks shape the design more than the formats do:
   * Several libretro cores do **not validate** what they are given (ClownMDEmu, PCSX-ReARMed, mupen64plus-next ignore or under-check `size`; details below). A wrong-but-right-sized blob can corrupt memory or crash the app in-process. Validate structurally before the core ever sees the bytes, and crash-guard the first load.
   * Parlor builds **patch** three cores' state layouts (ProSystem +64 bytes, Stella audio list, PPSSPP never-JIT with its own `stateFormats` bump), so even "same core" is not "same bytes" as a stock RetroArch build. Handled below.

## 1. RetroArch states

### 1.1 The RASTATE container (verified against RetroArch `tasks/task_save.c`)

* A state file may be plain, or rzip-compressed (below). After de-compression:
  * Bytes 0..6: ASCII `RASTATE`; byte 7: version, currently `1` (`RASTATE_VERSION`). `content_deserialize_state()` only accepts 1.
  * Then a sequence of blocks: 4-byte ASCII tag, 4-byte little-endian payload length (unpadded), payload zero-padded to an 8-byte boundary. `END ` has length 0 and ends the list.
  * Tags: `MEM ` (core `retro_serialize` bytes, required; the tag has a trailing space), `RPLY` (replay/movie data, written before MEM, optional), `ACHV` (RetroAchievements progress, optional), `END `. There is no `CHEA` block in the current source; I could not find one and would ignore any unknown tag (skip by length) rather than fail.
  * A length larger than the bytes remaining is treated as corrupt by RetroArch. Do the same.
* **Legacy / raw:** a file without the `RASTATE` magic is passed to the core as-is. Older RetroArch and many cores write this. Importer rule: no magic means the whole file is the core blob.
* **Rewind and runahead buffers** use the same header but are not files; ignore.
* Typical offsets for a plain file: header 8 bytes, `MEM ` tag at 8, length at 12, core bytes at 16. (PCSX-ReARMed even special-cases this: its `LoadState` skips 16 bytes when it sees `RASTATE`, so an uncompressed RASTATE would load straight into it.)

### 1.2 Compression (rzip, verified against `libretro-common/streams/rzip_stream.c`)

* RetroArch can compress slot states with its own "rzip" container (setting `savestate_file_compression`; I believe it is on by default in current releases but did not verify the default).
* Header, 20 bytes, little-endian: `#RZIPv` (6 bytes), a format byte (`1` = zlib deflate, `2` = Zstandard), `#`, then `u32` chunk size (reader rejects 0 or above 64 MiB), then `u64` total uncompressed size (reader rejects 0).
* Body: repeated chunks of `u32 compressedLength` + data. Each chunk inflates independently to exactly `chunkSize` bytes (except the last). Reader rejects length 0 or above 2x chunk size. Deflate level 6 (zlib-wrapped stream, so a zlib inflate, not raw deflate); Zstandard level 3 when RetroArch is built with `HAVE_RZSTD`, which is now the writer default when available.
* Detection: if the first 20 bytes do not match `#RZIPv` + valid version, RetroArch treats the file as uncompressed.
* Consequences for Parlor: need deflate (the Rust host already links `flate2`/`miniz_oxide`; Apple's Compression framework also works if the 2-byte zlib header and 4-byte Adler are handled) **and** a Zstandard decoder, which the repo does not have today (no `zstd` crate in `Cargo.lock`). Vendoring a small BSD decoder, or `ruzstd`, is needed because modern RetroArch builds will produce `v2` files. Cap total size (reuse `AutosavePolicy.maxStateBytes` = 1 GB, and pre-check the declared `u64` total against the core's expected maximum) to avoid decompression bombs; Parlor already does this for zips.
* Other RetroArch variants in the wild: states renamed by thumbnail sidecars (`.state.png`), and cloud-synced `.state.auto` (autosave, same container). Both are the same format.

### 1.3 When RetroArch's blob equals Parlor's blob

The `MEM ` payload is exactly `retro_serialize` output. It loads in Parlor's core only if **all** of these hold:

1. Same core family (RetroArch's "mGBA" = Parlor's `mgba`, RetroArch "melonDS DS" = `melonds_ds`, etc.). RetroArch also ships different cores for the same system (Snes9x, Genesis Plus GX, DeSmuME, old melonDS, Mednafen PSX, PCSX2...). Their states are not interchangeable. The importer must decide by core identity, and that is the one thing a RASTATE file does **not** carry (no core name inside). The user (or the RetroArch directory layout `states/<Core Name>/<game>.state`) has to supply it. Design: the user picks a "Made with" core from a short list for the game's system; default to the core Parlor uses.
2. Same core **version** in the sense of the core's own state-format version, which each core checks differently (table in 1.4). Parlor pins cores at the commits in `SystemRegistry.swift` (e.g. mGBA 1cf9aba, bsnes 63ee22f7af, melonDS DS f394adb); RetroArch's online-updater cores are built from newer or older tips.
3. Same build-time options that change serialization. Known ones: ProSystem "fast savestates" option changes the size 49221 vs 83968; PPSSPP padding rule; mupen64plus-next features; melonDS DSi mode (unsupported for states).
4. Same ROM (same dump, same region). Most cores do not check; loading a state into the wrong ROM is typically garbage or a crash (see 1.4 for which cores check a CRC).
5. Same endianness/ABI for cores whose state is a raw struct (ClownMDEmu). Both are little-endian arm64/x86-64 in practice, but padding and `sizeof` can differ by compiler, so treat as same-build-only.

Parlor-specific wrinkles (verified in `scripts/patches/`):

* **ProSystem** (`prosystem.sh`): Parlor adds 64 bytes at the end (RIOT timer + cycle carry). The patched core accepts both the stock size (49221 / 83968) and +64. So stock RetroArch 7800 states **import** fine (the timing extras are then absent, which is how the pre-patch behaviour already was). The reverse needs a transform: export must drop the last 64 bytes for RetroArch.
* **Stella** (`stella.sh`): Parlor writes `putLong(0)` instead of the audio sample list. The stock loader copes with length 0, so Parlor states load in stock Stella; stock states load in Parlor (the loader reads whatever length is there). Stella's size is computed per save (`getStateSize`), so no size equality check is possible; also Stella's `retro_serialize_size` can return 0x100000 when run-ahead is on, so never trust it for validation.
* **PPSSPP**: `stateFormats["ppsspp"] = 2` already tags Parlor states, and the patched core refuses to serialize while still booting. A stock RetroArch PPSSPP state (JIT build) should load into the IR interpreter if the section versions agree, but this is exactly the case that crashed older Parlor builds (the `stateFormats` comment), so treat PPSSPP imports as experimental.
* **Tag semantics:** `AutosavePolicy.stateTag` / `canLoad` refuse a state whose tag differs from the running core's tag. An imported state has no trustworthy tag. Store it with the current core's tag only after it passed validation (otherwise `StateCompat` would "bless" an unverified blob), and mark it `imported` in the sidecar so the UI and a crash guard can see it.

### 1.4 Per-core validation and format facts (from the exact pinned sources in `build/core-src`, plus upstream where noted)

Legend for "format check the core does itself" is what I read in the source. "Size" is the `retro_serialize_size` rule.

| System | Core (pin) | Serialize size rule | What the core checks on `retro_unserialize` | Import verdict (RetroArch, same core) |
|---|---|---|---|---|
| NES | fceumm `fb919fb` | computed (`FCEUSS_Save_Mem(NULL,0)`) = 16 + totalsize | magic `FCS`, header[3]==0xFF new format, `totalsize` field must be consistent; accepts 16 B <= size <= 4x current. Unknown chunks skipped. No ROM check. | Good. Validate `size == 16 + u32le(hdr[4..8])` (plus tolerance), version at hdr[8]. |
| SNES | bsnes `63ee22f7af` (serializer version "115") | exact (header holds `serializeSize`) | signature `BST1` (0x31545342), `serializeSize` must match this build, version string must equal `115`, fast-PPU flag must match | Good when RetroArch's bsnes is v115 with same PPU option; core fully self-validates and returns false. Standalone bsnes `.bst`: same serializer family, same version rule; likely loads, unverified. |
| GB/GBC/GBA | mgba `1cf9aba` | computed by actually saving into a memory file with `SAVESTATE_SAVEDATA \| SAVESTATE_RTC`; includes variable-size extdata | mGBA state version magic: too-new or too-old-below-base fail, older-valid loads; ROM CRC mismatch only warns; game id/title mismatch fails; PC beyond ROM fails. Loader (`mCoreLoadStateNamed`) auto-detects **PNG** wrapped states (see 2.1). The raw loader does not bounds-check the declared sizes against the buffer. | Good. Do **not** require exact size (extdata varies); require size >= the fixed GBA/GB state struct size and a sane magic; do not hand mGBA a truncated file (upstream raw path has no length check; I only read this via an analysis of `serialize.c`, did not test). |
| Genesis / Mega Drive | clownmdemu `bd9ae56` | `sizeof(SerialisedState)` (raw C struct) | **Nothing.** `size` is explicitly ignored and the blob is cast to the struct and copied in. | Only same-commit, same-compiler builds, exact size match. Parlor already notes its Genesis states do not even restore into a fresh process (`autoResume:false`). Lowest-confidence import: offer it only behind "may not work", or leave it out of v1. A short blob is a memory over-read: refuse unless `size == retro_serialize_size`. |
| Master System / Game Gear | gearsystem `ffe0b1c1` (state version 111, min 100) | computed (`SaveState(NULL,size)`), variable | trailer header at the **end** of the file with magic `0x03121220` + version, desktop (larger) header tried first then libretro header; falls back to a V1 format if the magic is not found. ROM CRC / size checks exist only in the non-libretro (desktop) build, i.e. not in the core Parlor loads. | Good both ways: the libretro loader explicitly accepts standalone Gearsystem desktop save states (which append a bigger header with screenshot), so `.state` from the standalone app should load. Require the magic in the last N bytes. |
| Atari 2600 | stella (stella2023 `ba52c43`, header string `06070002state`) | computed per save, variable; may return 0x100000 in run-ahead mode | `Serializer` string header must equal `06070002state` then the console deserializes (`try/catch`, returns false) | RetroArch states with the same header string load. Standalone Stella `.stN` is written by the same `StateManager` with the same `STATE_HEADER`, so it is the same bytes if the Stella version string matches (verified from source; not run). Newer standalone Stella versions bump that string, so they will be refused cleanly. |
| Atari 7800 | prosystem `8a88014` + Parlor patch | fixed: 49221 or 83968 (+64 in Parlor); option "fast savestates" selects | exact size (stock or minus 64); no content magic | Same-option RetroArch states load. Parlor must read the option value for size selection, and import must reject the other option's size with the message "made with the other save-state mode". |
| Lynx | handy `bc55d46` | computed `ContextSize()` | 4-byte `LSS` version tag (`LSS3`/old), then **ROM CRC32 must match the cartridge** or load aborts; block identifier checks | Best-validated: a CRC match is built in. Standalone Handy `.lss` files are the same LSS format (this core is Handy's own `ContextSave`), so likely load; unverified. |
| PC Engine | pce_fast `2e08e70fdb` (Mednafen "MDFNSVST") | computed | Mednafen state header `MDFNSVST` / `MEDNAFENSVESTATE`, named sections (`SFORMAT`) | RetroArch same-core states load. Standalone Mednafen `.mc#` are gzip-compressed with extra header/preview fields and a different PCE module (`pce`, not `pce_fast`) with different section names. Do not promise. |
| PS1 | pcsx_rearmed `921faa09` | **fixed 0x440000 (4,456,448) with the tail zero-padded** | header `STv4 PCSX...` + `SaveVersion 0x8b410006`; reads are plain `memcpy`s with **no bounds check on the buffer** (`save_read`); skips a leading `RASTATE` header | Same-version RetroArch states load. Because reads are unbounded, require `size == 0x440000` exactly (RetroArch writes the padded buffer) before calling the core. Standalone PCSX-Reloaded/PCSX-ReARMed `.gz` states with the same `STv4 PCSXra` header and `SaveVersion` can load after gunzip, but a state shorter than 0x440000 must be zero-padded by the importer, not passed short. DuckStation / Mednafen PSX: impossible. |
| PSP | ppsspp `a21c3f3`, `stateFormats 2` | measured size rounded up to a multiple of 8 MiB + 8 MiB headroom (so ~100 MB, changes per game state) | `CChunkFileReader::LoadPtr` section/revision checks (`REVISION_MIN 4`, `REVISION_CURRENT 5` in master; I could not see how libretro's in-memory layout differs from `.ppst`); mismatched game id only logs a warning | RetroArch PSP states from the same PPSSPP revision: plausible. Standalone `.ppst`: file = header (revision, compress flag, sizes, 32-byte git version) + 128-byte title + zstd/uncompressed payload; the libretro in-memory buffer appears to be the **uncompressed payload** (I infer this from `MeasureAndSavePtr` + `SaveFile` but did not confirm), so a converter would be: strip header+title, zstd-inflate, zero-pad. Unverified; treat as experimental/not v1. Game-id mismatch is not rejected by the core, so the importer must compare the state's game id itself (v6+ stores it first, fixed width). |
| DS | melonds_ds `f394adb` (1.4.0) | computed per game, cached; **0 in DSi mode** | exact length must equal the computed size; `Savestate` checks magic + major/minor version, "too old/too new" | Same-core RetroArch states load if the DS save has the same size (depends on cart save type) and savestate major version. Standalone melonDS `.mln`: same `Savestate` class lineage but desktop and libretro builds differ in what they serialize (renderer, frontend extras) and version; unverified. |
| N64 | mupen64plus_next `8623e49` | fixed `16788288 + 1024 + 4 + 4096` = 16,793,412 | none visible in the libretro wrapper (jobs are executed inside the core's own savestate module); `retro_unserialize` returns true even if the module reports failure | Same-version RetroArch states: plausible. Wrapper ignores `size` and result, so a mismatched blob can silently half-load or crash; require exact size = 16,793,412. Project64 and standalone mupen64plus `.st` (gzip, different layout): impossible without work I could not scope. |
| Parlor originals | bumperbash, sliceshowdown, pizzapuck, toppingpanic | ours | ours | Not applicable (no foreign sources); exclude from import UI. |

Not bundled but in the registry (BlastEm, melonDS 0.9.3, DeSmuME): states are core-specific; same rules, not in v1.

Serialization-quirk flags (libretro `RETRO_ENVIRONMENT_SET_SERIALIZATION_QUIRKS`) are not handled by the host today (no match in `host.rs`). Not needed for v1, but if a core reports `PLATFORM_DEPENDENT`/`ENDIAN_DEPENDENT`/`SINGLE_SESSION` the importer should refuse foreign states for it. I could not fetch the libretro.h text to cite the exact flag values; confirm before using.

## 2. Standalone-emulator states

### 2.1 What genuinely matches the core's own format

| Source emulator | Same as the bundled core's blob? | Evidence | What import has to do |
|---|---|---|---|
| mGBA `.ss0-.ss9` | Same `mCoreSaveState` data. Standalone saves a **PNG** with the state in a custom `gbAs` chunk (zlib-compressed) plus `gbAx` extdata chunks; the libretro core's own load (`mCoreLoadStateNamed`) already detects PNG (`isPNG`) and accepts both. The libretro save is the raw (non-PNG) form: state struct, then an extdata table (savedata, RTC). | `serialize.c` (read via fetch), libretro `retro_unserialize` uses `VFileFromConstMemory` + `mCoreLoadStateNamed`. | Two options: (a) hand the PNG straight to `retro_unserialize` (works if the loader path is what the source says, **untested**), or (b) cleaner: extract the PNG's `gbAs` chunk, inflate it, append an empty extdata table, pass the raw. Option (a) is less code but feeds a PNG parser untrusted bytes in-process; prefer (b) with our own bounded PNG chunk reader. Version rules from 1.4 apply: mGBA 0.10+ states into the 0.11-based core load; older/newer may not. |
| Stella `.st0-.st9` | Same `Serializer` bytes + `STATE_HEADER` string. Parlor's patch changed only the audio list. | `StateManager.cxx` | Identity transform. Reject if first string is not `06070002state`. |
| Handy `.lss` | Same LSS format (core is Handy's own context save). Has CRC32 of cart. | `system.cpp` `ContextLoad` | Identity transform. |
| Gearsystem desktop `.state` | Accepted by design (trailer header). | `GearsystemCore.cpp` | Identity transform. |
| PCSX-ReARMed / PCSX-Reloaded (Linux/Win) | `STv4 PCSXra` header (ReARMed) or `STv4 PCSX` (Reloaded), `SaveVersion` must match; usually gzip-wrapped on disk. | `libpcsxcore/misc.c` | gunzip, pad to 0x440000, version/length check. ReARMed version number must be identical (0x8b410006 here). Reloaded states differ in the GPU/SPU freeze layouts: not safe. Do not promise. |
| FCEUX `.fc0-.fc9` | Same `FCS`-header chunk format family as fceumm (fceumm writes `FCS\xFF`, version at bytes 8..11, chunk table). FCEUX writes magic `FCSX` (4 bytes), zlib-compresses the body by default (bytes 12..15 = compressed length, `0xFFFFFFFF` = uncompressed), and has movie and extra chunks. fceumm's loader needs magic `FCS` (3 bytes) and does not decompress. | `fceux/src/state.cpp` (fetched), `fceumm/src/state.c` (read) | Convert: `FCSX` -> `FCS\xFF`, inflate body if compressed, rewrite `totalsize`. Mapper SFORMAT sets differ between FCEUX and fceumm, so a game on a mapper with different state names may load with parts left at defaults or fail. Unverified; v2 candidate. |
| Mesen / Nestopia / Snes9x (SNES) / Higan-bsnes (older versions) / Project64 / DuckStation / PPSSPP of a different revision / melonDS of a different major / DeSmuME / Genesis Plus GX / Mednafen PSX / BlastEm | Different state model or magic, different versions. | n/a | Impossible; show "not supported" with the reason. The honest user advice for these is: **save in the game, then use the battery save importer (section 3)**, or play to the same save point and make a new state in Parlor. |

### 2.2 The honest summary of "impossible"

A save state is a memory image of one emulator's internals (CPU registers, PPU latches, cycle counters, mapper state). Two emulators of the same console agree on the real hardware, not on how they cache it; there is no neutral interchange format. Converters exist only for special pairs (for example a hand-written Snes9x-to-bsnes tool would have to model both). Do not promise cross-core conversion, and do not try heuristic conversion: a wrong guess is a corrupt run, not an error message.

## 3. Shippable design

### 3.1 Battery saves first (v1a) — the reliable companion

Parlor's save model: one `Saves/<gameID>.srm` = bytes of `RETRO_MEMORY_SAVE_RAM` (`writeSRAM` / `CoreRunner.sram`), loaded at start with `setSRAM`. The host's `set_sram` copies `min(core size, file size)` silently (`host.rs`, `set_sram`), so size mismatch is **truncated/ignored without a signal**. That is exactly where an importer needs to be strict. What each bundled core exposes as SAVE_RAM, and what to accept:

| System | Parlor `.srm` content | Accept (import) | Notes / traps |
|---|---|---|---|
| NES (fceumm) | cart battery RAM, 2/8/32 KB | `.sav` / `.srm` raw, size must equal the core's `retro_get_memory_size` | FDS disk saves are different (not SAVE_RAM); skip. |
| SNES (bsnes) | cart SRAM, power-of-two | `.srm` raw (every SNES emulator uses raw SRAM) | Some tools add a 512-byte copier header: strip if size = n*1024 + 512. |
| GB/GBC (mGBA) | cart RAM | `.sav` raw; standalone mGBA and VBA append an RTC footer for MBC3/HuC3 games (mGBA footer is 48 bytes after the RAM; I believe, not verified) | Check size against `core size` or `core size + 48`; strip footer or feed RTC through `RETRO_MEMORY_RTC` (the host does not expose RTC today; flag as a limitation). |
| GBA (mGBA) | EEPROM 512 B/8 KB, SRAM 32 KB, Flash 64/128 KB | `.sav` raw | **Save type is auto-detected at runtime**; right after load the core's SAVE_RAM size may not yet be final, so import must be applied **after the first frames**, or the size taken from the file and matched to a known list {512, 8192, 32768, 65536, 131072}. VBA files padded to 128 KB for a 64 KB flash game are common. |
| Mega Drive (clownmdemu) | `external_ram.buffer` (fixed size of the struct) | `.srm` raw if size matches; Genesis Plus GX `.srm` uses the same raw bytes for 8-bit SRAM; some emulators interleave odd/even bytes (16-bit SRAM): refuse anything whose size is not equal, suggest "export with 'raw' option". | |
| Master System / Game Gear (gearsystem) | cart RAM | `.sav` / `.srm` raw | |
| PC Engine (pce_fast) | 2048 B BRAM (32768 for Populous) | `.sav` / `.srm` 2048 | CD "System Card" BRAM is the same 2 KB; HuCard-only here. |
| Lynx (handy) | EEPROM | none exposed as SAVE_RAM in what I read; verify before offering | |
| Atari 2600/7800 | none | n/a | Stella/ProSystem have no battery RAM. |
| PS1 (pcsx_rearmed) | `Mcd1Data`, **only when the core option `pcsx_rearmed_memcard1` = libretro-managed** (otherwise SAVE_RAM size is 0 and cards are files in the save dir) | raw 131,072-byte card: `.mcr`, `.mcd`, `.srm`, `.mc`, `.mem`, `.vm1`; DexDrive `.gme` (3,904-byte header `123-456-STD` + 128 KB), PSP/Vita `.vmp` (128-byte `\0PMV` header + 128 KB), single-game `.psv`/`.mcs`/`.psx`/`.ps1` (not a card: needs wrapping into a card image: v2) | Detect by size and magic: 131,072 raw; 131,072 + 3,904 = 134,976 (DexDrive); 131,072 + 128 (VMP). Only strip containers whose exact total size and magic match; refuse the rest. Parlor must confirm which memcard mode is the default and that import writes the same place the core reads. |
| DS (melonds_ds) | cart save (`.sav`, power-of-two sizes) | `.sav` raw (melonDS, DeSmuME `.sav`, DSTwo); DeSmuME `.dsv` has a 122-byte footer (`\|-DESMUME SAVE-\|`) to strip | Size must match one of the core's accepted sizes; melonDS pads short saves, but a too-large/wrong file would be truncated silently by `set_sram`, so require equality or a known padded form (e.g. 512 -> 8192 EEPROM variants need the same heuristics melonDS itself uses). |
| N64 (mupen64plus_next) | **one combined buffer**, 296,960 bytes (0x48800): EEPROM 0x0000-0x07FF, 4 Controller Paks 0x0800-0x207FF (4x32 KB), Flash 0x20800-0x407FF (128 KB), SRAM 0x40800-0x487FF (32 KB). The layout offsets come from community docs (TASVideos forum + the `ra_mp64_srm_convert` tool), **not** from core source, which I could not retrieve. | `.eep` (512 or 2048), `.sra` (32 KB), `.fla` (128 KB), `.mpk` (32 KB) from standalone mupen64plus/Project64, or a RetroArch `.srm` already in the combined layout | Place each file at its offset in a 296,960 buffer. **Byte order trap:** `.sra`/`.fla` from Project64 are 32-bit word-swapped relative to mupen64plus' (the converter tool has a `--change-endianness` that swaps FlashRAM and SRAM); EEPROM and Mempack are not swapped. Parlor must either know the origin or try "as is" then "swapped", and accept the first that the game recognises: not verifiable without the game, so ask the user ("From Project64?"). Mempack ID blocks are regenerated by the core, so a blank card is "formatted" differently. |
| PSP (ppsspp) | saves are files in the save dir (`SAVEDATA/`), not SAVE_RAM | n/a | PSP save import is a folder import into the core's save dir: separate feature (PSP saves are PARAM.SFO + encrypted files tied to the game ID and, for encrypted ones, the console key; only unencrypted/same-key data works). Out of scope for v1. |

Everything above is "write the raw bytes where `setSRAM` expects them". Import writes to `Saves/<gameID>.srm` only when the game is **not running**, keeps the previous `.srm` as `<gameID>.srm.before-import` (the original on disk is left untouched; the *source file* is never modified), and reports exactly what it did ("imported 32 KB SRAM, stripped 48-byte RTC footer").

### 3.2 State import (v1b), UX and flow

Entry points (all in the **game detail page**, not the pause menu, so no running core is needed):
* Detail page > "Save data" section > **Import save state…**, **Import save file…**, **Export states…**. iOS/iPadOS/macOS use `.fileImporter` (already used in `LibraryView`/`GameEditor`); also accept a drop of a `.state`/`.srm` file onto the detail page on Mac/iPad. tvOS has no picker (same restriction as ROM import, `docs/IMPORT.md`): imports arrive through iCloud sync from the Mac/iPhone, because an imported slot is written through `SyncHooks.saved(.slot(...))` exactly like a normal slot.
* Which slot: the pause menu shows slots 1..3 (`PlayerView`), the importer asks "Put it in slot 1/2/3 (replaces what is there)". If the slot is occupied, keep the previous file as `slotN.state.bak` until the new one loads once.

Pipeline (pure functions in a new Foundation-only file, like `AutosavePolicy`, so the logic tests compile it without the app):

1. **Size gate before reading everything:** refuse files above `AutosavePolicy.maxStateBytes` (1 GB) or an rzip total above the cap; read with a bounded reader.
2. **Container detection** (by magic, never by extension): `#RZIPv` (inflate / Zstandard), then `RASTATE`+ver 1 (walk blocks, take `MEM `, ignore `ACHV`/`RPLY`/unknown), then PNG (`\x89PNG`, for mGBA), then gzip (`1F 8B`, PCSX, Mednafen), else treat as a raw core blob. Report which wrapper was found.
3. **Core-specific structural check (the "validator" table in 1.4)**: magic and exact/min size for the core of this game (`game.coreID`): `FCS` + totalsize consistency; bsnes `BST1` + `serializeSize` + "115"; Stella header string; Lynx `LSS` + ROM CRC; Gearsystem trailer magic; PCSX `STv4 PCSX` + `0x8b410006` + size == 0x440000; ProSystem size in {49221, 49285, 83968, 84032} for the current option; N64 size == 16,793,412; ClownMDEmu size == `retro_serialize_size`; DS size == `retro_serialize_size`; mGBA size >= the fixed state struct and magic in range. Unknown core id: refuse.
4. **Dry run on a scratch core (best-effort sanity):** spin up a second `CoreRunner` for the same core and ROM (the host already supports loading cores headlessly: `tools/capture/bootcheck.c`, the `parlor-host` `boot` example), call `unserialize`, run ~2 frames, then tear it down. A `false` becomes the user-facing message. Caveat: a native crash here kills the app. Mitigation on macOS: run the dry run in a helper process; on iOS/tvOS there is no helper process available, so rely on step 3 and the crash guard below.
5. **Install:** write `slotN.state` (atomic), write sidecar `slotN.state.import.json` {origin container, source name, core id claimed, imported-at, validated:true/false}. Tag with `AutosavePolicy.stateTag(core:)` only if step 3 passed. Call `SyncHooks.saved`. The original file is never modified or moved.
6. **Crash guard:** before the first `loadSlot` of an imported slot write `slotN.loading`; remove it after the first emulated frame. If the marker survives a launch, rename the slot to `slotN.state.quarantined` and show "This imported state crashed the core and was disabled." (Imported blobs are the only way a user can feed foreign bytes to the cores.)
7. **Failure messages (fixed strings):**
   * "Made by a different core version" — the core's own version check rejected it (bsnes/mGBA/PCSX/melonDS version fields, Stella header, `LSS` tag).
   * "Made by a different emulator" — magic did not match any supported container/core format.
   * "Wrong game" — Lynx CRC mismatch, Gearsystem/mGBA title/CRC fail, PPSSPP game-id mismatch (the core only warns, so Parlor compares it).
   * "Wrong size" — for exact-size cores, with the expected and actual bytes in the detail line.
   * "Not available with Hardcore achievements" — same rule as `loadSlot`.
   * No success message until the dry run (or, if skipped on a platform, the structural check) has passed.

Hardcore RetroAchievements: loading states is off in hardcore (`RAService.shared.hardcoreActive`); importing is allowed but loading is not. The RASTATE `ACHV` block holds rcheevos progress; Parlor's `raSidecar` format is its own, so drop it.

### 3.3 Export a Parlor state as a RetroArch `.state` (v1b, trivial and safe)

* RetroArch loads **any** file that lacks the `RASTATE` magic as a raw core blob (verified in the load path), so the minimum export is the unmodified `slotN.state` bytes renamed `<ROM base name>.state` (slot 0) or `.state1`..`.state9`, to be placed in RetroArch's `states/<Core Name>/` directory.
* A wrapped export is also easy and lets newer RetroArch show the core data in its own container: 8-byte `RASTATE\x01`, `MEM ` tag + u32le length + payload + zero pad to 8, `END ` + 0 length. No compression required (RetroArch reads uncompressed fine).
* Per-core transforms: ProSystem: **drop the last 64 bytes** (Parlor's extension). Stella: nothing needed (the zero audio list is acceptable to the stock loader). Everything else: unchanged.
* The user-facing note must be honest: it works only if RetroArch uses the same core family at a compatible version (same list as 1.3); give the core name and version in the share sheet ("PCSX-ReARMed, version 921faa09"). Export is the one direction where failure is harmless.

## 4. Test plan, with real fixtures made by the bundled cores

Principle (matches the repo rule "unit-green is not sim-verified"): fixtures are generated by the cores themselves; no commercial ROMs in the repo. Use Parlor's own homebrew and the hash-pinned test ROMs the QA already uses (`tools/capture/qacore.c` / `docs/CORE-QA.md`), generated on a dev machine, with generated files kept out of git or committed only if they are small and synthetic.

1. **Round-trip per core (A to A):** run core A to frame N, `retro_serialize` -> blob. Wrap as (a) raw, (b) RASTATE (uncompressed), (c) RASTATE inside rzip v1 (deflate; generate with `flate2` or a 20-line script), (d) rzip v2 (zstd; generate with the `zstd` CLI). Import each into a fresh library entry, load, run M frames, and assert the frame hash / `state.canonical` equals running A for N+M frames uninterrupted. `crates/parlor-host/src/netplay_cores.rs` already defines "canonical (game-visible) bytes" and a replay-only reload check; reuse that comparison. This proves container handling and per-core size rules, per core.
2. **Negative fixtures:** truncated by 1 byte; extra byte; wrong magic; bit flips in each core's header field; RASTATE with a block length > file; rzip with chunk size 0, chunk length > 2x chunk, total size 2^40; PNG with huge `gbAs`; ROM of a different game. Assert the right fixed message, no crash, original untouched (hash before/after), and no change to the existing slot.
3. **Version-mismatch fixtures:** build the same core at an older/newer pinned commit via `scripts/build-core.sh` (not a requirement for v1, but it is the only real check of "made by a different core version" for mGBA, bsnes, PCSX, melonDS), and one stock-RetroArch-style ProSystem state (49221 bytes: unpatched size) and one Parlor +64 export trimmed back.
4. **Real RetroArch/standalone samples:** the owner should supply one `.state` from their RetroArch and one from each standalone emulator they care about (mGBA `.ss`, Stella `.st`, Handy `.lss`, Gearsystem) for the first release. I could not produce these; no RetroArch install was available to me, so every "plausible" verdict in this document is untested against a real foreign file.
5. **Battery saves:** per system, make a real save in Parlor's core (script a game or poke SAVE_RAM through the host test hook), export with the other emulator's naming, re-import, assert byte equality of `RETRO_MEMORY_SAVE_RAM` and that the game's own save screen sees it (Soren-style suite; the memory rule says new features need Soren suites). Include GBA type-detection timing, N64 combined layout and swapped `.sra/.fla`, PS1 raw/DexDrive/VMP/PSV.
6. **Platform matrix:** Mac (`.fileImporter`, drag), iPhone/iPad (Files), tvOS (arrives via sync; verify slot appears and loads), Android Parlor (`Android/Parlor`) parity: port the same pure logic (Kotlin or shared Rust in `parlor-host` so both platforms use one implementation: recommend the Rust host owns container parsing + validators, since `flate2` is already there and the code is testable under `cargo test`).
7. **CI:** add the container parser and validators to `cargo test -p parlor-host` and keep Swift logic tests for the policy (like `AutosavePolicyTests`). Do not make CI depend on RetroArch.

### Effort estimate (one engineer, includes tests and UI)

| Piece | Effort |
|---|---|
| Shared parser: raw / RASTATE / rzip(v1) in Rust, bounds-hardened | 1.5 days |
| Zstandard decoder (rzip v2) vendored and audited | 1 day |
| Per-core validators, priority set (fceumm, bsnes, stella, handy, gearsystem, pcsx_rearmed, prosystem, mgba) | 0.5 day each core with a fixture, about 4 days total |
| Validators for melonds_ds, mupen64plus_next, clownmdemu (size-only, exact), pce_fast | 1.5 days |
| PPSSPP (experimental) | 1.5 days (mostly because crashes were already seen) |
| mGBA PNG (`.ss#`) extractor | 1 day |
| Swift UI: detail page section, picker/drop, slot picker, messages, tvOS via sync, crash guard | 3 days |
| Export (raw/RASTATE, ProSystem trim) | 0.5 day |
| Battery import: raw cores | 1.5 days |
| Battery: GBA timing, N64 combined layout/swap, PS1 containers, DS `.dsv` | 4 days |
| Fixture generation + Soren suite + Android parity | 4 days |

Roughly: battery saves v1a about 6 days; states v1b about 12 days; the whole list about 3.5 weeks.

## 5. Recommended minimal v1

1. **Battery-save import + export** for NES, SNES, GB/GBC, GBA, Master System/Game Gear, PC Engine, Mega Drive (raw, exact size), then N64 and PS1 and DS in the same release only if their fixtures pass. This is the feature that actually keeps a player's progress when they switch emulators; every platform standard (`.sav`/`.srm`/`.mcr`) is a flat file.
2. **RetroArch-state import** (raw, RASTATE, rzip deflate and zstd) for the cores that self-validate or have an unforgeable key: **bsnes, Stella, Handy, fceumm, Gearsystem, PCSX-ReARMed (exact size), ProSystem (exact size), mGBA, melonds_ds (exact size)**. Skip in v1: ClownMDEmu (no validation), mupen64plus-next, PPSSPP, pce_fast (until a real fixture passes).
3. **RetroArch export** of any Parlor slot (raw or RASTATE; ProSystem trimmed).
4. Standalone-format shortcuts only where the core already reads the format: **mGBA `.ss#`, Stella `.st#`, Handy `.lss`, Gearsystem `.state`**.
5. Everything else shows "not supported, here is why" with the suggestion to use the game's own save and the battery-save importer.
6. Copy: no site names in repo text (memory rule), no other-platform wording in ASC copy; the in-app text should say "saves and save states from RetroArch and a few other emulators", not "any emulator".

## 6. What I could not verify

* No RetroArch, standalone emulator, or real foreign state/save file was available; every cross-emulator verdict is derived from source reading, not from a loaded file.
* The default of RetroArch's `savestate_file_compression`, the exact rzip chunk size used in the wild, and the Zstandard frame form per chunk (single frame per chunk assumed).
* mGBA RTC footer size for `.sav`; whether libretro mGBA also exposes `RETRO_MEMORY_RTC` to a frontend that we do not read (Parlor's host only reads SAVE_RAM).
* mupen64plus-next: exact in-core savestate layout and the `save_memory_data` struct (offsets above come from a community converter and forum notes); Project64 byte-swap rules.
* PPSSPP in-memory (libretro) state layout vs `.ppst` payload.
* melonDS desktop `.mln` vs libretro melonDS DS serialized section sets; FCEUX vs fceumm chunk coverage; Mednafen standalone PCE vs `pce_fast`.
* Whether mGBA's raw loader reads past a truncated buffer in the version pinned here (I read upstream `serialize.c`, not `build/core-src` for mgba, which was not in the source cache).
* Lynx / 7800 / Mega Drive SAVE_RAM behaviour on real cartridges; PS1 default memory-card mode in Parlor.
* Libretro serialization-quirk flag values (could not retrieve the header text).
* Sources used: RetroArch `tasks/task_save.c`, `libretro-common/streams/rzip_stream.c`; mGBA `src/core/serialize.c`, `src/gba/serialize.c`, libretro mGBA `libretro.c`; FCEUX `src/state.cpp`; PPSSPP `Core/SaveState.cpp`, `Common/Serialize/Serializer.{h,cpp}`, `libretro/libretro.cpp`; mupen64plus-libretro-nx `libretro/libretro.c`; JesseTG/melonds-ds `core.cpp`; and the pinned core sources in this repo's `build/core-src` (fceumm, bsnes, stella, handy, prosystem, pce_fast, pcsx_rearmed, gearsystem, clownmdemu).
