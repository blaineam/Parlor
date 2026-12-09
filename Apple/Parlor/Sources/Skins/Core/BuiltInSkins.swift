// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Original skins drawn by this project: plain geometry and button labels, no console or maker names or logos.
/// Layouts are generated per button family and palette, then exposed as ordinary `Skin` values.
enum BuiltInSkins {
    struct Palette {
        let key: String, name: String
        let background: String, body: String, pressed: String, text: String, stroke: String?
    }
    enum Family: String, CaseIterable {
        case twoButton, fourButton, shoulders, dualStick, keypad, flash
        case ngp, wswan, vb, pokemini, jaguar
        case pce, atari2600, atari7800, lynx, genesis6, genesis3, master, n64, psp, nds
        var systems: [String] {
            switch self {
            case .twoButton: ["nes", "gb", "gbc"]
            case .fourButton: ["snes", "uzebox"]
            case .shoulders: ["gba"]
            case .dualStick: ["psx"]
            case .keypad: ["chip8"]
            case .flash: ["flash"]
            case .pce: ["pce", "supergrafx"]
            case .ngp: ["ngpc"]
            case .wswan: ["wswan"]
            case .vb: ["vb"]
            case .pokemini: ["pokemini"]
            case .jaguar: ["jaguar"]
            case .atari2600: ["atari2600", "atari800"]
            case .atari7800: ["atari7800", "atari5200"]
            case .lynx: ["lynx"]
            case .genesis6, .genesis3: ["genesis"]
            case .master: ["sms", "gg", "sg1000"]
            case .n64: ["n64"]
            case .psp: ["psp"]
            case .nds: ["nds"]
            }
        }
        var hasShoulders: Bool { self != .twoButton }
        /// Shown after the palette name when one system has more than one layout.
        var suffix: String {
            switch self { case .genesis6: " 6-button"; case .genesis3: " 3-button"; default: "" }
        }
    }

    static let palettes: [Palette] = [
        .init(key: "slate", name: "Slate", background: "#0F1115", body: "#2B2F3A99", pressed: "#6C9BFF", text: "#E9ECF4", stroke: "#FFFFFF22"),
        .init(key: "paper", name: "Paper", background: "#E9E6E1", body: "#FFFFFFB8", pressed: "#E4685D", text: "#2A2724", stroke: "#00000022"),
        .init(key: "lagoon", name: "Lagoon", background: "#06232B", body: "#0E4A5599", pressed: "#4FD8B8", text: "#DDF7F1", stroke: "#8EF0DC33"),
    ]

    /// The classic skins (one per system, modelled on its own pad) come first, so they are what "Automatic" shows. The three
    /// palette skins keep their ids, so a saved choice still resolves.
    static let all: [Skin] = Classic.allCases.map { classic($0) } + palettes.flatMap { p in Family.allCases.map { skin(palette: p, family: $0) } }

    static func skin(id: String) -> Skin? { all.first { $0.id == id } }
    static func skins(for system: String) -> [Skin] { all.filter { $0.supports(system: system) } }

    /// The skin to use when the user has not picked one.
    static func defaultSkin(for system: String) -> Skin? { skins(for: system).first }
}
