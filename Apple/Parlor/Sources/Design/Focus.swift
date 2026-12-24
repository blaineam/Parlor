// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

// One focus language for Apple TV. Every focusable control in Parlor draws focus the same way, so you can always tell where you are:
//   lift     the control grows a little,
//   ring     a thick cyan outline that is visible on any background,
//   glow     a soft cyan halo around it,
//   contrast anything that was cream-on-dark becomes dark-on-cream while focused (never light text on a light highlight).
// The system's own white focus card is turned off everywhere (`.focusEffectDisabled()`), because it paints white behind cream text.
// Mac and iPhone/iPad do not use focus; these helpers are no-ops there.

enum ParlorFocus {
    static let ring = Palette.cyan
    static let ringWidth: CGFloat = 4
    static let glowRadius: CGFloat = 22
    static let glowOpacity = 0.6
    static let lift: CGFloat = 1.06

    /// The colour pair a focused control uses for its fill and its text. Always far apart in lightness.
    struct Pair: Equatable { var fill: Color; var text: Color }
    static let lit = Pair(fill: Palette.cream, text: Palette.ink)
    static let litDanger = Pair(fill: Palette.cream, text: Color(hex: 0xB01E30))
    /// Row surface while focused: one elevation up from the row, cream text stays readable on it.
    static let rowLit = Pair(fill: Palette.boothHi, text: Palette.text)
}

/// Ring + glow + lift for any shape. Draw it last so the ring sits over the control's own fill.
struct ParlorFocusEffect<S: InsettableShape>: ViewModifier {
    let focused: Bool
    let shape: S
    var lift: CGFloat = ParlorFocus.lift
    var ringInset: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(shape.strokeBorder(ParlorFocus.ring, lineWidth: ParlorFocus.ringWidth).padding(-ringInset).opacity(focused ? 1 : 0))
            .shadow(color: ParlorFocus.ring.opacity(focused ? ParlorFocus.glowOpacity : 0), radius: focused ? ParlorFocus.glowRadius : 0)
            .scaleEffect(focused ? lift : 1)
            .animation(reduceMotion ? nil : Motion.press, value: focused)
            #if DEBUG && os(tvOS)
            .modifier(FocusProbe(focused: focused))   // UI tests read focus from the accessibility tree (hasFocus is unreliable on custom buttons)
            #endif
    }
}

extension View {
    /// The shared focus look (lift, ring, glow). `focused` comes from `@Environment(\.isFocused)` inside the control.
    func parlorFocusEffect<S: InsettableShape>(_ focused: Bool, in shape: S, lift: CGFloat = ParlorFocus.lift, ringInset: CGFloat = 0) -> some View {
        modifier(ParlorFocusEffect(focused: focused, shape: shape, lift: lift, ringInset: ringInset))
    }

    /// Turns the system focus card off on tvOS (it paints white behind cream text). No-op elsewhere.
    func parlorNoSystemFocus() -> some View {
        #if os(tvOS)
        return focusEffectDisabled()
        #else
        return self
        #endif
    }

    /// Marks a region as one focus section: the focus engine may jump into it from anywhere in line with it (up, down, left, right),
    /// not only from a control straight above or beside. No-op off tvOS.
    func parlorFocusSection() -> some View {
        #if os(tvOS)
        return focusSection()
        #else
        return self
        #endif
    }
}

// MARK: - Text the remote can reach (Apple TV)

/// On Apple TV a page scrolls only to follow focus, so text with nothing to press near it can never be read. `parlorReadable()` lets such a
/// card take focus (cyan outline, no lift: it is not a button). No-op elsewhere.
#if os(tvOS)
private struct ReadableModifier: ViewModifier {
    let radius: CGFloat
    func body(content: Content) -> some View { Outline(radius: radius) { content }.focusable().parlorNoSystemFocus() }
    private struct Outline<C: View>: View {
        let radius: CGFloat
        @ViewBuilder var content: C
        @Environment(\.isFocused) private var focused
        var body: some View { content.parlorFocusEffect(focused, in: RoundedRectangle(cornerRadius: radius, style: .continuous), lift: 1.0, ringInset: 3) }
    }
}
#endif
extension View {
    func parlorReadable(radius: CGFloat = Metrics.rCard) -> some View {
        #if os(tvOS)
        return modifier(ReadableModifier(radius: radius))
        #else
        return self
        #endif
    }
}

// MARK: - Remembering the last focused tile (Apple TV)

/// The library hands its `@FocusState` down here so every tile (shelf, wall, grid, list, continue row) reports focus to one place.
private struct TileFocusKey: EnvironmentKey { static let defaultValue: FocusState<UUID?>.Binding? = nil }
extension EnvironmentValues {
    var tileFocus: FocusState<UUID?>.Binding? { get { self[TileFocusKey.self] } set { self[TileFocusKey.self] = newValue } }
}

private struct TileFocusModifier: ViewModifier {
    let id: UUID
    @Environment(\.tileFocus) private var binding
    func body(content: Content) -> some View {
        if let binding { content.focused(binding, equals: id).accessibilityIdentifier("tile") } else { content.accessibilityIdentifier("tile") }
    }
}
extension View {
    /// Lets the library remember this tile as the last focused one (no-op where the library does not track focus).
    func tileFocus(_ id: UUID) -> some View { modifier(TileFocusModifier(id: id)) }
}

#if DEBUG && os(tvOS)
private struct FocusProbe: ViewModifier {
    let focused: Bool
    func body(content: Content) -> some View { focused ? AnyView(content.accessibilityValue("focused-probe")) : AnyView(content) }
}
#endif
