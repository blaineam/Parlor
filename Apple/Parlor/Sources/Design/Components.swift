// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// Design intent: chrome recedes. Flat surfaces on three elevations, hairline edges, one corner system (`Metrics`),
// system rounded type, native switches. Colour appears only to say something: selected (pink), focus (cyan), ready (mint), danger (red).

// MARK: - Buttons

/// Pill button. Primary = cream fill (calm, highest contrast); secondary = outline; quiet = text; danger = red text.
/// Press = spring scale + haptic; tvOS focus = cyan ring.
struct ParlorButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, danger, quiet }
    var kind: Kind = .primary
    var tint: Color = Palette.mint   // accepted for call-site compatibility; colour comes from `kind`
    var compact = false

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, kind: kind, compact: compact) }

    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        let kind: Kind
        let compact: Bool
        @Environment(\.isEnabled) private var enabled
        @Environment(\.isFocused) private var focused
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let shape = Capsule()
            configuration.label
                .font(PFont.callout.weight(.semibold))
                .foregroundStyle(kind == .primary ? Palette.ink : (kind == .danger ? Palette.red : Palette.text))
                .padding(.horizontal, (compact ? 16 : 24) * ten).padding(.vertical, (compact ? 8 : 13) * ten)
                .frame(minHeight: (compact ? 36 : 48) * ten)
                .background(kind == .primary ? Palette.cream : (kind == .quiet ? Color.clear : Palette.boothHi.opacity(0.6)), in: shape)
                .overlay(shape.strokeBorder(kind == .secondary || kind == .danger ? Palette.line : .clear, lineWidth: 1))
                .overlay(shape.strokeBorder(Palette.cyan, lineWidth: focused ? 3 : 0).padding(-4))
                .opacity(enabled ? 1 : 0.4)
                .scaleEffect(configuration.isPressed ? 0.96 : (focused ? 1.04 : 1))
                .animation(reduceMotion ? .easeOut(duration: 0.12) : Motion.press, value: configuration.isPressed)
                .animation(reduceMotion ? nil : Motion.press, value: focused)
                .contentShape(shape)
                #if os(iOS)
                .onChange(of: configuration.isPressed) { _, p in if p { Feedback.play(.tap) } }
                #endif
        }
    }
}
extension ButtonStyle where Self == ParlorButtonStyle {
    static func parlor(_ kind: ParlorButtonStyle.Kind = .primary, tint: Color = Palette.mint, compact: Bool = false) -> ParlorButtonStyle { ParlorButtonStyle(kind: kind, tint: tint, compact: compact) }
}

/// Round icon button for headers and toolbars: quiet surface, symbol in cream; accent only when `tint` says state.
struct IconButtonStyle: ButtonStyle {
    var tint: Color = Palette.text
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16 * ten, weight: .semibold, design: .rounded))
            .foregroundStyle(tint)
            .frame(width: 40 * ten, height: 40 * ten)
            .background(Circle().fill(Palette.booth))
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(Motion.press, value: configuration.isPressed)
            .contentShape(Circle())
    }
}
extension ButtonStyle where Self == IconButtonStyle {
    static func parlorIcon(_ tint: Color = Palette.text) -> IconButtonStyle { IconButtonStyle(tint: tint == Palette.pink || tint == Palette.mint || tint == Palette.cyan ? tint : Palette.text) }
}

// MARK: - Chips

/// Filter chip. Selected = pink text and fill with a shared-geometry highlight that slides between chips; idle = quiet surface.
/// `color` adds a small dot (system identity), never the whole chip.
struct NeonChip: View {
    let title: String
    var color: Color = Palette.pink
    var glyph: String?
    var dot = false
    var selected = false
    var namespace: Namespace.ID?
    var action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: { Feedback.play(.select); action() }) {
            HStack(spacing: 6) {
                if dot { Circle().fill(color).frame(width: 7, height: 7) }
                Text(title).font(PFont.callout).lineLimit(1)
            }
            .foregroundStyle(selected ? Palette.text : Palette.textMuted)
            .padding(.horizontal, 14 * ten).padding(.vertical, 8 * ten)
            .background {
                ZStack {
                    Capsule().fill(Palette.booth)
                    if selected {
                        if let namespace { Capsule().fill(Palette.pink.opacity(0.22)).overlay(Capsule().strokeBorder(Palette.pink, lineWidth: 1.5)).matchedGeometryEffect(id: "chip.sel", in: namespace) }
                        else { Capsule().fill(Palette.pink.opacity(0.22)).overlay(Capsule().strokeBorder(Palette.pink, lineWidth: 1.5)) }
                    }
                }
            }
            .frame(minHeight: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(FocusLiftStyle())
        .animation(reduceMotion ? .easeOut(duration: 0.12) : Motion.press, value: selected)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// List-row button style: cyan focus ring on tvOS instead of the system's white card; flat otherwise.
struct ParlorRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Inner(configuration: configuration) }
    private struct Inner: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var focused
        var body: some View {
            configuration.label
                .padding(.horizontal, focused ? 6 : 0)
                .background(RoundedRectangle(cornerRadius: Metrics.rSmall, style: .continuous).fill(Palette.cyan.opacity(focused ? 0.16 : 0)))
                .overlay(RoundedRectangle(cornerRadius: Metrics.rSmall, style: .continuous).strokeBorder(Palette.cyan, lineWidth: focused ? 3 : 0))
                .opacity(configuration.isPressed ? 0.7 : 1)
                #if os(tvOS)
                .focusEffectDisabled()
                #endif
        }
    }
}

extension View {
    /// Button style for rows inside a parlor List: cyan focus ring on tvOS, plain elsewhere.
    func parlorRows() -> some View {
        #if os(tvOS)
        return buttonStyle(ParlorRowStyle())
        #else
        return buttonStyle(.plain)
        #endif
    }
}

/// Press/focus feedback for custom-drawn buttons (cabinets, cards): dip on press, lift and cyan ring on focus (tvOS).
struct FocusLiftStyle: ButtonStyle {
    var lift: CGFloat = 1.06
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
                #if os(tvOS)
                .focusEffectDisabled()
                #endif
        }
    }
}

// MARK: - Cards, sections, rows

extension View {
    /// Surface card: one elevation up from the wall, hairline edge.
    func parlorCard(tint: Color = Palette.line, radius: CGFloat = Metrics.rCard, padding: CGFloat = 14) -> some View {
        self.padding(padding * ten)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Palette.booth))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Palette.line.opacity(0.6), lineWidth: 1))
    }

    /// List row surface; applied by `ParlorSection`.
    func parlorRowBackground() -> some View {
        listRowBackground(Palette.booth).hideRowSeparator()
            .listRowInsets(EdgeInsets(top: Metrics.rowV * ten, leading: Metrics.rowH * ten, bottom: Metrics.rowV * ten, trailing: Metrics.rowH * ten))
    }
}

/// Section with a quiet small-caps label (no rule, no colour).
struct ParlorSection<Content: View, Footer: View>: View {
    let title: String
    var tint: Color = Palette.pink
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    var body: some View {
        Section {
            content.parlorRowBackground()
        } header: {
            Text(title.uppercased()).font(PFont.label(10)).tracking(0.8).foregroundStyle(Palette.textMuted)
                .textCase(nil).padding(.top, 6).padding(.bottom, 2).accessibilityAddTraits(.isHeader)
        } footer: {
            footer.font(PFont.caption).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
        }
    }
}
extension ParlorSection where Footer == EmptyView {
    init(_ title: String, tint: Color = Palette.pink, @ViewBuilder content: () -> Content) { self.init(title: title, tint: tint, content: content, footer: { EmptyView() }) }
}
extension ParlorSection {
    init(_ title: String, tint: Color = Palette.pink, @ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) { self.init(title: title, tint: tint, content: content, footer: footer) }
}

/// Settings-style row: monochrome symbol, title, optional subtitle and value. (Red only for destructive rows.)
struct ParlorRow: View {
    let title: String
    var subtitle: String?
    var symbol: String?
    var glyph: String?
    var tint: Color = Palette.cyan
    var value: String?

    var body: some View {
        let icon = tint == Palette.red ? Palette.red : Palette.textMuted
        HStack(spacing: 12 * ten) {
            if let glyph { Image(glyph).renderingMode(.template).resizable().scaledToFit().frame(width: 22 * ten, height: 22 * ten).foregroundStyle(icon).accessibilityHidden(true) }
            else if let symbol { Image(systemName: symbol).font(.system(size: 17 * ten, weight: .regular)).foregroundStyle(icon).frame(width: 26 * ten).accessibilityHidden(true) }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(PFont.body).foregroundStyle(tint == Palette.red ? Palette.red : Palette.text)
                if let subtitle { Text(subtitle).font(PFont.caption).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 8)
            if let value { Text(value).font(PFont.callout).foregroundStyle(Palette.textMuted).monospacedDigit() }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Toggle

/// The platform's own switch, tinted mint (on = live, like a lit lamp). Same control and haptics as the system.
struct ParlorToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration).toggleStyle(.automatic).tint(Palette.mint)
    }
}
extension ToggleStyle where Self == ParlorToggleStyle {
    static var parlor: ParlorToggleStyle { ParlorToggleStyle() }
}

// MARK: - Headers, empty states, toasts

/// Screen header: big title and a muted line. Typography only.
struct ScreenHeader: View {
    let title: String
    var subtitle: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(PFont.display).foregroundStyle(Palette.text)
            if let subtitle { Text(subtitle).font(PFont.callout).foregroundStyle(Palette.textMuted) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }
}

/// Empty state: a quiet glyph, one line, one sentence, one action.
struct EmptyState: View {
    let glyph: String
    let title: String
    let message: String
    var tint: Color = Palette.cyan
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 12 * ten) {
            Image(glyph).renderingMode(.template).resizable().scaledToFit().frame(width: 44 * ten, height: 44 * ten).foregroundStyle(Palette.textFaint).accessibilityHidden(true)
            Text(title).font(PFont.title).multilineTextAlignment(.center)
            Text(message).font(PFont.body).foregroundStyle(Palette.textMuted).multilineTextAlignment(.center).frame(maxWidth: 420)
            if let actionTitle, let action { Button(actionTitle, action: action).buttonStyle(.parlor()).padding(.top, 6) }
        }
        .padding(28 * ten).frame(maxWidth: .infinity)
    }
}

/// Short message pill: solid surface, hairline, no glow (legible with Reduce Transparency).
struct ParlorToast: View {
    let text: String
    var symbol: String?
    var tint: Color = Palette.cyan
    var body: some View {
        HStack(spacing: 8) {
            if let symbol { Image(systemName: symbol).foregroundStyle(Palette.textMuted) }
            Text(text).font(PFont.callout).foregroundStyle(Palette.text).lineLimit(3)
        }
        .padding(.horizontal, 16 * ten).padding(.vertical, 11 * ten)
        .background(Capsule().fill(Palette.boothHi))
        .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

extension View {
    func parlorToast(_ text: Binding<String?>, symbol: String? = nil, tint: Color = Palette.cyan, edge: VerticalEdge = .bottom) -> some View { modifier(ToastModifier(text: text, symbol: symbol, edge: edge)) }
}
private struct ToastModifier: ViewModifier {
    @Binding var text: String?
    let symbol: String?
    let edge: VerticalEdge
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content.overlay(alignment: edge == .top ? .top : .bottom) {
            if let t = text {
                ParlorToast(text: t, symbol: symbol)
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


// MARK: - Notices

/// A calm message for things that went wrong or need a word: one short wrapped summary, and the raw text behind a "Details"
/// disclosure (selectable where the platform allows). Never red; red is for destructive actions only.
struct ParlorNotice: View {
    let summary: String
    var details: String?
    var symbol = "info.circle"
    var tint: Color = Palette.pink
    @State private var open = false

    /// Short text shows as is; long or multi-line raw text becomes a one-line summary plus Details.
    init(_ raw: String, summary: String? = nil, symbol: String = "info.circle", tint: Color = Palette.pink) {
        let oneLine = raw.split(separator: "\n").first.map(String.init) ?? raw
        if let summary { self.summary = summary; self.details = raw }
        else if raw.count <= 90 && !raw.contains("\n") { self.summary = raw; self.details = nil }
        else { self.summary = String(oneLine.prefix(80)).trimmingCharacters(in: .whitespaces) + "…"; self.details = raw }
        self.symbol = symbol; self.tint = tint
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8 * ten) {
            HStack(alignment: .firstTextBaseline, spacing: 10 * ten) {
                Image(systemName: symbol).font(PFont.callout).foregroundStyle(tint).accessibilityHidden(true)
                Text(summary).font(PFont.callout).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            if let details {
                #if os(tvOS)
                Text(details).font(PFont.caption).foregroundStyle(Palette.textMuted).lineLimit(6)
                #else
                Button { withAnimation(.easeOut(duration: 0.15)) { open.toggle() } } label: {
                    HStack(spacing: 4) { Text("Details"); Image(systemName: "chevron.right").rotationEffect(.degrees(open ? 90 : 0)) }
                        .font(PFont.caption).foregroundStyle(Palette.cyan)
                }.buttonStyle(.plain)
                if open {
                    Text(details).font(PFont.mono).foregroundStyle(Palette.textMuted).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10).background(RoundedRectangle(cornerRadius: Metrics.rSmall, style: .continuous).fill(Palette.ink))
                }
                #endif
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}
