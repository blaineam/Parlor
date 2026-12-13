// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// The room at night: a deep navy wall with one faint pool of light from above. Nothing else; the content is the star.
struct ParlorBackdrop: View {
    var tint: Color = Palette.pink
    var floor = true   // kept for call-site compatibility; the backdrop has no floor texture any more
    @AppStorage(ClubThemes.defaultsKey) private var clubTheme = ""

    var body: some View {
        // A Neon Club wall theme replaces the navy wall and the glow colour, for members only.
        let theme = ClubAppearance.theme(id: clubTheme)
        ZStack {
            if let theme { LinearGradient(colors: [Color(clubHex: theme.wallTop), Color(clubHex: theme.wallBottom)], startPoint: .top, endPoint: .bottom) } else { Palette.floor }
            RadialGradient(colors: [(theme.map { Color(clubHex: $0.accent) } ?? tint).opacity(theme == nil ? 0.10 : 0.16), .clear], center: .top, startRadius: 0, endRadius: 420)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

extension View {
    /// Standard screen chrome: backdrop behind everything, dark scheme, cyan interactive tint, cream text.
    func parlorScreen(tint: Color = Palette.pink, floor: Bool = true) -> some View {
        background(ParlorBackdrop(tint: tint, floor: floor))
            .preferredColorScheme(.dark)
            .tint(Palette.cyan)
            .foregroundStyle(Palette.text)
    }

    /// List screens, one layout everywhere: hidden system background so the backdrop shows, cards in a centred readable column
    /// (the List itself respects every safe area, including the trailing inset on an iPhone Duo), one gap between cards,
    /// larger margins on Apple TV.
    func parlorList() -> some View {
        #if os(tvOS)
        // Apple TV: every row, switch and link draws focus the shared way (no system white card behind cream text).
        return padding(.horizontal, 40)
            .frame(maxWidth: Metrics.readable).frame(maxWidth: .infinity)
            .background(ParlorBackdrop(floor: false))
            .toggleStyle(.parlor).parlorRows()
        #elseif os(macOS)
        return scrollContentBackground(.hidden)
            .frame(maxWidth: Metrics.readable).frame(maxWidth: .infinity)
            .background(ParlorBackdrop(floor: false))
        #else
        return scrollContentBackground(.hidden)
            .listSectionSpacing(.custom(Metrics.sectionGap))
            .frame(maxWidth: Metrics.readable).frame(maxWidth: .infinity)
            .background(ParlorBackdrop(floor: false))
        #endif
    }

    /// `listRowSeparator(.hidden)` where it exists (not tvOS).
    func hideRowSeparator() -> some View {
        #if os(tvOS)
        return self
        #else
        return listRowSeparator(.hidden)
        #endif
    }

    /// Dark sheet.
    func parlorSheetStyle() -> some View {
        #if os(tvOS)
        // tvOS draws sheets translucent over the screen behind (cover art made the text unreadable): paint an opaque floor as well.
        return background(Palette.navy.ignoresSafeArea()).presentationBackground(Palette.navy)
        #else
        return presentationBackground(Palette.navy).presentationCornerRadius(Metrics.rSheet)
        #endif
    }
}
