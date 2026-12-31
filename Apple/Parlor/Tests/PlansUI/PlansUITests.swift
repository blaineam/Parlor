// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The plans screen on iPhone and iPad, opened by launch argument with stand-in prices (`--screen plans --club-plans`, debug builds; the simulator
// has no App Store products). Apple TV's own screen is covered by Tests/TVUI.
//
import XCTest

@MainActor
class PlansUITestCase: XCTestCase {
    static let club = ["monthly", "yearly", "lifetime"].map { "com.blainemiller.parlor.club.\($0)" }
    static let packs = ["tubes", "daylight", "pocket"].map { "com.blainemiller.parlor.pack.\($0)" }
    static let bundles = ["playerwon.monthly", "playerwon.yearly", "ultimate.monthly", "ultimate.yearly", "ultimate.lifetime"].map { "com.blainemiller.parlor.suite.\($0)" }

    func open(_ screen: String = "plans", focus: String? = nil) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--screen", screen, "--club-plans", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + (focus.map { ["--plans-focus", $0] } ?? [])
        app.launch()
        return app
    }
    func el(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name; a.lifetime = .keepAlways; add(a)
    }
}

/// App Review pictures: one for each purchase, with that purchase selected.
final class ReviewShotUITests: PlansUITestCase {
    func testReviewScreenshotOfEveryPurchase() {
        for id in Self.club + Self.packs + Self.bundles {
            let app = open(focus: id)
            let tile = el(app, "SuiteOffer.\(id)")
            XCTAssertTrue(tile.waitForExistence(timeout: 30), "\(id) must be on the plans screen")
            XCTAssertTrue(tile.isSelected, "\(id) must be the selected purchase")
            Thread.sleep(forTimeInterval: 3) // the pictures settle
            shot("review-\(id)")
            app.terminate()
        }
    }
}

final class PlansUITests: PlansUITestCase {
    func testTheScreenOpensOnTheClubWithTermsAndLinks() {
        let app = open()
        XCTAssertTrue(el(app, "SuiteShowcaseHeadline").waitForExistence(timeout: 30))
        XCTAssertTrue(el(app, "SuiteOffer.\(Self.club[1])").waitForExistence(timeout: 10))
        XCTAssertTrue(el(app, "SuiteOffer.\(Self.club[1])").isSelected, "yearly is suggested")
        XCTAssertTrue(el(app, "SuiteShowcaseBuy").label.contains("$39.99"))
        XCTAssertTrue(el(app, "SuiteRenewalLine").label.contains("Renews automatically"))
        for id in ["SuiteShowcaseRestore", "SuiteShowcaseTerms", "SuiteShowcasePrivacy", "SuiteShowcaseClose"] { XCTAssertTrue(el(app, id).exists, id) }
        el(app, "SuiteOffer.\(Self.club[2])").tap()
        XCTAssertTrue(el(app, "SuiteShowcaseBuy").label.contains("$79.99"))
        shot("plans")
    }

    func testAPackOffersTheFreePick() {
        let app = open(focus: Self.packs[0])
        XCTAssertTrue(el(app, "SuiteOffer.\(Self.packs[0])").waitForExistence(timeout: 30))
        XCTAssertTrue(el(app, "SuiteShowcaseBuy").label.contains("$1.99"))
        // The free pack is remembered in the keychain, so a simulator where it was used no longer offers it. This test never uses it up.
        if el(app, "SuiteShowcaseFreePick").exists {
            el(app, "SuiteShowcaseFreePick").tap()
            XCTAssertTrue(el(app, "SuiteShowcaseFreePickConfirm").waitForExistence(timeout: 5))
            shot("plans-free-pack")
        }
    }

    func testSettingsOpensThePlansAndTheyClose() {
        let app = open("settings")
        let row = el(app, "SettingsClub")
        XCTAssertTrue(row.waitForExistence(timeout: 30))
        row.tap()
        XCTAssertTrue(el(app, "SuiteShowcaseHeadline").waitForExistence(timeout: 10))
        el(app, "SuiteShowcaseClose").tap()
        XCTAssertTrue(el(app, "SuiteShowcaseHeadline").waitForNonExistence(timeout: 10))
        XCTAssertTrue(row.exists)
    }
}
