// SPDX-License-Identifier: AGPL-3.0-or-later
//
// App Review screenshots for the three pack products: the real pack screen, drawn in the app-hosted test on the iPhone simulator
// (which has no StoreKit products, so the prices come from `PackStore.capturePrices`). The PNG is written to a fixed host folder and
// attached to the test result; it never touches the player's data. It is also a smoke test that the screen lays out at phone size.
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
    static let outDir = "/tmp/parlor-pack-shots"

    func testPackScreenIsDrawnAtPhoneSize() async throws {
        let defaults = UserDefaults(suiteName: "PackScreenshotTests.\(UUID().uuidString)")!
        let store = PackStore(source: NoSource(), claim: FreePackClaim(primary: MemoryClaim(), secondary: MemoryClaim()), defaults: defaults,
                              suiteCovers: { false }, suiteProducts: { [] }, grantsClub: { false }, clubCovers: { false })
        for p in PackID.allCases { store.capturePrices[p] = "$1.99" }

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: PackSheet(store: store).preferredColorScheme(.dark))
        window.rootViewController = host
        window.frame = scene.screen.bounds
        window.makeKeyAndVisible()
        try await Task.sleep(nanoseconds: 1_500_000_000)

        let renderer = UIGraphicsImageRenderer(size: window.bounds.size)
        let image = renderer.image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        XCTAssertGreaterThan(image.size.width, 300)
        let png = try XCTUnwrap(image.pngData())
        try FileManager.default.createDirectory(atPath: Self.outDir, withIntermediateDirectories: true)
        try png.write(to: URL(fileURLWithPath: "\(Self.outDir)/packs.png"))
        let attachment = XCTAttachment(image: image); attachment.name = "packs"; attachment.lifetime = .keepAlways
        add(attachment)
        window.isHidden = true
    }

    // MARK: Neon Club contact sheets (written to /tmp/parlor-club-shots; the prices are capture-only stand-ins)

    static let clubOut = "/tmp/parlor-club-shots"
    private static let plans = [ClubPlan(id: ClubProductID.monthly, price: Decimal(string: "4.99")!, displayPrice: "$4.99"),
                                ClubPlan(id: ClubProductID.yearly, price: Decimal(string: "39.99")!, displayPrice: "$39.99"),
                                ClubPlan(id: ClubProductID.lifetime, price: Decimal(string: "79.99")!, displayPrice: "$79.99")]

    private func clubStore(owns: Bool = false, early: Bool = false) async -> ClubStore {
        let memory = MemoryClaim()
        let store = ClubStore(defaults: UserDefaults(suiteName: "ClubShots.\(UUID().uuidString)")!, memory: memory, cutoff: "15",
                              ownsClub: { owns }, suiteGrants: { false }, products: { [] },
                              appInstall: { (early ? "14" : "15", .production) })
        store.capturePlans = Self.plans
        await store.refresh()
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
        try FileManager.default.createDirectory(atPath: Self.clubOut, withIntermediateDirectories: true)
        try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: "\(Self.clubOut)/\(name).png"))
        let a = XCTAttachment(image: image); a.name = name; a.lifetime = .keepAlways; add(a)
        window.isHidden = true
    }

    private static let phone = CGSize(width: 402, height: 2300)
    private static let pad = CGSize(width: 1024, height: 1700)

    func testClubScreens() async throws {
        let free = await clubStore()
        let early = await clubStore(early: true)
        let member = await clubStore(owns: true)
        for (tag, size) in [("phone", Self.phone), ("pad", Self.pad)] {
            try await shoot(ClubSheet(store: free), size: size, name: "club-free-\(tag)")
            try await shoot(ClubSheet(store: early), size: size, name: "club-early-\(tag)")
            try await shoot(ClubSheet(store: member), size: size, name: "club-member-\(tag)")
        }
        XCTAssertFalse(free.isOpen)
        XCTAssertTrue(early.isEarlySupporter)
        XCTAssertTrue(member.isMember)
    }

    func testLockedControlsShowTheClubChip() async throws {
        ClubStore.shared.captureOpen = false
        defer { ClubStore.shared.captureOpen = nil }
        let list = List { DisplayOptions(settings: .constant(DisplaySettings())) }.parlorList().parlorRows().parlorScreen(tint: Palette.violet)
        try await shoot(list, size: CGSize(width: 402, height: 874), name: "locked-picture-options")
    }

    func testPackStoreAtPadWidth() async throws {
        let defaults = UserDefaults(suiteName: "PackShots.\(UUID().uuidString)")!
        let store = PackStore(source: NoSource(), claim: FreePackClaim(primary: MemoryClaim(), secondary: MemoryClaim()), defaults: defaults,
                              suiteCovers: { false }, suiteProducts: { [] }, grantsClub: { false }, clubCovers: { false })
        for p in PackID.allCases { store.capturePrices[p] = "$1.99" }
        try await shoot(PackSheet(store: store), size: Self.phone, name: "packs-phone")
        try await shoot(PackSheet(store: store), size: Self.pad, name: "packs-pad")
    }
}
#endif
