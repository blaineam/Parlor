// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Everything Parlor sells, as one list for the plans screen: the Neon Club (ClubStore), the color packs and Player Won / Ultimate (PackStore).
// Buying, verifying and unlocking stay in those two stores. This only hands over their offers and passes taps on, and it marks what the person
// already has, so nobody is sold something twice.
//
import Foundation
import MillerSuite
import Observation
import StoreKit

@MainActor
@Observable
final class PlansStore: SuiteShowcaseStore {
    private let club: ClubStore
    private let packs: PackStore
    /// True once the App Store has been asked for prices, so an empty screen can say why.
    private var asked = false

    init(club: ClubStore? = nil, packs: PackStore? = nil) {
        self.club = club ?? .shared
        self.packs = packs ?? .shared
    }

    var offers: [SuiteShowcaseOffer] { clubOffers + packOffers + bundleOffers }
    var busy: Bool { club.isWorking || packs.isWorking }
    var message: String? {
        if let said = club.message ?? packs.message { return said }
        return asked && offers.isEmpty ? String(localized: "Plans appear here when the App Store is reachable.") : nil
    }
    /// A member through the club itself, Player Won or Ultimate.
    var isMember: Bool { club.isOpen }

    /// Members have everything the club has, however they became one.
    private var clubOffers: [SuiteShowcaseOffer] {
        ClubProductID.all.compactMap { id in
            guard let plan = club.plans.first(where: { $0.id == id }) else { return nil }
            let (name, term): (String, SuiteShowcaseOffer.Term) = switch id {
            case ClubProductID.monthly: (Self.monthly, .monthly(trialDays: plan.trialDays))
            case ClubProductID.yearly: (Self.yearly, .yearly(trialDays: plan.trialDays))
            default: (Self.lifetime, .once)
            }
            return SuiteShowcaseOffer(id: id, name: name, detail: id == ClubProductID.lifetime ? String(localized: "Pay once") : nil,
                                      displayPrice: plan.displayPrice, price: plan.price, term: term, owned: isMember)
        }
    }

    private var packOffers: [SuiteShowcaseOffer] {
        PackID.allCases.compactMap { pack in
            let owned = packs.entitlements.isUnlocked(pack)
            // No price yet and not theirs: the App Store hasn't answered, so it isn't offered.
            guard let price = packs.priceText(pack) ?? (owned ? "" : nil) else { return nil }
            return SuiteShowcaseOffer(id: pack.productID, name: pack.localizedTitle, displayPrice: price, price: packs.products[pack]?.price ?? 0, term: .once, owned: owned)
        }
    }

    /// An active bundle is not for sale again. With only Player Won, Ultimate still is.
    private var bundleOffers: [SuiteShowcaseOffer] {
        packs.suitePlans.compactMap { plan in
            guard let id = SuiteProductID.parse(plan.id) else { return nil }
            let (name, term): (String, SuiteShowcaseOffer.Term) = switch id.period {
            case .monthly: (Self.monthly, .monthly(trialDays: plan.trialDays))
            case .yearly: (Self.yearly, .yearly(trialDays: plan.trialDays))
            case .lifetime: (Self.lifetime, .once)
            }
            let owned = packs.entitlements.suiteCovers && (id.tier == .playerWon || packs.suiteTier == .ultimate)
            return SuiteShowcaseOffer(id: plan.id, name: name, detail: id.period == .lifetime ? String(localized: "Pay once") : nil,
                                      displayPrice: plan.displayPrice, price: plan.price, term: term, owned: owned, bundle: id.tier)
        }
    }

    private static var monthly: String { String(localized: "Monthly") }
    private static var yearly: String { String(localized: "Yearly") }
    private static var lifetime: String { String(localized: "Lifetime") }

    // MARK: the one free color pack

    /// The packs the free claim can still be used on. Empty once it was used, or when nothing is locked.
    var freePickIDs: Set<String> {
        packs.entitlements.canClaimFree ? Set(packOffers.filter { !$0.owned }.map(\.id)) : []
    }
    func claimFree(_ id: String) {
        guard freePickIDs.contains(id), let pack = PackCatalog.pack(forProductID: id) else { return }
        packs.claimFree(pack)
    }

    // MARK: buying

    func load() async {
        forget()
        // Prices first: what is owned is remembered from the last time, and the fresh answer can wait for iCloud.
        async let a: Void = club.loadPlans()
        async let b: Void = packs.loadPlans()
        _ = await (a, b)
        asked = true
        await packs.refresh()
        await club.refresh()
    }

    func buy(_ id: String) async -> SuiteShowcaseOutcome {
        guard offers.contains(where: { $0.id == id && !$0.owned }) else { return .failed }
        forget()
        let bought: Bool
        if ClubProductID.all.contains(id) {
            bought = await club.buy(planID: id)
            if bought { await packs.refresh() }   // the club brings every pack
        } else if let pack = PackCatalog.pack(forProductID: id) {
            bought = await packs.buy(pack)
        } else {
            bought = await packs.buySuite(planID: id)
            if bought { await club.refresh() }    // Player Won and Ultimate open the club
        }
        if bought { return .bought }
        return message == nil ? .cancelled : .failed
    }

    /// One App Store sync, so the person is asked to sign in once at most.
    func restore() async {
        forget()
        await packs.restore()
        await club.refresh()
    }

    private func forget() { club.message = nil; packs.message = nil }
}
