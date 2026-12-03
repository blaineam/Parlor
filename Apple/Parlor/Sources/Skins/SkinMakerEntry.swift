// SPDX-License-Identifier: AGPL-3.0-or-later
#if os(iOS)
import SwiftUI

/// Extension point for the in-app skin editor. Shown inside the skin picker's "Skin" section.
/// The skin-maker branch replaces `body` with:
///     NavigationLink { SkinMakerView() } label: { ParlorRow(title: "Make a skin", symbol: "paintbrush.pointed", tint: Palette.cyan) }
/// It already looks right: a `ParlorRow` in a `ParlorSection`; build `SkinMakerView` with `parlorScreen()`, `parlorList()`, `NeonChip`, `.parlor` buttons.
struct SkinMakerEntryRow: View {
    var body: some View { EmptyView() }
}
#endif
