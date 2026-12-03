// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// Neon is light, used for state: the wordmark, the OPEN sign, focus, now playing, selected. Never wallpaper.
/// Glow budget: two shadow layers (a tight bright core and a wide soft falloff, like real tube light), radius <= 18,
/// never inside scrolling cells unless focused or selected. Low Power Mode halves it; Reduce Transparency removes the halo.
enum GlowBudget {
    static var scale: CGFloat { ProcessInfo.processInfo.isLowPowerModeEnabled ? 0.5 : 1 }
}

struct NeonGlow: ViewModifier {
    let color: Color
    var radius: CGFloat = 12
    var strength: Double = 1
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let r = radius * GlowBudget.scale
        if reduceTransparency || strength <= 0 { content } else {
            content
                .shadow(color: color.opacity(0.8 * strength), radius: r * 0.25)
                .shadow(color: color.opacity(0.35 * strength), radius: r)
        }
    }
}

extension View {
    func neonGlow(_ color: Color, radius: CGFloat = 12, strength: Double = 1) -> some View { modifier(NeonGlow(color: color, radius: radius, strength: strength)) }
}

/// Neon lettering: a hot tube colour with a near-white core where the gas is brightest, and glow falloff around it.
struct NeonText: View {
    let text: String
    var color: Color = Palette.pink
    var font: Font = PFont.wordmark(44)
    var tracking: CGFloat = 0
    var glow: CGFloat = 16

    init(_ text: String, color: Color = Palette.pink, font: Font = PFont.wordmark(44), tracking: CGFloat = 0, glow: CGFloat = 16) {
        self.text = text; self.color = color; self.font = font; self.tracking = tracking; self.glow = glow
    }

    var body: some View {
        Text(text).font(font).tracking(tracking)
            .foregroundStyle(LinearGradient(colors: [Color.white.opacity(0.92), color, color], startPoint: .top, endPoint: .bottom))
            .neonGlow(color, radius: glow)
            .lineLimit(1).minimumScaleFactor(0.5)
    }
}

/// Outline-only tube around a shape (used on the OPEN sign).
struct NeonTube<S: InsettableShape>: View {
    let shape: S
    var color: Color = Palette.cyan
    var width: CGFloat = 2.5
    var glow: CGFloat = 10
    var body: some View { shape.strokeBorder(color, lineWidth: width).neonGlow(color, radius: glow) }
}

/// Small status pill (READY, WAITING, AWAY, ms). Flat; only a lit pill (ready/live) gets colour.
struct NeonBadge: View {
    let text: String
    var color: Color = Palette.mint
    var lit = true
    var body: some View {
        Text(text).font(PFont.label(9)).tracking(0.6)
            .foregroundStyle(lit ? color : Palette.textMuted)
            .padding(.horizontal, 9 * ten).padding(.vertical, 4 * ten)
            .background(Capsule().fill(lit ? color.opacity(0.14) : Palette.boothHi))
            .accessibilityLabel(text.capitalized)
    }
}
