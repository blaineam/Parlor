// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Buttons

/// Arcade push-button: flat neon face with a darker lip underneath that squashes on press. tvOS: grows and glows on focus.
struct ParlorButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, danger, quiet }
    var kind: Kind = .primary
    var tint: Color = Palette.mint
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, kind: kind, tint: kind == .danger ? Palette.red : tint, compact: compact)
    }

    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        let kind: Kind
        let tint: Color
        let compact: Bool
        @Environment(\.isEnabled) private var enabled
        @Environment(\.isFocused) private var focused
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let pressed = configuration.isPressed
            let filled = kind == .primary || kind == .danger
            let lip: CGFloat = pressed ? 0 : (compact ? 3 : 4)
            configuration.label
                .font(PFont.callout)
                .foregroundStyle(filled ? Palette.ink : (kind == .quiet ? Palette.text : tint))
                .padding(.horizontal, (compact ? 14 : 22) * ten).padding(.vertical, (compact ? 8 : 13) * ten)
                .frame(minHeight: (compact ? 36 : 48) * ten)
                .background {
                    ZStack {
                        if filled {
                            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(tint.opacity(0.55)).offset(y: lip)
                            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(LinearGradient(colors: [tint, tint.opacity(0.85)], startPoint: .top, endPoint: .bottom))
                        } else if kind == .secondary {
                            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(tint.opacity(0.12))
                            RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(tint, lineWidth: 2)
                        } else {
                            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.booth)
                        }
                    }
                }
                .offset(y: pressed ? (compact ? 3 : 4) : 0)
                .opacity(enabled ? 1 : 0.4)
                .scaleEffect(focused ? 1.06 : 1)
                .modifier(NeonGlow(color: tint, radius: 14, strength: focused ? 1 : (filled && enabled ? 0.35 : 0)))
                .animation(reduceMotion ? nil : Motion.press, value: pressed)
                .animation(reduceMotion ? nil : Motion.press, value: focused)
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .sensoryFeedbackIfAvailable(pressed)
        }
    }
}

private extension View {
    @ViewBuilder func sensoryFeedbackIfAvailable(_ pressed: Bool) -> some View {
        #if os(iOS)
        self.onChange(of: pressed) { _, p in if p { Feedback.play(.tap) } }
        #else
        self
        #endif
    }
}

extension ButtonStyle where Self == ParlorButtonStyle {
    static func parlor(_ kind: ParlorButtonStyle.Kind = .primary, tint: Color = Palette.mint, compact: Bool = false) -> ParlorButtonStyle {
        ParlorButtonStyle(kind: kind, tint: tint, compact: compact)
    }
}

/// Round icon button for toolbars and headers.
struct IconButtonStyle: ButtonStyle {
    var tint: Color = Palette.cyan
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17 * ten, weight: .bold, design: .rounded))
            .foregroundStyle(tint)
            .frame(width: 40 * ten, height: 40 * ten)
            .background(Circle().fill(Palette.booth))
            .overlay(Circle().strokeBorder(tint.opacity(configuration.isPressed ? 1 : 0.55), lineWidth: 1.5))
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .contentShape(Circle())
    }
}
extension ButtonStyle where Self == IconButtonStyle {
    static func parlorIcon(_ tint: Color = Palette.cyan) -> IconButtonStyle { IconButtonStyle(tint: tint) }
}

// MARK: - Chips

/// Filter chip. Selected = lit tube (tinted fill, ink text); idle = dim outline. Always >= 44pt tall hit area.
struct NeonChip: View {
    let title: String
    var color: Color = Palette.violet
    var glyph: String?
    var selected = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let glyph { Image(glyph).renderingMode(.template).resizable().scaledToFit().frame(width: 15 * ten, height: 15 * ten) }
                Text(title).font(PFont.caption).lineLimit(1)
            }
            .foregroundStyle(selected ? Palette.ink : Palette.text)
            .padding(.horizontal, 13 * ten).padding(.vertical, 8 * ten)
            .background(Capsule().fill(selected ? color : Palette.booth))
            .overlay(Capsule().strokeBorder(selected ? color : color.opacity(0.55), lineWidth: 1.5))
            .modifier(NeonGlow(color: color, radius: 9, strength: selected ? 0.6 : 0))
            .frame(minHeight: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(FocusLiftStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// List-row button style: tinted outline and glow on focus (tvOS) instead of the system's white card; flat otherwise.
struct ParlorRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Inner(configuration: configuration) }
    private struct Inner: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var focused
        var body: some View {
            configuration.label
                .padding(.horizontal, focused ? 6 : 0)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.cyan.opacity(focused ? 0.18 : 0)))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.cyan, lineWidth: focused ? 3 : 0))
                .opacity(configuration.isPressed ? 0.7 : 1)
                #if os(tvOS)
                .focusEffectDisabled()
                #endif
        }
    }
}

extension View {
    /// Button style for rows inside a parlor List: on tvOS the parlor focus ring, elsewhere plain.
    func parlorRows() -> some View {
        #if os(tvOS)
        return buttonStyle(ParlorRowStyle())
        #else
        return buttonStyle(.plain)
        #endif
    }
}

/// Plain press/focus feedback for custom-drawn buttons: tiny lift on focus (tvOS), dip on press.
struct FocusLiftStyle: ButtonStyle {
    var lift: CGFloat = 1.08
    func makeBody(configuration: Configuration) -> some View { Inner(configuration: configuration, lift: lift) }
    private struct Inner: View {
        let configuration: ButtonStyleConfiguration
        let lift: CGFloat
        @Environment(\.isFocused) private var focused
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        var body: some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.96 : (focused ? lift : 1))
                .animation(reduceMotion ? nil : Motion.press, value: focused)
                .animation(reduceMotion ? nil : Motion.press, value: configuration.isPressed)
        }
    }
}

// MARK: - Cards, sections, rows

extension View {
    /// Booth-leather panel with a thin lit edge.
    func parlorCard(tint: Color = Palette.line, radius: CGFloat = 18, padding: CGFloat = 14) -> some View {
        self.padding(padding * ten)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Palette.boothLeather))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(tint.opacity(0.7), lineWidth: 1))
    }

    /// List row surface; apply to the rows of a `ParlorSection`.
    func parlorRowBackground() -> some View {
        listRowBackground(
            Rectangle().fill(Palette.booth.opacity(0.92))
                .overlay(alignment: .bottom) { Rectangle().fill(Palette.line.opacity(0.5)).frame(height: 0.5) }
        )
        .hideRowSeparator()
    }
}

/// Section with an arcade-font header and a short neon rule. Use inside List/Form.
struct ParlorSection<Content: View, Footer: View>: View {
    let title: String
    var tint: Color = Palette.pink
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    var body: some View {
        Section {
            content.parlorRowBackground()
        } header: {
            HStack(spacing: 10) {
                Text(title.uppercased()).font(PFont.arcade(10)).tracking(1).foregroundStyle(tint).neonGlow(tint, radius: 6, strength: 0.6).lineLimit(1).minimumScaleFactor(0.6)
                Rectangle().fill(LinearGradient(colors: [tint.opacity(0.6), .clear], startPoint: .leading, endPoint: .trailing)).frame(height: 1.5)
            }
            .textCase(nil).padding(.top, 6)
            .accessibilityAddTraits(.isHeader)
        } footer: {
            footer.font(PFont.caption).foregroundStyle(Palette.textMuted)
        }
    }
}
extension ParlorSection where Footer == EmptyView {
    init(_ title: String, tint: Color = Palette.pink, @ViewBuilder content: () -> Content) {
        self.init(title: title, tint: tint, content: content, footer: { EmptyView() })
    }
}
extension ParlorSection {
    init(_ title: String, tint: Color = Palette.pink, @ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.init(title: title, tint: tint, content: content, footer: footer)
    }
}

/// Settings-style row: tinted glyph tile, title, subtitle, optional trailing value.
struct ParlorRow: View {
    let title: String
    var subtitle: String?
    var symbol: String?
    var glyph: String?
    var tint: Color = Palette.cyan
    var value: String?

    var body: some View {
        HStack(spacing: 12 * ten) {
            if symbol != nil || glyph != nil {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.opacity(0.16))
                    RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(tint.opacity(0.6), lineWidth: 1)
                    if let glyph { Image(glyph).renderingMode(.template).resizable().scaledToFit().padding(7).foregroundStyle(tint) }
                    else if let symbol { Image(systemName: symbol).font(.system(size: 15 * ten, weight: .semibold)).foregroundStyle(tint) }
                }
                .frame(width: 34 * ten, height: 34 * ten).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(PFont.body).foregroundStyle(Palette.text)
                if let subtitle { Text(subtitle).font(PFont.caption).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 8)
            if let value { Text(value).font(PFont.callout).foregroundStyle(Palette.textMuted).monospacedDigit() }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Toggle

/// Tube-light switch: dark track, glowing tube when on.
struct ParlorToggleStyle: ToggleStyle {
    var tint: Color = Palette.mint
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle(); Feedback.play(.select) } label: {
            HStack(spacing: 12) {
                configuration.label.font(PFont.body).foregroundStyle(Palette.text).frame(maxWidth: .infinity, alignment: .leading)
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule().fill(configuration.isOn ? tint.opacity(0.22) : Palette.ink)
                    Capsule().strokeBorder(configuration.isOn ? tint : Palette.line, lineWidth: 2)
                    Circle().fill(configuration.isOn ? tint : Palette.textFaint).frame(width: 20 * ten, height: 20 * ten).padding(3)
                }
                .frame(width: 52 * ten, height: 28 * ten)
                .modifier(NeonGlow(color: tint, radius: 8, strength: configuration.isOn ? 0.6 : 0))
                .animation(.easeOut(duration: 0.15), value: configuration.isOn)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(FocusLiftStyle(lift: 1.02))
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}
extension ToggleStyle where Self == ParlorToggleStyle {
    static var parlor: ParlorToggleStyle { ParlorToggleStyle() }
}

// MARK: - Headers, empty states, toasts

/// Marquee header: a theatre sign board with bulbs and neon lettering. `compact` is the in-list variant.
struct MarqueeHeader: View {
    let title: String
    var subtitle: String?
    var tint: Color = Palette.pink
    var accent: Color = Palette.cyan
    var flicker = true
    @ScaledMetric private var pad = 16.0

    var body: some View {
        VStack(spacing: 6) {
            NeonText(title, color: tint, font: PFont.sign(30 * ten), glow: 14, flicker: flicker)
            if let subtitle { Text(subtitle).font(PFont.caption).foregroundStyle(Palette.textMuted).multilineTextAlignment(.center) }
        }
        .padding(.horizontal, pad * 1.4).padding(.vertical, pad)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Palette.ink.opacity(0.85)))
        .overlay(BulbBorder(color: tint, alt: accent))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Theatre bulbs around a rounded rectangle. One Canvas, no animation.
struct BulbBorder: View {
    var color: Color = Palette.pink
    var alt: Color = Palette.cyan
    var radius: CGFloat = 22
    var body: some View {
        Canvas { ctx, size in
            let r = radius, inset: CGFloat = 5, step: CGFloat = 16
            let rect = CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset)
            var path = Path(roundedRect: rect, cornerRadius: r)
            ctx.stroke(path, with: .color(color.opacity(0.35)), lineWidth: 1)
            path = Path(roundedRect: rect, cornerRadius: r)
            let perimeter = 2 * (rect.width + rect.height) - (8 - 2 * .pi) * r
            let n = max(8, Int(perimeter / step))
            for i in 0..<n {
                let p = path.trimmedPath(from: CGFloat(i) / CGFloat(n), to: CGFloat(i) / CGFloat(n) + 0.0001).currentPoint ?? .zero
                let c = i % 2 == 0 ? color : alt
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9)), with: .color(c.opacity(0.25)))
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5)), with: .color(c))
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 1, y: p.y - 1.5, width: 1.6, height: 1.6)), with: .color(.white.opacity(0.9)))
            }
        }
        .allowsHitTesting(false)
    }
}

/// Empty state: glyph in a neon ring, a line of sign lettering, one sentence, one action.
struct EmptyState: View {
    let glyph: String
    let title: String
    let message: String
    var tint: Color = Palette.cyan
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 14 * ten) {
            ZStack {
                Circle().strokeBorder(tint, lineWidth: 3).frame(width: 96 * ten, height: 96 * ten).neonGlow(tint, radius: 12)
                Image(glyph).renderingMode(.template).resizable().scaledToFit().frame(width: 48 * ten, height: 48 * ten).foregroundStyle(tint)
            }
            .accessibilityHidden(true)
            Text(title).font(PFont.title).multilineTextAlignment(.center)
            Text(message).font(PFont.body).foregroundStyle(Palette.textMuted).multilineTextAlignment(.center).frame(maxWidth: 420)
            if let actionTitle, let action { Button(actionTitle, action: action).buttonStyle(.parlor(tint: tint)).padding(.top, 4) }
        }
        .padding(28 * ten)
        .frame(maxWidth: .infinity)
    }
}

/// Short message pill. Solid (no material) so it stays legible with Reduce Transparency.
struct ParlorToast: View {
    let text: String
    var symbol: String?
    var tint: Color = Palette.cyan
    var body: some View {
        HStack(spacing: 8) {
            if let symbol { Image(systemName: symbol).foregroundStyle(tint) }
            Text(text).font(PFont.callout).foregroundStyle(Palette.text).lineLimit(3)
        }
        .padding(.horizontal, 16 * ten).padding(.vertical, 11 * ten)
        .background(Capsule().fill(Palette.ink))
        .overlay(Capsule().strokeBorder(tint, lineWidth: 1.5))
        .neonGlow(tint, radius: 10, strength: 0.7)
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// Shows `text` as a toast near the bottom for a few seconds (VoiceOver announces it).
    func parlorToast(_ text: Binding<String?>, symbol: String? = "sparkles", tint: Color = Palette.cyan, edge: VerticalEdge = .bottom) -> some View {
        modifier(ToastModifier(text: text, symbol: symbol, tint: tint, edge: edge))
    }
}
private struct ToastModifier: ViewModifier {
    @Binding var text: String?
    let symbol: String?
    let tint: Color
    let edge: VerticalEdge
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content.overlay(alignment: edge == .top ? .top : .bottom) {
            if let t = text {
                ParlorToast(text: t, symbol: symbol, tint: tint)
                    .padding(edge == .top ? .top : .bottom, 24).padding(.horizontal, 16)
                    .transition(reduceMotion ? .opacity : .move(edge: edge == .top ? .top : .bottom).combined(with: .opacity))
                    .task(id: t) {
                        Feedback.play(.success)
                        #if canImport(UIKit)
                        UIAccessibility.post(notification: .announcement, argument: t)
                        #endif
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                        if text == t { withAnimation { text = nil } }
                    }
            }
        }
        .animation(Motion.state(reduceMotion), value: text)
    }
}
