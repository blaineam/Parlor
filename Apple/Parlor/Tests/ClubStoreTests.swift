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
    var install: (version: String?, environment: ClubEnvironment)?
    init(install: (version: String?, environment: ClubEnvironment)? = nil) { self.install = install }
}

@MainActor
final class ClubStoreTests: XCTestCase {
    private func make(_ facts: Facts, cutoff: String? = "15", memory: MemoryBacking = MemoryBacking(), defaults: UserDefaults? = nil) -> ClubStore {
        ClubStore(defaults: defaults ?? UserDefaults(suiteName: "ClubStoreTests.\(UUID().uuidString)")!, memory: memory, cutoff: cutoff,
                  ownsClub: { facts.owns }, suiteGrants: { facts.suite }, products: { [] }, appInstall: { facts.install })
    }

    override func tearDown() { ClubAccess.isOpen = true }

    func testNewInstallIsLockedUntilItJoins() async {
        let facts = Facts(install: ("15", .production))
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

    func testEarlyInstallKeepsEverythingAndIsRemembered() async {
        let memory = MemoryBacking()
        let store = make(Facts(install: ("14", .production)), memory: memory)
        await store.refresh()
        XCTAssertTrue(store.isOpen)
        XCTAssertTrue(store.isEarlySupporter)
        // Next launch, offline: the remembered answer still opens everything.
        let offline = make(Facts(install: nil), memory: memory)
        XCTAssertTrue(offline.isOpen)
        await offline.refresh()
        XCTAssertTrue(offline.isOpen)
    }

    func testUnverifiableNeverLocksAnyone() async {
        let noAnswer = make(Facts(install: nil))
        await noAnswer.refresh()
        XCTAssertTrue(noAnswer.isOpen)
        let noCutoff = make(Facts(install: ("15", .production)), cutoff: nil)
        await noCutoff.refresh()
        XCTAssertTrue(noCutoff.isOpen, "a build with no cutoff configured locks nobody")
    }

    func testSandboxAndXcodeNeverGrandfather() async {
        for env in [ClubEnvironment.sandbox, .xcode] {
            let store = make(Facts(install: ("1", env)))
            await store.refresh()
            XCTAssertFalse(store.isOpen, "\(env)")
        }
    }

    func testAVerifiedYesIsNotDowngradedByATestFlightBuild() async {
        let memory = MemoryBacking()
        await make(Facts(install: ("14", .production)), memory: memory).refresh()
        let testFlight = make(Facts(install: ("1", .sandbox)), memory: memory)
        await testFlight.refresh()
        XCTAssertTrue(testFlight.isOpen)
    }

    func testPlayerWonOpensTheClubAndLapseLocksAgain() async {
        let facts = Facts(install: ("15", .production))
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
        let store = make(Facts(install: ("15", .production)))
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
