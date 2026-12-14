// SPDX-License-Identifier: AGPL-3.0-or-later
// StoreKit Testing against Support/Parlor.storekit: purchase, restore, expiry and refund move ClubStore's entitlement.
// Runs on a simulator (ParlorTests), so it belongs to the CI / QA-guest lane, not the host Mac.
import StoreKit
import StoreKitTest
import XCTest
@testable import Parlor

@MainActor
final class ClubStoreKitTests: XCTestCase {
    var session: SKTestSession!
    var store: ClubStore!

    override func setUp() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Parlor", withExtension: "storekit"), "Parlor.storekit is bundled into this test target")
        session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState(); session.clearTransactions()
        session.disableDialogs = true
        session.askToBuyEnabled = false
        let d = UserDefaults(suiteName: "club-sk-\(UUID().uuidString)")!
        store = ClubStore(cache: ClubCache(defaults: d))
        store.syncPurchases = { }
        await store.loadProducts()
    }

    func testProductsLoadFromTheConfiguration() {
        XCTAssertEqual(Set(store.products.keys), Set(ClubPlan.allCases))
        XCTAssertEqual(store.products[.monthly]?.displayPrice, "$4.99")
        XCTAssertEqual(store.products[.yearly]?.displayPrice, "$39.99")
        XCTAssertEqual(store.products[.lifetime]?.displayPrice, "$79.99")
        XCTAssertFalse(store.isMember)
    }

    /// Buys through the app's own purchase path (Product.purchase inside ClubStore), not SKTestSession.buyProduct, which throws
    /// notEntitled on the CI runner.
    private func buy(_ plan: ClubPlan) async {
        await store.purchase(plan)
        await store.refresh()
    }

    func testMonthlyPurchaseMakesAMemberAndExpiryEndsIt() async throws {
        await buy(.monthly)
        XCTAssertTrue(store.isMember, "notice: \(store.notice ?? "none")")
        XCTAssertTrue(store.allows(.cloudLibrary)); XCTAssertTrue(store.canApplyCosmetic(id: "club.test"))
        try session.expireSubscription(productIdentifier: ClubPlan.monthly.productID)
        await store.refresh()
        XCTAssertFalse(store.isMember)
        XCTAssertFalse(store.canApplyCosmetic(id: "club.test"))
        XCTAssertTrue(store.canApplyCosmetic(id: "parlor.classic.nes"), "free items are never gated")
    }

    func testLifetimeAndRefund() async throws {
        await buy(.lifetime)
        XCTAssertEqual(store.entitlement.state, .member(plan: .lifetime, expires: nil), "notice: \(store.notice ?? "none")")
        var id: UInt?
        for await r in Transaction.currentEntitlements { if case .verified(let t) = r { id = UInt(t.id) } }
        try session.refundTransaction(identifier: try XCTUnwrap(id))
        await store.refresh()
        XCTAssertFalse(store.isMember)
    }

    func testRestoreFindsExistingPurchase() async throws {
        await buy(.yearly)
        store.entitlement = .none
        await store.restore()
        XCTAssertTrue(store.isMember)
        XCTAssertNotNil(store.notice)
    }

    func testNonMemberStillHasEveryFreeCapability() {
        for c in FreeCapability.allCases { XCTAssertTrue(ClubGate.allows(c, store.entitlement)) }
    }
}
