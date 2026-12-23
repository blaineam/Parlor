// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The one place Parlor asks for money for packs: what each pack adds, one price, the optional free pack, restore, Player Won,
// and the honest note that all of it is optional. Packs are touch-skin colourways, so this exists on iPhone and iPad.
//
#if os(iOS)
import MillerSuite
import StoreKit
import SwiftUI

/// The store screen: a glowing neon sign, one card per pack with a live controller preview in each colourway, and Player Won
/// plan cards. Every price shown comes from StoreKit; the only arithmetic is the yearly saving (`PlanMath`).
struct PackView: View {
    @State private var store: PackStore
    @State private var confirmClaim: PackID?

    @MainActor init(store: PackStore? = nil) { _store = State(initialValue: store ?? PackStore.shared) }

    private var columns: [GridItem] { [GridItem(.adaptive(minimum: 330, maximum: 520), spacing: 16, alignment: .top)] }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                NeonSign()
                Text("Every system, skin and feature in Parlor stays free. A pack only adds new colourways for the touch controls. One purchase, yours on every device signed in to your Apple Account. No subscription.")
                    .font(PFont.callout).foregroundStyle(Palette.textMuted).multilineTextAlignment(.center)
                    .frame(maxWidth: 560)
                if store.entitlements.canClaimFree {
                    Label("Choose one pack to keep for free, once.", systemImage: "gift.fill")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.mint)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Palette.mint.opacity(0.12), in: Capsule())
                        .overlay(Capsule().strokeBorder(Palette.mint.opacity(0.5), lineWidth: 1))
                }
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(PackID.allCases) { pack in
                        PackCard(pack: pack, store: store, onClaim: { confirmClaim = pack })
                    }
                }
                if !store.suiteProducts.isEmpty { playerWon }
                aboutPaying
            }
            .padding(.horizontal, Metrics.gutter).padding(.vertical, 12)
            .frame(maxWidth: 1100).frame(maxWidth: .infinity)
        }
        .navigationTitle("Packs")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.refresh() }
        .onAppear { PlansOffer.center.plansOpened() }
        .confirmationDialog("Keep this pack for free?", isPresented: Binding(get: { confirmClaim != nil }, set: { if !$0 { confirmClaim = nil } }), titleVisibility: .visible) {
            if let pack = confirmClaim { Button("Keep \(pack.title) for free") { store.claimFree(pack) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("You get one free pack. It is final once chosen.") }
    }

    private var playerWon: some View {
        let groups = Dictionary(grouping: store.suiteProducts.filter { $0.subscription != nil }, by: \.displayName).sorted { $0.key < $1.key }
        return VStack(spacing: 14) {
            VStack(spacing: 6) {
                Text("PLAYER WON").font(.system(.title2, design: .rounded).weight(.heavy)).tracking(3)
                    .foregroundStyle(Palette.text).shadow(color: Palette.violet.opacity(0.8), radius: 10)
                    .accessibilityAddTraits(.isHeader)
                Text("A subscription that unlocks every pack in Parlor and in the other Player Won games while it lasts. Packs you bought or chose stay yours if you stop.")
                    .font(PFont.callout).foregroundStyle(Palette.textMuted).multilineTextAlignment(.center).frame(maxWidth: 560)
                if store.grantsNeonClub {
                    Label("Includes Neon Club benefits in Parlor", systemImage: "checkmark.seal.fill").font(PFont.callout).foregroundStyle(Palette.mint)
                }
            }
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(Array(groups.enumerated()), id: \.element.key) { index, group in
                    PlanCard(name: group.key, products: group.value, tint: index == 0 ? Palette.violet : Palette.pink, store: store)
                }
            }
            lifetimeCard
            Text(SuiteCopy.subscriptionOnly).font(PFont.caption).foregroundStyle(Palette.textMuted).multilineTextAlignment(.center).frame(maxWidth: 560)
        }
        .padding(.top, 8)
    }

    /// Ultimate Lifetime: one payment, no subscription. Shown only once the store returns the product.
    @ViewBuilder private var lifetimeCard: some View {
        if let product = store.suiteProducts.first(where: { SuiteProductID.parse($0.id)?.period == .lifetime }) {
            VStack(alignment: .leading, spacing: 10) {
                Text("ULTIMATE LIFETIME").font(.system(.headline, design: .rounded).weight(.heavy)).tracking(2)
                    .foregroundStyle(Palette.text).shadow(color: Palette.pink.opacity(0.8), radius: 8).accessibilityAddTraits(.isHeader)
                Text("One payment. Every app and game, for good.").font(PFont.callout).foregroundStyle(Palette.mint)
                Text(LocalizedStringKey(SuiteCopy.lifetimeNote)).font(PFont.caption).foregroundStyle(Palette.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Button { Task { await store.buySuite(product) } } label: {
                    Text("Buy for \(product.displayPrice)").frame(maxWidth: .infinity)
                }
                .buttonStyle(.parlor(.primary, tint: Palette.pink)).disabled(store.isWorking)
                .accessibilityIdentifier("PackLifetimeBuy")
            }
            .padding(16).frame(maxWidth: 560)
            .background(Palette.booth, in: RoundedRectangle(cornerRadius: Metrics.rSheet, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Metrics.rSheet, style: .continuous).strokeBorder(Palette.pink.opacity(0.55), lineWidth: 1.5))
            .accessibilityElement(children: .contain)
        }
    }

    private var aboutPaying: some View {
        VStack(spacing: 12) {
            Text(PackCopy.supportNote).font(PFont.callout).foregroundStyle(Palette.textMuted).multilineTextAlignment(.center)
                .frame(maxWidth: 560).accessibilityIdentifier("PackSupportNote")
            Button { Task { await store.restore() } } label: { Label("Restore purchases", systemImage: "arrow.clockwise") }
                .buttonStyle(.parlor(.secondary, compact: true))
                .disabled(store.isWorking).accessibilityIdentifier("PackRestoreButton")
            if SuiteOfferCode.isSupported {
                // Apple's own sheet: how a gifted offer code is claimed.
                Button { Task { await SuiteOfferCode.present() } } label: { Label("Redeem offer code", systemImage: "gift") }
                    .buttonStyle(.parlor(.secondary, compact: true))
                    .accessibilityIdentifier("PackRedeemButton")
            }
            if let message = store.message { Text(message).font(PFont.caption).foregroundStyle(Palette.textMuted).multilineTextAlignment(.center) }
            // Player Won is an auto-renewing subscription sold on this screen, so it carries the same legal links as the club screen.
            #if !os(tvOS)
            HStack(spacing: 18) {
                Link("Privacy Policy", destination: PackCopy.privacyURL)
                Link("Terms of Use", destination: PackCopy.termsURL)
            }
            .font(PFont.caption).foregroundStyle(Palette.cyan)
            #else
            Text("Privacy Policy: wemiller.com/privacy\nTerms of Use: apple.com/legal/internet-services/itunes/dev/stdeula")
                .font(PFont.caption).foregroundStyle(Palette.textFaint).multilineTextAlignment(.center)
            #endif
        }
        .padding(.top, 8).padding(.bottom, 24)
    }
}

// MARK: - Hero

/// The glowing sign at the top. The slow pulse stops when Reduce Motion is on.
private struct NeonSign: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bright = false

    var body: some View {
        VStack(spacing: 8) {
            Text("PARLOR")
                .font(.system(size: 54, weight: .black, design: .rounded)).minimumScaleFactor(0.5).lineLimit(1)
                .tracking(8).foregroundStyle(Palette.text)
                .shadow(color: Palette.pink.opacity(bright ? 0.95 : 0.6), radius: bright ? 22 : 10)
                .shadow(color: Palette.pink.opacity(0.55), radius: 4)
            HStack(spacing: 10) {
                Capsule().fill(Palette.cyan).frame(width: 28, height: 3).shadow(color: Palette.cyan, radius: 6)
                Text("COLOUR PACKS").font(.system(.subheadline, design: .rounded).weight(.bold)).tracking(4).foregroundStyle(Palette.cyan)
                    .shadow(color: Palette.cyan.opacity(bright ? 0.9 : 0.5), radius: bright ? 10 : 4)
                Capsule().fill(Palette.cyan).frame(width: 28, height: 3).shadow(color: Palette.cyan, radius: 6)
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 28)
        .background(
            EllipticalGradient(colors: [Palette.pink.opacity(0.22), Palette.violet.opacity(0.10), .clear], center: .center, startRadiusFraction: 0, endRadiusFraction: 1)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Parlor colour packs")
        .accessibilityAddTraits(.isHeader)
        .onAppear {
            guard !reduceMotion else { bright = true; return }
            withAnimation(.easeInOut(duration: 2.6).repeatForever(autoreverses: true)) { bright = true }
        }
    }
}

// MARK: - Pack card

private struct PackCard: View {
    let pack: PackID
    let store: PackStore
    let onClaim: () -> Void
    @State private var selected = 0

    private var palettes: [BuiltInSkins.Palette] {
        pack.paletteKeys.compactMap { key in BuiltInSkins.packPalettes.first { $0.key == key } }
    }
    private var tint: Color {
        switch pack { case .tubes: Palette.pink; case .daylight: Palette.sky; case .pocket: Palette.mint }
    }

    var body: some View {
        let source = store.entitlements.source(of: pack)
        VStack(alignment: .leading, spacing: 14) {
            Text(pack.title.uppercased()).font(.system(.headline, design: .rounded).weight(.heavy)).tracking(2)
                .foregroundStyle(Palette.text).shadow(color: tint.opacity(0.8), radius: 8).accessibilityAddTraits(.isHeader)
            if let palette = palettes[safe: selected] {
                ControllerPreview(palette: palette).id(palette.key)
                    .transition(.opacity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Preview of the \(palette.name) colourway")
            }
            HStack(spacing: 10) {
                ForEach(Array(palettes.enumerated()), id: \.element.key) { index, palette in
                    Button { withAnimation(.easeInOut(duration: 0.2)) { selected = index } } label: {
                        VStack(spacing: 4) {
                            Circle().fill(Color(skinHex: palette.pressed)).frame(width: 28, height: 28)
                                .overlay(Circle().strokeBorder(index == selected ? Palette.text : Palette.line, lineWidth: index == selected ? 2.5 : 1))
                                .shadow(color: index == selected ? Color(skinHex: palette.pressed).opacity(0.8) : .clear, radius: 6)
                            Text(palette.name).font(.caption2).foregroundStyle(index == selected ? Palette.text : Palette.textMuted)
                                .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity).frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(palette.name)
                    .accessibilityAddTraits(index == selected ? [.isSelected] : [])
                }
            }
            Text(pack.blurb).font(PFont.caption).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true)
            cta(source)
        }
        .padding(16)
        .background(Palette.booth, in: RoundedRectangle(cornerRadius: Metrics.rSheet, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Metrics.rSheet, style: .continuous).strokeBorder(tint.opacity(0.55), lineWidth: 1.5))
        .shadow(color: tint.opacity(0.22), radius: 14)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("Pack.\(pack.rawValue)")
    }

    @ViewBuilder
    private func cta(_ source: PackEntitlements.Source?) -> some View {
        switch source {
        case .purchased: Label("Unlocked", systemImage: "checkmark.circle.fill").font(PFont.callout).foregroundStyle(Palette.mint)
        case .freeClaim: Label("Unlocked: your free pack", systemImage: "gift.fill").font(PFont.callout).foregroundStyle(Palette.mint)
        case .suite: Label("Unlocked with Player Won", systemImage: "star.fill").font(PFont.callout).foregroundStyle(Palette.mint)
        case .club: Label("Unlocked with Neon Club", systemImage: "sparkles").font(PFont.callout).foregroundStyle(Palette.mint)
        case nil:
            VStack(spacing: 8) {
                Button { Task { await store.buy(pack) } } label: { Text(store.priceText(pack).map { "Unlock for \($0)" } ?? "Unlock").frame(maxWidth: .infinity) }
                    .buttonStyle(.parlor(.primary, tint: tint))
                    .disabled(store.isWorking || store.priceText(pack) == nil)
                    .accessibilityIdentifier("PackBuy.\(pack.rawValue)")
                if store.entitlements.canClaimFree {
                    Button("Keep free") { onClaim() }.buttonStyle(.parlor(.secondary, compact: true))
                        .accessibilityIdentifier("PackClaim.\(pack.rawValue)")
                }
            }
        }
    }
}

/// A small drawn touch controller in one colourway: the same four colours the real skin uses.
private struct ControllerPreview: View {
    let palette: BuiltInSkins.Palette

    var body: some View {
        let body = Color(skinHex: palette.body), pressed = Color(skinHex: palette.pressed), text = Color(skinHex: palette.text)
        let edge = palette.stroke.map { Color(skinHex: $0) } ?? Color.black.opacity(0.25)
        ZStack {
            RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(skinHex: palette.background))
            RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(edge, lineWidth: 1.5)
            HStack {
                ZStack {
                    RoundedRectangle(cornerRadius: 8).fill(body).frame(width: 78, height: 26)
                    RoundedRectangle(cornerRadius: 8).fill(body).frame(width: 26, height: 78)
                    Circle().fill(pressed).frame(width: 14, height: 14)
                }
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(edge, lineWidth: 1).frame(width: 78, height: 26))
                Spacer(minLength: 12)
                VStack(spacing: 6) {
                    Capsule().fill(body).frame(width: 34, height: 9)
                    HStack(spacing: 12) {
                        button("B", fill: body, label: text)
                        button("A", fill: pressed, label: text)
                    }
                }
            }
            .padding(.horizontal, 26)
        }
        .frame(height: 124)
        .shadow(color: pressed.opacity(0.35), radius: 10)
    }

    private func button(_ name: String, fill: Color, label: Color) -> some View {
        Circle().fill(fill).frame(width: 42, height: 42)
            .overlay(Circle().strokeBorder(Color.black.opacity(0.25), lineWidth: 1))
            .overlay(Text(name).font(.system(.callout, design: .rounded).weight(.bold)).foregroundStyle(label))
    }
}

// MARK: - Player Won plan card

private struct PlanCard: View {
    let name: String
    let products: [Product]
    let tint: Color
    let store: PackStore
    @State private var chosen: String?
    @State private var trialEligible: [String: Bool] = [:]

    private var ordered: [Product] { products.sorted { days($0) < days($1) } }
    private var monthly: Product? { products.first { $0.subscription?.subscriptionPeriod.unit == .month && $0.subscription?.subscriptionPeriod.value == 1 } }
    private var current: Product? { products.first { $0.id == chosen } ?? ordered.last }

    private func days(_ p: Product) -> Int {
        guard let period = p.subscription?.subscriptionPeriod else { return 0 }
        let unit: Int
        switch period.unit { case .day: unit = 1; case .week: unit = 7; case .month: unit = 30; case .year: unit = 365; @unknown default: unit = 30 }
        return unit * period.value
    }
    private func word(_ p: Product) -> String {
        switch p.subscription?.subscriptionPeriod.unit { case .day: "day"; case .week: "week"; case .month: "month"; case .year: "year"; default: "period" }
    }
    private func saving(_ p: Product) -> Int? {
        guard p.subscription?.subscriptionPeriod.unit == .year, let m = monthly else { return nil }
        return PlanMath.yearlySavingPercent(monthly: m.price, yearly: p.price)
    }
    private func unit(_ u: Product.SubscriptionPeriod.Unit) -> PackPeriodUnit {
        switch u { case .day: .day; case .week: .week; case .month: .month; case .year: .year; @unknown default: .month }
    }
    /// A free trial this person can actually still get (StoreKit says who is eligible).
    private func freeTrial(_ p: Product) -> Product.SubscriptionOffer? {
        guard trialEligible[p.id] == true, let offer = p.subscription?.introductoryOffer, offer.paymentMode == .freeTrial else { return nil }
        return offer
    }
    private func trial(_ p: Product) -> String? {
        guard let offer = freeTrial(p) else { return nil }
        return TrialDisclosure.trialLength(count: offer.period.value, unit: unit(offer.period.unit))
    }
    /// Trial length, the price billed afterward and the auto-renew and cancel wording, from StoreKit's own values.
    private func disclosure(_ p: Product) -> String? {
        guard let period = p.subscription?.subscriptionPeriod, period.value == 1 else { return nil }
        if let offer = freeTrial(p) {
            return TrialDisclosure.trialLine(trialCount: offer.period.value, trialUnit: unit(offer.period.unit), price: p.displayPrice, period: unit(period.unit))
        }
        return TrialDisclosure.renewLine(price: p.displayPrice, period: unit(period.unit))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(name.uppercased()).font(.system(.headline, design: .rounded).weight(.heavy)).tracking(2)
                .foregroundStyle(Palette.text).shadow(color: tint.opacity(0.8), radius: 8).accessibilityAddTraits(.isHeader)
            if let first = products.first { Text(first.description).font(PFont.caption).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true) }
            ForEach(ordered, id: \.id) { product in
                let isOn = product.id == current?.id
                Button { withAnimation(.easeInOut(duration: 0.2)) { chosen = product.id } } label: {
                    HStack(spacing: 10) {
                        Image(systemName: isOn ? "largecircle.fill.circle" : "circle").foregroundStyle(isOn ? tint : Palette.textMuted).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(word(product).capitalized).font(.body.weight(.semibold)).foregroundStyle(Palette.text)
                            if let t = trial(product) { Text(t).font(.caption).foregroundStyle(Palette.mint) }
                        }
                        Spacer(minLength: 8)
                        if let pct = saving(product) {
                            Text("Save \(pct)%").font(.caption.weight(.bold)).foregroundStyle(Palette.ink)
                                .padding(.horizontal, 8).padding(.vertical, 3).background(Palette.mint, in: Capsule())
                        }
                        Text("\(product.displayPrice) / \(word(product))").font(.callout.weight(.semibold)).foregroundStyle(Palette.text)
                    }
                    .padding(12).frame(minHeight: 48)
                    .background(isOn ? tint.opacity(0.16) : Palette.boothHi.opacity(0.5), in: RoundedRectangle(cornerRadius: Metrics.rCard, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Metrics.rCard, style: .continuous).strokeBorder(isOn ? tint : Palette.line, lineWidth: isOn ? 2 : 1))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? [.isSelected] : [])
            }
            if let product = current {
                Button { Task { await store.buySuite(product) } } label: {
                    Text("Subscribe for \(product.displayPrice) / \(word(product))").frame(maxWidth: .infinity)
                }
                .buttonStyle(.parlor(.primary, tint: tint)).disabled(store.isWorking)
                if let line = disclosure(product) {
                    Text(line).font(PFont.caption).foregroundStyle(Palette.textMuted).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity)
                        .accessibilityIdentifier("PackTrialDisclosure")
                }
            }
        }
        .task {
            for product in products { trialEligible[product.id] = await product.subscription?.isEligibleForIntroOffer ?? false }
        }
        .padding(16)
        .background(Palette.booth, in: RoundedRectangle(cornerRadius: Metrics.rSheet, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Metrics.rSheet, style: .continuous).strokeBorder(tint.opacity(0.55), lineWidth: 1.5))
        .shadow(color: tint.opacity(0.22), radius: 14)
        .accessibilityElement(children: .contain)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

/// The pack screen as a sheet (from a locked skin in the picker).
struct PackSheet: View {
    @Environment(\.dismiss) private var dismiss
    var store: PackStore?
    var body: some View {
        NavigationStack {
            PackView(store: store).toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .parlorScreen(tint: Palette.pink, floor: false)
    }
}
#endif
