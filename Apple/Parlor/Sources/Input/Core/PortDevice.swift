// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// The kind of pad a PlayStation game is told it has. The standard pad is what Parlor has always plugged in.
enum PadKind: String, Codable, CaseIterable, Sendable {
    case standard, dualShock
    var title: String { self == .standard ? "Standard pad" : "DualShock (sticks and rumble)" }
}

struct PadKindChoices: Codable, Equatable, Sendable {
    var systems: [String: PadKind] = [:]
    var games: [String: PadKind] = [:]

    /// Game choice, else system choice, else the standard pad.
    func kind(system: String?, game: String?) -> PadKind {
        if let game, let k = games[game] { return k }
        if let system, let k = systems[system] { return k }
        return .standard
    }

    /// The libretro device id for `kind` among the types a core declares; nil when the core has no such pad.
    static func device(for kind: PadKind, in types: [(name: String, id: UInt32)]) -> UInt32? {
        let wanted = kind == .standard ? "standard" : "dualshock"
        return types.first { $0.name.lowercased() == wanted }?.id
    }
}
