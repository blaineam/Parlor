// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The plans screen drawn in the app-hosted test at phone and iPad size, for someone new and for a member, and a locked control with its chip.
// The simulator has no StoreKit products, so the prices are stand-ins. The PNGs go to a fixed host folder and into the test result; nothing touches
// the player's data. App Review pictures come from Tests/PlansUI.
#if os(iOS)
import StoreKit
import SwiftUI
import UIKit
import XCTest
@testable import Parlor

private final class MemoryClaim: ClaimBacking {
    var value: String?
    func read() -> String? { value }
    func write(_ v: String) { value = v }
}

private final class NoSource: PackPurchaseSource, @unchecked Sendable {
    func purchasedPacks() async -> Set<PackID> { [] }
    func products() async -> [PackID: Product] { [:] }
    func purchase(_ pack: PackID) async throws -> Bool { false }
    func sync() async {}
}

@MainActor
final class PackScreenshotTests: XCTestCase {
    static let outDir = "/tmp/parlor-plans-shots"

    private func plans(member: Bool) async -> PlansStore {
        let club = ClubStore(defaults: UserDefaults(suiteName: "PlansShots.\(UUID().uuidString)")!, ownsClub: { member }, suiteGrants: { false }, products: { [] })
        club.capturePlans = [ClubPlan(id: ClubProductID.monthly, price: Decimal(string: "4.99")!, displayPrice: "$4.99"),
                             ClubPlan(id: ClubProductID.yearly, price: Decimal(string: "39.99")!, displayPrice: "$39.99"),
                             ClubPlan(id: ClubProductID.lifetime, price: Decimal(string: "79.99")!, displayPrice: "$79.99")]
        let packs = PackStore(source: NoSource(), claim: FreePackClaim(primary: MemoryClaim(), secondary: MemoryClaim()), defaults: UserDefaults(suiteName: "PlansShots.\(UUID().uuidString)")!,
                              suiteCovers: { false }, suiteProducts: { [] }, activeTier: { nil }, clubCovers: { member })
        for p in PackID.allCases { packs.capturePrices[p] = "$1.99" }
        packs.captureSuitePlans = [SuitePlan(id: "com.blainemiller.parlor.suite.playerwon.yearly", price: Decimal(string: "70.00")!, displayPrice: "$70.00")]
        let store = PlansStore(club: club, packs: packs)
        await store.load()
        return store
    }

    private func shoot<V: View>(_ view: V, size: CGSize, name: String) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: view.preferredColorScheme(.dark))
        window.frame = CGRect(origin: .zero, size: size)
        window.makeKeyAndVisible()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let image = UIGraphicsImageRenderer(size: size).image { _ in window.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true) }
        try FileManager.default.createDirectory(atPath: Self.outDir, withIntermediateDirectories: true)
        try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: "\(Self.outDir)/\(name).png"))
        let a = XCTAttachment(image: image); a.name = name; a.lifetime = .keepAlways; add(a)
        window.isHidden = true
    }

    func testThePlansScreen() async throws {
        let free = await plans(member: false), member = await plans(member: true)
        for (tag, size) in [("phone", CGSize(width: 402, height: 874)), ("pad", CGSize(width: 1024, height: 1366))] {
            try await shoot(PlansSheet(store: free), size: size, name: "plans-free-\(tag)")
            try await shoot(PlansSheet(store: member), size: size, name: "plans-member-\(tag)")
        }
        XCTAssertFalse(free.isMember)
        XCTAssertTrue(member.isMember)
    }

    func testLockedControlsShowTheClubChip() async throws {
        ClubStore.shared.captureOpen = false
        defer { ClubStore.shared.captureOpen = nil }
        let list = List { DisplayOptions(settings: .constant(DisplaySettings())) }.parlorList().parlorRows().parlorScreen(tint: Palette.violet)
        try await shoot(list, size: CGSize(width: 402, height: 874), name: "locked-picture-options")
    }
}
#endif
