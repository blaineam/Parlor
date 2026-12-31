// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The plans screen's list of what is for sale (Sources/Store/PlansStore.swift), without an App Store: every purchase is on it, buying unlocks,
// and nothing somebody already has is sold again.
//
import MillerSuite
import StoreKit
import XCTest
@testable import Parlor

private final class MemoryPick: ClaimBacking {
    var value: String?
    func read() -> String? { value }
    func write(_ v: String) { value = v }
}

/// What the App Store and the shared Miller Suite would say.
private final class Shop: PackPurchaseSource, @unchecked Sendable {
    var packs: Set<PackID> = []
    var club = false
    var tier: SuiteTier?
    var refuses = false
    var fails = false
    var synced = 0
    struct Refused: LocalizedError { var errorDescription: String? { "The App Store said no." } }

    private func pay() throws -> Bool {
        if fails { throw Refused() }
        return !refuses
    }
    func purchasedPacks() async -> Set<PackID> { packs }
    func products() async -> [PackID: Product] { [:] }
    func purchase(_ pack: PackID) async throws -> Bool { let ok = try pay(); if ok { packs.insert(pack) }; return ok }
    func sync() async { synced += 1 }
    func buyClub() throws -> Bool { let ok = try pay(); if ok { club = true }; return ok }
    func buySuite(_ id: String) throws -> Bool { let ok = try pay(); if ok { tier = SuiteProductID.parse(id)?.tier }; return ok }
}

@MainActor
final class PlansStoreTests: XCTestCase {
    static let clubs = ["monthly", "yearly", "lifetime"].map { "com.blainemiller.parlor.club.\($0)" }
    static let packs = ["tubes", "daylight", "pocket"].map { "com.blainemiller.parlor.pack.\($0)" }
    static let playerWon = ["monthly", "yearly"].map { "com.blainemiller.parlor.suite.playerwon.\($0)" }
    static let ultimate = ["monthly", "yearly", "lifetime"].map { "com.blainemiller.parlor.suite.ultimate.\($0)" }

    override func tearDown() async throws { ClubAccess.isOpen = false }

    private func make(_ shop: Shop, priced: Bool = true) async -> (plans: PlansStore, club: ClubStore, packs: PackStore) {
        let club = ClubStore(defaults: UserDefaults(suiteName: "Plans.\(UUID().uuidString)")!, ownsClub: { shop.club },
                             suiteGrants: { shop.tier.map(SuiteBenefit.neonClub.isGranted(by:)) ?? false }, products: { [] }, purchase: { _ in try shop.buyClub() })
        let packs = PackStore(source: shop, claim: FreePackClaim(primary: MemoryPick(), secondary: MemoryPick()), defaults: UserDefaults(suiteName: "Plans.\(UUID().uuidString)")!,
                              suiteCovers: { shop.tier?.covers(.game) ?? false }, suiteProducts: { [] }, activeTier: { shop.tier }, clubCovers: { shop.club },
                              purchaseSuite: { try shop.buySuite($0) })
        if priced {
            club.capturePlans = zip(Self.clubs, [4.99, 39.99, 79.99]).map { ClubPlan(id: $0, price: Decimal($1), displayPrice: "$\($1)") }
            for pack in PackID.allCases { packs.capturePrices[pack] = "$1.99" }
            packs.captureSuitePlans = zip(Self.playerWon + Self.ultimate, [7.00, 70.00, 8.00, 80.00, 800.00]).map { SuitePlan(id: $0, price: Decimal($1), displayPrice: "$\($1)") }
        }
        let plans = PlansStore(club: club, packs: packs)
        await plans.load()
        return (plans, club, packs)
    }
    private func forSale(_ plans: PlansStore) -> Set<String> { Set(plans.offers.filter { !$0.owned }.map(\.id)) }

    // MARK: what is on the screen

    func testEveryPurchaseIsForSaleWithItsPrice() async {
        let plans = await make(Shop()).plans
        XCTAssertEqual(plans.offers.map(\.id), Self.clubs + Self.packs + Self.playerWon + Self.ultimate)
        XCTAssertEqual(Set(plans.offers.map(\.id)), Set(ClubProductID.all + PackCatalog.productIDs + StoreKitSuiteSource.productIDs(bundleID: PackCatalog.bundleID, family: .game)),
                       "nothing the app sells is missing")
        for offer in plans.offers {
            XCTAssertFalse(offer.owned, offer.id)
            XCTAssertTrue(offer.displayPrice.hasPrefix("$"), offer.id)
            XCTAssertEqual(offer.bundle, SuiteProductID.parse(offer.id)?.tier, "\(offer.id) sits with its bundle")
        }
        XCTAssertNil(plans.message)
    }

    func testThePlansScreenHasAPlaceForEveryPurchase() {
        let content = SuiteShowcaseContent.neonParlor()
        XCTAssertEqual(content.featured, Self.clubs)
        XCTAssertEqual(content.preselected, "com.blainemiller.parlor.club.yearly")
        var shelf: [String] = []
        for case .shelf(_, _, let packs, _, _) in content.sections { shelf += packs.map(\.productID) }
        XCTAssertEqual(shelf, Self.packs)
        XCTAssertEqual(content.bundles.map(\.tier), [.playerWon, .ultimate])
        XCTAssertEqual(content.supportNote, PackCopy.supportNote)
    }

    func testThePicturesAreInTheApp() {
        for name in ["hero", "make-your-own-controls", "twelve-save-slots", "go-back-a-whole-minute", "record-and-stream", "the-old-screen-look", "bend-the-rules"] {
            XCTAssertNotNil(UIImage(named: "Paywall-\(name)"), name)
            XCTAssertNotNil(UIImage(named: "Paywall-\(name)-wide"), name)
        }
        for pack in PackID.allCases { XCTAssertNotNil(UIImage(named: "Paywall-pack-\(pack.rawValue)"), pack.rawValue) }
        XCTAssertNotNil(UIImage(named: "SuiteIcon-\(PackCatalog.bundleID)"))
    }

    func testWithoutTheAppStoreNothingIsForSaleAndItSaysSo() async {
        let plans = await make(Shop(), priced: false).plans
        XCTAssertTrue(plans.offers.isEmpty)
        XCTAssertNotNil(plans.message)
        XCTAssertTrue(plans.freePickIDs.isEmpty)
        let outcome = await plans.buy(Self.clubs[0])
        XCTAssertEqual(outcome, .failed)
    }

    // MARK: buying

    func testAPackUnlocksOnlyItself() async {
        let (plans, club, packs) = await make(Shop())
        let outcome = await plans.buy(Self.packs[1])
        XCTAssertEqual(outcome, .bought)
        XCTAssertTrue(packs.entitlements.isUnlocked(.daylight))
        XCTAssertFalse(packs.entitlements.isUnlocked(.tubes))
        XCTAssertFalse(club.isOpen)
        XCTAssertEqual(forSale(plans), Set(Self.clubs + [Self.packs[0], Self.packs[2]] + Self.playerWon + Self.ultimate))
    }

    func testTheClubOpensEverythingInParlorAndLeavesTheBundles() async {
        for id in Self.clubs {
            let (plans, club, packs) = await make(Shop())
            let outcome = await plans.buy(id)
            XCTAssertEqual(outcome, .bought)
            XCTAssertTrue(club.isOpen)
            for pack in PackID.allCases { XCTAssertTrue(packs.entitlements.isUnlocked(pack)) }
            XCTAssertEqual(forSale(plans), Set(Self.playerWon + Self.ultimate))
            XCTAssertTrue(plans.isMember)
        }
    }

    func testPlayerWonOpensTheClubAndLeavesUltimate() async {
        let (plans, club, packs) = await make(Shop())
        let outcome = await plans.buy(Self.playerWon[1])
        XCTAssertEqual(outcome, .bought)
        XCTAssertTrue(club.isOpen)
        for pack in PackID.allCases { XCTAssertTrue(packs.entitlements.isUnlocked(pack)) }
        XCTAssertEqual(forSale(plans), Set(Self.ultimate))
    }

    func testUltimateLeavesNothingForSale() async {
        for id in Self.ultimate {
            let (plans, club, _) = await make(Shop())
            let outcome = await plans.buy(id)
            XCTAssertEqual(outcome, .bought)
            XCTAssertTrue(club.isOpen)
            XCTAssertEqual(forSale(plans), [])
            let again = await plans.buy(id)
            XCTAssertEqual(again, .failed, "nobody buys it twice")
        }
    }

    func testAPlanBoughtInAnotherAppCountsHere() async {
        let shop = Shop()
        let (plans, club, _) = await make(shop)
        shop.tier = .playerWon
        await plans.load()
        XCTAssertTrue(club.isOpen)
        XCTAssertEqual(forSale(plans), Set(Self.ultimate))
        shop.tier = nil
        await plans.load()
        XCTAssertFalse(club.isOpen, "and locks again when it ends")
        XCTAssertEqual(forSale(plans).count, 11)
    }

    func testCancelledAndFailedPurchasesUnlockNothing() async {
        let shop = Shop()
        let (plans, club, _) = await make(shop)
        for id in [Self.clubs[1], Self.packs[0], Self.playerWon[0]] {
            shop.refuses = true; shop.fails = false
            let cancelled = await plans.buy(id)
            XCTAssertEqual(cancelled, .cancelled)
            XCTAssertNil(plans.message)
            shop.fails = true
            let failed = await plans.buy(id)
            XCTAssertEqual(failed, .failed)
            XCTAssertEqual(plans.message, "The App Store said no.")
        }
        XCTAssertFalse(club.isOpen)
        XCTAssertEqual(forSale(plans).count, 11)
        XCTAssertFalse(plans.busy)
    }

    func testRestoreAsksTheAppStoreOnceAndFindsWhatWasBought() async {
        let shop = Shop()
        let (plans, club, _) = await make(shop)
        await plans.restore()
        XCTAssertEqual(shop.synced, 1)
        XCTAssertNotNil(plans.message, "nothing was found, and it says so")
        shop.club = true
        await plans.restore()
        XCTAssertEqual(shop.synced, 2)
        XCTAssertNil(plans.message)
        XCTAssertTrue(club.isOpen)
    }

    // MARK: the free pack

    func testTheFreePackIsOfferedUntilItIsUsedAndLeavesTheOthersForSale() async {
        let (plans, _, packs) = await make(Shop())
        XCTAssertEqual(plans.freePickIDs, Set(Self.packs))
        plans.claimFree(Self.packs[2])
        XCTAssertEqual(packs.entitlements.source(of: .pocket), .freeClaim)
        XCTAssertTrue(plans.freePickIDs.isEmpty)
        plans.claimFree(Self.packs[0])
        XCTAssertFalse(packs.entitlements.isUnlocked(.tubes), "one only")
        XCTAssertEqual(forSale(plans).intersection(Self.packs), Set(Self.packs.prefix(2)))
    }

    // MARK: sharing plans between the apps

    func testTheAppSaysWhereSharedPurchasesAre() {
        let info = Bundle.main.infoDictionary ?? [:]
        XCTAssertEqual(info["MillerSuiteIdentifier"] as? String, "com.blainemiller.suite")
        XCTAssertEqual(info["MillerSuiteCloudKit"] as? Bool, true)
        XCTAssertEqual(SuiteSharing.keychainGroup, "com.blainemiller.suite")
        XCTAssertEqual(SuiteSharing.legacyKeychainGroup, "com.blainemiller.suite.entitlement")
        XCTAssertEqual(SuiteSharing.cloudContainer, "iCloud.com.blainemiller.suite")
    }

    func testTestFlightPurchasesCountOnlyInATestFlightInstall() {
        XCTAssertEqual(SuiteEnvironment.accepted(isDebug: false, receiptFileName: "sandboxReceipt"), [.production, .sandbox])
        XCTAssertEqual(SuiteEnvironment.accepted(isDebug: false, receiptFileName: "receipt"), [.production])
        XCTAssertEqual(SuiteEnvironment.accepted(isDebug: false, receiptFileName: "receipt", install: .sandbox), [.production, .sandbox], "a Mac's TestFlight receipt has another name")
    }

    /// Every build that is signed for the App Store lists the shared places, its own keychain group first. The Mac download lists none of them.
    func testEntitlements() throws {
        let support = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Support")
        func read(_ name: String) throws -> [String: Any] {
            guard let data = try? Data(contentsOf: support.appendingPathComponent(name)) else { throw XCTSkip("\(name) is not on this machine") }
            return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        }
        for name in ["Parlor", "Parlor-prodck", "Parlor-tvOS", "Parlor-tvOS-prodck", "Parlor-mac"] {
            let e = try read(name + ".entitlements")
            XCTAssertEqual(e["keychain-access-groups"] as? [String], ["$(AppIdentifierPrefix)$(CFBundleIdentifier)", "$(AppIdentifierPrefix)com.blainemiller.suite",
                                                                      "$(AppIdentifierPrefix)com.blainemiller.suite.entitlement"], name)
            XCTAssertEqual(e["com.apple.developer.icloud-container-identifiers"] as? [String], ["iCloud.$(PRODUCT_BUNDLE_IDENTIFIER)", "iCloud.com.blainemiller.suite"], name)
            XCTAssertEqual(e["com.apple.developer.icloud-services"] as? [String], ["CloudKit"], name)
        }
        let direct = try read("Parlor-mac-direct.entitlements")
        XCTAssertNil(direct["keychain-access-groups"])
        XCTAssertNil(direct["com.apple.developer.icloud-container-identifiers"])
        XCTAssertNil(try read("Info-macOS.plist")["MillerSuiteCloudKit"], "the Mac download shares this plist and has no iCloud")
        XCTAssertEqual(try read("Info.plist")["MillerSuiteCloudKit"] as? Bool, true)
    }

    // MARK: words

    func testThePlansScreenIsTranslated() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/Sync/App/Localizable.xcstrings")
        guard let data = try? Data(contentsOf: url) else { throw XCTSkip("the catalog is not on this machine") }
        let strings = try XCTUnwrap((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["strings"] as? [String: [String: Any]])
        let content = SuiteShowcaseContent.neonParlor()
        var words = [content.headline, content.subheadline, content.bundlesTitle ?? "", content.freeNote ?? "", FreePackCopy.note, FreePackCopy.confirmation, "Keep %@ free",
                     "Monthly", "Yearly", "Lifetime", "Pay once", "Plans appear here when the App Store is reachable."]
        for section in content.sections {
            switch section {
            case .card(let c): words += [c.title, c.detail]
            case .pair(let a, let b): words += [a.title, a.detail, b.title, b.detail]
            case .shelf(let t, let d, let packs, _, _): words += [t, d] + packs.map(\.title)
            case .grid(let t, let d, let packs, _): words += [t, d] + packs.map(\.title)
            }
        }
        words += content.bundles.map(\.detail)
        guard Locale.preferredLanguages.first?.hasPrefix("en") == true else { throw XCTSkip("the source words are English") }
        for word in words {
            let locales = try XCTUnwrap(strings[word]?["localizations"] as? [String: Any], "missing: \(word)")
            for l in ["de", "es", "fr", "it", "ja", "ko", "pt-BR", "zh-Hans"] { XCTAssertNotNil(locales[l], "\(word) has no \(l)") }
            for other in ["Android", "Windows", "Google"] { XCTAssertFalse(word.contains(other), word) }
        }
    }
}
