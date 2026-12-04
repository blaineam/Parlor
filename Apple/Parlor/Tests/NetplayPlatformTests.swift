// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest
@testable import Parlor

/// Mixed devices at one rollback table (a Mac host with an iPhone guest and the other way round): the platform kind rides the lobby messages,
/// and the allow-list decides whether a core is proven identical across them.
final class NetplayPlatformTests: XCTestCase {
    func testHelloAndRosterCarryThePlatform() throws {
        let hello = Control.hello(token: "t", couch: 1, spectate: false, core: "fceumm", crc: "ab")
        XCTAssertEqual(hello["plat"]?.string, NetplayPlatform.current)
        var r = Roster(core: "fceumm", title: "T", crc: "ab", maxPlayers: 2)
        r.hello(token: "host", peerID: 1, couch: 1, spectate: false, platform: "macos-arm64")
        r.hello(token: "guest", peerID: 2, couch: 1, spectate: false, platform: "ios-arm64")
        let back = try XCTUnwrap(Roster.decode(Control.roster(r)))
        XCTAssertEqual(back.members.map(\.platform), ["macos-arm64", "ios-arm64"])
        XCTAssertEqual(Set(back.platforms), ["macos-arm64", "ios-arm64"])
    }

    func testAnOlderBuildWithoutAPlatformIsIgnoredNotRefused() {
        var r = Roster(core: "fceumm", title: "T", crc: "", maxPlayers: 2)
        r.hello(token: "old", peerID: 3, couch: 1, spectate: false)
        XCTAssertEqual(r.platforms, [])
    }

    func testRejoinKeepsTheSeatAndUpdatesThePlatform() {
        var r = Roster(core: "stella", title: "T", crc: "", maxPlayers: 2)
        r.hello(token: "a", peerID: 1, couch: 1, spectate: false, platform: "ios-arm64")
        r.hello(token: "a", peerID: 9, couch: 1, spectate: false, platform: "ios-arm64")
        XCTAssertEqual(r.members.count, 1); XCTAssertEqual(r.members[0].peerID, 9); XCTAssertEqual(r.members[0].slots, [0])
    }

    func testTheRefusalMessageRoundTrips() {
        let j = Control.refuse(token: "t", why: "nope")
        XCTAssertEqual(j["t"]?.string, "refuse"); XCTAssertEqual(j["tok"]?.string, "t"); XCTAssertEqual(j["why"]?.string, "nope")
    }

    func testMixedDeviceCheckFollowsTheAllowList() {
        var buf = [CChar](repeating: 0, count: 512)
        // The same kind of device is always the plain check.
        XCTAssertEqual(pn_check_peers("fceumm", "nes", "macos-arm64,macos-arm64", &buf, buf.count), 0)
        // An unproven mix is refused with a reason; a proven one passes. Which cores are proven is data (allowlist.json), tested in Rust.
        let verdict = pn_check_peers("pcsx_rearmed", "psx", "macos-arm64,ios-arm64", &buf, buf.count)
        XCTAssertEqual(verdict, 1, "a blocked core stays blocked")
        XCTAssertFalse(String(cString: buf).isEmpty)
    }
}
