// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The Neon Club screen, on iPhone, iPad, Mac and Apple TV: a glowing sign, what the club adds with a small live picture of each
// thing, plan cards (prices from StoreKit only; the saving is computed from them), one call to action, restore and the legal footer.
// Everything that is free stays free and says so. The club is optional.
//
import SwiftUI
import StoreKit

struct ClubView: View {
    @State private var store: ClubStore
    @State private var chosen: String?

    @MainActor init(store: ClubStore? = nil) { _store = State(initialValue: store ?? ClubStore.shared) }

    private var ordered: [ClubPlan] { store.plans.sorted { Self.rank($0) < Self.rank($1) } }
    private var current: ClubPlan? { store.plans.first { $0.id == chosen } ?? ordered.first { $0.id == ClubProductID.yearly } ?? ordered.first }
    private var monthly: ClubPlan? { store.plans.first { $0.id == ClubProductID.monthly } }
    private static func rank(_ p: ClubPlan) -> Int { ClubProductID.all.firstIndex(of: p.id) ?? 9 }

    var body: some View {
        page
            .task { await store.refresh() }
            .onAppear { PlansOffer.center.plansOpened() }
            .accessibilityIdentifier("ClubView")
    }

    #if os(tvOS)
    private var page: some View { ClubTVView(store: store, chosen: $chosen, ordered: ordered, current: current) }
    #else
    private var page: some View {
        ScrollView {
            VStack(spacing: 24 * ten) {
                ClubSign()
                status
                VStack(spacing: 12 * ten) { ForEach(ClubFeatureCopy.all) { ClubFeatureRow(copy: $0) } }
                    .frame(maxWidth: 720 * ten)
                freeLine
                if !store.isMember { plans }
                footer
            }
            .padding(.horizontal, Metrics.gutter * ten).padding(.vertical, 12 * ten)
            .frame(maxWidth: 900 * ten).frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private var status: some View {
        if store.isMember {
            banner("You're in the Neon Club. Thank you.", symbol: "sparkles", tint: Palette.mint)
        } else {
            Text("Parlor stays a great free emulator. The club adds extras for people who want them.")
                .font(PFont.callout).foregroundStyle(Palette.textMuted).multilineTextAlignment(.center).frame(maxWidth: 560 * ten)
        }
    }

    private func banner(_ text: LocalizedStringKey, symbol: String, tint: Color) -> some View {
        Label(text, systemImage: symbol).font(PFont.callout.weight(.semibold)).foregroundStyle(tint)
            .multilineTextAlignment(.center).padding(.horizontal, 16).padding(.vertical, 10)
            .background(tint.opacity(0.12), in: Capsule()).overlay(Capsule().strokeBorder(tint.opacity(0.5), lineWidth: 1))
            .accessibilityIdentifier("ClubStatus")
    }

    private var freeLine: some View {
        VStack(spacing: 6 * ten) {
            Text("ALWAYS FREE").font(PFont.label()).tracking(3).foregroundStyle(Palette.mint)
            Text("Playing, every system, controls and remapping, online play, achievements, iCloud sync, short rewind, and every save you already have.")
                .font(PFont.caption).foregroundStyle(Palette.textMuted).multilineTextAlignment(.center).frame(maxWidth: 560 * ten)
        }
    }

    @ViewBuilder private var plans: some View {
        VStack(spacing: 12 * ten) {
            if ordered.isEmpty {
                Text("Plans appear here when the App Store is reachable.").font(PFont.caption).foregroundStyle(Palette.textMuted)
            }
            ForEach(ordered, id: \.id) { product in plan(product) }
            if let product = current {
                Button { Task { await store.buy(planID: product.id) } } label: { Text(Self.cta(product)).frame(maxWidth: .infinity) }
                    .buttonStyle(.parlor(.primary)).disabled(store.isWorking)
                    .accessibilityIdentifier("ClubJoin")
            }
        }
        .frame(maxWidth: 560 * ten)
    }

    private func plan(_ product: ClubPlan) -> some View {
        let isOn = product.id == current?.id
        let saving = product.id == ClubProductID.yearly ? monthly.flatMap { PlanMath.yearlySavingPercent(monthly: $0.price, yearly: product.price) } : nil
        return Button { chosen = product.id } label: {
            HStack(spacing: 10) {
                Image(systemName: isOn ? "largecircle.fill.circle" : "circle").foregroundStyle(isOn ? Palette.pink : Palette.textMuted).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.name(product)).font(PFont.body.weight(.semibold)).foregroundStyle(Palette.text)
                    if product.id == ClubProductID.lifetime { Text("Pay once, yours for good").font(PFont.caption).foregroundStyle(Palette.mint) }
                }
                Spacer(minLength: 8)
                if let pct = saving {
                    Text("Save \(pct)%").font(.caption.weight(.bold)).foregroundStyle(Palette.ink)
                        .padding(.horizontal, 8).padding(.vertical, 3).background(Palette.mint, in: Capsule())
                }
                Text(Self.priceLine(product)).font(PFont.callout.weight(.semibold)).foregroundStyle(Palette.text)
            }
            .padding(14 * ten).frame(minHeight: 52 * ten)
            .background(isOn ? Palette.pink.opacity(0.16) : Palette.boothHi.opacity(0.5), in: RoundedRectangle(cornerRadius: Metrics.rCard, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Metrics.rCard, style: .continuous).strokeBorder(isOn ? Palette.pink : Palette.line, lineWidth: isOn ? 2 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
        .accessibilityIdentifier("ClubPlan.\(product.id.split(separator: ".").last ?? "")")
    }

    private var footer: some View {
        VStack(spacing: 12 * ten) {
            Text(PackCopy.supportNote).font(PFont.callout).foregroundStyle(Palette.textMuted).multilineTextAlignment(.center)
                .frame(maxWidth: 560 * ten).accessibilityIdentifier("ClubSupportNote")
            Button { Task { await store.restore() } } label: { Label("Restore purchases", systemImage: "arrow.clockwise") }
                .buttonStyle(.parlor(.secondary, compact: true)).disabled(store.isWorking).accessibilityIdentifier("ClubRestore")
            if let message = store.message { Text(message).font(PFont.caption).foregroundStyle(Palette.textMuted).multilineTextAlignment(.center) }
            Text(Self.renewalNote)
                .font(PFont.caption).foregroundStyle(Palette.textFaint).multilineTextAlignment(.center).frame(maxWidth: 560 * ten)
            HStack(spacing: 18) {
                Link("Privacy Policy", destination: PackCopy.privacyURL)
                Link("Terms of Use", destination: PackCopy.termsURL)
            }
            .font(PFont.caption).foregroundStyle(Palette.cyan)
        }
        .padding(.bottom, 24 * ten)
    }
    #endif

    // MARK: words both layouts share

    static func name(_ p: ClubPlan) -> String {
        switch p.id { case ClubProductID.monthly: "Monthly"; case ClubProductID.yearly: "Yearly"; case ClubProductID.lifetime: "Lifetime"; default: "Plan" }
    }
    static func priceLine(_ p: ClubPlan) -> String {
        switch p.id { case ClubProductID.monthly: "\(p.displayPrice) / month"; case ClubProductID.yearly: "\(p.displayPrice) / year"; default: p.displayPrice }
    }
    static func cta(_ p: ClubPlan) -> String {
        p.id == ClubProductID.lifetime ? "Get the club for good, \(p.displayPrice)" : "Join the Neon Club, \(priceLine(p))"
    }
    static let renewalNote = "Subscriptions renew automatically until cancelled in your Apple Account settings, at least 24 hours before the period ends. Payment is charged to your Apple Account. The lifetime option is a one-time purchase."
}

/// The sign: the Yellowtail wordmark in neon with a tube underline. The slow pulse stops with Reduce Motion.
struct ClubSign: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bright = false

    var body: some View {
        VStack(spacing: 6 * ten) {
            Text("Neon Club").font(PFont.wordmark(64 * ten)).foregroundStyle(Palette.text).minimumScaleFactor(0.5).lineLimit(1)
                .shadow(color: Palette.pink.opacity(bright ? 0.95 : 0.6), radius: bright ? 22 : 10)
                .shadow(color: Palette.pink.opacity(0.55), radius: 4)
            HStack(spacing: 10) {
                Capsule().fill(Palette.cyan).frame(width: 36, height: 3).shadow(color: Palette.cyan, radius: 6)
                Text("PARLOR MEMBERS").font(PFont.label(ten > 1 ? 18 : 11)).tracking(4).foregroundStyle(Palette.cyan)
                    .shadow(color: Palette.cyan.opacity(bright ? 0.9 : 0.5), radius: bright ? 10 : 4)
                Capsule().fill(Palette.cyan).frame(width: 36, height: 3).shadow(color: Palette.cyan, radius: 6)
            }
        }
        #if os(tvOS)
        // The halo fades out inside its own box, and the box takes no layout space of its own: no rectangle shows behind the lettering.
        .frame(maxWidth: .infinity).padding(.vertical, 12)
        .background(EllipticalGradient(colors: [Palette.pink.opacity(0.30), Palette.violet.opacity(0.12), .clear], center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
            .frame(width: 1300, height: 420))
        #else
        .frame(maxWidth: .infinity).padding(.vertical, 28 * ten)
        .background(EllipticalGradient(colors: [Palette.pink.opacity(0.22), Palette.violet.opacity(0.10), .clear], center: .center, startRadiusFraction: 0, endRadiusFraction: 1))
        #endif
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Neon Club")
        .accessibilityAddTraits(.isHeader)
        .onAppear {
            guard !reduceMotion else { bright = true; return }
            withAnimation(.easeInOut(duration: 2.6).repeatForever(autoreverses: true)) { bright = true }
        }
    }
}

// MARK: - What the club adds

struct ClubFeatureCopy: Identifiable {
    let feature: ClubFeature
    let title: String, free: String, club: String
    var id: String { feature.rawValue }

    static let all: [ClubFeatureCopy] = [
        .init(feature: .customization, title: "Make it yours", free: "One good default look", club: "Skin maker, custom and imported skins, every colour pack, CRT and LCD looks with their sliders, themes"),
        .init(feature: .pictureControls, title: "Picture controls", free: "Aspect-correct fit, default filter", club: "Scaling, filter and crop choices"),
        .init(feature: .saveSlots, title: "Save slots", free: "3 slots per game, plus automatic resume", club: "Up to 12 slots per game. Your saves are never locked"),
        .init(feature: .longRewind, title: "Long rewind", free: "Short rewind, jump back 10 or 30 seconds", club: "Long rewind and a 60 second jump"),
        .init(feature: .cheats, title: "Cheats", free: "Play the game as it is", club: "Enter, manage and apply cheat codes"),
        .init(feature: .capture, title: "Capture", free: "Play, and your system screenshot buttons", club: "Screenshots, GIFs, recording, streaming and sharing"),
    ]
}

#if !os(tvOS)
private struct ClubFeatureRow: View {
    let copy: ClubFeatureCopy

    var body: some View {
        HStack(alignment: .center, spacing: 14 * ten) {
            ClubFeatureArt(feature: copy.feature).frame(width: 84 * ten, height: 60 * ten).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(copy.title).font(PFont.headline).foregroundStyle(Palette.text)
                Text(copy.club).font(PFont.caption).foregroundStyle(Palette.textMuted).fixedSize(horizontal: false, vertical: true)
                Text("Free: \(copy.free)").font(PFont.caption).foregroundStyle(Palette.mint).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14 * ten)
        .background(Palette.booth, in: RoundedRectangle(cornerRadius: Metrics.rCard, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Metrics.rCard, style: .continuous).strokeBorder(Palette.line.opacity(0.7), lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}
#endif

/// A small drawn picture of each club feature. No yellow, no gold.
struct ClubFeatureArt: View {
    let feature: ClubFeature

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.navy)
            RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.line, lineWidth: 1)
            art.padding(8)
        }
    }

    @ViewBuilder private var art: some View {
        switch feature {
        case .customization:
            HStack(spacing: 5) { ForEach([Palette.pink, Palette.cyan, Palette.violet, Palette.mint], id: \.self) { Circle().fill($0).shadow(color: $0.opacity(0.8), radius: 4) } }
        case .pictureControls:
            Canvas { ctx, size in
                var y: CGFloat = 0
                while y < size.height { ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1.5)), with: .color(Palette.cyan.opacity(0.7))); y += 5 }
            }
            .background(LinearGradient(colors: [Palette.violet.opacity(0.5), Palette.pink.opacity(0.4)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 4))
        case .saveSlots:
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { _ in RoundedRectangle(cornerRadius: 3).fill(Palette.mint.opacity(0.8)) }
                Text("12").font(.system(.headline, design: .rounded).weight(.black)).foregroundStyle(Palette.pink).minimumScaleFactor(0.5).lineLimit(1).layoutPriority(1)
            }
        case .longRewind:
            VStack(spacing: 4) {
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.line).frame(height: 5)
                    Capsule().fill(Palette.cyan).frame(width: 40, height: 5).shadow(color: Palette.cyan, radius: 3)
                }
                Text("−60s").font(PFont.mono).foregroundStyle(Palette.text).minimumScaleFactor(0.6)
            }
        case .cheats:
            Text("AB12-CD34").font(PFont.mono).foregroundStyle(Palette.mint).minimumScaleFactor(0.5).lineLimit(1)
        case .capture:
            ZStack {
                RoundedRectangle(cornerRadius: 4).strokeBorder(Palette.cyan, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                Circle().fill(Palette.red).frame(width: 9, height: 9).shadow(color: Palette.red, radius: 3)
            }
        }
    }
}

/// The club as a sheet (from any locked control).
struct ClubSheet: View {
    @Environment(\.dismiss) private var dismiss
    var store: ClubStore?
    var body: some View {
        NavigationStack {
            ClubView(store: store)
                #if !os(tvOS)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                #endif
        }
        .parlorScreen(tint: Palette.pink, floor: false)
    }
}
