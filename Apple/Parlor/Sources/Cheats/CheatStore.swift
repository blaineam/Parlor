// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Observation

/// How a cheat is being applied right now.
enum CheatMode: Int, Sendable {
    case none = 0, core = 1, poke = 2
    var label: String { switch self { case .none: "Can't apply"; case .core: "Core"; case .poke: "Memory" } }
}

struct Cheat: Codable, Identifiable, Hashable, Sendable {
    enum Source: String, Codable, Sendable { case custom, database }
    var id = UUID()
    var desc: String
    var code: String
    var enabled: Bool = false
    var source: Source = .custom
}

/// Cheat id used by the Rust host ("nes", "snes", "gb", ...). nil = this system has no cheat support here.
extension GameSystem {
    var cheatSystemID: String? {
        switch id {
        case "nes", "snes", "gb", "gbc", "gba", "genesis", "psx", "n64": id
        default: nil
        }
    }
    /// Folder in libretro-database/cht.
    var chtFolder: String {
        switch id {
        case "genesis": "Sega - Mega Drive - Genesis"
        default: libretroName
        }
    }
}

/// Per-game cheat list, stored as JSON in Application Support/Parlor/Cheats/<game id>.json.
@Observable
final class CheatStore: @unchecked Sendable {
    let gameID: UUID
    private(set) var cheats: [Cheat] = []
    /// Where the downloaded codes came from, for attribution.
    private(set) var attribution: String?
    private var url: URL { LibraryPaths.dir("Cheats").appendingPathComponent("\(gameID.uuidString).json") }

    private struct File: Codable { var cheats: [Cheat]; var attribution: String? }

    init(gameID: UUID) {
        self.gameID = gameID
        if let d = try? Data(contentsOf: url), let f = try? JSONDecoder().decode(File.self, from: d) { cheats = f.cheats; attribution = f.attribution }
    }

    func save() {
        if let d = try? JSONEncoder().encode(File(cheats: cheats, attribution: attribution)) { try? d.write(to: url, options: .atomic) }
    }

    func add(_ c: Cheat) { cheats.append(c); save() }
    func update(_ c: Cheat) { if let i = cheats.firstIndex(where: { $0.id == c.id }) { cheats[i] = c; save() } }
    func remove(at offsets: IndexSet) { cheats.remove(atOffsets: offsets); save() }
    func setEnabled(_ id: UUID, _ on: Bool) { if let i = cheats.firstIndex(where: { $0.id == id }) { cheats[i].enabled = on; save() } }

    /// Merges downloaded entries (skipping codes already present) and notes where they came from.
    func addDownloaded(_ entries: [ParsedCheat], attribution: String) -> Int {
        let have = Set(cheats.map { $0.code.uppercased() })
        var n = 0
        for e in entries where !have.contains(e.code.uppercased()) {
            cheats.append(Cheat(desc: e.desc, code: e.code, enabled: false, source: .database)); n += 1
        }
        self.attribution = attribution
        save()
        return n
    }
}

struct ParsedCheat: Decodable, Sendable { var desc: String; var code: String; var enabled: Bool }

/// Thin Swift face of the Rust cheat code tools.
enum CheatCodec {
    static func parseCHT(_ text: String) -> [ParsedCheat] {
        guard let p = ph_cht_parse(text) else { return [] }
        defer { ph_string_free(p) }
        return (try? JSONDecoder().decode([ParsedCheat].self, from: Data(String(cString: p).utf8))) ?? []
    }

    struct Analysis: Decodable, Sendable { var valid: Bool; var format: String; var mode: String; var error: String }

    /// Validates a code for a system. `runner` makes the answer specific to the running core.
    static func analyze(system: GameSystem, code: String, runner: CoreRunner? = nil) -> Analysis {
        guard let sys = system.cheatSystemID, let p = ph_cheat_analyze(runner?.handle, sys, code) else { return Analysis(valid: false, format: "Unknown", mode: "none", error: "Cheats aren't available for this system") }
        defer { ph_string_free(p) }
        return (try? JSONDecoder().decode(Analysis.self, from: Data(String(cString: p).utf8))) ?? Analysis(valid: false, format: "Unknown", mode: "none", error: "")
    }

    /// Replaces the active cheats on the running core. Returns how each enabled cheat was applied.
    static func apply(_ cheats: [Cheat], system: GameSystem, runner: CoreRunner) -> [UUID: CheatMode] {
        guard let h = runner.handle, let sys = system.cheatSystemID else { return [:] }
        ph_cheat_clear(h)
        var out: [UUID: CheatMode] = [:]
        for (i, c) in cheats.enumerated() where c.enabled {
            out[c.id] = CheatMode(rawValue: Int(ph_cheat_set(h, UInt32(i), 1, sys, c.code))) ?? CheatMode.none
        }
        return out
    }

    static func clear(runner: CoreRunner) { if let h = runner.handle { ph_cheat_clear(h) } }
}
