// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The one place Parlor asks for money for packs: what each pack adds, one price, the optional free pack, restore, Player Won,
// and the honest note that all of it is optional. Packs are touch-skin colourways, so this exists on iPhone and iPad.
//
#if os(iOS)
import MillerSuite
import StoreKit
import SwiftUI

enum PackCopy {
    /// Nine store locales live in Resources/Localizable.xcstrings (same wording as the other apps' paywalls).
    static var supportNote: String {
        String(localized: "pack.supportNote", defaultValue: "Paid features are completely optional. Parlor is one of more than 24 apps maintained by one person in his spare time, and they don't earn enough to live on. Your support funds new features and the fixes each new device and software update requires. If you find Parlor useful, it is appreciated, and the free app stays free either way.")
    }
}

struct PackView: View {
    @State private var store = PackStore.shared
    @State private var confirmClaim: PackID?

    var body: some View {
        List {
            ParlorSection("Colour packs", tint: Palette.pink) {
                Text("Every system, skin and feature in Parlor stays free. A pack only adds new colourways for the touch controls. One purchase, yours on every device signed in to your Apple Account. No subscription.")
                    .font(PFont.callout).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true)
                ForEach(PackID.allCases) { pack in packRow(pack) }
            } footer: {
                if store.entitlements.canClaimFree { Text("Choose one pack to keep for free. You can do this once, and it can't be changed afterwards.") }
            }
            if !store.suiteProducts.isEmpty {
                ParlorSection("Player Won", tint: Palette.violet) {
                    Text("A subscription that unlocks every pack in Parlor and in the other Player Won games while it lasts. Packs you bought or chose stay yours if you stop.")
                        .font(PFont.callout).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true)
                    if store.grantsNeonClub { Label("Includes Neon Club benefits in Parlor", systemImage: "checkmark.seal").font(PFont.callout).foregroundStyle(Palette.mint) }
                    ForEach(store.suiteProducts, id: \.id) { product in
                        Button { Task { await store.buySuite(product) } } label: { ParlorRow(title: product.displayName, subtitle: product.description, symbol: "star", tint: Palette.violet, value: product.displayPrice) }
                            .disabled(store.isWorking)
                    }
                    Text(SuiteCopy.subscriptionOnly).font(PFont.caption).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true)
                }
            }
            ParlorSection("About paying", tint: Palette.cyan) {
                Text(PackCopy.supportNote).font(PFont.callout).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("PackSupportNote")
                Button { Task { await store.restore() } } label: { ParlorRow(title: "Restore purchases", symbol: "arrow.clockwise", tint: Palette.cyan) }
                    .disabled(store.isWorking).accessibilityIdentifier("PackRestoreButton")
                if let message = store.message { Text(message).font(PFont.caption).foregroundStyle(Palette.textMuted) }
            }
        }
        .parlorList().parlorRows()
        .navigationTitle("Packs")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.refresh() }
        .confirmationDialog("Keep this pack for free?", isPresented: Binding(get: { confirmClaim != nil }, set: { if !$0 { confirmClaim = nil } }), titleVisibility: .visible) {
            if let pack = confirmClaim { Button("Keep \(pack.title) for free") { store.claimFree(pack) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("You get one free pack. It is final once chosen.") }
    }

    @ViewBuilder
    private func packRow(_ pack: PackID) -> some View {
        let source = store.entitlements.source(of: pack)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                ForEach(BuiltInSkins.packPalettes.filter { pack.paletteKeys.contains($0.key) }, id: \.key) { p in
                    Circle().fill(Color(skinHex: p.pressed)).frame(width: 22, height: 22)
                        .overlay(Circle().strokeBorder(Palette.line, lineWidth: 1))
                        .accessibilityHidden(true)
                }
                Spacer()
            }
            Text(pack.title).font(PFont.body).foregroundStyle(Palette.text)
            Text(pack.blurb).font(PFont.caption).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true)
            switch source {
            case .purchased: Label("Unlocked", systemImage: "checkmark.circle.fill").font(PFont.callout).foregroundStyle(Palette.mint)
            case .freeClaim: Label("Unlocked: your free pack", systemImage: "gift.fill").font(PFont.callout).foregroundStyle(Palette.mint)
            case .suite: Label("Unlocked with Player Won", systemImage: "star.fill").font(PFont.callout).foregroundStyle(Palette.mint)
            case nil:
                HStack {
                    Button { Task { await store.buy(pack) } } label: { Text(buyTitle(pack)) }
                        .buttonStyle(.parlor(.primary, compact: true)).disabled(store.isWorking || store.products[pack] == nil)
                        .accessibilityIdentifier("PackBuy.\(pack.rawValue)")
                    if store.entitlements.canClaimFree {
                        Button("Keep free") { confirmClaim = pack }.buttonStyle(.parlor(.secondary, compact: true))
                            .accessibilityIdentifier("PackClaim.\(pack.rawValue)")
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("Pack.\(pack.rawValue)")
    }

    private func buyTitle(_ pack: PackID) -> String {
        store.products[pack].map { "Unlock for \($0.displayPrice)" } ?? "Unlock"
    }
}

/// The pack screen as a sheet (from a locked skin in the picker).
struct PackSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            PackView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .parlorScreen(tint: Palette.pink, floor: false)
    }
}

extension Color {
    /// `#RRGGBB` or `#RRGGBBAA` skin colours (alpha ignored: a swatch is opaque).
    init(skinHex h: String) {
        let v = UInt32(h.dropFirst().prefix(6), radix: 16) ?? 0
        self.init(hex: v)
    }
}
#endif
