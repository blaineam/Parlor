// SPDX-License-Identifier: AGPL-3.0-or-later
import StoreKit
import XCTest
@testable import Parlor

private final class MemoryBacking: ClaimBacking {
    var value: String?
    func read() -> String? { value }
    func write(_ v: String) { value = v }
}

private final class Facts: @unchecked Sendable {
    var owns = false
    var suite = false
}

@MainActor
final class ClubStoreTests: XCTestCase {
    private func make(_ facts: Facts, defaults: UserDefaults? = nil) -> ClubStore {
        ClubStore(defaults: defaults ?? UserDefaults(suiteName: "ClubStoreTests.\(UUID().uuidString)")!,
                  ownsClub: { facts.owns }, suiteGrants: { facts.suite }, products: { [] })
    }

    override func tearDown() { ClubAccess.isOpen = false }

    func testNewInstallIsLockedUntilItJoins() async {
        let facts = Facts()
        let store = make(facts)
        await store.refresh()
        XCTAssertFalse(store.isOpen)
        XCTAssertFalse(ClubAccess.isOpen, "the thread-safe mirror follows the store")
        XCTAssertTrue(store.allows(.cheats) == false)
        facts.owns = true
        await store.refresh()
        XCTAssertTrue(store.isOpen)
        XCTAssertTrue(ClubAccess.isOpen)
    }

    func testNobodyIsExemptByInstallDate() async {
        let store = make(Facts())
        XCTAssertFalse(store.isOpen, "a fresh store with nothing remembered is the free tier")
        await store.refresh()
        XCTAssertFalse(store.isOpen)
        XCTAssertFalse(ClubAccess.isOpen)
    }

    func testMembershipIsRememberedForTheNextLaunch() async {
        let defaults = UserDefaults(suiteName: "ClubRemember.\(UUID().uuidString)")!
        let facts = Facts(); facts.owns = true
        await make(facts, defaults: defaults).refresh()
        let next = make(Facts(), defaults: defaults)
        XCTAssertTrue(next.isOpen, "a member is not locked at launch while StoreKit is still answering")
        XCTAssertTrue(ClubAccess.isOpen)
        await next.refresh()
        XCTAssertFalse(next.isOpen, "a lapsed membership locks once StoreKit says so")
    }

    func testPlayerWonOpensTheClubAndLapseLocksAgain() async {
        let facts = Facts()
        let store = make(facts)
        facts.suite = true
        await store.refresh()
        XCTAssertTrue(store.isMember)
        XCTAssertTrue(store.isOpen)
        facts.suite = false
        await store.refresh()
        XCTAssertFalse(store.isOpen)
    }

    func testSaveCapOnlyBlocksNewSlots() async {
        let store = make(Facts())
        await store.refresh()
        XCTAssertTrue(store.canSaveSlot(3, existing: [1, 2]))
        XCTAssertFalse(store.canSaveSlot(4, existing: [1, 2, 3]))
        XCTAssertTrue(store.canSaveSlot(2, existing: [1, 2, 3]))
    }

    func testFreePictureIsTheAspectCorrectDefaultAndSavedChoicesAreKept() {
        var d = DisplaySettings()
        d.scaling = .stretch; d.filter = .nearest; d.look = .crt; d.crop = .off
        let free = d.limitedToFree(true)
        XCTAssertEqual(free.scaling, .aspectFit)
        XCTAssertEqual(free.filter, .sharp)
        XCTAssertEqual(free.look, .clean)
        XCTAssertEqual(free.crop, .auto)
        XCTAssertEqual(d.limitedToFree(false), d, "an open club draws what was saved")
        XCTAssertEqual(d.look, .crt, "the saved choice itself is untouched")
    }

    func testClubMembersGetPacksThroughThePackStore() async {
        let defaults = UserDefaults(suiteName: "ClubPack.\(UUID().uuidString)")!
        let store = PackStore(source: NoSource(), claim: FreePackClaim(primary: MemoryBacking(), secondary: MemoryBacking()), defaults: defaults,
                              suiteCovers: { false }, suiteProducts: { [] }, grantsClub: { false }, clubCovers: { true })
        await store.refresh()
        XCTAssertEqual(store.entitlements.source(of: .pocket), .club)
    }
}

private struct NoSource: PackPurchaseSource {
    func purchasedPacks() async -> Set<PackID> { [] }
    func products() async -> [PackID: Product] { [:] }
    func purchase(_ pack: PackID) async throws -> Bool { false }
    func sync() async {}
}
