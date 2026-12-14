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
}
#endif
