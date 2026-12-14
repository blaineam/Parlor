// SPDX-License-Identifier: AGPL-3.0-or-later
// StoreKit 2 adapter for Neon Club (docs/NEON-CLUB.md). Receipts and identity never leave the device; transactions that
// StoreKit cannot verify are ignored. Nothing here touches games, saves or sync.
import Foundation
import Observation
import StoreKit

@MainActor @Observable
final class ClubStore {
    static let shared = ClubStore()

    internal(set) var entitlement: ClubEntitlement
    private(set) var products: [ClubPlan: Product] = [:]
    private(set) var productsFailed = false
    private(set) var loadingProducts = false
    private(set) var busy = false
    var notice: String?
    var showManageSheet = false
    /// Price text per plan: StoreKit's localised price, or fixed demo text when a screenshot rig passes `--club-demo` (DEBUG builds only).
    var prices: [ClubPlan: String] {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--club-demo") { return [.monthly: "$4.99", .yearly: "$39.99", .lifetime: "$79.99"] }
        #endif
        return products.mapValues(\.displayPrice)
    }

    private let cache: ClubCache
    /// Asks the App Store to re-sync purchases. Tests replace it (the real call can wait for an Apple Account sign-in).
    var syncPurchases: @MainActor () async throws -> Void = { try await AppStore.sync() }
    private var listener: Task<Void, Never>?

    init(cache: ClubCache = ClubCache()) {
        self.cache = cache
        entitlement = cache.load().effective(at: Date())
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--club-member") {
            entitlement = ClubEntitlement(state: .member(plan: .yearly, expires: Date().addingTimeInterval(86400 * 200)), source: .appStore, verifiedAt: Date())
        }
        #endif
    }

    var isMember: Bool { entitlement.effective(at: Date()).state.isMember }
    func allows(_ feature: ClubFeature) -> Bool { ClubGate.allows(feature, entitlement) }
    func canApplyCosmetic(id: String) -> Bool { ClubGate.canApplyCosmetic(id: id, entitlement) }

    /// Start listening for purchases made elsewhere (another device, Ask to Buy, renewals) and load the current entitlement.
    func start() {
        guard listener == nil else { return }
        listener = Task { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let t) = result { await t.finish() }
                await self?.refresh()
            }
        }
        Task { await refresh(); await loadProducts() }
    }

    func refresh() async {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--club-member") { return }   // screenshot rig: keep the fake member
        #endif
        var records: [ClubTransaction] = []
        for await result in Transaction.currentEntitlements {
            guard case .verified(let t) = result else { continue }
            records.append(ClubTransaction(productID: t.productID, purchaseDate: t.purchaseDate, expirationDate: t.expirationDate, revocationDate: t.revocationDate))
        }
        let now = Date()
        let state = ClubResolver.resolve(records, now: now)
        entitlement = ClubEntitlement(state: state, source: state.isMember ? .appStore : .none, verifiedAt: now)
        cache.save(entitlement)
    }

    func loadProducts() async {
        loadingProducts = true; defer { loadingProducts = false }
        do {
            let found = try await Product.products(for: ClubPlan.allCases.map(\.productID))
            var map: [ClubPlan: Product] = [:]
            for p in found { if let plan = ClubPlan(productID: p.id) { map[plan] = p } }
            products = map
            productsFailed = map.isEmpty
        } catch { productsFailed = true }
    }

    func purchase(_ plan: ClubPlan) async {
        guard let product = products[plan], !busy else { return }
        busy = true; notice = nil; defer { busy = false }
        do {
            switch try await product.purchase() {
            case .success(let result):
                if case .verified(let t) = result { await t.finish(); await refresh() }
                else { notice = String(localized: "The purchase could not be verified. Try Restore Purchases.", table: "Club") }
            case .pending: notice = String(localized: "The purchase is waiting for approval.", table: "Club")
            case .userCancelled: break
            @unknown default: break
            }
        } catch { notice = error.localizedDescription }
    }

    func restore() async {
        guard !busy else { return }
        busy = true; notice = nil; defer { busy = false }
        do { try await syncPurchases() } catch { notice = error.localizedDescription; return }
        await refresh()
        notice = isMember ? String(localized: "Purchases restored.", table: "Club") : String(localized: "No Neon Club purchase was found for this Apple Account.", table: "Club")
    }
}
