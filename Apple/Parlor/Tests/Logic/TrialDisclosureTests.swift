// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest

final class TrialDisclosureTests: XCTestCase {
    private let locales = ["en", "de", "es", "fr", "it", "ja", "ko", "pt-BR", "zh-Hans"]

    func testTrialLineNamesTheTrialThePriceAfterwardAndAutoRenewal() {
        let line = TrialDisclosure.trialLine(trialCount: 7, trialUnit: .day, price: "$12.99", period: .year)
        XCTAssertEqual(line, "7-day free trial, then $12.99 per year. Renews automatically until you cancel in your Apple Account settings.")
    }

    func testRenewLineForAPlanWithoutATrial() {
        XCTAssertEqual(TrialDisclosure.renewLine(price: "$1.99", period: .month),
                       "$1.99 per month. Renews automatically until you cancel in your Apple Account settings.")
    }

    func testTheShippedStringCatalogHasEveryLineInAllNineLocales() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Sync/App/Localizable.xcstrings")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        let strings = json["strings"] as! [String: [String: Any]]
        for unit in PackPeriodUnit.allCases {
            for (key, placeholders) in [("pack.trialLine.\(unit.rawValue)", ["%1$@", "%2$@"]),
                                        ("pack.renewLine.\(unit.rawValue)", ["%1$@"]),
                                        ("pack.trialLength.\(unit.rawValue)", ["%lld"])] {
                let localizations = try XCTUnwrap(strings[key]?["localizations"] as? [String: [String: Any]], key)
                for locale in locales {
                    let entry = try XCTUnwrap(localizations[locale], "\(key) missing \(locale)")
                    var values: [String] = []
                    if let unit = entry["stringUnit"] as? [String: Any], let v = unit["value"] as? String { values = [v] }
                    if let plural = (entry["variations"] as? [String: Any])?["plural"] as? [String: [String: Any]] {
                        values = plural.values.compactMap { ($0["stringUnit"] as? [String: Any])?["value"] as? String }
                    }
                    XCTAssertFalse(values.isEmpty, "\(key) \(locale) has no text")
                    for v in values { for ph in placeholders { XCTAssertTrue(v.contains(ph), "\(key) \(locale) lost \(ph): \(v)") } }
                }
            }
        }
    }
}
