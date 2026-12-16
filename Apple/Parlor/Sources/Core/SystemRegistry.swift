// SPDX-License-Identifier: AGPL-3.0-or-later
//
// SystemRegistry: the single source of truth for which game systems Parlor knows, which libretro core
// plays each one, and how honest we are about it. Foundation-only on purpose so a plain `swiftc` run can
// emit data/systems.json (Android and the web read that file; a test fails if it drifts from this file).
//
// Regenerate the mirror:  scripts/gen-systems-json.sh
//
import Foundation

// MARK: - Vocabulary

/// How well a system runs on a device class. Labels are the user-facing words.
enum PerfRating: String, Codable, Sendable, CaseIterable {
    case great, good, experimental, needsNewerDevice
    var label: String {
        switch self {
        case .great: "Great"
        case .good: "Good"
        case .experimental: "Experimental"
        case .needsNewerDevice: "Needs a newer device"
        }
    }
}

/// Where a system stands for the launch build.
enum SystemStatus: String, Codable, Sendable, CaseIterable {
    case shipping       // core is in the bundle and passed QA
    case experimental   // core is in the bundle, known to be slow or incomplete; labelled in the UI
    case planned        // listed honestly, nothing ships yet (see `statusNote`)
}

enum BIOSKind: String, Codable, Sendable { case none, optional, required }

/// What the player must supply. We never bundle or download a BIOS: the user imports their own dump.
struct BIOSPolicy: Codable, Hashable, Sendable {
    var kind: BIOSKind
    /// Exact file names the core looks for (empty when `kind == .none`).
    var files: [String]
    var note: String
}

enum JITNeed: String, Codable, Sendable {
    /// Plain interpreter or software renderer; JIT is irrelevant.
    case none
    /// Faster with a recompiler; App Store builds have none, so the interpreter is what runs.
    case optional
    /// Does not reach playable speed without a recompiler.
    case required
}

/// Per device generation. Baseline = iPhone 15 Pro Max (A17 Pro), the oldest device we promise to be good on.
struct Performance: Codable, Hashable, Sendable {
    var baseline: PerfRating   // iPhone 15 Pro Max / A17 Pro
    var newer: PerfRating      // A18 Pro and newer, M-series iPad
    var mac: PerfRating        // Apple silicon Mac (JIT-capable build possible)
    var appleTV: PerfRating    // Apple TV 4K (A15 / A17 Pro)
}

struct SystemInfo: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var shortName: String
    /// `#RRGGBB`. Never yellow or gold (a test enforces the hue range).
    var accent: String
    var extensions: [String]
    /// libretro-database file name (no-intro/redump `.dat`) and libretro-thumbnails folder.
    var hashDatabase: String
    var defaultCore: String
    var alternates: [String]
    var aspect: Float
    var bios: BIOSPolicy
    var performance: Performance
    var jit: JITNeed
    /// One sentence on what JIT (or its absence) means for this system on the App Store build.
    var jitNote: String
    var status: SystemStatus
    /// Why a system is Experimental or Planned (empty when Shipping).
    var statusNote: String
    var summary: String
}

struct CoreEntry: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    /// SPDX expression, read from source headers (see docs/CORES-LICENSING.md).
    var license: String
    /// Every system this core can run, whether or not it is that system's default.
    var systems: [String]
    var jit: JITNeed
    var jitNote: String
    /// In `scripts/shippable-cores.txt` and embedded in the app. False = buildable/planned, not in the bundle.
    var bundled: Bool
    var autoResume: Bool
    /// Upstream version or pinned commit when known; empty = unpinned (tracks upstream at build time).
    var version: String
    var note: String
    /// "web" = not a libretro core but a web runtime (Ruffle). Only the Apple app can run it: Android and the desktop
    /// app leave out every system whose default core has a runtime, until they have their own player for it.
    var runtime: String? = nil
}

// MARK: - The data

enum SystemRegistry {
    private static func perf(_ b: PerfRating, _ n: PerfRating, _ m: PerfRating, _ t: PerfRating) -> Performance {
        Performance(baseline: b, newer: n, mac: m, appleTV: t)
    }
    private static let noBIOS = BIOSPolicy(kind: .none, files: [], note: "No BIOS needed.")

    static let systems: [SystemInfo] = [
        SystemInfo(id: "nes", name: "Nintendo Entertainment System", shortName: "NES", accent: "#E5484D",
                   extensions: ["nes", "fds", "unf", "unif"], hashDatabase: "Nintendo - Nintendo Entertainment System",
                   defaultCore: "fceumm", alternates: [], aspect: 4.0 / 3.0,
                   bios: BIOSPolicy(kind: .optional, files: ["disksys.rom"], note: "Only Famicom Disk System games need disksys.rom; import your own dump. Cartridges need nothing."),
                   performance: perf(.great, .great, .great, .great), jit: .none,
                   jitNote: "Plain interpreter core; JIT is irrelevant.", status: .shipping, statusNote: "",
                   summary: "The 8-bit classic, plus Famicom and Famicom Disk System images."),
        SystemInfo(id: "snes", name: "Super Nintendo", shortName: "SNES", accent: "#8E7CF0",
                   extensions: ["sfc", "smc", "swc", "fig"], hashDatabase: "Nintendo - Super Nintendo Entertainment System",
                   defaultCore: "bsnes", alternates: [], aspect: 4.0 / 3.0,
                   bios: noBIOS,
                   performance: perf(.great, .great, .great, .great), jit: .none,
                   jitNote: "Cycle-accurate interpreter; no JIT is involved or needed.", status: .shipping, statusNote: "",
                   summary: "16-bit classics with accuracy first; coprocessor games (Super FX, SA-1) included."),
        SystemInfo(id: "n64", name: "Nintendo 64", shortName: "N64", accent: "#2FB67C",
                   extensions: ["n64", "z64", "v64"], hashDatabase: "Nintendo - Nintendo 64",
                   defaultCore: "mupen64plus_next", alternates: [], aspect: 4.0 / 3.0,
                   bios: noBIOS,
                   performance: perf(.experimental, .good, .great, .experimental), jit: .optional,
                   jitNote: "Mupen64Plus-Next is fastest with its ARM64 recompiler, which the App Store build cannot use. It runs the cached interpreter with GLideN64 on the GPU (OpenGL ES 3 on iPhone, iPad and Apple TV, OpenGL 4.1 on Mac) and the high-level RSP.",
                   status: .shipping,
                   statusNote: "Boots and renders real homebrew on macOS (OpenGL 4.1) and in the iOS Simulator (OpenGL ES 3). Heavy 3D games on a phone are limited by the interpreter; the Performance row says what to expect per device. Games with custom RSP microcode (some homebrew) need a low-level RSP that this build does not include.",
                   summary: "3D classics. Plays through GLideN64 on the GPU; no BIOS needed."),
        SystemInfo(id: "psx", name: "PlayStation", shortName: "PS1", accent: "#4C8DF6",
                   extensions: ["chd", "pbp", "iso", "img", "cue", "m3u"], hashDatabase: "Sony - PlayStation",
                   defaultCore: "pcsx_rearmed", alternates: [], aspect: 4.0 / 3.0,
                   bios: BIOSPolicy(kind: .optional, files: ["scph5501.bin", "scph1001.bin", "scph5500.bin", "scph5502.bin"], note: "Runs on the built-in HLE BIOS with no files. A few games only boot with a real BIOS; import your own dump (scph5501.bin recommended). Parlor never bundles or downloads one."),
                   performance: perf(.good, .great, .great, .good), jit: .optional,
                   jitNote: "PCSX-ReARMed has an ARM dynarec we cannot use on the App Store; the interpreter build runs at native resolution with the software renderer.",
                   status: .shipping, statusNote: "",
                   summary: "Discs in .chd, .cue/.bin, .pbp or .iso. Native-resolution software rendering."),
        SystemInfo(id: "psp", name: "PlayStation Portable", shortName: "PSP", accent: "#1FB5C9",
                   extensions: ["cso"], hashDatabase: "Sony - PlayStation Portable",
                   defaultCore: "ppsspp", alternates: [], aspect: 16.0 / 9.0,
                   bios: noBIOS,
                   performance: perf(.experimental, .good, .great, .experimental), jit: .optional,
                   jitNote: "PPSSPP runs its IR interpreter (the host reports no JIT) with its OpenGL backend on the GPU. Heavy 3D games may not hold full speed on older devices.",
                   status: .shipping,
                   statusNote: "Boots and renders homebrew on macOS and in the iOS Simulator through the host's OpenGL bridge. No BIOS needed. Game speed on a phone depends on the title; the Performance row says what to expect.",
                   summary: "Handheld 3D. ISO, CSO and PBP images; no BIOS needed."),
        SystemInfo(id: "genesis", name: "Mega Drive / Genesis", shortName: "MD", accent: "#2D9CDB",
                   extensions: ["md", "gen", "smd"], hashDatabase: "Sega - Mega Drive - Genesis",
                   defaultCore: "clownmdemu", alternates: [], aspect: 4.0 / 3.0,
                   bios: noBIOS,
                   performance: perf(.great, .great, .great, .great), jit: .none,
                   jitNote: "ClownMDEmu is a plain interpreter; no JIT is involved.", status: .shipping, statusNote: "",
                   summary: "Cartridge games. Sega CD and 32X are not supported. Save states are manual slots only."),
        SystemInfo(id: "sms", name: "Master System", shortName: "SMS", accent: "#E5532D",
                   extensions: ["sms"], hashDatabase: "Sega - Master System - Mark III",
                   defaultCore: "gearsystem", alternates: [], aspect: 4.0 / 3.0,
                   bios: noBIOS,
                   performance: perf(.great, .great, .great, .great), jit: .none,
                   jitNote: "Plain interpreter core; JIT is irrelevant.", status: .shipping, statusNote: "",
                   summary: "Sega's 8-bit console, served by the same core as Game Gear."),
        SystemInfo(id: "sg1000", name: "SG-1000", shortName: "SG-1000", accent: "#D4527E",
                   extensions: ["sg"], hashDatabase: "Sega - SG-1000",
                   defaultCore: "gearsystem", alternates: [], aspect: 4.0 / 3.0,
                   bios: noBIOS,
                   performance: perf(.great, .great, .great, .great), jit: .none,
                   jitNote: "Plain interpreter core; JIT is irrelevant.", status: .shipping, statusNote: "",
                   summary: "Sega's first console, served by the same core as the Master System."),
        SystemInfo(id: "chip8", name: "CHIP-8", shortName: "CHIP-8", accent: "#2FA595",
                   extensions: ["ch8", "sc8", "xo8", "hc8"], hashDatabase: "CHIP-8",
                   defaultCore: "jaxe", alternates: [], aspect: 2.0,
                   bios: noBIOS,
                   performance: perf(.great, .great, .great, .great), jit: .none,
                   jitNote: "Plain interpreter core; JIT is irrelevant.", status: .shipping,
                   statusNote: "Programs for the 16-key hex pad use the on-screen keys labelled with their hex digit; the D-pad sends 5, 7, 8 and 9.",
                   summary: "The tiny 1970s virtual machine behind hundreds of hobby games: CHIP-8, SUPER-CHIP, XO-CHIP and HP48 programs."),
        SystemInfo(id: "uzebox", name: "Uzebox", shortName: "Uzebox", accent: "#4FA66B",
                   extensions: ["uze"], hashDatabase: "Uzebox",
                   defaultCore: "uzem", alternates: [], aspect: 630.0 / 448.0,
                   bios: noBIOS,
                   performance: perf(.good, .good, .good, .good), jit: .none,
                   jitNote: "Plain AVR interpreter; JIT is irrelevant.", status: .shipping,
                   statusNote: "An AVR microcontroller emulated cycle by cycle: it runs several times faster than real time on a phone, a little less comfortably than the other 8-bit systems.",
                   summary: "The open-source homebrew console built around an 8-bit AVR chip, with games packed as .uze files."),
        SystemInfo(id: "gg", name: "Game Gear", shortName: "GG", accent: "#7BC043",
                   extensions: ["gg"], hashDatabase: "Sega - Game Gear",
                   defaultCore: "gearsystem", alternates: [], aspect: 10.0 / 9.0,
                   bios: noBIOS,
                   performance: perf(.great, .great, .great, .great), jit: .none,
                   jitNote: "Plain interpreter core; JIT is irrelevant.", status: .shipping, statusNote: "",
                   summary: "The colour handheld, no extra download: it shares the Master System core."),
        SystemInfo(id: "atari2600", name: "Atari 2600", shortName: "2600", accent: "#E8803A",
                   extensions: ["a26"], hashDatabase: "Atari - 2600",
                   defaultCore: "stella", alternates: [], aspect: 4.0 / 3.0,
                   bios: noBIOS,
                   performance: perf(.great, .great, .great, .great), jit: .none,
                   jitNote: "Plain interpreter core; JIT is irrelevant.", status: .shipping, statusNote: "",
                   summary: "The original cartridge console."),
        SystemInfo(id: "atari5200", name: "Atari 5200", shortName: "5200", accent: "#C9617F",
                   extensions: ["a52"], hashDatabase: "Atari - 5200",
                   defaultCore: "atari800", alternates: [], aspect: 4.0 / 3.0,
                   bios: BIOSPolicy(kind: .optional, files: ["5200.rom"], note: "Runs on the built-in AltirraOS replacement firmware with no files. A real 5200.rom is optional; import your own dump."),
                   performance: perf(.great, .great, .great, .great), jit: .none,
                   jitNote: "Plain interpreter core; JIT is irrelevant.", status: .shipping,
                   statusNote: "",
                   summary: "The 1982 console with the analog stick. Cartridges in .a52."),
        SystemInfo(id: "atari800", name: "Atari 8-bit Computers", shortName: "A800", accent: "#6B8FB5",
                   extensions: ["xex", "atr", "xfd", "atx", "cas", "car", "com"], hashDatabase: "Atari - 8-bit Family",
                   defaultCore: "atari800", alternates: [], aspect: 4.0 / 3.0,
                   bios: BIOSPolicy(kind: .optional, files: ["ATARIXL.ROM", "ATARIOSB.ROM", "ATARIBAS.ROM"], note: "Runs on the built-in AltirraOS and BASIC replacement ROMs with no files. Real OS ROM dumps are optional; import your own."),
                   performance: perf(.great, .great, .great, .great), jit: .none,
                   jitNote: "Plain interpreter core; JIT is irrelevant.", status: .shipping,
                   statusNote: "Disk, cartridge and executable games that need only a joystick and the console keys. The keyboard is not on the touch controller yet, so programs that type (BASIC, text games) need a hardware keyboard.",
                   summary: "The 400, 800, XL and XE computers: disk images, cartridges and executables with joystick play."),
        SystemInfo(id: "atari7800", name: "Atari 7800", shortName: "7800", accent: "#34A7A0",
                   extensions: ["a78"], hashDatabase: "Atari - 7800",
                   defaultCore: "prosystem", alternates: [], aspect: 4.0 / 3.0,
                   bios: BIOSPolicy(kind: .optional, files: ["7800 BIOS (U).rom", "7800 BIOS (E).rom"], note: "Runs without a BIOS. Real BIOS files only matter for strict cartridge checks; import your own dump if you want them."),
                   performance: perf(.great, .great, .great, .great), jit: .none,
                   jitNote: "Plain interpreter core; JIT is irrelevant.", status: .shipping,
                   statusNote: "",
                   summary: "Atari's 1986 console, backward compatible with 2600 games in hardware (not in this core)."),
        SystemInfo(id: "lynx", name: "Atari Lynx", shortName: "Lynx", accent: "#3FB37F",
                   extensions: ["lnx", "lyx"], hashDatabase: "Atari - Lynx",
                   defaultCore: "handy", alternates: [], aspect: 160.0 / 102.0,
                   bios: BIOSPolicy(kind: .none, files: [], note: "No BIOS needed: Handy has a built-in boot."),
                   performance: perf(.great, .great, .great, .great), jit: .none,
                   jitNote: "Plain interpreter core; JIT is irrelevant.", status: .shipping, statusNote: "",
                   summary: "The first colour handheld."),
        SystemInfo(id: "gb", name: "Game Boy", shortName: "GB", accent: "#6AAE5A",
                   extensions: ["gb"], hashDatabase: "Nintendo - Game Boy",
                   defaultCore: "mgba", alternates: [], aspect: 10.0 / 9.0,
                   bios: noBIOS,
                   performance: perf(.great, .great, .great, .great), jit: .none,
                   jitNote: "Plain interpreter core; JIT is irrelevant.", status: .shipping, statusNote: "",
                   summary: "The original handheld, shares one core with Game Boy Color and Game Boy Advance."),
        SystemInfo(id: "gbc", name: "Game Boy Color", shortName: "GBC", accent: "#B65FD6",
                   extensions: ["gbc", "cgb"], hashDatabase: "Nintendo - Game Boy Color",
                   defaultCore: "mgba", alternates: [], aspect: 10.0 / 9.0,
                   bios: noBIOS,
                   performance: perf(.great, .great, .great, .great), jit: .none,
                   jitNote: "Plain interpreter core; JIT is irrelevant.", status: .shipping, statusNote: "",
                   summary: "Colour Game Boy games."),
        SystemInfo(id: "gba", name: "Game Boy Advance", shortName: "GBA", accent: "#5B6CF0",
                   extensions: ["gba"], hashDatabase: "Nintendo - Game Boy Advance",
                   defaultCore: "mgba", alternates: [], aspect: 3.0 / 2.0,
                   bios: BIOSPolicy(kind: .optional, files: ["gba_bios.bin"], note: "Uses mGBA's built-in HLE BIOS. A real gba_bios.bin is optional; import your own dump."),
                   performance: perf(.great, .great, .great, .great), jit: .none,
                   jitNote: "Plain interpreter core; JIT is irrelevant.", status: .shipping, statusNote: "",
                   summary: "The 32-bit handheld."),
        SystemInfo(id: "nds", name: "Nintendo DS", shortName: "DS", accent: "#9AA5B8",
                   extensions: ["nds", "dsi"], hashDatabase: "Nintendo - Nintendo DS",
                   defaultCore: "melonds_ds", alternates: ["melonds", "desmume"], aspect: 2.0 / 3.0,
                   bios: BIOSPolicy(kind: .optional, files: ["bios7.bin", "bios9.bin", "firmware.bin"], note: "Boots with melonDS's built-in FreeBIOS and generated firmware, no files needed. Real bios7.bin, bios9.bin and firmware.bin are optional (better compatibility); import your own dumps. DSi mode needs real DSi files."),
                   performance: perf(.good, .great, .great, .good), jit: .optional,
                   jitNote: "melonDS has an ARM64 JIT we cannot use on the App Store; this build is interpreter plus software renderer. Wi-Fi is emulated in userspace (Indirect mode).",
                   status: .shipping,
                   statusNote: "Runs real homebrew (Quina) on macOS and in the iOS Simulator with the built-in FreeBIOS, no files needed. Speed was measured on homebrew only; 3D-heavy commercial games are the demanding case.",
                   summary: "Two screens, stacked. Touch input is the bottom screen."),
        SystemInfo(id: "pce", name: "PC Engine", shortName: "PCE", accent: "#E04F9B",
                   extensions: ["pce"], hashDatabase: "NEC - PC Engine - TurboGrafx 16",
                   defaultCore: "pce_fast", alternates: [], aspect: 4.0 / 3.0,
                   bios: BIOSPolicy(kind: .none, files: [], note: "HuCards need no BIOS. CD games (not supported yet) would need syscard3.pce."),
                   performance: perf(.great, .great, .great, .great), jit: .none,
                   jitNote: "Plain interpreter core; JIT is irrelevant.", status: .shipping, statusNote: "",
                   summary: "TurboGrafx-16 HuCards."),
        SystemInfo(id: "supergrafx", name: "PC Engine SuperGrafx", shortName: "SGX", accent: "#E8627A",
                   extensions: ["sgx"], hashDatabase: "NEC - PC Engine SuperGrafx",
                   defaultCore: "mednafen_supergrafx", alternates: [], aspect: 4.0 / 3.0,
                   bios: BIOSPolicy(kind: .none, files: [], note: "HuCards need no BIOS."),
                   performance: perf(.great, .great, .great, .great), jit: .none,
                   jitNote: "Plain interpreter core; JIT is irrelevant.", status: .shipping,
                   statusNote: "Cards marked .sgx run with both video chips; ordinary .pce HuCards belong to the PC Engine system.",
                   summary: "NEC's 1989 upgrade of the PC Engine: two video chips, four layers of scrolling and a bigger work RAM."),
        SystemInfo(id: "ngpc", name: "Neo Geo Pocket", shortName: "NGP", accent: "#4C8FD6",
                   extensions: ["ngp", "ngc", "ngpc", "npc"], hashDatabase: "SNK - Neo Geo Pocket Color",
                   defaultCore: "mednafen_ngp", alternates: [], aspect: 160.0 / 152.0,
                   bios: noBIOS,
                   performance: perf(.great, .great, .great, .great), jit: .none,
                   jitNote: "Plain interpreter core; JIT is irrelevant.", status: .shipping,
                   statusNote: "Plays Neo Geo Pocket and Neo Geo Pocket Color cartridges. The Option button is Start.",
                   summary: "SNK's 1998 handheld with a clicky stick and a small colour screen."),
        SystemInfo(id: "wswan", name: "WonderSwan", shortName: "WS", accent: "#D9694A",
                   extensions: ["ws", "wsc", "pc2"], hashDatabase: "Bandai - WonderSwan Color",
                   defaultCore: "mednafen_wswan", alternates: [], aspect: 224.0 / 144.0,
                   bios: noBIOS,
                   performance: perf(.great, .great, .great, .great), jit: .none,
                   jitNote: "Plain interpreter core; JIT is irrelevant.", status: .shipping,
                   statusNote: "Plays WonderSwan and WonderSwan Color cartridges. Select turns the screen for games built for the upright grip.",
                   summary: "Bandai's 1999 handheld that can be held sideways or upright."),
        SystemInfo(id: "vb", name: "Virtual Boy", shortName: "VB", accent: "#D8344A",
                   extensions: ["vb", "vboy"], hashDatabase: "Nintendo - Virtual Boy",
                   defaultCore: "mednafen_vb", alternates: [], aspect: 384.0 / 224.0,
                   bios: noBIOS,
                   performance: perf(.great, .great, .great, .great), jit: .none,
                   jitNote: "Plain interpreter core; JIT is irrelevant.", status: .shipping,
                   statusNote: "Shown red on black like the real display. Games that use the second D-pad read it from the four small buttons.",
                   summary: "The 1995 red-on-black headset console with two D-pads."),
        SystemInfo(id: "pokemini", name: "Pokémon Mini", shortName: "Mini", accent: "#5BA8D9",
                   extensions: ["min"], hashDatabase: "Nintendo - Pokemon Mini",
                   defaultCore: "pokemini", alternates: [], aspect: 96.0 / 64.0,
                   bios: BIOSPolicy(kind: .none, files: [], note: "No BIOS needed: PokeMini has a free replacement BIOS built in."),
                   performance: perf(.great, .great, .great, .great), jit: .none,
                   jitNote: "Plain interpreter core; JIT is irrelevant.", status: .shipping,
                   statusNote: "Shake is a button on screen. Select is the Power button.",
                   summary: "Nintendo's 2001 matchbox-sized handheld with a 96 by 64 screen."),
        SystemInfo(id: "jaguar", name: "Atari Jaguar", shortName: "Jaguar", accent: "#D04A3A",
                   extensions: ["j64", "jag", "abs", "cof", "prg"], hashDatabase: "Atari - Jaguar",
                   defaultCore: "virtualjaguar", alternates: [], aspect: 4.0 / 3.0,
                   bios: BIOSPolicy(kind: .none, files: [], note: "No BIOS needed: Virtual Jaguar has a built-in boot."),
                   performance: perf(.experimental, .experimental, .good, .experimental), jit: .none,
                   jitNote: "Plain interpreter core; JIT is irrelevant.", status: .experimental,
                   statusNote: "Heavy for a software emulator: about 3 times real time on an Apple silicon Mac, so phones and Apple TV may run below full speed. Rewind keeps few frames because each saved state is 2.6 MB. The keypad shows 1 to 4 only.",
                   summary: "Atari's 1993 64-bit console, played with a software renderer."),
        SystemInfo(id: "flash", name: "Flash Games", shortName: "SWF", accent: "#C44DA8",
                   extensions: ["swf"], hashDatabase: "Flash movies (no database)",
                   defaultCore: "ruffle", alternates: [], aspect: 550.0 / 400.0,
                   bios: BIOSPolicy(kind: .none, files: [], note: "Nothing to add: the player is built in."),
                   performance: perf(.great, .great, .great, .experimental), jit: .none,
                   jitNote: "Runs as WebAssembly inside the system web view; there is no emulator JIT to ask for.", status: .shipping,
                   statusNote: "Plays .swf files on iPhone, iPad, Mac, Android, Windows and Linux with the Ruffle player. Games cannot reach the internet (on Apple devices you can allow it for one game). Not on Apple TV yet: it has no web view. Rewind and save states do not apply; the game's own saves are kept for you.",
                   summary: "Browser games from the 2000s, played offline from .swf files with the open source Ruffle player."),
    ]

    /// Cores. `bundled` mirrors scripts/shippable-cores.txt (a test checks that).
    static let cores: [CoreEntry] = [
        CoreEntry(id: "mgba", name: "mGBA", license: "MPL-2.0", systems: ["gb", "gbc", "gba"], jit: .none, jitNote: "Interpreter only.", bundled: true, autoResume: true, version: "0.11 (1cf9aba)", note: "One core serves three systems."),
        CoreEntry(id: "fceumm", name: "FCEUmm", license: "GPL-2.0-or-later", systems: ["nes"], jit: .none, jitNote: "Interpreter only.", bundled: true, autoResume: true, version: "fb919fb", note: "Fast and tiny."),
        CoreEntry(id: "bsnes", name: "bsnes", license: "GPL-3.0-only", systems: ["snes"], jit: .none, jitNote: "Accuracy profile, interpreter only.", bundled: true, autoResume: true, version: "63ee22f7af", note: "Accuracy first."),
        CoreEntry(id: "stella", name: "Stella", license: "GPL-2.0-or-later AND BSD-3-Clause", systems: ["atari2600"], jit: .none, jitNote: "Interpreter only.", bundled: true, autoResume: true, version: "stella2023 ba52c43", note: ""),
        CoreEntry(id: "prosystem", name: "ProSystem", license: "GPL-2.0-or-later AND LGPL-2.0-only AND Zlib", systems: ["atari7800"], jit: .none, jitNote: "Interpreter only.", bundled: true, autoResume: true, version: "8a88014", note: "Core/Pokey.c is LGPL-2.0-only: owner decision recorded in docs/CORES-LICENSING.md."),
        CoreEntry(id: "handy", name: "Handy", license: "Zlib AND LGPL-2.1-or-later", systems: ["lynx"], jit: .none, jitNote: "Interpreter only.", bundled: true, autoResume: true, version: "bc55d46", note: "HLE boot, no BIOS."),
        CoreEntry(id: "pce_fast", name: "Beetle PCE Fast", license: "GPL-2.0-or-later", systems: ["pce"], jit: .none, jitNote: "Interpreter only.", bundled: true, autoResume: true, version: "1.31 (2e08e70fdb)", note: ""),
        CoreEntry(id: "gearsystem", name: "Gearsystem", license: "GPL-3.0-or-later", systems: ["sms", "gg", "sg1000"], jit: .none, jitNote: "Interpreter only.", bundled: true, autoResume: true, version: "ffe0b1c1", note: "One core serves Master System, Game Gear and SG-1000."),
        CoreEntry(id: "jaxe", name: "jaxe", license: "MIT", systems: ["chip8"], jit: .none, jitNote: "Interpreter only.", bundled: true, autoResume: true, version: "c767afd", note: "CHIP-8, SUPER-CHIP and XO-CHIP. Parlor's build patches the RND instruction to a seeded generator that lives in the save state, so restored states replay exactly (scripts/patches/jaxe.sh)."),
        CoreEntry(id: "uzem", name: "Uzem", license: "MIT", systems: ["uzebox"], jit: .none, jitNote: "Interpreter only.", bundled: true, autoResume: true, version: "d991ee9", note: "Parlor's build completes the save state (timer, SPI and pad latches, EEPROM) so restored states replay exactly (scripts/patches/uzem.sh). gdbserver.cpp (GPL) is not compiled."),
        CoreEntry(id: "mednafen_supergrafx", name: "Beetle SuperGrafx", license: "GPL-2.0-or-later", systems: ["supergrafx"], jit: .none, jitNote: "Interpreter only.", bundled: true, autoResume: true, version: "9c11dcd", note: "Switches to two video chips by the .sgx file extension."),
        CoreEntry(id: "mednafen_ngp", name: "Beetle NeoPop", license: "GPL-2.0-or-later", systems: ["ngpc"], jit: .none, jitNote: "Interpreter only.", bundled: true, autoResume: true, version: "a50d5ac", note: "Neo Geo Pocket and Color, no BIOS needed."),
        CoreEntry(id: "mednafen_wswan", name: "Beetle WonderSwan", license: "GPL-2.0-or-later", systems: ["wswan"], jit: .none, jitNote: "Interpreter only.", bundled: true, autoResume: true, version: "4b01295", note: "WonderSwan and Color, no boot ROM needed."),
        CoreEntry(id: "mednafen_vb", name: "Beetle VB", license: "GPL-2.0-or-later", systems: ["vb"], jit: .none, jitNote: "Interpreter only.", bundled: true, autoResume: true, version: "3d8052c", note: "Red and black by default, like the real display."),
        CoreEntry(id: "pokemini", name: "PokeMini", license: "GPL-3.0-or-later", systems: ["pokemini"], jit: .none, jitNote: "Interpreter only.", bundled: true, autoResume: true, version: "132111b", note: "Built-in free BIOS. Parlor uses the 3-shade LCD mode because the analogue ghosting buffer is not in the save state."),
        CoreEntry(id: "virtualjaguar", name: "Virtual Jaguar", license: "GPL-3.0-or-later", systems: ["jaguar"], jit: .none, jitNote: "Interpreter only.", bundled: true, autoResume: true, version: "941e0e3", note: "Software renderer; about 3x real time on an Apple silicon Mac, so experimental on phones. 2.6 MB per saved state."),
        CoreEntry(id: "ruffle", name: "Ruffle", license: "MIT", systems: ["flash"], jit: .none, jitNote: "WebAssembly in the system web view.", bundled: true, autoResume: false, version: "0.6.0", note: "Not a libretro core: Ruffle (dual-licensed MIT OR Apache-2.0, taken under MIT) is bundled. Its web build runs in a web view with no network on iPhone, iPad, Mac and Android; its desktop player runs offline in its own window on Windows and Linux. See docs/FLASH.md.", runtime: "web"),
        CoreEntry(id: "blastem", name: "BlastEm", license: "GPL-3.0-or-later", systems: ["genesis", "sms"], jit: .none, jitNote: "Runs as an interpreter on ARM64.", bundled: false, autoResume: true, version: "1935a96", note: "Buildable alternate, not bundled: 22 MB of code (about 28x ClownMDEmu) for the same cartridge games. Choose it if auto-resume matters more than size."),
        CoreEntry(id: "clownmdemu", name: "ClownMDEmu", license: "AGPL-3.0-or-later", systems: ["genesis"], jit: .none, jitNote: "Interpreter only.", bundled: true, autoResume: false, version: "bd9ae56", note: "Default for Genesis: 0.8 MB, same license as Parlor. Its save states do not restore into a fresh process, so it keeps manual slots only (no auto-resume)."),
        CoreEntry(id: "atari800", name: "Atari800", license: "GPL-2.0-or-later", systems: ["atari800", "atari5200"], jit: .none, jitNote: "Interpreter only.", bundled: true, autoResume: true, version: "7.0.0 (87ed799)", note: "One core serves the Atari 8-bit computers and the 5200, with built-in AltirraOS replacement firmware (permissive notice, no BIOS files needed)."),
        CoreEntry(id: "pcsx_rearmed", name: "PCSX-ReARMed", license: "GPL-2.0-or-later", systems: ["psx"], jit: .optional, jitNote: "Built with the dynarec off; the interpreter runs on the App Store.", bundled: true, autoResume: true, version: "921faa09", note: "Software GPU (unai), HLE BIOS."),
        CoreEntry(id: "melonds_ds", name: "melonDS DS", license: "GPL-3.0-or-later", systems: ["nds"], jit: .optional, jitNote: "Built without the ARM64 JIT and without OpenGL; interpreter and software renderer.", bundled: true, autoResume: true, version: "1.4.0 (f394adb)", note: "Default for DS. Wi-Fi in Indirect mode (userspace, no permissions): Online play uses it for the community Wi-Fi Connection servers. Built-in FreeBIOS (drastic-compatible, BSD) and generated firmware; real BIOS optional."),
        CoreEntry(id: "melonds", name: "melonDS 0.9.3", license: "GPL-3.0-or-later", systems: ["nds"], jit: .optional, jitNote: "Built without the ARM64 JIT; interpreter and software renderer.", bundled: false, autoResume: true, version: "0.9.3 (4081e83)", note: "Buildable alternate, not bundled: the older libretro melonDS. No Wi-Fi."),
        CoreEntry(id: "desmume", name: "DeSmuME", license: "GPL-2.0-or-later", systems: ["nds"], jit: .optional, jitNote: "Built without its ARM JIT; interpreter and software rasteriser.", bundled: false, autoResume: true, version: "95b4d79", note: "Buildable alternate, not bundled (3 MB): about 6x faster than melonDS on 2D homebrew in our measurements, less accurate on 3D. Built-in HLE BIOS and firmware."),
        CoreEntry(id: "ppsspp", name: "PPSSPP", license: "GPL-2.0-or-later", systems: ["psp"], jit: .optional, jitNote: "IR interpreter without JIT (the host answers GET_JIT_CAPABLE = false).", bundled: true, autoResume: true, version: "a21c3f3", note: "OpenGL backend through the host's GL bridge (core profile on Mac, OpenGL ES 3 on iPhone, iPad and Apple TV). Bundled third-party code (FFmpeg built LGPL, others) is listed in THIRD_PARTY_NOTICES.md."),
        CoreEntry(id: "mupen64plus_next", name: "Mupen64Plus-Next", license: "GPL-2.0-only", systems: ["n64"], jit: .optional, jitNote: "Cached interpreter without the ARM64 dynarec.", bundled: true, autoResume: true, version: "8623e49", note: "GLideN64 renderer (GPL-2.0-only, so the core is a separate GPL-2.0-only framework that talks to the app only through the libretro API; see docs/CORES-LICENSING.md). ParaLLEl and angrylion are not built."),
        CoreEntry(id: "bumperbash", name: "Bumper Bash", license: "AGPL-3.0-or-later", systems: ["parlor"], jit: .none, jitNote: "Plain C.", bundled: true, autoResume: true, version: "ours", note: "Our own built-in game; internal runtime slot parlor, not shown in the Cores list."),
        CoreEntry(id: "sliceshowdown", name: "Slice Showdown", license: "AGPL-3.0-or-later", systems: ["parlor"], jit: .none, jitNote: "Plain C.", bundled: true, autoResume: true, version: "ours", note: "Parlor Arcade game core (hidden runtime slot \"parlor\"); not shown in the Cores list."),
        CoreEntry(id: "pizzapuck", name: "Pizza Puck", license: "AGPL-3.0-or-later", systems: ["parlor"], jit: .none, jitNote: "Plain C.", bundled: true, autoResume: true, version: "ours", note: "Parlor Arcade game core (hidden runtime slot \"parlor\"); not shown in the Cores list."),
        CoreEntry(id: "toppingpanic", name: "Topping Panic", license: "AGPL-3.0-or-later", systems: ["parlor"], jit: .none, jitNote: "Plain C.", bundled: true, autoResume: true, version: "ours", note: "Parlor Arcade game core (hidden runtime slot \"parlor\"); not shown in the Cores list."),
    ]

    /// Cores that are not libretro frameworks: they ship as resources and run in a web view. They are bundled, but
    /// not listed in scripts/shippable-cores.txt (which feeds the libretro embed step) and never loaded by CoreRunner.
    static let webRuntimeCores: Set<String> = ["ruffle"]

    // MARK: Lookups

    static func system(_ id: String) -> SystemInfo? { systems.first { $0.id == id } }
    static func core(_ id: String) -> CoreEntry? { cores.first { $0.id == id } }
    static func system(forExtension ext: String) -> SystemInfo? {
        let e = ext.lowercased()
        return systems.first { $0.extensions.contains(e) }
    }

    // MARK: Data file mirror

    struct Document: Codable, Equatable {
        var schema = 1
        var generatedBy = "Apple/Parlor/Sources/Core/SystemRegistry.swift (scripts/gen-systems-json.sh)"
        var systems: [SystemInfo]
        var cores: [CoreEntry]
    }

    /// Canonical JSON for `data/systems.json`: sorted keys, 2-space indent, trailing newline.
    static func jsonData() throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var d = try enc.encode(Document(systems: systems, cores: cores))
        d.append(0x0A)
        return d
    }

    // MARK: License policy

    /// SPDX ids that may appear in a core we bundle in an AGPL-3.0-or-later app (docs/CORES-LICENSING.md rule 1-2).
    static let allowedLicenses: Set<String> = [
        "GPL-2.0-or-later", "GPL-3.0-only", "GPL-3.0-or-later", "AGPL-3.0-or-later",
        "LGPL-2.0-only", "LGPL-2.1-or-later", "LGPL-3.0-or-later", "MPL-2.0", "MIT", "ISC",
        "BSD-3-Clause", "BSD-2-Clause", "Zlib",
    ]

    /// Cores whose license is outside `allowedLicenses` on purpose. Each needs an owner decision recorded in
    /// docs/CORES-LICENSING.md (section 8). Mupen64Plus-Next: its bundled GLideN64 is "GPL version 2" with no "or later",
    /// so the core is GPL-2.0-only. It ships as its own framework, talks to the app only through the libretro C ABI,
    /// and counsel should confirm the aggregate reading before the first App Store submission.
    static let ownerApprovedLicenseExceptions: [String: String] = ["mupen64plus_next": "GPL-2.0-only"]

    static func isCoreLicenseAllowed(_ core: CoreEntry) -> Bool {
        isLicenseAllowed(core.license) || ownerApprovedLicenseExceptions[core.id] == core.license
    }

    /// Splits an `A AND B` expression into ids.
    static func licenseIDs(_ expr: String) -> [String] {
        expr.components(separatedBy: " AND ").map { $0.trimmingCharacters(in: .whitespaces) }
    }
    static func isLicenseAllowed(_ expr: String) -> Bool {
        licenseIDs(expr).allSatisfy { allowedLicenses.contains($0) }
    }
}
