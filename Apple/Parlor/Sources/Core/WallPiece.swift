// SPDX-License-Identifier: AGPL-3.0-or-later
//
// WallPiece: which object the library wall draws for a game. Arcade cabinets for everything except systems whose `Era` is
// `.handheld`, which are drawn as a handheld device of the right proportions (see `Design/Handheld.swift`). Pure data, Foundation-only;
// the desktop app mirrors this table in `crates/parlor-desktop/src/handheld.rs` and Android has no wall.
//
import Foundation
import CoreGraphics

/// One body per real device family, each with its own proportions and control layout. Original, generic shapes: no logos, no console
/// silhouettes copied, no wordmarks; the system colour is the accent.
enum HandheldForm: String, CaseIterable, Sendable {
    /// Upright brick, screen over d-pad, A/B, start/select, speaker slits; the bottom-right corner swept round.
    case gameBoy
    /// Shorter and rounder than the brick.
    case gameBoyColor
    /// Wide, very round ends, a screen between the controls, a shoulder-less body.
    case advance
    /// Two screens on a hinge (DS, DSi, 3DS family).
    case clamshell
    /// Very wide, one big screen flanked by controls, four face buttons.
    case psp
    /// Wide, tall screen between the controls, a start button on top.
    case gameGear
    /// Widest and shallowest, option buttons on the top edge.
    case lynx
    /// Landscape, screen between the controls, a start button.
    case wonderSwan
    /// Tall and slim, small near-square screen, a stick-style pad.
    case pocketColor
    /// Small and squat with a rounded egg-like body.
    case mini

    /// Design grid: always 100 wide; this is its height.
    var gridHeight: Double { Self.specs[self]!.height }
    /// Body width / height.
    var aspect: Double { 100 / gridHeight }
    /// Share of the wall cell's width the body takes: tall bodies are narrower so they stand about as tall as their neighbours.
    var widthFraction: Double { gridHeight >= 100 ? min(0.9, 128 / gridHeight) : 1 }
    var spec: HandheldSpec { Self.specs[self]! }

    /// Explicit shapes for the shipped handhelds; anything new falls back to its native screen: two screens = clamshell,
    /// a wide screen = psp, a landscape one = advance, else the upright brick.
    static func of(_ look: SystemLook) -> HandheldForm {
        switch look.id {
        case "gb": return .gameBoy
        case "gbc": return .gameBoyColor
        case "gba": return .advance
        case "nds": return .clamshell
        case "psp": return .psp
        case "gg": return .gameGear
        case "lynx": return .lynx
        case "wswan": return .wonderSwan
        case "ngpc": return .pocketColor
        case "pokemini": return .mini
        default:
            if look.native.screens > 1 { return .clamshell }
            let r = Double(look.native.width) / Double(max(1, look.native.height))
            return r >= 1.7 ? .psp : r >= 1.3 ? .advance : .gameBoy
        }
    }

    static let specs: [HandheldForm: HandheldSpec] = [
        .gameBoy: HandheldSpec(
            height: 160, radius: 6, bottomTrailingRadius: 22,
            bodies: [CGRect(x: 0, y: 0, width: 100, height: 160)],
            bezels: [CGRect(x: 6, y: 6, width: 88, height: 76)], screens: [CGRect(x: 17, y: 15, width: 66, height: 58)],
            stripe: CGRect(x: 6, y: 84, width: 88, height: 2), label: CGPoint(x: 50, y: 92),
            dpad: CGPoint(x: 27, y: 114), dpadArm: 7,
            buttons: [CGPoint(x: 82, y: 106), CGPoint(x: 68, y: 115)], buttonRadius: 5.5,
            pills: [CGPoint(x: 38, y: 142), CGPoint(x: 54, y: 142)],
            dots: [CGPoint(x: 70, y: 148), CGPoint(x: 74.5, y: 143.5), CGPoint(x: 79, y: 139), CGPoint(x: 83.5, y: 134.5), CGPoint(x: 88, y: 130)]),
        .gameBoyColor: HandheldSpec(
            height: 150, radius: 9, bottomTrailingRadius: 9,
            bodies: [CGRect(x: 0, y: 0, width: 100, height: 150)],
            bezels: [CGRect(x: 8, y: 6, width: 84, height: 68)], screens: [CGRect(x: 18, y: 13, width: 64, height: 54)],
            stripe: CGRect(x: 8, y: 76, width: 84, height: 2), label: CGPoint(x: 50, y: 83),
            dpad: CGPoint(x: 26, y: 106), dpadArm: 6.5,
            buttons: [CGPoint(x: 80, y: 98), CGPoint(x: 67, y: 106)], buttonRadius: 5,
            pills: [CGPoint(x: 38, y: 134), CGPoint(x: 54, y: 134)],
            dots: [CGPoint(x: 74, y: 138), CGPoint(x: 78, y: 134), CGPoint(x: 82, y: 130)]),
        .advance: HandheldSpec(
            height: 56, radius: 14, bottomTrailingRadius: 14,
            bodies: [CGRect(x: 0, y: 0, width: 100, height: 56)],
            bezels: [CGRect(x: 25, y: 7, width: 50, height: 42)], screens: [CGRect(x: 29, y: 13, width: 42, height: 30)],
            stripe: CGRect(x: 25, y: 50, width: 50, height: 1.5), label: nil,
            dpad: CGPoint(x: 12, y: 26), dpadArm: 5,
            buttons: [CGPoint(x: 89, y: 22), CGPoint(x: 81, y: 30)], buttonRadius: 4,
            pills: [CGPoint(x: 12, y: 44), CGPoint(x: 88, y: 44)],
            dots: []),
        .clamshell: HandheldSpec(
            height: 109, radius: 5, bottomTrailingRadius: 5,
            bodies: [CGRect(x: 0, y: 0, width: 100, height: 52), CGRect(x: 0, y: 57, width: 100, height: 52)],
            bezels: [CGRect(x: 20, y: 4, width: 60, height: 45), CGRect(x: 20, y: 60, width: 60, height: 45)], screens: [CGRect(x: 24, y: 7, width: 52, height: 39), CGRect(x: 24, y: 63, width: 52, height: 39)],
            stripe: CGRect(x: 0, y: 52, width: 100, height: 5), label: nil,
            dpad: CGPoint(x: 10, y: 83), dpadArm: 4.5,
            buttons: [CGPoint(x: 91, y: 78), CGPoint(x: 86, y: 86)], buttonRadius: 3.8,
            pills: [],
            dots: [CGPoint(x: 8, y: 18), CGPoint(x: 8, y: 22), CGPoint(x: 8, y: 26), CGPoint(x: 92, y: 18), CGPoint(x: 92, y: 22), CGPoint(x: 92, y: 26)]),
        .psp: HandheldSpec(
            height: 41, radius: 12, bottomTrailingRadius: 12,
            bodies: [CGRect(x: 0, y: 0, width: 100, height: 41)],
            bezels: [CGRect(x: 21, y: 3.5, width: 58, height: 34)], screens: [CGRect(x: 23.5, y: 6, width: 53, height: 29)],
            stripe: CGRect(x: 21, y: 38.5, width: 58, height: 1), label: nil,
            dpad: CGPoint(x: 10.5, y: 17), dpadArm: 4.2,
            buttons: [CGPoint(x: 89, y: 11.5), CGPoint(x: 86, y: 17), CGPoint(x: 92, y: 17), CGPoint(x: 89, y: 22.5)], buttonRadius: 2.6,
            pills: [CGPoint(x: 84, y: 32), CGPoint(x: 92, y: 32)],
            dots: [CGPoint(x: 8, y: 8), CGPoint(x: 11, y: 8), CGPoint(x: 14, y: 8)]),
        .gameGear: HandheldSpec(
            height: 58, radius: 6, bottomTrailingRadius: 6,
            bodies: [CGRect(x: 0, y: 0, width: 100, height: 58)],
            bezels: [CGRect(x: 22, y: 5, width: 56, height: 48)], screens: [CGRect(x: 27, y: 10, width: 46, height: 38)],
            stripe: CGRect(x: 22, y: 54.5, width: 56, height: 1.5), label: nil,
            dpad: CGPoint(x: 11, y: 30), dpadArm: 5.5,
            buttons: [CGPoint(x: 86, y: 33), CGPoint(x: 93, y: 26)], buttonRadius: 3.5,
            pills: [CGPoint(x: 90, y: 12)],
            dots: [CGPoint(x: 88, y: 48), CGPoint(x: 91, y: 48), CGPoint(x: 94, y: 48)]),
        .lynx: HandheldSpec(
            height: 45, radius: 5, bottomTrailingRadius: 5,
            bodies: [CGRect(x: 0, y: 0, width: 100, height: 45)],
            bezels: [CGRect(x: 24, y: 5, width: 52, height: 35)], screens: [CGRect(x: 27, y: 8, width: 46, height: 29)],
            stripe: CGRect(x: 24, y: 41.5, width: 52, height: 1.5), label: nil,
            dpad: CGPoint(x: 11, y: 22), dpadArm: 5.5,
            buttons: [CGPoint(x: 86, y: 17), CGPoint(x: 92, y: 25)], buttonRadius: 4,
            pills: [CGPoint(x: 11, y: 7), CGPoint(x: 89, y: 7)],
            dots: [CGPoint(x: 8, y: 40), CGPoint(x: 11, y: 40), CGPoint(x: 14, y: 40)]),
        .wonderSwan: HandheldSpec(
            height: 62, radius: 10, bottomTrailingRadius: 10,
            bodies: [CGRect(x: 0, y: 0, width: 100, height: 62)],
            bezels: [CGRect(x: 25, y: 8, width: 50, height: 35)], screens: [CGRect(x: 28, y: 11.5, width: 44, height: 28.5)],
            stripe: CGRect(x: 25, y: 45, width: 50, height: 1.5), label: nil,
            dpad: CGPoint(x: 12, y: 31), dpadArm: 5,
            buttons: [CGPoint(x: 88, y: 26), CGPoint(x: 80, y: 33)], buttonRadius: 3.6,
            pills: [CGPoint(x: 88, y: 50)],
            dots: [CGPoint(x: 10, y: 52), CGPoint(x: 13, y: 52), CGPoint(x: 16, y: 52)]),
        .pocketColor: HandheldSpec(
            height: 170, radius: 10, bottomTrailingRadius: 10,
            bodies: [CGRect(x: 0, y: 0, width: 100, height: 170)],
            bezels: [CGRect(x: 10, y: 7, width: 80, height: 66)], screens: [CGRect(x: 22, y: 14, width: 56, height: 52)],
            stripe: CGRect(x: 10, y: 75, width: 80, height: 1.5), label: CGPoint(x: 50, y: 82),
            dpad: CGPoint(x: 30, y: 118), dpadArm: 6,
            buttons: [CGPoint(x: 76, y: 112), CGPoint(x: 66, y: 120)], buttonRadius: 4.5,
            pills: [CGPoint(x: 50, y: 148)],
            dots: [CGPoint(x: 44, y: 160), CGPoint(x: 50, y: 160), CGPoint(x: 56, y: 160)]),
        .mini: HandheldSpec(
            height: 128, radius: 22, bottomTrailingRadius: 22,
            bodies: [CGRect(x: 0, y: 0, width: 100, height: 128)],
            bezels: [CGRect(x: 14, y: 10, width: 72, height: 50)], screens: [CGRect(x: 21, y: 16, width: 58, height: 38)],
            stripe: CGRect(x: 14, y: 62, width: 72, height: 1.5), label: CGPoint(x: 50, y: 70),
            dpad: CGPoint(x: 28, y: 92), dpadArm: 6,
            buttons: [CGPoint(x: 74, y: 88), CGPoint(x: 66, y: 98)], buttonRadius: 4,
            pills: [CGPoint(x: 50, y: 116)],
            dots: []),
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
