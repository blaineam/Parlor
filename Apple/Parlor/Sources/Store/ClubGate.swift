// SPDX-License-Identifier: AGPL-3.0-or-later
//
// How a locked control looks and where it leads: dimmed, a small NEON CLUB chip with a lock, and a tap opens the club screen.
// Nothing is hidden, so a free player can always see what exists. Open (member or grandfathered) shows the control untouched.
//
import SwiftUI

struct ClubChip: View {
    var body: some View {
        Label("NEON CLUB", systemImage: "lock.fill")
            .font(PFont.label()).tracking(1.5).foregroundStyle(Palette.pink)
            .padding(.horizontal, 8 * ten).padding(.vertical, 3 * ten)
            .background(Palette.pink.opacity(0.14), in: Capsule())
            .overlay(Capsule().strokeBorder(Palette.pink.opacity(0.6), lineWidth: 1))
            .accessibilityHidden(true)
    }
}

private struct ClubLock: ViewModifier {
    let feature: ClubFeature
    let what: String
    @State private var show = false

    func body(content: Content) -> some View {
        if ClubStore.shared.allows(feature) {
            content
        } else {
            // The chip sits beside the control, never over its value.
            HStack(spacing: 8) {
                content.opacity(0.55).allowsHitTesting(false)
                ClubChip()
            }
                .overlay {
                    Button { show = true } label: { Color.clear.contentShape(Rectangle()) }
                        #if os(tvOS)
                        .buttonStyle(FocusLiftStyle())
                        #else
                        .buttonStyle(.plain)
                        #endif
                        .accessibilityLabel("\(what), a Neon Club feature")
                        .accessibilityHint("Opens the Neon Club")
                        .accessibilityAddTraits(.isButton)
                }
                .sheet(isPresented: $show) { ClubSheet() }
        }
    }
}

extension View {
    /// Dims the control and sends a tap to the Neon Club screen unless the club (or an early install) has it open.
    func clubLocked(_ feature: ClubFeature, _ what: String) -> some View { modifier(ClubLock(feature: feature, what: what)) }
}

/// Which skins a player may use. Built-in skins that are not in a pack are the free look; pack skins need their pack (or the club);
/// skins the player made or imported are Neon Club (kept by early installs). Saved choices are never deleted, only not used.
@MainActor
enum SkinAccess {
    static func allows(_ skin: Skin) -> Bool {
        guard PackStore.shared.entitlements.allowsSkin(id: skin.id) else { return false }
        return skin.origin == .builtIn || ClubStore.shared.isOpen
    }
}
