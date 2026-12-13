// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest

final class ClubPolicyTests: XCTestCase {
    func testEarlierInstallsAreGrandfatheredByBuildNumber() {
        XCTAssertEqual(ClubPolicy.grandfather(originalVersion: "14", cutoff: "15", environment: .production), .yes)
        XCTAssertEqual(ClubPolicy.grandfather(originalVersion: "15", cutoff: "15", environment: .production), .no)
        XCTAssertEqual(ClubPolicy.grandfather(originalVersion: "9", cutoff: "15", environment: .production), .yes, "9 < 15 numerically, not as text")
    }
    func testMacUsesDottedVersions() {
        XCTAssertEqual(ClubPolicy.grandfather(originalVersion: "1.0.1", cutoff: "1.1.0", environment: .production), .yes)
        XCTAssertEqual(ClubPolicy.grandfather(originalVersion: "1.1", cutoff: "1.1.0", environment: .production), .no)
        XCTAssertEqual(ClubPolicy.grandfather(originalVersion: "1.10.0", cutoff: "1.9.0", environment: .production), .no)
    }
    func testSandboxAndXcodeNeverGrandfather() {
        XCTAssertEqual(ClubPolicy.grandfather(originalVersion: "1", cutoff: "15", environment: .sandbox), .no)
        XCTAssertEqual(ClubPolicy.grandfather(originalVersion: "1", cutoff: "15", environment: .xcode), .no)
    }
    func testUnverifiableNeverLocksAnyone() {
        XCTAssertEqual(ClubPolicy.grandfather(originalVersion: nil, cutoff: "15", environment: .production), .unknown)
        XCTAssertEqual(ClubPolicy.grandfather(originalVersion: "14", cutoff: nil, environment: .production), .unknown)
        XCTAssertEqual(ClubPolicy.grandfather(originalVersion: "14", cutoff: "", environment: .production), .unknown)
        XCTAssertEqual(ClubPolicy.grandfather(originalVersion: "beta", cutoff: "15", environment: .production), .unknown)
        XCTAssertTrue(ClubPolicy.isOpen(member: false, grandfather: .unknown))
    }
    func testOpenMeansMemberOrGrandfathered() {
        XCTAssertTrue(ClubPolicy.isOpen(member: true, grandfather: .no))
        XCTAssertTrue(ClubPolicy.isOpen(member: false, grandfather: .yes))
        XCTAssertFalse(ClubPolicy.isOpen(member: false, grandfather: .no))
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
