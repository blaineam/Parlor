import XCTest
import MillerSuite
import StoreKit
@testable import Parlor

/// Ultimate Lifetime (one payment, every app and game): the plumbing around the card and the offer-code button.
/// What the store returns is covered where a real StoreKit exists; here the ids and rules that must match App Store Connect.
@MainActor
final class LifetimeUnlockTests: XCTestCase {
    private var expectedID: String { PackCatalog.bundleID.replacingOccurrences(of: "-", with: "_") + ".suite.ultimate.lifetime" }

    func testTheLifetimeProductIsListedForSaleForUltimateOnly() {
        let ids = StoreKitSuiteSource.productIDs(bundleID: PackCatalog.bundleID, family: .game)
        XCTAssertEqual(ids.filter { SuiteProductID.parse($0)?.period == .lifetime }, [expectedID])
        XCTAssertEqual(SuiteProductID.parse(expectedID)?.tier, .ultimate)
        XCTAssertTrue(SuiteProductID.parse(expectedID)?.belongs(to: PackCatalog.bundleID) ?? false)
    }

    func testNoLifetimeForPlayerWonOrTheSuiteTier() {
        XCTAssertNil(SuiteProductID.parse(PackCatalog.bundleID + ".suite.playerwon.lifetime"))
        XCTAssertNil(SuiteProductID.parse(PackCatalog.bundleID + ".suite.suite.lifetime"))
    }

    func testTheCardIsHiddenUntilTheStoreReturnsTheProduct() {
        let store = PackStore(suiteCovers: { false }, suiteProducts: { [] }, grantsClub: { false }, clubCovers: { false })
        XCTAssertTrue(store.suiteProducts.filter { SuiteProductID.parse($0.id)?.period == .lifetime }.isEmpty, "no store products yet, so no lifetime card")
    }

    func testTheRedeemSheetIsOfferedOnIPhoneAndIPad() {
        XCTAssertTrue(SuiteOfferCode.isSupported)
    }

    func testTheLifetimeCopyIsTranslatedAndCarriesNoPrice() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Apple/Parlor/Sources/Sync/App/Localizable.xcstrings")
        guard let data = try? Data(contentsOf: url) else { throw XCTSkip("Apple/Parlor/Sources/Sync/App/Localizable.xcstrings not reachable from the test runner") }
        let strings = try XCTUnwrap((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["strings"] as? [String: [String: Any]])
        for key in ["Ultimate Lifetime", "One payment. Every app and game, for good.", "Buy for %@", "Redeem offer code", SuiteCopy.lifetimeNote] {
            let locs = try XCTUnwrap(strings[key]?["localizations"] as? [String: Any], "missing string: \(key.prefix(40))")
            for locale in ["de", "es", "fr", "it", "ja", "ko", "pt-BR", "zh-Hans"] {
                XCTAssertNotNil(locs[locale], "\(key.prefix(40)) has no \(locale)")
            }
        }
        XCTAssertFalse(SuiteCopy.lifetimeNote.contains("$"))
    }
}
