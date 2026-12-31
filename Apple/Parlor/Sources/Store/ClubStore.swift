// SPDX-License-Identifier: AGPL-3.0-or-later
//
// ClubStore: StoreKit 2 for Neon Club (monthly, yearly, lifetime), and the Player Won / Ultimate benefit.
// The decisions live in Core/ClubPolicy.swift; this file only gathers the facts and publishes them. Everyone is treated the same
// (no install-date exemption). The last verified membership is remembered so a member is not locked while offline.
//
import Foundation
import Observation
import StoreKit

enum ClubProductID {
    static let monthly = "com.blainemiller.parlor.club.monthly"
    static let yearly = "com.blainemiller.parlor.club.yearly"
    static let lifetime = "com.blainemiller.parlor.club.lifetime"
    static let all = [monthly, yearly, lifetime]
}

/// Where the facts come from. Nothing here touches UI state, so it is callable from default arguments.
struct ClubBridge: Sendable {
    static let shared = ClubBridge()

    /// A verified, unrevoked club purchase (a live subscription or the lifetime).
    func ownsClub() async -> Bool {
        for await result in Transaction.currentEntitlements {
            if case .verified(let tx) = result, tx.revocationDate == nil, ClubProductID.all.contains(tx.productID) { return true }
        }
        return false
    }

    /// Player Won / Ultimate carry the club benefits (SuiteAccess `grants(.neonClub)`).
    func suiteGrants() async -> Bool { await SuiteBridge.shared.grantsNeonClub() }

    func products() async -> [Product] {
        ((try? await Product.products(for: ClubProductID.all)) ?? []).sorted { $0.price < $1.price }
    }

    func buy(_ product: Product) async throws -> Bool {
        if case .success(.verified(let tx)) = try await product.purchase() { await tx.finish(); return true }
        return false
    }

}

/// One plan as the screen shows it. Built from the StoreKit product (the only source of prices), or supplied by a capture.
struct ClubPlan: Identifiable, Equatable {
    let id: String
    let price: Decimal
    let displayPrice: String
    /// Days of the free trial the App Store would give this person now; nil when there is none, or it was used.
    var trialDays: Int? = nil
}

extension Product {
    /// Length in days of the free trial this person can still have. nil when the plan has none or they had it already, so no screen promises
    /// a trial the App Store will not give.
    func freeTrialDays() async -> Int? {
        guard let plan = subscription, let offer = plan.introductoryOffer, offer.paymentMode == .freeTrial, await plan.isEligibleForIntroOffer else { return nil }
        let n = offer.period.value
        switch offer.period.unit {
        case .day: return n
        case .week: return n * 7
        case .month: return n * 30
        case .year: return n * 365
        @unknown default: return nil
        }
    }
}

/// A plain, thread-safe mirror of "is every club feature open", for code that is not on the main actor (capture, the emulation
/// session). `ClubStore` keeps it current from the remembered membership at launch, then from StoreKit.
enum ClubAccess {
    nonisolated(unsafe) static var isOpen = false
}

@Observable
@MainActor
final class ClubStore {
    static let shared = ClubStore()

    private(set) var isMember: Bool
    private(set) var products: [Product] = []
    private(set) var isWorking = false
    var message: String?
    /// App Review screenshots and previews only: the simulator has no StoreKit products, so a capture sets what the screen shows.
    var captureOpen: Bool? { didSet { publish() } }
    var capturePlans: [ClubPlan] = []
    /// What the screen offers: the StoreKit products, or (capture rig only) the plans it was handed.
    var plans: [ClubPlan] {
        products.isEmpty ? capturePlans : products.map { ClubPlan(id: $0.id, price: $0.price, displayPrice: $0.displayPrice, trialDays: trials[$0.id]) }
    }
    private var trials: [String: Int] = [:]

    /// Every club feature is available: a member (own purchase, Player Won, Ultimate).
    var isOpen: Bool { captureOpen ?? ClubPolicy.isOpen(member: isMember) }

    func allows(_ feature: ClubFeature) -> Bool { isOpen }
    func canSaveSlot(_ n: Int, existing: Set<Int>) -> Bool { ClubPolicy.canSaveSlot(n, existing: existing, open: isOpen) }

    @ObservationIgnored private let bridge: ClubBridge
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let ownsClub: () async -> Bool
    @ObservationIgnored private let suiteGrants: () async -> Bool
    @ObservationIgnored private let loadProducts: () async -> [Product]
    @ObservationIgnored private let purchase: ((String) async throws -> Bool)?
    @ObservationIgnored private static let memberKey = "parlor.club.member"
    @ObservationIgnored private var updates: Task<Void, Never>?

    init(bridge: ClubBridge = .shared,
         defaults: UserDefaults = .standard,
         ownsClub: (() async -> Bool)? = nil,
         suiteGrants: (() async -> Bool)? = nil,
         products: (() async -> [Product])? = nil,
         purchase: ((String) async throws -> Bool)? = nil) {
        self.bridge = bridge
        self.defaults = defaults
        self.ownsClub = ownsClub ?? { await bridge.ownsClub() }
        self.suiteGrants = suiteGrants ?? { await bridge.suiteGrants() }
        self.loadProducts = products ?? { await bridge.products() }
        self.purchase = purchase
        isMember = defaults.bool(forKey: Self.memberKey)
        publish()
    }

    private func publish() { ClubAccess.isOpen = isOpen }

    func start() {
        guard updates == nil else { return }
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let tx) = result { await tx.finish() }
                await self?.refresh()
            }
        }
        Task { await refresh() }
    }

    func refresh() async {
        let member = await ownsClub() ? true : await suiteGrants()
        isMember = member
        defaults.set(member, forKey: Self.memberKey)
        publish()
        await loadPlans()
    }

    /// The prices, from the App Store. Separate from `refresh`, which also asks iCloud and can take a while.
    func loadPlans() async {
        guard products.isEmpty else { return }
        let found = await loadProducts()
        for product in found { trials[product.id] = await product.freeTrialDays() }
        products = found
    }

    /// True once the App Store confirmed the purchase and the club is open.
    @discardableResult
    func buy(planID: String) async -> Bool {
        isWorking = true; defer { isWorking = false }
        do {
            let bought: Bool
            if let purchase { bought = try await purchase(planID) }
            else if let product = products.first(where: { $0.id == planID }) { bought = try await bridge.buy(product) }
            else { bought = false }
            if bought { await refresh() }
            return bought
        } catch { message = error.localizedDescription; return false }
    }
}
