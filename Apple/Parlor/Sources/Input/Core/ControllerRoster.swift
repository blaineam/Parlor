// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

enum ControllerRoster {
    /// A stable name for every connected pad ("model#0", "model#1", ...). A pad keeps its name for as long as it stays connected,
    /// so unplugging the first of two identical controllers does not rename the second one (which would move it to another player).
    static func keys<ID: Hashable>(previous: [ID: String], current: [(id: ID, model: String)]) -> [ID: String] {
        var out: [ID: String] = [:]
        var used = Set<String>()
        for c in current {
            if let k = previous[c.id], !used.contains(k) { out[c.id] = k; used.insert(k) }
        }
        for c in current where out[c.id] == nil {
            var n = 0
            while used.contains("\(c.model)#\(n)") { n += 1 }
            let k = "\(c.model)#\(n)"
            out[c.id] = k; used.insert(k)
        }
        return out
    }

    /// Whether a controller without the full extended layout has enough to play with: a D-pad and two face buttons.
    static func playsReduced(hasDpad: Bool, faceButtons: Int, isRemote: Bool) -> Bool { !isRemote && hasDpad && faceButtons >= 2 }
}

/// Battery as shown next to a controller. nil when the system does not know (many pads and wired pads report nothing).
enum BatteryText {
    static func text(level: Float, charging: Bool, full: Bool, unknown: Bool) -> String? {
        if full { return "Full" }
        guard !unknown, level >= 0, level <= 1 else { return nil }
        let pct = "\(Int((level * 100).rounded()))%"
        return charging ? "\(pct), charging" : pct
    }
    static func symbol(level: Float, charging: Bool) -> String {
        if charging { return "battery.100percent.bolt" }
        return switch level {
        case ..<0.13: "battery.0percent"
        case ..<0.38: "battery.25percent"
        case ..<0.63: "battery.50percent"
        case ..<0.88: "battery.75percent"
        default: "battery.100percent"
        }
    }
}
