// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// How the game picture is scaled and filtered. Stored per system in UserDefaults; applied by GameRenderer.
struct DisplaySettings: Codable, Equatable, Sendable {
    typealias Scaling = PictureScaling
    enum Filter: String, Codable, CaseIterable, Identifiable, Sendable {
        case sharp = "Sharp pixels", bilinear = "Smooth", nearest = "Nearest"
        var id: String { rawValue }
    }
    enum Look: String, Codable, CaseIterable, Identifiable, Sendable {
        case clean = "Clean", crt = "CRT", lcd = "LCD grid"
        var id: String { rawValue }
    }
    /// Nintendo DS screen arrangement. Auto picks whichever of stacked / side by side shows the screens larger in the room available.
    enum DSLayout: String, Codable, CaseIterable, Identifiable, Sendable {
        case auto = "Automatic", stacked = "Stacked", sideBySide = "Side by side"
        var id: String { rawValue }
    }
    /// Optional so settings saved before this existed still decode.
    var dsLayoutChoice: DSLayout?
    var dsLayout: DSLayout { get { dsLayoutChoice ?? .auto } set { dsLayoutChoice = newValue } }

    /// Optional so settings saved before these existed still decode.
    var cropChoice: CropMode?
    var respectSafeAreasChoice: Bool?
    var controlsChoice: ControlsPlacement?
    /// Trim the core's black borders (Auto), the per-system TV overscan, or nothing.
    var crop: CropMode { get { cropChoice ?? .auto } set { cropChoice = newValue } }
    /// iPhone and iPad: keep the picture out from under the notch, Dynamic Island and home indicator. Off lets it reach the screen edges.
    var respectSafeAreas: Bool { get { respectSafeAreasChoice ?? true } set { respectSafeAreasChoice = newValue } }
    /// iPhone and iPad: whether touch controls float over a picture that fills the screen, or stay out of its way.
    var controls: ControlsPlacement { get { controlsChoice ?? .skinDefault } set { controlsChoice = newValue } }

    /// What a player without the Neon Club gets: the aspect-correct fit, sharp pixels, the clean look, automatic crop. Saved
    /// choices are kept untouched (they return the moment the club is open again); this only limits what is drawn.
    func limitedToFree(_ limit: Bool) -> DisplaySettings {
        guard limit else { return self }
        var d = self
        d.scaling = .aspectFit; d.filter = .sharp; d.look = .clean; d.crop = .auto
        return d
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
        #if os(iOS)
        // iPhone and iPad: as large as possible. Edge to edge, pinned to the top; "Sharp pixels" keeps the scaling crisp at any size.
        d.scaling = .fillWidth
        #elseif os(tvOS)
        // Apple TV: as large as fits. Whole-number sizes left wide borders on handhelds (GBA at 6x is 960 of 1080 lines); the sharp filter keeps it crisp.
        d.scaling = .aspectFit
        #else
        if let s = system, ["gb", "gbc", "gba", "lynx"].contains(s.id) { d.scaling = .integer }
        #endif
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


/// Where the two DS screens sit in the core's video frame (melonDS "Screen Layout"), and which arrangement fits a view.
enum DSScreens {
    /// Core option value for the arrangement (melonDS 0.9.3, option `melonds_screen_layout`).
    static func optionValue(sideBySide: Bool) -> String { sideBySide ? "Left/Right" : "Top/Bottom" }

    /// The options that arrange the screens, per core. melonDS DS has a list of up to eight layouts it cycles with a button;
    /// Parlor uses exactly one ("# of Screen Layouts" = 1) and sets it, with no gap between the screens, so the frame is
    /// 256x384 (stacked) or 512x192 (side by side) and `bottomScreen` below stays exact.
    static func layoutOptions(core: String, sideBySide: Bool) -> [String: String] {
        switch core {
        case "melonds_ds":
            return ["melonds_number_of_screen_layouts": "1", "melonds_screen_layout1": sideBySide ? "left-right" : "top-bottom", "melonds_screen_gap": "0"]
        default:
            return ["melonds_screen_layout": optionValue(sideBySide: sideBySide)]
        }
    }

    /// Frame size of each arrangement: stacked 256x384, side by side 512x192.
    static func useSideBySide(_ choice: DisplaySettings.DSLayout, viewSize: CGSize) -> Bool {
        switch choice {
        case .stacked: return false
        case .sideBySide: return true
        case .auto:
            guard viewSize.width > 0, viewSize.height > 0 else { return false }
            let stacked = min(viewSize.width / 256, viewSize.height / 384)
            let side = min(viewSize.width / 512, viewSize.height / 192)
            return side > stacked * 1.05
        }
    }

    /// The touch (bottom) screen inside the frame, 0...1.
    static func bottomScreen(sideBySide: Bool) -> CGRect {
        sideBySide ? CGRect(x: 0.5, y: 0, width: 0.5, height: 1) : CGRect(x: 0, y: 0.5, width: 1, height: 0.5)
    }
}
