// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// How the game picture is scaled and filtered. Stored per system in UserDefaults; applied by GameRenderer.
struct DisplaySettings: Codable, Equatable, Sendable {
    enum Scaling: String, Codable, CaseIterable, Identifiable, Sendable {
        case integer = "Integer", aspectFit = "Fit", fill = "Fill"
        var id: String { rawValue }
    }
    enum Filter: String, Codable, CaseIterable, Identifiable, Sendable {
        case sharp = "Sharp pixels", bilinear = "Smooth", nearest = "Nearest"
        var id: String { rawValue }
    }
    enum Look: String, Codable, CaseIterable, Identifiable, Sendable {
        case clean = "Clean", crt = "CRT", lcd = "LCD grid"
        var id: String { rawValue }
    }
    var scaling: Scaling = .aspectFit
    var filter: Filter = .sharp
    var look: Look = .clean
    var scanlineStrength: Double = 0.35
    var curvature: Double = 0.0
    var maskStrength: Double = 0.25

    /// Sensible defaults: handhelds get an LCD grid option, consoles a CRT option, both off until chosen.
    static func defaults(for system: GameSystem?) -> DisplaySettings {
        var d = DisplaySettings()
        if let s = system, ["gb", "gbc", "gba", "lynx"].contains(s.id) { d.scaling = .integer }
        return d
    }

    private static func key(_ systemID: String) -> String { "display.\(systemID)" }
    static func load(system: GameSystem?) -> DisplaySettings {
        guard let s = system, let data = UserDefaults.standard.data(forKey: key(s.id)),
              let v = try? JSONDecoder().decode(DisplaySettings.self, from: data) else { return defaults(for: system) }
        return v
    }
    func save(system: GameSystem?) {
        guard let s = system, let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: Self.key(s.id))
    }
}
