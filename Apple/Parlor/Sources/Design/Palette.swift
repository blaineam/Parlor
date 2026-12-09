// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// Parlor palette: deep navy night, neon tubes (hot pink, cyan, electric red, violet, mint) and warm white.
/// HARD RULE: no yellow, gold or amber anywhere.
enum Palette {
    // Night: three elevations only. Wall (ink) < surface (booth) < raised (boothHi). Hairline for edges.
    static let ink = Color(hex: 0x0B0A1A)       // window background
    static let navy = Color(hex: 0x100E26)      // screen background
    static let booth = Color(hex: 0x1A1738)     // cards, rows, sheets (one step up)
    static let boothHi = Color(hex: 0x262250)   // raised: pressed, selected rows
    static let line = Color(hex: 0x37336A)      // hairlines

    // Neon is state, not wallpaper:
    //   pink  = the brand and "this is selected / now playing"
    //   cyan  = focus and interactive tint
    //   mint  = ready, live, success
    //   red   = the OPEN sign and destructive actions only
    static let pink = Color(hex: 0xFF4D9D)
    static let cyan = Color(hex: 0x2EE6FF)
    static let red = Color(hex: 0xFF3B4E)
    static let mint = Color(hex: 0x3DFFB0)
    // System-tag hues (small dots and cabinet side art only; see SystemStyle)
    static let violet = Color(hex: 0x9A6BFF)
    static let sky = Color(hex: 0x4DB8FF)
    static let lilac = Color(hex: 0xD9C9FF)
    static let cream = Color(hex: 0xFFF3EA)     // warm white text (very low saturation; never yellowish)

    // Text (>= 4.5:1 on navy and booth)
    static let text = cream
    static let textMuted = Color(hex: 0xB4ABDC)   // 8.2:1 on navy
    static let textFaint = Color(hex: 0x9489C8)   // 5.5:1; captions only
    static let violetText = Color(hex: 0xB595FF)

    static let floor = LinearGradient(colors: [navy, ink], startPoint: .top, endPoint: .bottom)
    static let boothLeather = LinearGradient(colors: [booth, booth], startPoint: .top, endPoint: .bottom)
}

/// One radius, spacing and elevation system for every screen.
enum Metrics {
    static let rSmall: CGFloat = 10      // chips inner, thumbnails, fields
    static let rCard: CGFloat = 16       // cards, rows, cabinets
    static let rSheet: CGFloat = 24      // signs, sheets
    static let gutter: CGFloat = 16
    static let rowH: CGFloat = 16        // inside a card row, left and right
    static let rowV: CGFloat = 11        // inside a card row, top and bottom
    static let sectionGap: CGFloat = 22  // between cards
    /// Readable column on wide screens (iPad, Mac, Apple TV): content is centred and capped here.
    static var readable: CGFloat { ten > 1 ? 1100 : 700 }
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
        "atari5200": .init(color: Palette.pink, glyph: "glyph-family-hexagon"),
        "atari800": .init(color: Palette.sky, glyph: "glyph-family-square"),
        "gg": .init(color: Palette.violet, glyph: "glyph-family-pill"),
        "supergrafx": .init(color: Palette.pink, glyph: "glyph-family-hexagon"),
        "ngpc": .init(color: Palette.sky, glyph: "glyph-family-pill"),
        "wswan": .init(color: Palette.red, glyph: "glyph-family-arch"),
        "vb": .init(color: Palette.red, glyph: "glyph-family-diamond"),
        "pokemini": .init(color: Palette.cyan, glyph: "glyph-family-circle"),
        "jaguar": .init(color: Palette.red, glyph: "glyph-family-triangle"),
        "chip8": .init(color: Palette.mint, glyph: "glyph-family-square"),
        "flash": .init(color: Palette.violet, glyph: "glyph-family-pill"),
        "uzebox": .init(color: Palette.mint, glyph: "glyph-family-hexagon"),
        "sg1000": .init(color: Palette.pink, glyph: "glyph-family-square"),
        "psx": .init(color: Palette.sky, glyph: "glyph-family-circle"),
        "parlor": .init(color: Palette.pink, glyph: "glyph-family-star"),
    ]
}

extension GameSystem {
    /// Neon colour for chips, cabinet side art and rows. Prefer this over `color` (which is hue-derived and can land on amber).
    var neon: Color { SystemStyle.of(id).color }
    var neonGlyph: String { SystemStyle.of(id).glyph }
}
