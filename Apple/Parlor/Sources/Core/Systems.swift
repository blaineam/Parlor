// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// A game system we can identify and play. Names are shown to users factually; they belong to their owners.
struct GameSystem: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let short: String
    let extensions: [String]
    /// File name (without .dat) under libretro-database/metadat/no-intro, also the libretro-thumbnails folder.
    let libretroName: String
    let defaultCoreID: String
    let aspect: Float
    let hue: Double
    var color: Color { Color(hue: hue, saturation: 0.62, brightness: 0.95) }

    static let all: [GameSystem] = [
        .init(id: "nes", name: "Nintendo Entertainment System", short: "NES", extensions: ["nes", "fds", "unf", "unif"], libretroName: "Nintendo - Nintendo Entertainment System", defaultCoreID: "fceumm", aspect: 4.0 / 3.0, hue: 0.98),
        .init(id: "snes", name: "Super Nintendo", short: "SNES", extensions: ["sfc", "smc", "swc", "fig"], libretroName: "Nintendo - Super Nintendo Entertainment System", defaultCoreID: "bsnes", aspect: 4.0 / 3.0, hue: 0.72),
        .init(id: "gb", name: "Game Boy", short: "GB", extensions: ["gb"], libretroName: "Nintendo - Game Boy", defaultCoreID: "mgba", aspect: 10.0 / 9.0, hue: 0.33),
        .init(id: "gbc", name: "Game Boy Color", short: "GBC", extensions: ["gbc", "cgb"], libretroName: "Nintendo - Game Boy Color", defaultCoreID: "mgba", aspect: 10.0 / 9.0, hue: 0.80),
        .init(id: "gba", name: "Game Boy Advance", short: "GBA", extensions: ["gba"], libretroName: "Nintendo - Game Boy Advance", defaultCoreID: "mgba", aspect: 3.0 / 2.0, hue: 0.62),
        .init(id: "atari2600", name: "Atari 2600", short: "2600", extensions: ["a26"], libretroName: "Atari - 2600", defaultCoreID: "stella", aspect: 4.0 / 3.0, hue: 0.07),
        .init(id: "atari7800", name: "Atari 7800", short: "7800", extensions: ["a78"], libretroName: "Atari - 7800", defaultCoreID: "prosystem", aspect: 4.0 / 3.0, hue: 0.55),
        .init(id: "lynx", name: "Atari Lynx", short: "Lynx", extensions: ["lnx", "lyx"], libretroName: "Atari - Lynx", defaultCoreID: "handy", aspect: 160.0 / 102.0, hue: 0.45),
        .init(id: "pce", name: "PC Engine", short: "PCE", extensions: ["pce", "sgx"], libretroName: "NEC - PC Engine - TurboGrafx 16", defaultCoreID: "pce_fast", aspect: 4.0 / 3.0, hue: 0.9),
        .init(id: "genesis", name: "Mega Drive / Genesis", short: "MD", extensions: ["md", "gen", "smd"], libretroName: "Sega - Mega Drive - Genesis", defaultCoreID: "blastem", aspect: 4.0 / 3.0, hue: 0.52),
        .init(id: "sms", name: "Master System", short: "SMS", extensions: ["sms"], libretroName: "Sega - Master System - Mark III", defaultCoreID: "gearsystem", aspect: 4.0 / 3.0, hue: 0.0),
        .init(id: "gg", name: "Game Gear", short: "GG", extensions: ["gg"], libretroName: "Sega - Game Gear", defaultCoreID: "gearsystem", aspect: 10.0 / 9.0, hue: 0.27),
        .init(id: "psx", name: "PlayStation", short: "PS1", extensions: ["chd", "pbp", "iso", "img", "cue", "m3u"], libretroName: "Sony - PlayStation", defaultCoreID: "pcsx_rearmed", aspect: 4.0 / 3.0, hue: 0.6),
        // Runtime slot for our own no-content cores. NOT a console: the library lists these under the Parlor Arcade collection (see NativeRuntime).
        .init(id: NativeRuntime.systemID, name: "Parlor Arcade", short: "Arcade", extensions: [], libretroName: "", defaultCoreID: "bumperbash", aspect: 4.0 / 3.0, hue: 0.86),
    ]

    static func byID(_ id: String) -> GameSystem? { all.first { $0.id == id } }
    static func byExtension(_ ext: String) -> GameSystem? {
        let e = ext.lowercased()
        return all.first { $0.extensions.contains(e) }
    }
    static var importableExtensions: [String] { all.flatMap(\.extensions) }
}

/// Cores the app can embed. A core is "available" when its framework exists in the bundle.
struct CoreInfo: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let license: String
    let systems: [String]
    /// False for cores whose savestates do not restore into a fresh process (picture stays black):
    /// they keep manual slots only. ClownMDEmu is the known case (see docs/PHASE1.md).
    var autoResume: Bool = true
    var frameworkName: String { "\(id)_libretro" }

    static let all: [CoreInfo] = [
        .init(id: "mgba", name: "mGBA", license: "MPL-2.0", systems: ["gb", "gbc", "gba"]),
        .init(id: "fceumm", name: "FCEUmm", license: "GPL-2.0-or-later", systems: ["nes"]),
        .init(id: "bsnes", name: "bsnes", license: "GPL-3.0-or-later", systems: ["snes"]),
        .init(id: "stella", name: "Stella", license: "GPL-2.0-or-later", systems: ["atari2600"]),
        .init(id: "prosystem", name: "ProSystem", license: "GPL-2.0", systems: ["atari7800"]),
        .init(id: "handy", name: "Handy", license: "zlib", systems: ["lynx"]),
        .init(id: "pce_fast", name: "Beetle PCE Fast", license: "GPL-2.0", systems: ["pce"]),
        .init(id: "gearsystem", name: "Gearsystem", license: "GPL-3.0-or-later", systems: ["sms", "gg"]),
        .init(id: "blastem", name: "BlastEm", license: "GPL-3.0-or-later", systems: ["genesis"]),
        .init(id: "clownmdemu", name: "ClownMDEmu", license: "AGPL-3.0-or-later", systems: ["genesis"], autoResume: false),
        .init(id: "pcsx_rearmed", name: "PCSX-ReARMed", license: "GPL-2.0-or-later", systems: ["psx"]),
        .init(id: "bumperbash", name: "Bumper Bash", license: "AGPL-3.0-or-later (ours)", systems: ["parlor"]),
        .init(id: "sliceshowdown", name: "Slice Showdown", license: "AGPL-3.0-or-later (ours)", systems: ["parlor"]),
        .init(id: "pizzapuck", name: "Pizza Puck", license: "AGPL-3.0-or-later (ours)", systems: ["parlor"]),
        .init(id: "toppingpanic", name: "Topping Panic", license: "AGPL-3.0-or-later (ours)", systems: ["parlor"]),
    ]

    static func byID(_ id: String) -> CoreInfo? { all.first { $0.id == id } }

    /// The wanted core if it is built for this platform, otherwise the first available core for the system.
    static func resolve(preferred id: String, system: String) -> CoreInfo? {
        if let c = byID(id), c.isAvailable { return c }
        return all.first { $0.systems.contains(system) && $0.isAvailable }
    }

    /// Path of the embedded core binary, if it was built for this platform.
    var path: String? {
        guard let fw = Bundle.main.privateFrameworksPath else { return nil }
        let p = "\(fw)/\(frameworkName).framework/\(frameworkName)"
        return FileManager.default.fileExists(atPath: p) ? p : nil
    }
    var isAvailable: Bool { path != nil }
}
