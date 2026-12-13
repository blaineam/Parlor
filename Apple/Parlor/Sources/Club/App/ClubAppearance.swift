// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

extension Color {
    init(clubHex v: UInt32) { self.init(hex: v) }
}

/// Resolves the active Neon Club theme for drawing. Reads `ClubStore` (observable) so views redraw when membership changes, and the
/// saved choice (`@AppStorage(ClubThemes.defaultsKey)` in the view) so they redraw when it changes.
@MainActor enum ClubAppearance {
    static func theme(id: String) -> ClubTheme? {
        ClubThemes.active(id: id.isEmpty ? nil : id, entitlement: ClubStore.shared.entitlement)
    }
}

/// Settings > Neon Club > Look: pick a wall theme, cabinet and handheld colours and neon accent as one set. Locked rows open the club screen.
struct ClubThemePicker: View {
    @AppStorage(ClubThemes.defaultsKey) private var chosen = ""
    @State private var club = ClubStore.shared
    @State private var showClub = false

    var body: some View {
        ParlorSection(String(localized: "Look", table: "Club"), tint: Palette.pink) {
            row(id: "", name: String(localized: "Standard", table: "Club"), swatch: [Palette.navy, Palette.ink, Palette.pink], locked: false)
            ForEach(ClubThemes.all) { t in
                row(id: t.id, name: t.name, swatch: [Color(clubHex: t.wallTop), Color(clubHex: t.handheldBody), Color(clubHex: t.accent)], locked: !club.canApplyCosmetic(id: t.id))
            }
        } footer: {
            Text("Wall theme, cabinet and handheld colours and a neon accent, set together. They apply while you are a member; your choice is kept if membership ends.", tableName: "Club")
        }
        .sheet(isPresented: $showClub) { NavigationStack { ClubView() }.parlorSheetStyle() }
    }

    private func row(id: String, name: String, swatch: [Color], locked: Bool) -> some View {
        Button { if locked { showClub = true } else { chosen = id } } label: {
            HStack(spacing: 12) {
                HStack(spacing: 0) { ForEach(0..<swatch.count, id: \.self) { Rectangle().fill(swatch[$0]) } }
                    .frame(width: 54, height: 28).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
                    .accessibilityHidden(true)
                Text(name).font(PFont.body).foregroundStyle(Palette.text)
                Spacer()
                if locked { Image(systemName: "lock").foregroundStyle(Palette.textMuted) }
                else if chosen == id { Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.pink) }
            }
        }
        .accessibilityAddTraits(chosen == id ? .isSelected : [])
    }
}
