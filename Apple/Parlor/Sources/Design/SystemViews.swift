// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// Extension points for how systems are presented. These are deliberately neutral placeholders (a colour dot and a name);
/// `parlor-systems-identity` replaces the bodies (media-format badges, era colour stories, shelf headers) in `Design/Systems/`
/// and may register a media-format frame for cabinet screens through `SystemPresentation.mediaFrame`.
enum SystemPresentation {
    /// Optional frame drawn around a game's cover inside the cabinet/cover card (e.g. a cartridge or disc sleeve). Return nil for the default.
    nonisolated(unsafe) static var mediaFrame: (@MainActor (Game, AnyView) -> AnyView?)?
}

/// Small system identity mark for rows and tags.
struct SystemBadge: View {
    let system: GameSystem
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(system.neon).frame(width: 7, height: 7)
            Text(system.short).font(PFont.caption).foregroundStyle(Palette.textMuted)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Filter chip for a system.
struct SystemChip: View {
    let system: GameSystem
    var selected: Bool
    var namespace: Namespace.ID?
    var action: () -> Void
    var body: some View { NeonChip(title: system.short, color: system.neon, dot: true, selected: selected, namespace: namespace, action: action) }
}

/// Header above a system's row of games (Shelves layout, sidebar sections).
struct SystemShelfHeader: View {
    let system: GameSystem
    let count: Int
    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(system.neon).frame(width: 9, height: 9)
            Text(system.name).font(PFont.headline).foregroundStyle(Palette.text)
            Text("\(count)").font(PFont.mono).foregroundStyle(Palette.textMuted)
        }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }
}
