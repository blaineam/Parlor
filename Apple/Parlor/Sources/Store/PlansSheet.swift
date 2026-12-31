// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The one place Parlor asks for money, opened from Settings, from any locked control and by the rare offer: the shared showcase screen on iPhone,
// iPad and Mac, and a screen made for the remote on Apple TV (PlansViewTV.swift). Everything that is free stays free and says so.
//
import MillerSuite
import SwiftUI

struct PlansSheet: View {
    /// The product behind the locked thing that was tapped, so the screen opens on it.
    var focus: String?
    @State private var store: PlansStore
    @Environment(\.dismiss) private var dismiss

    @MainActor init(focus: String? = nil, store: PlansStore? = nil) {
        self.focus = focus
        _store = State(initialValue: store ?? PlansStore())
    }

    var body: some View {
        #if os(tvOS)
        NavigationStack { PlansTVView(focus: focus, store: store) }
            .parlorScreen(tint: Palette.pink, floor: false)
        #else
        SuiteShowcaseView(store: store,
                          content: .neonParlor(thanks: store.isMember ? String(localized: "You're in the Neon Club. Thank you.") : nil, freePick: freePick),
                          style: .neonParlor, focus: focus) { bought in
            // After a pack the screen stays, because the rest is still for sale. The club or a bundle opens everything.
            if PackCatalog.pack(forProductID: bought) == nil { dismiss() }
        }
        .onAppear { PlansOffer.center.plansOpened() }
        #endif
    }

    #if !os(tvOS)
    private var freePick: SuiteShowcaseContent.FreePick? {
        let ids = store.freePickIDs
        guard !ids.isEmpty else { return nil }
        return .init(productIDs: ids, note: FreePackCopy.note, confirmation: FreePackCopy.confirmation, button: FreePackCopy.button) { [store] id in store.claimFree(id) }
    }
    #endif
}

/// The free color pack, in words both screens share.
enum FreePackCopy {
    static var note: String { String(localized: "One color pack is free. Pick your favorite.") }
    static var confirmation: String { String(localized: "You can keep one pack free, once. It can't be changed later.") }
    static func button(_ productID: String) -> String { String(localized: "Keep \(PackCatalog.pack(forProductID: productID)?.localizedTitle ?? "") free") }
}

/// One opening of the plans screen. Carried as a sheet item, so the product behind the locked thing that was tapped reaches the screen.
struct PlansRequest: Identifiable {
    var focus: String?
    var id: String { focus ?? "all" }
}
