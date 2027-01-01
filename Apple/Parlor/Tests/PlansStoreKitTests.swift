// SPDX-License-Identifier: AGPL-3.0-or-later
#if os(iOS)
import MillerSuite
import StoreKit
import StoreKitTest
import XCTest
@testable import Parlor

private final class MemoryPick: ClaimBacking {
    var value: String?
    func read() -> String? { value }
    func write(_ v: String) { value = v }
}

/// The plans screen's store with StoreKit's own simulated App Store (`Support/Parlor.storekit`): every purchase arrives with its price, and a
/// simulated purchase unlocks.
@MainActor
final class PlansStoreKitTests: XCTestCase {
    private var session: SKTestSession!

    override func setUp() async throws {
        session = try SKTestSession(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Support/Parlor.storekit"))
        session.resetToDefaultState()   // also turns the purchase dialogs back on, so it comes first
        session.clearTransactions()
        session.disableDialogs = true
    }
    override func tearDown() async throws {
        session.clearTransactions()
        session = nil
        ClubAccess.isOpen = false
    }

    /// Public builds have no app list, so the bundles are fetched by id here instead of through `SuiteBridge`.
    private func make() async throws -> (plans: PlansStore, club: ClubStore, packs: PackStore) {
        let ids = StoreKitSuiteSource.productIDs(bundleID: PackCatalog.bundleID, family: .game)
        let club = ClubStore(defaults: UserDefaults(suiteName: "PlansKit.\(UUID().uuidString)")!, suiteGrants: { false })
        let packs = PackStore(claim: FreePackClaim(primary: MemoryPick(), secondary: MemoryPick()), defaults: UserDefaults(suiteName: "PlansKit.\(UUID().uuidString)")!,
                              suiteCovers: { false }, suiteProducts: { (try? await Product.products(for: ids)) ?? [] }, activeTier: { nil })
        let plans = PlansStore(club: club, packs: packs)
        await plans.load()
        return (plans, club, packs)
    }

    func testEveryPurchaseArrivesWithItsPrice() async throws {
        let plans = try await make().plans
        let prices = Dictionary(uniqueKeysWithValues: plans.offers.map { ($0.id, $0.price) })
        let expected = ["club.monthly": "4.99", "club.yearly": "39.99", "club.lifetime": "79.99", "pack.tubes": "1.99", "pack.daylight": "1.99", "pack.pocket": "1.99",
                        "suite.playerwon.monthly": "7.00", "suite.playerwon.yearly": "70.00",
                        "suite.ultimate.monthly": "8.00", "suite.ultimate.yearly": "80.00", "suite.ultimate.lifetime": "800.00"]
        XCTAssertEqual(prices, Dictionary(uniqueKeysWithValues: expected.map { ("com.blainemiller.parlor.\($0)", Decimal(string: $1)!) }))
        XCTAssertTrue(plans.offers.allSatisfy { !$0.owned && !$0.displayPrice.isEmpty })
    }

    func testASimulatedPackPurchaseUnlocksThePack() async throws {
        let (plans, _, packs) = try await make()
        let outcome = await plans.buy(PackID.tubes.productID)
        XCTAssertEqual(outcome, .bought)
        XCTAssertEqual(packs.entitlements.source(of: .tubes), .purchased)
    }

    func testASimulatedClubPurchaseOpensTheClubAndThePacks() async throws {
        let (plans, club, packs) = try await make()
        let outcome = await plans.buy(ClubProductID.yearly)
        XCTAssertEqual(outcome, .bought)
        XCTAssertTrue(club.isOpen)
        XCTAssertEqual(packs.entitlements.source(of: .pocket), .club)
    }
}
#endif
