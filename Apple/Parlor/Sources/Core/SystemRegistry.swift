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
                   performance: perf(.experimental, .experimental, .good, .experimental), jit: .optional,
                   jitNote: "Mupen64Plus-Next is fast only with its ARM64 recompiler. The App Store build has no JIT, so it would run the much slower cached interpreter.",
                   status: .planned,
                   statusNote: "Parlor's host has no OpenGL ES / Vulkan render path (tvOS has no GLES at all), and the software RDP (angrylion) plus an interpreter is far below full speed. Needs a GPU render path first; Mac-only JIT build is possible later.",
                   summary: "3D classics. Listed so you know it is coming, not playable yet."),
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
                   performance: perf(.experimental, .experimental, .great, .experimental), jit: .optional,
                   jitNote: "PPSSPP's IR interpreter runs without JIT. Light 2D games may be fine; heavy 3D games will not hold full speed.",
                   status: .planned,
                   statusNote: "The PPSSPP libretro core needs a GL/Vulkan context from the host, which Parlor does not provide yet; its software renderer on an interpreter is not playable. Revisit with a Metal/MoltenVK path.",
                   summary: "Handheld 3D. Listed honestly; not playable yet."),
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
                   defaultCore: "melonds", alternates: [], aspect: 2.0 / 3.0,
                   bios: BIOSPolicy(kind: .optional, files: ["bios7.bin", "bios9.bin", "firmware.bin"], note: "Boots with melonDS's built-in FreeBIOS and generated firmware, no files needed. Real bios7.bin, bios9.bin and firmware.bin are optional (better compatibility); import your own dumps. DSi mode needs real DSi files."),
                   performance: perf(.experimental, .good, .great, .experimental), jit: .optional,
                   jitNote: "melonDS has an ARM64 JIT we cannot use on the App Store; this build is interpreter plus software renderer.",
                   status: .experimental,
                   statusNote: "The interpreter build loads and initialises on iOS, tvOS and macOS, but no game has been run yet (no redistributable DS homebrew exists in the repo) and speed on iPhone is unmeasured. Labelled Experimental until measured.",
                   summary: "Two screens, stacked. Touch input is the bottom screen."),
        SystemInfo(id: "pce", name: "PC Engine", shortName: "PCE", accent: "#E04F9B",
                   extensions: ["pce", "sgx"], hashDatabase: "NEC - PC Engine - TurboGrafx 16",
                   defaultCore: "pce_fast", alternates: [], aspect: 4.0 / 3.0,
                   bios: BIOSPolicy(kind: .none, files: [], note: "HuCards need no BIOS. CD games (not supported yet) would need syscard3.pce."),
                   performance: perf(.great, .great, .great, .great), jit: .none,
                   jitNote: "Plain interpreter core; JIT is irrelevant.", status: .shipping, statusNote: "",
                   summary: "TurboGrafx-16 HuCards."),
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
        CoreEntry(id: "gearsystem", name: "Gearsystem", license: "GPL-3.0-or-later", systems: ["sms", "gg"], jit: .none, jitNote: "Interpreter only.", bundled: true, autoResume: true, version: "ffe0b1c1", note: "One core serves Master System and Game Gear."),
        CoreEntry(id: "blastem", name: "BlastEm", license: "GPL-3.0-or-later", systems: ["genesis", "sms"], jit: .none, jitNote: "Runs as an interpreter on ARM64.", bundled: false, autoResume: true, version: "1935a96", note: "Buildable alternate, not bundled: 22 MB of code (about 28x ClownMDEmu) for the same cartridge games. Choose it if auto-resume matters more than size."),
        CoreEntry(id: "clownmdemu", name: "ClownMDEmu", license: "AGPL-3.0-or-later", systems: ["genesis"], jit: .none, jitNote: "Interpreter only.", bundled: true, autoResume: false, version: "bd9ae56", note: "Default for Genesis: 0.8 MB, same license as Parlor. Its save states do not restore into a fresh process, so it keeps manual slots only (no auto-resume)."),
        CoreEntry(id: "pcsx_rearmed", name: "PCSX-ReARMed", license: "GPL-2.0-or-later", systems: ["psx"], jit: .optional, jitNote: "Built with the dynarec off; the interpreter runs on the App Store.", bundled: true, autoResume: true, version: "921faa09", note: "Software GPU (unai), HLE BIOS."),
        CoreEntry(id: "melonds", name: "melonDS", license: "GPL-3.0-or-later", systems: ["nds"], jit: .optional, jitNote: "Built without the ARM64 JIT; interpreter and software renderer.", bundled: true, autoResume: true, version: "0.9.3 (4081e83)", note: "Built-in FreeBIOS (drastic-compatible, BSD) and generated firmware; real BIOS optional."),
        CoreEntry(id: "ppsspp", name: "PPSSPP", license: "GPL-2.0-or-later", systems: ["psp"], jit: .optional, jitNote: "IR interpreter without JIT.", bundled: false, autoResume: true, version: "", note: "Planned: needs a GL/Vulkan host path."),
        CoreEntry(id: "mupen64plus_next", name: "Mupen64Plus-Next", license: "GPL-2.0-or-later", systems: ["n64"], jit: .optional, jitNote: "Cached interpreter without the ARM64 dynarec.", bundled: false, autoResume: true, version: "", note: "Planned: needs a GL/Vulkan host path; bundled plugins carry their own licenses."),
        CoreEntry(id: "bumperbash", name: "Bumper Bash", license: "AGPL-3.0-or-later", systems: ["parlor"], jit: .none, jitNote: "Plain C.", bundled: true, autoResume: true, version: "ours", note: "Our own built-in game; internal runtime slot parlor, not shown in the Cores list."),
        CoreEntry(id: "sliceshowdown", name: "Slice Showdown", license: "AGPL-3.0-or-later", systems: ["parlor"], jit: .none, jitNote: "Plain C.", bundled: true, autoResume: true, version: "ours", note: "Parlor Arcade game core (hidden runtime slot \"parlor\"); not shown in the Cores list."),
        CoreEntry(id: "pizzapuck", name: "Pizza Puck", license: "AGPL-3.0-or-later", systems: ["parlor"], jit: .none, jitNote: "Plain C.", bundled: true, autoResume: true, version: "ours", note: "Parlor Arcade game core (hidden runtime slot \"parlor\"); not shown in the Cores list."),
        CoreEntry(id: "toppingpanic", name: "Topping Panic", license: "AGPL-3.0-or-later", systems: ["parlor"], jit: .none, jitNote: "Plain C.", bundled: true, autoResume: true, version: "ours", note: "Parlor Arcade game core (hidden runtime slot \"parlor\"); not shown in the Cores list."),
    ]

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

    /// Splits an `A AND B` expression into ids.
    static func licenseIDs(_ expr: String) -> [String] {
        expr.components(separatedBy: " AND ").map { $0.trimmingCharacters(in: .whitespaces) }
    }
    static func isLicenseAllowed(_ expr: String) -> Bool {
        licenseIDs(expr).allSatisfy { allowedLicenses.contains($0) }
    }
}
