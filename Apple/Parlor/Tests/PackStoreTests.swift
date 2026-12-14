// SPDX-License-Identifier: AGPL-3.0-or-later
import StoreKit
import XCTest
@testable import Parlor

private final class MemoryClaimBacking: ClaimBacking {
    var value: String?
    func read() -> String? { value }
    func write(_ v: String) { value = v }
}

private final class FakePackSource: PackPurchaseSource, @unchecked Sendable {
    var bought: Set<PackID> = []
    var synced = 0
    func purchasedPacks() async -> Set<PackID> { bought }
    func products() async -> [PackID: Product] { [:] }
    func purchase(_ pack: PackID) async throws -> Bool { bought.insert(pack); return true }
    func sync() async { synced += 1 }
}

@MainActor
final class PackStoreTests: XCTestCase {
    private func make(source: FakePackSource = FakePackSource(), suite: Bool = false, suiteBox: SuiteBox? = nil,
                      defaults: UserDefaults? = nil) -> (PackStore, FakePackSource, MemoryClaimBacking, UserDefaults) {
        let d = defaults ?? UserDefaults(suiteName: "PackStoreTests.\(UUID().uuidString)")!
        let k = MemoryClaimBacking()
        let box = suiteBox ?? SuiteBox(suite)
        let store = PackStore(source: source, claim: FreePackClaim(primary: k, secondary: MemoryClaimBacking()), defaults: d,
                              suiteCovers: { box.covers }, suiteProducts: { [] }, grantsClub: { false }, clubCovers: { false })
        return (store, source, k, d)
    }
    final class SuiteBox: @unchecked Sendable { var covers: Bool; init(_ c: Bool) { covers = c } }

    func testStartsLockedWithTheFreeAppIntact() async {
        let (store, _, _, _) = make()
        await store.refresh()
        for p in PackID.allCases { XCTAssertFalse(store.entitlements.isUnlocked(p)) }
        XCTAssertTrue(store.entitlements.canClaimFree)
        XCTAssertTrue(store.entitlements.allowsSkin(id: "parlor.slate.fourButton"))
    }

    func testPurchaseUnlocksOnlyThatPackAndSurvivesOfflineRelaunch() async {
        let (store, _, _, defaults) = make()
        await store.buy(.tubes)
        XCTAssertTrue(store.entitlements.isUnlocked(.tubes))
        XCTAssertFalse(store.entitlements.isUnlocked(.pocket))
        // A relaunch with no App Store answer still starts unlocked from the cached facts.
        let relaunched = PackStore(source: FakePackSource(), claim: FreePackClaim(primary: MemoryClaimBacking(), secondary: MemoryClaimBacking()),
                                   defaults: defaults, suiteCovers: { false }, suiteProducts: { [] }, grantsClub: { false }, clubCovers: { false })
        XCTAssertTrue(relaunched.entitlements.isUnlocked(.tubes))
    }

    func testRefundOrRevocationLocksAgain() async {
        let (store, source, _, _) = make()
        await store.buy(.daylight)
        source.bought = []   // transaction revoked
        await store.refresh()
        XCTAssertFalse(store.entitlements.isUnlocked(.daylight))
    }

    func testFreeClaimIsOnceOnly() async {
        let (store, _, _, _) = make()
        store.claimFree(.pocket)
        store.claimFree(.tubes)
        XCTAssertEqual(store.entitlements.freeClaim, .pocket)
        XCTAssertFalse(store.entitlements.canClaimFree)
        await store.refresh()
        XCTAssertEqual(store.entitlements.freeClaim, .pocket)
    }

    func testPlayerWonUnlocksAllAndLapsesButKeepsOwned() async {
        let box = SuiteBox(true)
        let (store, source, _, _) = make(suiteBox: box)
        source.bought = [.tubes]
        await store.refresh()
        for p in PackID.allCases { XCTAssertTrue(store.entitlements.isUnlocked(p)) }
        box.covers = false
        await store.refresh()
        XCTAssertTrue(store.entitlements.isUnlocked(.tubes))
        XCTAssertFalse(store.entitlements.isUnlocked(.daylight))
    }

    func testRestoreSyncsAndReports() async {
        let (store, source, _, _) = make()
        await store.restore()
        XCTAssertEqual(source.synced, 1)
        XCTAssertNotNil(store.message)
    }

    /// The real bridge must not report a club purchase nobody made. If it ever does, this lists what StoreKit handed over.
    func testTheRealStoreKitBridgeDoesNotInventAMembership() async {
        var seen: [String] = []
        for await result in Transaction.currentEntitlements {
            switch result { case .verified(let tx): seen.append("v:\(tx.productID)"); case .unverified(let tx, _): seen.append("u:\(tx.productID)") }
        }
        let owns = await ClubBridge.shared.ownsClub()
        XCTAssertFalse(owns, "currentEntitlements held: \(seen)")
    }
}
