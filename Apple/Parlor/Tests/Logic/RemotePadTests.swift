// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest

final class RemotePadTests: XCTestCase {
    func testSwipesBecomeDirections() {
        XCTAssertEqual(RemotePad.directions(x: 0.8, y: 0.1), [.right])
        XCTAssertEqual(RemotePad.directions(x: -0.8, y: 0.1), [.left])
        XCTAssertEqual(RemotePad.directions(x: 0.1, y: 0.9), [.up])
        XCTAssertEqual(RemotePad.directions(x: 0.0, y: -0.9), [.down])
    }

    func testSmallMovementsAreIgnored() {
        XCTAssertEqual(RemotePad.directions(x: 0, y: 0), [])
        XCTAssertEqual(RemotePad.directions(x: 0.3, y: -0.2), [])
    }

    func testMostlyHorizontalWithSomeDriftStaysHorizontal() {
        XCTAssertEqual(RemotePad.directions(x: 0.5, y: 0.3), [.right])
        XCTAssertEqual(RemotePad.directions(x: -0.9, y: -0.4), [.left])
    }

    func testDiagonalPressesBoth() {
        XCTAssertEqual(RemotePad.directions(x: 0.7, y: 0.6), [.right, .up])
        XCTAssertEqual(RemotePad.directions(x: -0.6, y: -0.7), [.left, .down])
    }

    func testSelectIsAAndPlayPauseIsStart() {
        XCTAssertEqual(RemotePad.mask(RemoteState(select: true)), PadID.a.bit)
        XCTAssertEqual(RemotePad.mask(RemoteState(playPause: true)), PadID.start.bit)
        XCTAssertEqual(RemotePad.mask(RemoteState(select: true, playPause: true)), PadID.a.bit | PadID.start.bit)
        XCTAssertEqual(RemotePad.mask(RemoteState()), 0)
    }

    func testClickpadEdgesAndSwipeAreMerged() {
        let s = RemoteState(x: 0.9, y: 0, edges: [.up], select: false)
        XCTAssertEqual(RemotePad.mask(s), PadID.right.bit | PadID.up.bit)
    }

    func testOppositeDirectionsCancel() {
        let s = RemoteState(x: 0.9, y: 0, edges: [.left])
        XCTAssertEqual(RemotePad.mask(s), 0)
    }

    func testRemoteOnlyPlaysWithoutARealController() {
        XCTAssertTrue(RemotePad.isActive(remotePresent: true, gameControllers: 0))
        XCTAssertFalse(RemotePad.isActive(remotePresent: true, gameControllers: 1), "a paired controller takes over")
        XCTAssertFalse(RemotePad.isActive(remotePresent: false, gameControllers: 0))
        XCTAssertFalse(RemotePad.isActive(remotePresent: true, gameControllers: 0, enabled: false))
    }
}
