// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// Parlor palette: deep navy night, neon tubes (hot pink, cyan, electric red, violet, mint) and warm white.
/// HARD RULE: no yellow, gold or amber anywhere.
enum Palette {
    // Night
    static let ink = Color(hex: 0x0B0720)       // deepest background
    static let navy = Color(hex: 0x120B2E)      // screen background
    static let booth = Color(hex: 0x1C1245)     // panels / booth leather
    static let boothHi = Color(hex: 0x2A1C66)   // raised panel, strokes
    static let line = Color(hex: 0x3B2C8A)      // hairlines on panels

    // Neon
    static let pink = Color(hex: 0xFF4D9D)
    static let cyan = Color(hex: 0x2EE6FF)
    static let red = Color(hex: 0xFF3B4E)
    static let violet = Color(hex: 0x9A6BFF)
    static let mint = Color(hex: 0x3DFFB0)
    static let sky = Color(hex: 0x4DB8FF)
    static let lilac = Color(hex: 0xD9C9FF)
    static let cream = Color(hex: 0xFFF3EA)     // warm white (very low saturation; never yellowish)

    // Text (all >= 4.5:1 on `navy`/`booth`)
    static let text = cream
    static let textMuted = Color(hex: 0xB9AEE6)   // 8.6:1 on navy
    static let textFaint = Color(hex: 0x9588CC)   // 5.6:1 on navy; captions only
    /// Text-safe versions of the darker accents.
    static let violetText = Color(hex: 0xB595FF)

    static let floor = LinearGradient(colors: [navy, ink], startPoint: .top, endPoint: .bottom)
    static let boothLeather = LinearGradient(colors: [boothHi, booth], startPoint: .top, endPoint: .bottom)
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}

/// Source-compat shim for code written against the first `Theme` enum. New code uses `Palette`.
enum Theme {
    static let bg = Palette.navy
    static let panel = Palette.booth
    static let pink = Palette.pink
    static let cyan = Palette.cyan
    static let mint = Palette.mint
    static let violet = Palette.violet
}

// MARK: - System colours (extension point)

/// Neon identity for each game system. This is the ONE place that maps a system id to a colour/glyph,
/// so a system registry (`SystemRegistry`) can plug in by overriding `SystemStyle.resolver`.
/// Colours come from the family-tag palette in BRAND.md; they never encode a console maker's colours.
struct SystemStyle: Sendable {
    let color: Color
    /// Name of a family glyph in Glyphs.xcassets (shape only, never a console silhouette).
    let glyph: String

    nonisolated(unsafe) static var resolver: (String) -> SystemStyle? = { id in table[id] }

    static func of(_ id: String) -> SystemStyle { resolver(id) ?? fallback(id) }

    private static let shapes = ["circle", "square", "triangle", "diamond", "hexagon", "pill", "star", "arch"]
    private static let tints: [Color] = [Palette.red, Palette.cyan, Palette.violet, Palette.pink, Palette.sky, Palette.mint, Palette.lilac, Palette.cream]

    /// Unknown systems get a stable shape/colour from their id, so new cores look intentional on day one.
    private static func fallback(_ id: String) -> SystemStyle {
        var h: UInt32 = 5381
        for b in id.utf8 { h = h &* 33 &+ UInt32(b) }
        let i = Int(h % 8)
        return SystemStyle(color: tints[i], glyph: "glyph-family-\(shapes[i])")
    }

    private static let table: [String: SystemStyle] = [
        "nes": .init(color: Palette.red, glyph: "glyph-family-circle"),
        "snes": .init(color: Palette.violet, glyph: "glyph-family-triangle"),
        "gb": .init(color: Palette.mint, glyph: "glyph-family-pill"),
        "gbc": .init(color: Palette.pink, glyph: "glyph-family-diamond"),
        "gba": .init(color: Palette.sky, glyph: "glyph-family-hexagon"),
        "atari2600": .init(color: Palette.lilac, glyph: "glyph-family-star"),
        "atari7800": .init(color: Palette.cyan, glyph: "glyph-family-square"),
        "lynx": .init(color: Palette.mint, glyph: "glyph-family-arch"),
        "pce": .init(color: Palette.pink, glyph: "glyph-family-star"),
        "genesis": .init(color: Palette.cyan, glyph: "glyph-family-hexagon"),
        "sms": .init(color: Palette.red, glyph: "glyph-family-square"),
        "gg": .init(color: Palette.violet, glyph: "glyph-family-pill"),
        "psx": .init(color: Palette.sky, glyph: "glyph-family-circle"),
        "parlor": .init(color: Palette.pink, glyph: "glyph-family-star"),
    ]
}

extension GameSystem {
    /// Neon colour for chips, cabinet side art and rows. Prefer this over `color` (which is hue-derived and can land on amber).
    var neon: Color { SystemStyle.of(id).color }
    var neonGlyph: String { SystemStyle.of(id).glyph }
}
