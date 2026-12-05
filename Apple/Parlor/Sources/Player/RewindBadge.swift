// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// "Rewinding" while a rewind button is held. A small capsule pinned to the top edge (the safe-area strip above the picture on a
/// phone, the bar row on Mac), never a veil over the game, and it does not take touches.
struct RewindBadge: View {
    let seconds: Double
    var body: some View {
        HStack(spacing: 6 * ten) {
            Image(systemName: "backward.fill").font(.system(size: 11 * ten, weight: .bold))
            Text(seconds >= 0.5 ? "Rewinding  \(String(format: "%.1f", seconds)) s" : "Rewinding").font(PFont.caption).monospacedDigit()
        }
        .foregroundStyle(Palette.text)
        .padding(.horizontal, 12 * ten).padding(.vertical, 6 * ten)
        .background(Capsule().fill(Palette.ink.opacity(0.78)))
        .overlay(Capsule().strokeBorder(Palette.cyan.opacity(0.8), lineWidth: 1))
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rewinding")
    }
}
