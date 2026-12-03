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

## How a game is identified (and artwork found)

Identification never needs an account and never sends a game file anywhere. After a file is imported Parlor looks it up in the community libretro-database DATs (CC BY-SA 4.0): **No-Intro** lists for cartridge systems, **Redump** lists for disc systems (PlayStation, PSP, Saturn, ...). A list is downloaded once per system the first time it is needed, kept in `Application Support/Parlor/Databases`, and used offline from then on. Importing never blocks on the network: if the list cannot be fetched the game is imported unidentified and Settings > Library can try again.

Matching order, best first:

1. **SHA-1 / CRC-32 of the clean dump.** The databases list the dump without copier tricks, so Parlor hashes the normalised bytes as well as the raw file: iNES and FDS 16-byte headers, SNES 512-byte copier headers, PC Engine 512-byte headers, Lynx and A7800 headers, Super Magic Drive `.smd` (512-byte header, interleaved 16 KiB blocks), and N64 `.v64` / `.n64` byte orders (converted to `.z64`).
2. **Disc serial number.** A PlayStation `.iso` / `.bin` is read for its `SYSTEM.CNF` (`BOOT = cdrom:\SLUS_006.64;1`) and matched to the Redump serial.
3. **File name.** Discs in a CHD cannot be hashed without decompressing (and a CHD's SHA-1 is not a Redump hash), so they match by name; "Sonic_The_Hedgehog_(USA,_Europe).md" and "Sonic The Hedgehog (USA, Europe)" compare equal (underscores, `&`, `~`, brackets like `[!]` and case are ignored). If only another region or revision of the same title exists it is used, preferring the region tags the file has, then USA, World, Europe, Japan.

Homebrew, hacks and bad dumps are not in the databases: they stay unidentified and keep their file name as the title. That is expected, not an error; the bundled homebrew carries its own details.

**Artwork** comes from the libretro-thumbnails project only when you ask (Settings > Library > Fetch missing artwork, or a game's Edit info). Names follow the project's rules (`& * / : ` < > ? \ |` and `"` become `_`). For each title Parlor tries box art, then title screen, then in-game snap, on the thumbnail server and then on the project's per-system repository mirror, for the identified name and then its other regions. Pictures are checked to be real PNGs, cached next to the library, and never re-hosted. You can always set your own cover.

**Settings > Library** shows progress ("Identifying games: 7 of 12"), a Stop button, a one-line summary, and a **Why some games were skipped** list with the reason for each game (not in the database; offline; the list for this system is not published; file missing; no artwork for this title). Bundled homebrew is never counted as a failure.

### Identify a game yourself

When automatic matching fails (a renamed file, a hack that is really a known game, a region the file name does not say), open the game's menu (or **Edit info**) and choose **Identify…**.

* The search box starts with the title from the file name and searches as you type. **This system** looks in that system's list; **All systems** looks through every list already on the device (it never downloads dozens of lists at once).
* Results show title, region, year when the database name carries one, and the system. Ranking is by whole words (articles and punctuation ignored), an exact title first, then titles that start with your words, then the rest; a region you type ("sonic europe") or the game's current region is preferred. **Search again** re-runs it.
* If the system's list is not on the device, the sheet says so and offers **Download the list** once (the lists come from libretro-database, are cached under Application Support/Parlor/Databases, and work offline afterwards). The game file is never uploaded; only the cached list is searched, on the device.
* Picking a result sets title, region, year, publisher and genre (only what the list knows; a list that has no publisher never blanks yours), keeps the file name, marks the game identified and **pins** the choice: Settings > Library > Identify and imports leave pinned games alone. Artwork is then refreshed for the new identity (box art, then title screen, then snap), and the library tile updates at once. If the new title has no artwork, the old automatic one (it belonged to another title) is removed.
* **Not in the list** keeps your title, leaves the game unidentified and stops automatic guessing; **Let Parlor decide again** undoes the pin.
* A result from another system's list sets the details and fetches that system's artwork; the game keeps its own system and core.

### Your own cover

In **Edit info > Cover**: **Choose from Photos**, **Choose from Files…**, **Paste image**, **Use a screenshot** (the last frame saved when you left the game; needs Resume where I left off), or on Mac drop a picture file on the editor. A framing step lets you keep the whole picture or crop square or portrait with focus sliders. The result is stored at 720 px on the long edge (JPEG, PNG if it has transparency) in the covers folder, flagged as chosen so automatic artwork (Fetch artwork, Settings > Library, Identify) never replaces it, and its bytes sync with the game's library row; other devices write the file again when the row arrives. **Reset to the automatic artwork** removes it and fetches the automatic cover. Apple TV has no picker but shows synced covers.

### Mega Drive / Genesis files

`.md`, `.gen` and `.smd` are recognised by extension (`.md` is also Markdown, so it is sniffed first: "SEGA" at 0x100 or an `.smd` header means a game). A plain `.bin` is a Mega Drive game when it has "SEGA" at 0x100 and is not named by a cue sheet (a CD track never has that); 32X images are refused. Interleaved `.smd` dumps are de-interleaved in memory when played, so every core sees the plain image.
