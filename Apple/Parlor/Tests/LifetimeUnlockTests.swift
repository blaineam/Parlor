import XCTest
import MillerSuite
import StoreKit
@testable import Parlor

/// Ultimate Lifetime (one payment, every app and game): the ids and rules that must match App Store Connect, and offer codes.
/// What the plans screen does with it is in PlansStoreTests.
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

    func testTheRedeemSheetIsOfferedOnIPhoneAndIPad() {
        XCTAssertTrue(SuiteOfferCode.isSupported)
    }
}
