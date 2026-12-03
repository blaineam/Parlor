// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// Glow budget: two shadow layers per glowing element, never more, never inside scrolling cells unless selected/focused.
/// Low Power Mode halves the radius; Reduce Transparency drops the outer halo entirely (solid tube only).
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
        if reduceTransparency || strength <= 0 {
            content
        } else {
            content
                .shadow(color: color.opacity(0.85 * strength), radius: r * 0.3)
                .shadow(color: color.opacity(0.5 * strength), radius: r)
        }
    }
}

extension View {
    /// Soft neon bloom around a bright shape or text. Keep `radius` <= 18 and avoid on large lists.
    func neonGlow(_ color: Color, radius: CGFloat = 12, strength: Double = 1) -> some View {
        modifier(NeonGlow(color: color, radius: radius, strength: strength))
    }
}

/// Neon-tube lettering: tinted-white core so it stays readable (WCAG AA against navy), coloured bloom around it.
struct NeonText: View {
    let text: String
    var color: Color = Palette.pink
    var font: Font = PFont.sign(34)
    var tracking: CGFloat = 1.5
    var glow: CGFloat = 14
    var flicker = false

    init(_ text: String, color: Color = Palette.pink, font: Font = PFont.sign(34), tracking: CGFloat = 1.5, glow: CGFloat = 14, flicker: Bool = false) {
        self.text = text; self.color = color; self.font = font; self.tracking = tracking; self.glow = glow; self.flicker = flicker
    }

    var body: some View {
        Text(text)
            .font(font).tracking(tracking)
            .foregroundStyle(LinearGradient(colors: [.white.opacity(0.95), color], startPoint: .top, endPoint: .bottom))
            .neonGlow(color, radius: glow)
            .neonFlicker(flicker)
            .lineLimit(1).minimumScaleFactor(0.5)
    }
}

/// Outline-only neon tube around any shape (e.g. around a card or an OPEN sign).
struct NeonTube<S: InsettableShape>: View {
    let shape: S
    var color: Color = Palette.cyan
    var width: CGFloat = 2.5
    var glow: CGFloat = 10
    var body: some View {
        shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.9), color, color], startPoint: .top, endPoint: .bottom), lineWidth: width)
            .neonGlow(color, radius: glow)
    }
}

/// Small pill sign, e.g. OPEN / LIVE / READY. Arcade face, glowing tube outline.
struct NeonBadge: View {
    let text: String
    var color: Color = Palette.mint
    var lit = true
    var body: some View {
        Text(text)
            .font(PFont.arcade(9)).tracking(1)
            .foregroundStyle(lit ? color : Palette.textFaint)
            .padding(.horizontal, 10 * ten).padding(.vertical, 6 * ten)
            .background(Capsule().fill(color.opacity(lit ? 0.14 : 0.04)))
            .overlay(Capsule().strokeBorder(lit ? color : Palette.line, lineWidth: 1.5))
            .modifier(NeonGlow(color: color, radius: 8, strength: lit ? 0.8 : 0))
            .accessibilityLabel(text.capitalized)
    }
}
