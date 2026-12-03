// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest
@testable import ParlorSyncCore

final class MergePlannerTests: XCTestCase {
    func side(_ h: String, _ t: Double, _ d: String = "a", blank: Bool = false) -> Side { Side(hash: h, modifiedAt: Date(timeIntervalSince1970: t), deviceID: d, blank: blank) }

    func testMatrix() {
        typealias C = (String, ItemKind, Side?, Side?, String?, MergeAction)
        let cases: [C] = [
            ("both absent", .sram, nil, nil, nil, .none),
            ("local only uploads", .sram, side("x", 1), nil, nil, .upload),
            ("remote only downloads", .autoState, nil, side("x", 1), nil, .download),
            ("equal no-op", .state(slot: 1), side("x", 1), side("x", 9), "w", .none),
            ("local edit fast-forwards up", .sram, side("n", 5), side("b", 1), "b", .upload),
            ("remote edit fast-forwards down", .sram, side("b", 1), side("n", 5, "b"), "b", .download),
            ("remote deleted, local kept and re-uploaded", .sram, side("b", 1), nil, "b", .upload),
            ("state diverged local newer", .state(slot: 2), side("l", 9), side("r", 5, "b"), "b", .takeNewer(upload: true, archiveLoser: true)),
            ("state diverged remote newer", .state(slot: 2), side("l", 5), side("r", 9, "b"), "b", .takeNewer(upload: false, archiveLoser: true)),
            ("auto diverged first sync", .autoState, side("l", 5), side("r", 9, "b"), nil, .takeNewer(upload: false, archiveLoser: true)),
            ("exact tie breaks on device id (local 'z' wins)", .state(slot: 1), side("l", 5, "z"), side("r", 5, "b"), "b", .takeNewer(upload: true, archiveLoser: true)),
            ("sram diverged keeps both, local newer", .sram, side("l", 9), side("r", 5, "b"), "b", .keepBoth(newerIsLocal: true)),
            ("sram diverged keeps both, remote newer", .sram, side("l", 5), side("r", 9, "b"), "b", .keepBoth(newerIsLocal: false)),
            ("blank local sram never beats real remote", .sram, side("l", 99, blank: true), side("r", 5, "b"), nil, .download),
            ("blank remote-equivalent: local real wins over blank-local rule only when local not blank", .sram, side("l", 1), side("r", 99, "b"), nil, .keepBoth(newerIsLocal: false)),
            ("setting diverged is plain LWW", .setting, side("l", 9), side("r", 5, "b"), "b", .takeNewer(upload: true, archiveLoser: false)),
        ]
        for (name, kind, l, r, b, want) in cases {
            XCTAssertEqual(MergePlanner.decide(kind: kind, local: l, remote: r, base: b), want, name)
        }
    }

    func testSramNewestWinsPolicy() {
        XCTAssertEqual(MergePlanner.decide(kind: .sram, local: side("l", 9), remote: side("r", 5, "b"), base: "b", sramPolicy: .newestWins), .takeNewer(upload: true, archiveLoser: true))
    }

    func testItemIDParsing() {
        XCTAssertEqual(ItemID.sram("G").kind, .sram)
        XCTAssertEqual(ItemID.slot("G", 3).kind, .state(slot: 3))
        XCTAssertEqual(ItemID.auto("G").kind, .autoState)
        XCTAssertEqual(ItemID.setting("display.gb").kind, .setting)
        XCTAssertTrue(ItemID.sramAlt("G").isAlt)
        XCTAssertEqual(ItemID.slot("ABC-1", 3).gameID, "ABC-1")
    }

    func testRetryPolicy() {
        let p = RetryPolicy()
        XCTAssertEqual(p.delay(attempt: 0, error: .offline), 2)
        XCTAssertEqual(p.delay(attempt: 3, error: .transient("x")), 16)
        XCTAssertEqual(RetryPolicy(base: 2, cap: 100, maxAttempts: 20).delay(attempt: 10, error: .offline), 100) // capped
        XCTAssertNil(p.delay(attempt: 8, error: .offline))
        XCTAssertNil(p.delay(attempt: 0, error: .quotaExceeded))
        XCTAssertEqual(p.delay(attempt: 0, error: .rateLimited(retryAfter: 30)), 30)
    }
}
