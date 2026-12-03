// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// Original pizza-slice mark: warm-white cheese, red pepperoni, crust arc. No yellow.
struct PizzaSlice: View {
    var color: Color = Palette.red
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                SliceShape().fill(LinearGradient(colors: [Palette.cream, Palette.lilac], startPoint: .top, endPoint: .bottom))
                SliceShape().stroke(Palette.ink.opacity(0.5), lineWidth: max(1, w * 0.04))
                Circle().fill(color).frame(width: w * 0.2).position(x: w * 0.38, y: h * 0.3)
                Circle().fill(color).frame(width: w * 0.17).position(x: w * 0.64, y: h * 0.38)
                Circle().fill(color).frame(width: w * 0.15).position(x: w * 0.5, y: h * 0.62)
                // crust
                Capsule().fill(Palette.pink).frame(width: w * 0.92, height: h * 0.16).position(x: w * 0.5, y: h * 0.1)
            }
        }
        .aspectRatio(0.9, contentMode: .fit)
        .accessibilityHidden(true)
    }
    private struct SliceShape: Shape {
        func path(in r: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: r.minX + r.width * 0.04, y: r.minY + r.height * 0.1))
            p.addLine(to: CGPoint(x: r.maxX - r.width * 0.04, y: r.minY + r.height * 0.1))
            p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
            p.closeSubpath()
            return p
        }
    }
}

/// Round player token: initial on a player-colour disc (P1 coral, P2 teal, P3 violet, P4 pink, as in the icon).
struct Avatar: View {
    let name: String
    let slot: Int
    var size: CGFloat = 44
    static let colors: [Color] = [Palette.red, Palette.cyan, Palette.violet, Palette.pink]
    var color: Color { Self.colors[slot % 4] }
    var body: some View {
        ZStack {
            Circle().fill(color)
            Circle().strokeBorder(.white.opacity(0.5), lineWidth: 1.5)
            Text(String(name.trimmingCharacters(in: .whitespaces).first.map(String.init)?.uppercased() ?? "?"))
                .font(.system(size: size * 0.46, weight: .black, design: .rounded)).foregroundStyle(Palette.ink)
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// Text field with a booth-leather fill and lit edge on focus. Works on all platforms.
struct ParlorFieldStyle: ViewModifier {
    var tint: Color = Palette.cyan
    func body(content: Content) -> some View {
        #if os(tvOS)
        content.font(PFont.body)
        #else
        content.textFieldStyle(.plain).font(PFont.body)
            .padding(.horizontal, 14).padding(.vertical, 11)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.ink))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(tint.opacity(0.6), lineWidth: 1.5))
        #endif
    }
}
extension View { func parlorField(_ tint: Color = Palette.cyan) -> some View { modifier(ParlorFieldStyle(tint: tint)) } }
