#if os(iOS)
import MillerSuite
import StoreKit
import StoreKitTest
import SwiftUI
import UIKit
import XCTest
@testable import Parlor

private final class MemoryClaim2: ClaimBacking {
    var value: String?
    func read() -> String? { value }
    func write(_ v: String) { value = v }
}

private final class NoSource2: PackPurchaseSource, @unchecked Sendable {
    func purchasedPacks() async -> Set<PackID> { [] }
    func products() async -> [PackID: Product] { [:] }
    func purchase(_ pack: PackID) async throws -> Bool { false }
    func sync() async {}
}

/// App Review screenshot of the Ultimate Lifetime purchase: the real pack screen with the products StoreKit returns
/// from `Support/Parlor.storekit`. Written to /tmp/parlor-lifetime-shots and attached to the result.
@MainActor
final class LifetimeReviewShotTests: XCTestCase {
    func testLifetimeReviewScreenshot() async throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Support/Parlor.storekit")
        let session = try SKTestSession(contentsOf: file)
        session.disableDialogs = true
        session.resetToDefaultState()
        session.clearTransactions()
        let ids = StoreKitSuiteSource.productIDs(bundleID: PackCatalog.bundleID, family: .game)
        let products = try await Product.products(for: ids)
        XCTAssertTrue(products.contains { SuiteProductID.parse($0.id)?.period == .lifetime }, "StoreKit must return the lifetime product")

        let defaults = UserDefaults(suiteName: "LifetimeReviewShotTests.\(UUID().uuidString)")!
        let store = PackStore(source: NoSource2(), claim: FreePackClaim(primary: MemoryClaim2(), secondary: MemoryClaim2()), defaults: defaults,
                              suiteCovers: { false }, suiteProducts: { products }, grantsClub: { false }, clubCovers: { false })
        for p in PackID.allCases { store.capturePrices[p] = "$1.99" }
        await store.refresh()

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: PackSheet(store: store).preferredColorScheme(.dark))
        window.rootViewController = host
        window.frame = scene.screen.bounds
        window.makeKeyAndVisible()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        // The lifetime card sits after the plan cards: capture three depths near the end of the sheet and keep all three.
        func all(_ v: UIView) -> [UIView] { [v] + v.subviews.flatMap(all) }
        let sv = try XCTUnwrap(all(host.view).compactMap { $0 as? UIScrollView }.max { $0.contentSize.height < $1.contentSize.height })
        let maxY = max(0, sv.contentSize.height - sv.bounds.height)
        try FileManager.default.createDirectory(atPath: "/tmp/parlor-lifetime-shots", withIntermediateDirectories: true)
        for (i, f) in [0.72, 0.85, 1.0].enumerated() {
            sv.setContentOffset(CGPoint(x: 0, y: maxY * f), animated: false)
            try await Task.sleep(nanoseconds: 800_000_000)
            let image = UIGraphicsImageRenderer(size: window.bounds.size).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
            try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: "/tmp/parlor-lifetime-shots/lifetime-\(i).png"))
            let a = XCTAttachment(image: image); a.name = "review-lifetime-\(i)"; a.lifetime = .keepAlways; add(a)
        }
        window.isHidden = true
    }
}
#endif
