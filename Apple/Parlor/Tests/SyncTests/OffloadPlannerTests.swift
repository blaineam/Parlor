// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest
@testable import ParlorSyncCore

final class OffloadPlannerTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func g(_ id: String, mb: Int64, cloud: Bool = true, pinned: Bool = false, days: Int? = nil) -> OffloadCandidate {
        OffloadCandidate(id: id, title: id, localBytes: mb * 1_048_576, inCloud: cloud, pinned: pinned, lastPlayed: days.map { now.addingTimeInterval(-Double($0) * 86_400) })
    }
    func testLocalOnlyGamesAreNeverOffered() {
        let games = [g("a", mb: 100), g("b", mb: 900, cloud: false)]
        XCTAssertEqual(OffloadPlanner.bySize(games).map(\.id), ["a"])
        XCTAssertEqual(OffloadPlanner.manual(selected: ["a", "b"], games: games), ["a"])
    }
    func testSortedLargestFirst() {
        XCTAssertEqual(OffloadPlanner.bySize([g("s", mb: 5), g("l", mb: 500), g("m", mb: 50)]).map(\.id), ["l", "m", "s"])
    }
    func testAutoRuleOffByDefaultAndWhenSpaceIsPlentiful() {
        let games = [g("old", mb: 800, days: 400)]
        XCTAssertTrue(OffloadPlanner.auto(rule: AutoOffloadRule(), games: games, freeBytes: 0, now: now).isEmpty)
        let on = AutoOffloadRule(enabled: true, unplayedDays: 30, belowFreeBytes: 4 << 30)
        XCTAssertTrue(OffloadPlanner.auto(rule: on, games: games, freeBytes: 10 << 30, now: now).isEmpty)
    }
    func testAutoRuleSkipsPinnedRecentAndLocalOnlyAndStopsOnceEnoughIsFree() {
        let games = [g("oldest", mb: 700, days: 300), g("old", mb: 700, days: 100), g("pin", mb: 700, pinned: true, days: 500),
                     g("recent", mb: 700, days: 2), g("mine", mb: 700, cloud: false, days: 500)]
        let rule = AutoOffloadRule(enabled: true, unplayedDays: 60, belowFreeBytes: 1_000 * 1_048_576)
        // 300 MB free, needs 1000: one 700 MB game is enough, the oldest goes first.
        XCTAssertEqual(OffloadPlanner.auto(rule: rule, games: games, freeBytes: 300 * 1_048_576, now: now), ["oldest"])
        // 0 free: both qualifying old games are needed.
        XCTAssertEqual(OffloadPlanner.auto(rule: rule, games: games, freeBytes: 0, now: now), ["oldest", "old"])
    }
    func testNeverPlayedCountsAsOld() {
        let rule = AutoOffloadRule(enabled: true, unplayedDays: 30, belowFreeBytes: 0)
        XCTAssertEqual(OffloadPlanner.auto(rule: rule, games: [g("x", mb: 10)], freeBytes: 0, now: now), ["x"])
    }
}
