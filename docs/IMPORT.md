# Importing your games

Parlor ships no games. You import backups of cartridges and discs you own. Everything stays on your device (see `ANTI_PIRACY.md`).

## How to import

| Platform | How |
|---|---|
| Mac | **Library > + (Add games)**, then choose files **or a whole folder** (the picker allows both), or drag files and folders onto the window. The Mac app is sandboxed: it can only read what you pick. |
| iPhone / iPad | **+** opens the Files picker (files or folders), or put files/folders in the app's folder from Files or Finder file sharing; they are picked up on the next launch. |
| Apple TV | tvOS has no file picker and no file sharing, so games cannot be imported on the TV itself; use the Mac or iPhone/iPad and sync (owner-controlled, see the sync docs) once it carries ROMs. |

Folders are scanned recursively. Parlor shows a progress sheet with a status per game, a **Stop** button, and a summary: added / already in your library / not imported (with the reason for each).

## What it understands

| Input | What Parlor does |
|---|---|
| Single ROM (`.gba .nes .sfc .md .nds .z64` ...) | Copied in. CRC-32 is streamed in 1 MiB chunks (never whole-file in memory); copier / iNES / Lynx / A7800 headers are also hashed so database matches work. |
| `.zip` with one or more ROMs | Extracted to the library (not kept zipped). |
| `.zip` with a disc (`.cue/.bin`, `.iso`, `.chd`, `.m3u`) | Extracted into a per-game folder, cue sheet repaired if the `.bin` names do not match. |
| `.cue` + `.bin` | One game; `FILE` lines are fixed up when the bin was renamed (case, path, or a single bin). Missing bins are reported, not guessed. |
| `.chd` (v3, v4, v5) | Copied in. The container header is read (no decompression) for its SHA-1, which identifies the disc and detects duplicates. A CHD that needs a parent CHD is refused with a clear message. |
| `.iso` / `.img` / `.pbp` | Copied in; the disc's system is sniffed from its volume header (PS1, PSP, Saturn, Sega CD) so the right system is chosen. |
| `.m3u` | Honoured: the playlist and every disc it lists become **one** game. |
| "(Disc 1)", "(Disc 2 of 3)", "[CD2]" sets | Grouped into **one** game with a generated `.m3u`. |

Why zips are always extracted: it keeps loading deterministic and fast (no inflate on every launch, no per-core differences), cores that read the file directly (`need_fullpath`: PlayStation, DS) cannot read inside a zip anyway, and save files/states stay attached to one stable file. The zip reader is dependency-free (central directory, Store and Deflate, ZIP64), streams to disk, rejects paths that escape the destination (zip-slip), password-protected archives, other compression methods, entries over 8 GiB, more than 20,000 entries, and archives that inflate more than about 1,100:1.

Not imported, with a reason shown: formats Parlor does not play (`.7z`, `.rar`), systems without a playable core yet, damaged zips, cue sheets that point to missing files, `.bin` with no `.cue`.

## Per system

| System | Formats | Core | Notes |
|---|---|---|---|
| NES, SNES, Game Boy / Color, GBA, Mega Drive, Master System, Game Gear, Atari, Lynx, PC Engine | ROM, or ROM in a zip | per `data/systems.json` | Zips are extracted. |
| Nintendo DS | `.nds` (also in zip) | melonDS | Runs on the built-in FreeBIOS; no files needed. Real BIOS/firmware dumps are optional (import your own). |
| PlayStation | `.chd`, `.cue/.bin`, `.iso`, `.pbp`, `.m3u`, zips of those | PCSX-ReARMed | CHD support is built in (libchdr). HLE BIOS works for most games; a few need your own `scph5501.bin`. |
| Nintendo 64 | `.z64 .v64 .n64` | Mupen64Plus-Next (GLideN64 through the host GL bridge) | HLE RSP, cached interpreter. |
| PSP | `.iso .cso .pbp` | PPSSPP (GL bridge) | `.iso` is told apart from a PlayStation disc by its volume header (`PSP GAME`). |

## Multi-disc games

A multi-disc game is a single library entry. Pause menu > **Change disc** swaps discs live through the libretro disk-control interface (eject, select, insert). The memory card is per game (not per disc), so saves carry across discs. Disc folders live under the app's `ROMs` folder and are excluded from sync by default.

## Boot-check harness (developers)

`tools/capture/import-qa.py` plus `tools/capture/bootcheck.c` (and, for the GL-rendered N64/PSP cores, the `parlor-host` `boot` example: `cargo build --release -p parlor-host --example boot`) run every game in a folder headlessly (load, run N frames, record picture/audio/CPU time) and write a per-file report. Point `--report` outside the repository: the report names your games.

```
make -C tools/capture ../../build/bootcheck
python3 -I tools/capture/import-qa.py --content <folder> --cores build/cores/macosx --report <file outside the repo>
```

Debug builds of the Mac app are not sandboxed and accept `--import-folder <path> [--import-report <file>] [--exit-after-import]` so a folder can be imported without the picker. Release builds stay sandboxed and ignore these.

## Real-library check (one personal library, counts only)

| Format | Files | Result |
|---|---|---|
| GBA `.gba` | 5 | boot OK |
| NES `.nes` | 3 | boot OK |
| Mega Drive `.md` | 3 | boot OK |
| SNES `.sfc` | 2 | boot OK |
| DS `.nds` | 6 | boot OK, about 3 ms of CPU per 16.7 ms frame on an M4 Pro (FreeBIOS) |
| PS1 `.chd` | 2 | boot OK (CHD v5) |
| PS1 `.zip` containing `.cue/.bin` | 4 | extracted, boot OK |
| N64 `.z64` | 18 | picture on screen in all 18 (14 by frame 900, the other 4 after a longer boot, by frame 3000); 3x to 13x realtime on an M4 Pro |
| PSP `.iso` | 1 | recognised as PSP, boots with picture and audio |
| Disc swap (synthetic two-disc `.m3u`) | 1 | swap OK |
