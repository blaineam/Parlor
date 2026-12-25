// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// Player token: initial on a player-colour disc (P1 coral, P2 teal, P3 violet, P4 pink, as in the icon).
struct Avatar: View {
    let name: String
    let slot: Int
    var size: CGFloat = 44
    static let colors: [Color] = [Palette.red, Palette.cyan, Palette.violet, Palette.pink]
    var color: Color { Self.colors[slot % 4] }
    var body: some View {
        ZStack {
            Circle().fill(color)
            Text(String(name.trimmingCharacters(in: .whitespaces).first.map(String.init)?.uppercased() ?? "?"))
                .font(.system(size: size * 0.44, weight: .bold, design: .rounded)).foregroundStyle(Palette.ink)
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// Text field: flat inset surface, cyan edge only while editing. On Apple TV the system paints the focused field white, so its text turns dark.
struct ParlorFieldStyle: ViewModifier {
    var tint: Color = Palette.cyan
    #if os(tvOS)
    @FocusState private var focused: Bool
    #endif
    func body(content: Content) -> some View {
        #if os(tvOS)
        content.font(PFont.body).focused($focused).foregroundStyle(focused ? Palette.ink : Palette.text)
        #else
        content.textFieldStyle(.plain).font(PFont.body)
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: Metrics.rSmall, style: .continuous).fill(Palette.ink))
            .overlay(RoundedRectangle(cornerRadius: Metrics.rSmall, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        #endif
    }
}
/// Plain fields in a list row: only the Apple TV text colour from `ParlorFieldStyle`. No-op elsewhere.
#if os(tvOS)
private struct FieldTextModifier: ViewModifier {
    @FocusState private var focused: Bool
    func body(content: Content) -> some View { content.focused($focused).foregroundStyle(focused ? Palette.ink : Palette.text) }
}
#endif
extension View {
    func parlorFieldText() -> some View {
        #if os(tvOS)
        return modifier(FieldTextModifier())
        #else
        return self
        #endif
    }
}
extension View { func parlorField(_ tint: Color = Palette.cyan) -> some View { modifier(ParlorFieldStyle(tint: tint)) } }
