// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The Neon Club screen on Apple TV. The phone layout stacks everything in one narrow column with the plans far below the first screenful;
// on Apple TV a page only scrolls to follow focus, so that column could not be moved at all. Here the plans come first, side by side and
// focused when the screen opens, and everything below them (what the club adds, the small print, restore and the legal pages) can take focus.
//
#if os(tvOS)
import SwiftUI

struct ClubTVView: View {
    let store: ClubStore
    @Binding var chosen: String?
    let ordered: [ClubPlan]
    let current: ClubPlan?

    private enum Spot: Hashable { case plan(String), join, feature(String) }
    @FocusState private var focus: Spot?

    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 28, alignment: .top), count: 3)

    var body: some View {
        ScrollView {
            VStack(spacing: 40) {
                VStack(spacing: 14) {
                    ClubSign()
                    intro
                }
                if !store.isMember { plans }
                features
                free
                smallPrint
            }
            .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 40)
            .frame(maxWidth: 1760).frame(maxWidth: .infinity)
        }
        .scrollClipDisabled()
        .defaultFocus($focus, current.map { .plan($0.id) } ?? .feature(ClubFeatureCopy.all[0].id))
        // The plans come from the App Store a moment after the screen opens: hand them focus unless the person has already moved on.
        .onChange(of: ordered.isEmpty) { _, empty in
            guard !empty, !store.isMember, let p = current else { return }
            if focus == nil || focus == .feature(ClubFeatureCopy.all[0].id) { focus = .plan(p.id) }
        }
        .toolbar(.hidden, for: .navigationBar)   // the sign is the title
    }

    @ViewBuilder private var intro: some View {
        if store.isMember {
            Label("You're in the Neon Club. Thank you.", systemImage: "sparkles").font(PFont.callout.weight(.semibold)).foregroundStyle(Palette.mint)
                .padding(.horizontal, 28).padding(.vertical, 14)
                .background(Palette.mint.opacity(0.12), in: Capsule()).overlay(Capsule().strokeBorder(Palette.mint.opacity(0.5), lineWidth: 1))
                .accessibilityIdentifier("ClubStatus")
        } else {
            Text("Parlor stays a great free emulator. The club adds extras for people who want them.").font(PFont.callout).foregroundStyle(Palette.textMuted)
        }
    }

    // MARK: plans

    private var plans: some View {
        VStack(spacing: 30) {
            if ordered.isEmpty {
                Text("Plans appear here when the App Store is reachable.").font(PFont.callout).foregroundStyle(Palette.textMuted)
                    .frame(maxWidth: .infinity, minHeight: 200)
                    .background(RoundedRectangle(cornerRadius: Metrics.rSheet, style: .continuous).fill(Palette.booth))
            } else {
                HStack(spacing: 28) { ForEach(ordered) { card($0) } }.focusSection()
            }
            if let plan = current {
                Button { Task { await store.buy(planID: plan.id) } } label: { Text(ClubView.cta(plan)).frame(minWidth: 620) }
                    .buttonStyle(.parlor(.primary)).disabled(store.isWorking).focused($focus, equals: .join)
                    .accessibilityIdentifier("ClubJoin")
                    .frame(maxWidth: .infinity).focusSection()
            }
        }
    }

    private func card(_ plan: ClubPlan) -> some View {
        let isOn = plan.id == current?.id
        let shape = RoundedRectangle(cornerRadius: Metrics.rSheet, style: .continuous)
        return Button { chosen = plan.id } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(ClubView.name(plan)).font(PFont.headline).foregroundStyle(Palette.text)
                    Spacer()
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle").font(PFont.headline).foregroundStyle(isOn ? Palette.pink : Palette.textFaint).accessibilityHidden(true)
                }
                Text(ClubView.priceLine(plan)).font(PFont.title).foregroundStyle(Palette.text).lineLimit(1).minimumScaleFactor(0.6)
                Text(note(plan)).font(PFont.callout).foregroundStyle(plan.id == ClubProductID.monthly ? Palette.textMuted : Palette.mint).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(30).frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(Palette.booth)).background(shape.fill(isOn ? Palette.pink.opacity(0.16) : .clear))
            .overlay(shape.strokeBorder(isOn ? Palette.pink : Palette.line, lineWidth: isOn ? 3 : 1))
        }
        .buttonStyle(FocusLiftStyle(lift: 1.03, radius: Metrics.rSheet))
        .focused($focus, equals: .plan(plan.id))
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
        .accessibilityIdentifier("ClubPlan.\(plan.id.split(separator: ".").last ?? "")")
    }

    private func note(_ plan: ClubPlan) -> String {
        if plan.id == ClubProductID.lifetime { return "Pay once, yours for good" }
        if plan.id == ClubProductID.yearly, let m = ordered.first(where: { $0.id == ClubProductID.monthly }), let pct = PlanMath.yearlySavingPercent(monthly: m.price, yearly: plan.price) { return "Save \(pct)%" }
        return plan.id == ClubProductID.monthly ? "Renews every month" : "Renews every year"
    }

    // MARK: what it adds

    private var features: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("What the club adds").font(PFont.headline).foregroundStyle(Palette.text).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: Self.columns, spacing: 28) {
                ForEach(ClubFeatureCopy.all) { f in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 20) {
                            ClubFeatureArt(feature: f.feature).frame(width: 116, height: 76).accessibilityHidden(true)
                            Text(f.title).font(PFont.headline).foregroundStyle(Palette.text)
                        }
                        Text(f.club).font(PFont.caption).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                        Text("Free: \(f.free)").font(PFont.caption).foregroundStyle(Palette.mint).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(26).frame(maxWidth: .infinity, minHeight: 262, alignment: .topLeading)
                    .background(RoundedRectangle(cornerRadius: Metrics.rCard, style: .continuous).fill(Palette.booth))
                    .overlay(RoundedRectangle(cornerRadius: Metrics.rCard, style: .continuous).strokeBorder(Palette.line.opacity(0.7), lineWidth: 1))
                    .accessibilityElement(children: .combine)
                    .parlorReadable().focused($focus, equals: .feature(f.id))
                }
            }
        }
        .focusSection()
    }

    private var free: some View {
        VStack(spacing: 10) {
            Text("ALWAYS FREE").font(PFont.label(18)).tracking(4).foregroundStyle(Palette.mint)
            Text("Playing, every system, controls and remapping, online play, achievements, iCloud sync, short rewind, and every save you already have.")
                .font(PFont.callout).foregroundStyle(Palette.text).multilineTextAlignment(.center).frame(maxWidth: 1300)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: small print

    private var smallPrint: some View {
        VStack(spacing: 28) {
            HStack(alignment: .top, spacing: 60) {
                Text(PackCopy.supportNote).accessibilityIdentifier("ClubSupportNote").frame(maxWidth: .infinity, alignment: .leading)
                Text(ClubView.renewalNote).frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(PFont.caption).foregroundStyle(Palette.textMuted)
            if let message = store.message { Text(message).font(PFont.callout).foregroundStyle(Palette.text) }
            HStack(spacing: 28) {
                Button { Task { await store.restore() } } label: { Label("Restore purchases", systemImage: "arrow.clockwise") }
                    .buttonStyle(.parlor(.secondary, compact: true)).disabled(store.isWorking).accessibilityIdentifier("ClubRestore")
                NavigationLink { LegalPageTV(title: "Privacy Policy", url: PackCopy.privacyURL) } label: { Text("Privacy Policy").fixedSize() }
                    .buttonStyle(.parlor(.secondary, compact: true)).accessibilityIdentifier("ClubPrivacy")
                NavigationLink { LegalPageTV(title: "Terms of Use", url: PackCopy.termsURL) } label: { Text("Terms of Use").fixedSize() }
                    .buttonStyle(.parlor(.secondary, compact: true)).accessibilityIdentifier("ClubTerms")
            }
            .frame(maxWidth: .infinity).focusSection()
        }
        .padding(.top, 10)
    }
}

/// Apple TV has no web browser: a legal page shows as a code to scan and an address to type.
struct LegalPageTV: View {
    let title: String
    let url: URL
    @Environment(\.dismiss) private var dismiss

    private var address: String { url.absoluteString.replacingOccurrences(of: "https://", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "/")) }

    var body: some View {
        VStack(spacing: 32) {
            Text(title).font(PFont.title).foregroundStyle(Palette.text).accessibilityAddTraits(.isHeader)
            if let qr = RoomState.qr(url.absoluteString) {
                Image(decorative: qr, scale: 1).interpolation(.none).resizable().scaledToFit().padding(20).frame(width: 380, height: 380)
                    .background(Palette.cream, in: RoundedRectangle(cornerRadius: Metrics.rSheet, style: .continuous))
            }
            VStack(spacing: 10) {
                Text("Scan the code with your phone, or open this address on any device:").font(PFont.callout).foregroundStyle(Palette.textMuted)
                Text(address).font(PFont.callout.weight(.semibold)).foregroundStyle(Palette.cyan)
            }
            Button("Done") { dismiss() }.buttonStyle(.parlor(.primary)).accessibilityIdentifier("LegalDone")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .parlorScreen(tint: Palette.pink, floor: false)
        .toolbar(.hidden, for: .navigationBar)
    }
}
#endif
