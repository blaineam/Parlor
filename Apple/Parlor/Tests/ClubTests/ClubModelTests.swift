// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest
#if canImport(ParlorClubCore)
@testable import ParlorClubCore
#endif

final class ClubModelTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func tx(_ p: ClubPlan, exp: TimeInterval? = nil, revoked: Bool = false) -> ClubTransaction {
        ClubTransaction(productID: p.productID, purchaseDate: now - 100, expirationDate: exp.map { now + $0 }, revocationDate: revoked ? now - 1 : nil)
    }

    func testProductIDsMatchAppStoreConnect() {
        XCTAssertEqual(ClubPlan.monthly.productID, "com.blainemiller.parlor.club.monthly")
        XCTAssertEqual(ClubPlan.yearly.productID, "com.blainemiller.parlor.club.yearly")
        XCTAssertEqual(ClubPlan.lifetime.productID, "com.blainemiller.parlor.club.lifetime")
        XCTAssertEqual(ClubPlan(productID: "com.blainemiller.parlor.club.yearly"), .yearly)
        XCTAssertNil(ClubPlan(productID: "com.blainemiller.parlor.other"))
    }
    func testNoTransactionsIsNotMember() { XCTAssertEqual(ClubResolver.resolve([], now: now), .none) }
    func testActiveSubscription() {
        XCTAssertEqual(ClubResolver.resolve([tx(.monthly, exp: 86400)], now: now), .member(plan: .monthly, expires: now + 86400))
    }
    func testExpiredAndRevokedIgnored() {
        XCTAssertEqual(ClubResolver.resolve([tx(.monthly, exp: -1), tx(.yearly, exp: 999, revoked: true), tx(.lifetime, revoked: true)], now: now), .none)
    }
    func testLifetimeWinsAndNeverExpires() {
        XCTAssertEqual(ClubResolver.resolve([tx(.yearly, exp: 1000), tx(.lifetime)], now: now), .member(plan: .lifetime, expires: nil))
    }
    func testLatestExpiryWins() {
        XCTAssertEqual(ClubResolver.resolve([tx(.monthly, exp: 100), tx(.yearly, exp: 5000)], now: now), .member(plan: .yearly, expires: now + 5000))
    }
    func testSubscriptionWithoutExpiryIsIgnored() { XCTAssertEqual(ClubResolver.resolve([tx(.monthly)], now: now), .none) }

    func testCachedSubscriptionHonouredOnlyUntilItsOwnExpiry() {
        let e = ClubEntitlement(state: .member(plan: .monthly, expires: now + 10), source: .appStore, verifiedAt: now)
        XCTAssertTrue(ClubGate.allows(.cloudLibrary, e, now: now))
        XCTAssertFalse(ClubGate.allows(.cloudLibrary, e, now: now + 11))
    }
    func testLifetimeCachedForeverOffline() {
        let e = ClubEntitlement(state: .member(plan: .lifetime, expires: nil), source: .appStore, verifiedAt: now)
        XCTAssertTrue(ClubGate.allows(.cosmeticExtras, e, now: now + 86400 * 3650))
    }

    // The owner's rule: a non-member keeps everything that exists today, on every platform including tvOS.
    func testNonMemberKeepsEveryFreeCapability() {
        for c in FreeCapability.allCases { XCTAssertTrue(ClubGate.allows(c, .none), "\(c) must never be gated") }
        XCTAssertTrue(FreeCapability.allCases.contains(.tvStandalone))
        XCTAssertTrue(FreeCapability.allCases.contains(.gameAndDiscFileSync))
    }
    func testClubFeaturesAreNotFreeCapabilities() {
        let free = Set(FreeCapability.allCases.map(\.rawValue)), club = Set(ClubFeature.allCases.map(\.rawValue))
        XCTAssertTrue(free.isDisjoint(with: club))
        for f in ClubFeature.allCases { XCTAssertFalse(ClubGate.allows(f, .none)) }
    }
    func testCosmeticGateOnlyTouchesClubIDs() {
        XCTAssertTrue(ClubGate.canApplyCosmetic(id: "parlor.classic.nes", .none))
        XCTAssertTrue(ClubGate.canApplyCosmetic(id: "user.my-skin", .none))
        XCTAssertFalse(ClubGate.canApplyCosmetic(id: "club.aurora.nes", .none))
        let member = ClubEntitlement(state: .member(plan: .lifetime, expires: nil), source: .appStore, verifiedAt: now)
        XCTAssertTrue(ClubGate.canApplyCosmetic(id: "club.aurora.nes", member))
    }

    /// The free sync path must not know the club exists: adding a club check there fails this test.
    func testSyncCoreNeverReferencesTheClub() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Sync/Core")
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 5)
        for f in files {
            let text = try String(contentsOf: f, encoding: .utf8)
            for word in ["Club", "ClubGate", "ClubEntitlement", "StoreKit", "isMember"] {
                XCTAssertFalse(text.contains(word), "\(f.lastPathComponent) must not reference \(word): file sync is free for everyone")
            }
        }
    }
    /// The app-side sync service and tvOS profile code must not gate on the club either.
    func testSyncAppCodeNeverGatesOnTheClub() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Sync/App")
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        for f in files {
            let text = try String(contentsOf: f, encoding: .utf8)
            XCTAssertFalse(text.contains("ClubGate") || text.contains("ClubStore"), "\(f.lastPathComponent) must not gate sync on the club")
        }
    }

    func testCacheRoundTripAndRelease() {
        let d = UserDefaults(suiteName: "club-test-\(UUID().uuidString)")!
        let c = ClubCache(defaults: d)
        XCTAssertEqual(c.load(), .none)
        let e = ClubEntitlement(state: .member(plan: .yearly, expires: now + 5), source: .appStore, verifiedAt: now)
        c.save(e); XCTAssertEqual(c.load(), e); c.clear(); XCTAssertEqual(c.load(), .none)
        XCTAssertFalse(ClubRelease.isOpen)
        XCTAssertFalse(ClubRelease.storefrontVisible(debug: false, arguments: []))
        XCTAssertTrue(ClubRelease.storefrontVisible(debug: false, arguments: ["--club"]))
    }
}

final class ClubThemeTests: XCTestCase {
    let member = ClubEntitlement(state: .member(plan: .lifetime, expires: nil), source: .appStore, verifiedAt: Date())

    func hue(_ rgb: UInt32) -> Double {
        let r = Double((rgb >> 16) & 255) / 255, g = Double((rgb >> 8) & 255) / 255, b = Double(rgb & 255) / 255
        let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
        if d < 0.04 { return -1 }
        var h: Double
        if mx == r { h = ((g - b) / d).truncatingRemainder(dividingBy: 6) } else if mx == g { h = (b - r) / d + 2 } else { h = (r - g) / d + 4 }
        h *= 60; if h < 0 { h += 360 }
        return h
    }

    func testEveryThemeIsClubGatedAndNeverYellow() {
        XCTAssertGreaterThanOrEqual(ClubThemes.all.count, 6)
        for t in ClubThemes.all {
            XCTAssertTrue(ClubGate.isClubCosmetic(id: t.id), t.id)
            for c in [t.wallTop, t.wallBottom, t.cabinetBody, t.cabinetPanel, t.handheldBody, t.accent] {
                let h = hue(c); XCTAssertFalse(h >= 38 && h <= 75, "\(t.id) #\(String(c, radix: 16)) is yellow, gold or amber (hue \(h))")
            }
        }
        XCTAssertEqual(Set(ClubThemes.all.map(\.id)).count, ClubThemes.all.count)
    }
    func testThemeAppliesOnlyForMembers() {
        let id = ClubThemes.all[0].id
        XCTAssertNil(ClubThemes.active(id: id, entitlement: .none))
        XCTAssertEqual(ClubThemes.active(id: id, entitlement: member)?.id, id)
        XCTAssertNil(ClubThemes.active(id: nil, entitlement: member))
        XCTAssertNil(ClubThemes.active(id: "unknown", entitlement: member))
    }
    func testLapsedMemberKeepsTheChoiceButSeesTheFreeLook() {
        let id = ClubThemes.all[1].id
        let lapsed = ClubEntitlement(state: .member(plan: .monthly, expires: Date().addingTimeInterval(-5)), source: .appStore, verifiedAt: Date())
        XCTAssertNil(ClubThemes.active(id: id, entitlement: lapsed))
    }
}
