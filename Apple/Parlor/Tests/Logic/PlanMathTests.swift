// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest

final class PlanMathTests: XCTestCase {
    func testSavingIsComputedFromTheTwoPrices() {
        XCTAssertEqual(PlanMath.yearlySavingPercent(monthly: 1, yearly: 6), 50)
        XCTAssertEqual(PlanMath.yearlySavingPercent(monthly: Decimal(string: "2.99")!, yearly: Decimal(string: "19.99")!), 44)
    }
    func testNoSavingWhenYearlyIsNotCheaperOrPricesAreMissing() {
        XCTAssertNil(PlanMath.yearlySavingPercent(monthly: 1, yearly: 12))
        XCTAssertNil(PlanMath.yearlySavingPercent(monthly: 1, yearly: 13))
        XCTAssertNil(PlanMath.yearlySavingPercent(monthly: 0, yearly: 5))
        XCTAssertNil(PlanMath.yearlySavingPercent(monthly: 1, yearly: 0))
    }
    func testPerMonth() { XCTAssertEqual(PlanMath.perMonth(yearly: 12), 1) }
}
