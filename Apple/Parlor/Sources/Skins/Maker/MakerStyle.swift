// SPDX-License-Identifier: AGPL-3.0-or-later
#if os(iOS)
import SwiftUI
import UIKit

/// Look of the editor chrome. Everything the maker draws for itself goes through here, so adopting the new
/// design system later is a change to this file. No yellow or gold.
enum MakerStyle {
    static let accent = Theme.cyan
    static let guide = Theme.pink
    static let panel = Theme.panel
    static let canvasBackdrop = Theme.bg
    static let uiAccent = UIColor(Theme.cyan)
    static let uiGuide = UIColor(Theme.pink)
    static let radius: CGFloat = 12

    /// Colour swatches offered for fills and backgrounds (hex without alpha).
    static let swatches = ["#0F1115", "#1B1F2A", "#2B2F3A", "#4B5266", "#E9E6E1", "#FFFFFF",
                           "#6C9BFF", "#4FD8B8", "#E4685D", "#FF3D99", "#9A6BFF", "#2EE5FF", "#06232B", "#3A1B5C"]
}

struct MakerChip: ViewModifier {
    var selected = false
    func body(content: Content) -> some View {
        content.font(.footnote.weight(.semibold)).padding(.horizontal, 12).frame(minHeight: 44)
            .background(selected ? MakerStyle.accent.opacity(0.25) : Color.white.opacity(0.08), in: Capsule())
            .overlay(Capsule().strokeBorder(selected ? MakerStyle.accent : .clear, lineWidth: 1.5))
            .foregroundStyle(.white)
    }
}
extension View { func makerChip(selected: Bool = false) -> some View { modifier(MakerChip(selected: selected)) } }

extension Color {
    /// `#RRGGBBAA` for the skin format.
    var skinHex: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        func h(_ v: CGFloat) -> String { String(format: "%02X", Int((max(0, min(1, v)) * 255).rounded())) }
        return "#" + h(r) + h(g) + h(b) + (a < 0.999 ? h(a) : "")
    }
    init(skinHex: String) { self = RGBA.color(skinHex) }
}
#endif

#if os(iOS)
extension RGBA {
    var hex: String {
        func h(_ v: Double) -> String { String(format: "%02X", Int((max(0, min(1, v)) * 255).rounded())) }
        return "#" + h(r) + h(g) + h(b) + (a < 0.999 ? h(a) : "")
    }
}
#endif
