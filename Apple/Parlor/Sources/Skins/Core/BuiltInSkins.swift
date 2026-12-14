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

    /// Colourways sold in packs (`PackID.paletteKeys`). New content only: nothing that shipped free moved here. They reuse every layout,
    /// so a pack adds looks, never controls. Like the free ones, none uses yellow, gold or amber.
    static let packPalettes: [Palette] = [
        // Neon Tubes: dark and glowing
        .init(key: "cherry", name: "Cherry Cola", background: "#1A0A10", body: "#4A162699", pressed: "#FF5C7A", text: "#FFE9EE", stroke: "#FFFFFF22"),
        .init(key: "ultraviolet", name: "Ultraviolet", background: "#120A26", body: "#3A267099", pressed: "#B58CFF", text: "#F0E8FF", stroke: "#FFFFFF22"),
        .init(key: "seafoam", name: "Seafoam", background: "#04201C", body: "#0F5A4C99", pressed: "#5CFFD0", text: "#E0FFF6", stroke: "#8EF0DC33"),
        .init(key: "electric", name: "Electric Blue", background: "#061430", body: "#123C8099", pressed: "#4DB8FF", text: "#E4F2FF", stroke: "#FFFFFF22"),
        // Daylight: light backgrounds, dark lettering
        .init(key: "rose", name: "Rose Quartz", background: "#F4E6EA", body: "#FFFFFFB8", pressed: "#D6537A", text: "#3A2230", stroke: "#00000022"),
        .init(key: "sky", name: "Sky", background: "#E3EEF7", body: "#FFFFFFB8", pressed: "#3C86D6", text: "#1D2B3A", stroke: "#00000022"),
        .init(key: "mintleaf", name: "Mint Leaf", background: "#E2F1EA", body: "#FFFFFFB8", pressed: "#2FA37A", text: "#17342A", stroke: "#00000022"),
        .init(key: "lilac", name: "Lilac Mist", background: "#ECE6F6", body: "#FFFFFFB8", pressed: "#8057D6", text: "#2B2142", stroke: "#00000022"),
        // Pocket Plastics: translucent handheld shells
        .init(key: "grape", name: "Grape Clear", background: "#2A1B3F", body: "#6C4FA8AA", pressed: "#FF8BD2", text: "#FFF0FA", stroke: "#FFFFFF33"),
        .init(key: "ice", name: "Ice Clear", background: "#CFE3EE", body: "#FFFFFF99", pressed: "#1E88B8", text: "#0F2F3F", stroke: "#00000022"),
        .init(key: "smoke", name: "Smoke", background: "#1C1D22", body: "#55586499", pressed: "#8FF0E0", text: "#F2F4F8", stroke: "#FFFFFF22"),
        .init(key: "teal", name: "Atomic Teal", background: "#0A2E33", body: "#1D7C7F99", pressed: "#FF7A66", text: "#E8FFFD", stroke: "#FFFFFF33"),
    ]

    /// Every palette a skin can be generated from (free first).
    static var allPalettes: [Palette] { palettes + packPalettes }

    /// The classic skins (one per system, modelled on its own pad) come first, so they are what "Automatic" shows. The three
    /// palette skins keep their ids, so a saved choice still resolves.
    static let all: [Skin] = Classic.allCases.map { classic($0) } + allPalettes.flatMap { p in Family.allCases.map { skin(palette: p, family: $0) } }

    static func skin(id: String) -> Skin? { all.first { $0.id == id } }
    static func skins(for system: String) -> [Skin] { all.filter { $0.supports(system: system) } }

    /// The skin to use when the user has not picked one.
    static func defaultSkin(for system: String) -> Skin? { skins(for: system).first }
}
