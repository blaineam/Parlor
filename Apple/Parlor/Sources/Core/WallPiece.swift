// SPDX-License-Identifier: AGPL-3.0-or-later
//
// WallPiece: which object the library wall draws for a game. Arcade cabinets for everything except systems whose `Era` is
// `.handheld`, which are drawn as a handheld device of the right proportions (see `Design/Handheld.swift`). Pure data, Foundation-only;
// the desktop app mirrors this table in `crates/parlor-desktop/src/handheld.rs` and Android has no wall.
//
import Foundation
import CoreGraphics

/// The four handheld bodies. Original, generic shapes: no logos, no real console silhouettes.
enum HandheldForm: String, CaseIterable, Sendable {
    /// Upright body, screen over the controls (Game Boy family, WonderSwan, Neo Geo Pocket, Pokemon mini).
    case portrait
    /// Wide body, controls either side of the screen (GBA, Game Gear, Lynx).
    case landscape
    /// Very wide body, big screen (PSP).
    case wide
    /// Two screens on a hinge (DS).
    case clamshell

    /// Design grid: always 100 wide; this is its height.
    var gridHeight: Double { Self.specs[self]!.height }
    /// Body width / height.
    var aspect: Double { 100 / gridHeight }
    /// Share of the wall cell's width the body takes: tall bodies are narrower so they stand about as tall as their neighbours.
    var widthFraction: Double {
        switch self { case .portrait: 0.8; case .landscape: 1; case .wide: 1; case .clamshell: 0.9 }
    }
    var spec: HandheldSpec { Self.specs[self]! }

    /// Explicit shapes for the shipped handhelds (a Game Gear's screen is nearly square, but the device is landscape); anything new
    /// falls back to its native screen: two screens = clamshell, a wide screen = wide, a landscape one = landscape, else portrait.
    static func of(_ look: SystemLook) -> HandheldForm {
        switch look.id {
        case "gb", "gbc", "ngpc", "wswan", "pokemini": return .portrait
        case "gba", "gg", "lynx": return .landscape
        case "psp": return .wide
        case "nds": return .clamshell
        default:
            if look.native.screens > 1 { return .clamshell }
            let r = Double(look.native.width) / Double(max(1, look.native.height))
            return r >= 1.7 ? .wide : r >= 1.3 ? .landscape : .portrait
        }
    }

    static let specs: [HandheldForm: HandheldSpec] = [
        .portrait: HandheldSpec(
            height: 161, radius: 6, bottomTrailingRadius: 18,
            bodies: [CGRect(x: 0, y: 0, width: 100, height: 161)],
            bezels: [CGRect(x: 6, y: 6, width: 88, height: 76)], screens: [CGRect(x: 17, y: 15, width: 66, height: 58)],
            stripe: CGRect(x: 6, y: 84, width: 88, height: 2), label: CGPoint(x: 50, y: 92),
            dpad: CGPoint(x: 27, y: 114), dpadArm: 7,
            buttons: [CGPoint(x: 82, y: 106), CGPoint(x: 68, y: 115)], buttonRadius: 5.5,
            pills: [CGPoint(x: 38, y: 142), CGPoint(x: 54, y: 142)],
            dots: [CGPoint(x: 70, y: 148), CGPoint(x: 74.5, y: 143.5), CGPoint(x: 79, y: 139), CGPoint(x: 83.5, y: 134.5), CGPoint(x: 88, y: 130)]),
        .landscape: HandheldSpec(
            height: 54, radius: 8, bottomTrailingRadius: 8,
            bodies: [CGRect(x: 0, y: 0, width: 100, height: 54)],
            bezels: [CGRect(x: 23, y: 5, width: 54, height: 44)], screens: [CGRect(x: 27, y: 10, width: 46, height: 34)],
            stripe: CGRect(x: 23, y: 50.5, width: 54, height: 1.5), label: nil,
            dpad: CGPoint(x: 11.5, y: 27), dpadArm: 5,
            buttons: [CGPoint(x: 88, y: 23), CGPoint(x: 80, y: 30)], buttonRadius: 3.8,
            pills: [], dots: [CGPoint(x: 86, y: 45), CGPoint(x: 89, y: 45), CGPoint(x: 92, y: 45)]),
        .wide: HandheldSpec(
            height: 41, radius: 10, bottomTrailingRadius: 10,
            bodies: [CGRect(x: 0, y: 0, width: 100, height: 41)],
            bezels: [CGRect(x: 21, y: 3.5, width: 58, height: 34)], screens: [CGRect(x: 23.5, y: 6, width: 53, height: 29)],
            stripe: CGRect(x: 21, y: 38.5, width: 58, height: 1), label: nil,
            dpad: CGPoint(x: 10.5, y: 20.5), dpadArm: 4.5,
            buttons: [CGPoint(x: 87, y: 20.5), CGPoint(x: 92.5, y: 20.5)], buttonRadius: 3,
            pills: [], dots: [CGPoint(x: 88, y: 8), CGPoint(x: 91, y: 8), CGPoint(x: 94, y: 8)]),
        .clamshell: HandheldSpec(
            height: 109, radius: 5, bottomTrailingRadius: 5,
            bodies: [CGRect(x: 0, y: 0, width: 100, height: 52), CGRect(x: 0, y: 57, width: 100, height: 52)],
            bezels: [CGRect(x: 20, y: 4, width: 60, height: 45), CGRect(x: 20, y: 60, width: 60, height: 45)],
            screens: [CGRect(x: 24, y: 7, width: 52, height: 39), CGRect(x: 24, y: 63, width: 52, height: 39)],
            stripe: CGRect(x: 0, y: 52, width: 100, height: 5), label: nil,
            dpad: CGPoint(x: 10, y: 83), dpadArm: 4.5,
            buttons: [CGPoint(x: 91, y: 78), CGPoint(x: 86, y: 86)], buttonRadius: 3.8,
            pills: [], dots: [CGPoint(x: 8, y: 18), CGPoint(x: 8, y: 22), CGPoint(x: 8, y: 26), CGPoint(x: 92, y: 18), CGPoint(x: 92, y: 22), CGPoint(x: 92, y: 26)]),
    ]
}

/// Every part of a handheld in the 100-wide design grid. The first screen holds the cover.
struct HandheldSpec: Sendable {
    var height: Double
    var radius: Double
    var bottomTrailingRadius: Double
    var bodies: [CGRect]
    var bezels: [CGRect]
    var screens: [CGRect]
    var stripe: CGRect
    var label: CGPoint?
    var dpad: CGPoint
    var dpadArm: Double
    var buttons: [CGPoint]
    var buttonRadius: Double
    var pills: [CGPoint]
    var dots: [CGPoint]
}

enum WallPiece: Equatable, Sendable {
    case cabinet
    case handheld(HandheldForm)

    /// A system the table does not know (and the Parlor Arcade shelf) stays a cabinet.
    static func of(systemID: String) -> WallPiece {
        guard let look = SystemLooks.look(systemID), look.era == .handheld else { return .cabinet }
        return .handheld(HandheldForm.of(look))
    }
}
