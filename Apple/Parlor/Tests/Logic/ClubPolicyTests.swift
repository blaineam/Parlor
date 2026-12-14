// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest

final class ClubPolicyTests: XCTestCase {
    func testOpenMeansMemberAndNothingElse() {
        XCTAssertTrue(ClubPolicy.isOpen(member: true))
        XCTAssertFalse(ClubPolicy.isOpen(member: false), "no install-date exemption: everyone without membership is on the free tier")
    }
    func testSaveCapNeverBlocksExistingSlots() {
        XCTAssertTrue(ClubPolicy.canSaveSlot(4, existing: [1, 2], open: false))
        XCTAssertFalse(ClubPolicy.canSaveSlot(4, existing: [1, 2, 3], open: false), "a fourth slot needs the club")
        XCTAssertTrue(ClubPolicy.canSaveSlot(2, existing: [1, 2, 3], open: false), "overwriting an existing slot is always allowed")
        XCTAssertTrue(ClubPolicy.canSaveSlot(7, existing: [1, 2, 3, 4, 5, 6], open: true))
        XCTAssertTrue(ClubPolicy.canSaveSlot(5, existing: [1, 2, 3, 4, 5], open: false), "a lapsed member with more than the cap can still overwrite")
    }
    func testRewindGates() {
        XCTAssertTrue(ClubPolicy.requiresClub(rewindLevelIsLong: true))
        XCTAssertFalse(ClubPolicy.requiresClub(rewindLevelIsLong: false))
        XCTAssertFalse(ClubPolicy.requiresClub(rewindJumpSeconds: 30))
        XCTAssertTrue(ClubPolicy.requiresClub(rewindJumpSeconds: 60))
    }
    func testEveryClubFeatureIsListed() {
        XCTAssertEqual(Set(ClubFeature.allCases.map(\.rawValue)), ["customization", "cheats", "capture", "longRewind", "pictureControls", "saveSlots"])
    }
}
