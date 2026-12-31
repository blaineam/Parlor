// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The plans screen on Apple TV. The shared showcase screen (PlansSheet) is made for touch and the pointer: nothing on it shows where the remote's
// focus is, its pictures cannot take focus, so the page would not scroll, and its Terms and Privacy links need a browser. So the TV keeps its own
// screen: the club's plans side by side and focused when it opens, then what the club adds, Player Won, Ultimate, the color packs, the small print,
// restore and the legal pages, all of which can take focus. Everything it sells comes from the same `PlansStore`.
//
#if os(tvOS)
import MillerSuite
import SwiftUI

struct PlansTVView: View {
    /// The product behind the locked thing that opened the screen.
    var focusID: String?
    @State private var store: PlansStore
    /// What was picked in each row; nil shows the row's suggestion.
    @State private var chosen: [Row: String] = [:]
    @State private var claiming: String?

    /// One kind of thing for sale: cards side by side with one button under them.
    private enum Row: String, Hashable { case club, playerWon, ultimate, packs }
    private enum Spot: Hashable { case plan(String), buy(Row), feature(String) }
    @FocusState private var focus: Spot?

    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 28, alignment: .top), count: 3)

    @MainActor init(focus: String? = nil, store: PlansStore? = nil) {
        focusID = focus
        _store = State(initialValue: store ?? PlansStore())
    }

    private func offers(_ row: Row) -> [SuiteShowcaseOffer] {
        store.offers.filter { offer in
            guard !offer.owned else { return false }
            return switch row {
            case .playerWon: offer.bundle == .playerWon
            case .ultimate: offer.bundle == .ultimate
            case .packs: offer.bundle == nil && PackCatalog.pack(forProductID: offer.id) != nil
            case .club: offer.bundle == nil && PackCatalog.pack(forProductID: offer.id) == nil
            }
        }
    }
    private func current(_ row: Row) -> SuiteShowcaseOffer? {
        let all = offers(row)
        func yearly(_ o: SuiteShowcaseOffer) -> Bool { if case .yearly = o.term { true } else { false } }
        return all.first { $0.id == chosen[row] } ?? all.first { $0.id == focusID } ?? all.first(where: yearly) ?? all.first
    }
    private var firstFeature: Spot { .feature(ClubFeatureCopy.all[0].id) }
    /// Where the remote starts: the thing that was tapped, otherwise the suggested club plan.
    private var start: Spot? {
        if let id = focusID, store.offers.contains(where: { $0.id == id && !$0.owned }) { return .plan(id) }
        return current(.club).map { .plan($0.id) }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 40) {
                VStack(spacing: 14) {
                    ClubSign()
                    intro
                }
                if store.offers.isEmpty { waiting }
                row(.club)
                features
                bundles
                packs
                free
                smallPrint
            }
            .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 40)
            .frame(maxWidth: 1760).frame(maxWidth: .infinity)
        }
        .scrollClipDisabled()
        .defaultFocus($focus, start ?? firstFeature)
        // The plans come from the App Store a moment after the screen opens: hand them focus unless the person has already moved on.
        .onChange(of: start) { _, start in
            guard let start, focus == nil || focus == firstFeature else { return }
            focus = start
        }
        .toolbar(.hidden, for: .navigationBar)   // the sign is the title
        .task { await store.load() }
        .onAppear { PlansOffer.center.plansOpened() }
        .accessibilityIdentifier("ClubView")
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

    private var waiting: some View {
        Text("Plans appear here when the App Store is reachable.").font(PFont.callout).foregroundStyle(Palette.textMuted)
            .frame(maxWidth: .infinity, minHeight: 200)
            .background(RoundedRectangle(cornerRadius: Metrics.rSheet, style: .continuous).fill(Palette.booth))
    }

    // MARK: what is for sale

    /// The cards of one row, and under them the button with its price and the renewal terms.
    @ViewBuilder private func row(_ row: Row) -> some View {
        let all = offers(row)
        if let offer = current(row) {
            VStack(spacing: 26) {
                HStack(spacing: 28) { ForEach(all) { card($0, in: row) } }.focusSection()
                VStack(spacing: 14) {
                    HStack(spacing: 28) {
                        Button { Task { await buy(offer) } } label: { Text(SuiteShowcaseCopy.button(offer)).frame(minWidth: 620) }
                            .buttonStyle(.parlor(.primary)).disabled(store.busy).focused($focus, equals: .buy(row))
                            .accessibilityIdentifier("PlansBuy.\(row.rawValue)")
                        if store.freePickIDs.contains(offer.id) {
                            Button { claiming = offer.id } label: { Text(FreePackCopy.button(offer.id)) }
                                .buttonStyle(.parlor(.secondary)).disabled(store.busy).accessibilityIdentifier("PlansFreePick")
                        }
                    }
                    .frame(maxWidth: .infinity).focusSection()
                    Text(SuiteShowcaseCopy.terms(offer)).font(PFont.caption).foregroundStyle(Palette.textMuted).multilineTextAlignment(.center)
                }
            }
        }
    }

    private func card(_ offer: SuiteShowcaseOffer, in row: Row) -> some View {
        let isOn = offer.id == current(row)?.id
        let shape = RoundedRectangle(cornerRadius: Metrics.rSheet, style: .continuous)
        return Button { chosen[row] = offer.id } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(offer.name).font(PFont.headline).foregroundStyle(Palette.text)
                    Spacer()
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle").font(PFont.headline).foregroundStyle(isOn ? Palette.pink : Palette.textFaint).accessibilityHidden(true)
                }
                Text(offer.displayPrice).font(PFont.title).foregroundStyle(Palette.text).lineLimit(1).minimumScaleFactor(0.6)
                Text(SuiteShowcaseCopy.detail(offer, among: store.offers)).font(PFont.callout).foregroundStyle(Palette.mint).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(30).frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(Palette.booth)).background(shape.fill(isOn ? Palette.pink.opacity(0.16) : .clear))
            .overlay(shape.strokeBorder(isOn ? Palette.pink : Palette.line, lineWidth: isOn ? 3 : 1))
        }
        .buttonStyle(FocusLiftStyle(lift: 1.03, radius: Metrics.rSheet))
        .focused($focus, equals: .plan(offer.id))
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
        .accessibilityIdentifier("SuiteOffer.\(offer.id)")
    }

    private func buy(_ offer: SuiteShowcaseOffer) async {
        // What was bought leaves the screen, and focus must not go with it.
        if await store.buy(offer.id) == .bought { focus = start ?? firstFeature }
    }

    @ViewBuilder private var bundles: some View {
        if !offers(.playerWon).isEmpty || !offers(.ultimate).isEmpty {
            VStack(spacing: 34) {
                heading(String(localized: "Or unlock every game I make"), nil)
                if !offers(.playerWon).isEmpty {
                    heading(String(localized: "Player Won"), String(localized: "Neon Parlor and every game."))
                    row(.playerWon)
                }
                if !offers(.ultimate).isEmpty {
                    heading(String(localized: "Ultimate"), String(localized: "Every app and every game."))
                    row(.ultimate)
                }
            }
        }
    }

    @ViewBuilder private var packs: some View {
        if !offers(.packs).isEmpty {
            VStack(spacing: 24) {
                heading(String(localized: "Just the colors"), String(localized: "Four looks in each pack for the touch controls on iPhone and iPad. All three come with the club."))
                if !store.freePickIDs.isEmpty { Label(FreePackCopy.note, systemImage: "gift.fill").font(PFont.callout.weight(.semibold)).foregroundStyle(Palette.mint) }
                row(.packs)
            }
            .confirmationDialog(claiming.map(FreePackCopy.button) ?? "", isPresented: Binding(get: { claiming != nil }, set: { if !$0 { claiming = nil } }), titleVisibility: .visible) {
                if let id = claiming { Button(FreePackCopy.button(id)) { store.claimFree(id); claiming = nil; focus = start ?? firstFeature } }
                Button("Cancel", role: .cancel) { claiming = nil }
            } message: { Text(FreePackCopy.confirmation) }
        }
    }

    private func heading(_ title: String, _ detail: String?) -> some View {
        VStack(spacing: 8) {
            Text(title).font(PFont.headline).foregroundStyle(Palette.text).accessibilityAddTraits(.isHeader)
            if let detail { Text(detail).font(PFont.callout).foregroundStyle(Palette.textMuted).multilineTextAlignment(.center) }
        }
        .frame(maxWidth: .infinity)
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

    static let renewalNote = "Subscriptions renew automatically until cancelled in your Apple Account settings, at least 24 hours before the period ends. Payment is charged to your Apple Account. Lifetime plans and color packs are one-time purchases."

    // MARK: small print

    private var smallPrint: some View {
        VStack(spacing: 28) {
            HStack(alignment: .top, spacing: 60) {
                Text(PackCopy.supportNote).accessibilityIdentifier(SuiteCopy.accessibilityID).frame(maxWidth: .infinity, alignment: .leading)
                Text(Self.renewalNote).frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(PFont.caption).foregroundStyle(Palette.textMuted)
            if let message = store.message { Text(message).font(PFont.callout).foregroundStyle(Palette.text) }
            HStack(spacing: 28) {
                Button { Task { await store.restore() } } label: { Label("Restore purchases", systemImage: "arrow.clockwise") }
                    .buttonStyle(.parlor(.secondary, compact: true)).disabled(store.busy).accessibilityIdentifier("ClubRestore")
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

// MARK: - Pieces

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
                Text("PARLOR MEMBERS").font(PFont.label(18)).tracking(4).foregroundStyle(Palette.cyan)
                    .shadow(color: Palette.cyan.opacity(bright ? 0.9 : 0.5), radius: bright ? 10 : 4)
                Capsule().fill(Palette.cyan).frame(width: 36, height: 3).shadow(color: Palette.cyan, radius: 6)
            }
        }
        // The halo fades out inside its own box, and the box takes no layout space of its own: no rectangle shows behind the lettering.
        .frame(maxWidth: .infinity).padding(.vertical, 12)
        .background(EllipticalGradient(colors: [Palette.pink.opacity(0.30), Palette.violet.opacity(0.12), .clear], center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
            .frame(width: 1300, height: 420))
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
        .init(feature: .customization, title: "Make it yours", free: "One good default look", club: "CRT and LCD looks to tune. On iPhone and iPad also the skin maker, imported skins and every color pack"),
        .init(feature: .pictureControls, title: "Picture controls", free: "Aspect-correct fit, default filter", club: "Scaling, filter and crop choices"),
        .init(feature: .saveSlots, title: "Save slots", free: "3 slots per game, plus automatic resume", club: "Up to 12 slots per game. Your saves are never locked"),
        .init(feature: .longRewind, title: "Long rewind", free: "Short rewind, jump back 10 or 30 seconds", club: "Long rewind and a 60 second jump"),
        .init(feature: .cheats, title: "Cheats", free: "Play the game as it is", club: "Enter, manage and apply cheat codes"),
        .init(feature: .capture, title: "Capture", free: "Play, and your system screenshot buttons", club: "Screenshots, recording and streaming. GIFs and sharing on your other devices"),
    ]
}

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
