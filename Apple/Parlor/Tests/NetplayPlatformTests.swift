// SPDX-License-Identifier: AGPL-3.0-or-later
import MetalKit
import XCTest
@testable import Parlor

/// Mixed devices at one rollback table (a Mac host with an iPhone guest and the other way round): the platform kind rides the lobby messages,
/// and the allow-list decides whether a core is proven identical across them.
final class NetplayPlatformTests: XCTestCase {
    func testHelloAndRosterCarryThePlatform() throws {
        let hello = Control.hello(token: "t", couch: 1, spectate: false, core: "fceumm", crc: "ab")
        XCTAssertEqual(hello["plat"]?.string, NetplayPlatform.current)
        XCTAssertEqual(Roster.decodeCaps(hello["cap"]), RoomCap.mine)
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

/// The pre-game lobby (docs/NETPLAY.md, "Pre-game lobby"): common set, suggestions, choosing, and the wire shape.
final class PregameLobbyTests: XCTestCase {
    private func g(_ core: String, _ title: String, crc: String = "", sys: String = "nes") -> NetGame { NetGame(core: core, crc: crc, title: title, sys: sys) }

    private func room() -> Roster {
        var r = Roster(maxPlayers: 4, pre: true)
        r.hello(token: "host", peerID: 1, couch: 1, spectate: false, platform: "macos-arm64")
        r.hello(token: "guest", peerID: 2, couch: 1, spectate: false, platform: "ios-arm64")
        return r
    }

    func testCommonIsTheIntersectionSortedByTitleAndHonoursCrc() {
        let host = [g("fceumm", "Zed", crc: "aa"), g("mgba", "alpha", crc: "bb"), g("stella", "Mid", crc: "cc")]
        let guest = [g("mgba", "Alpha", crc: "BB"), g("fceumm", "Zed", crc: "ff"), g("stella", "Mid")]
        let c = LobbyLogic.common(host: host, guests: [guest], allowed: { _ in true })
        XCTAssertEqual(c.map(\.core), ["mgba", "stella"], "fceumm has a different crc; a missing crc matches; sorted by title ignoring case")
    }

    func testCommonDropsDisallowedAndCapsAndDedupes() {
        let host = [g("a", "A", crc: "1"), g("a", "A again", crc: "1"), g("b", "B", crc: "2")]
        XCTAssertEqual(LobbyLogic.common(host: host, guests: [], allowed: { $0.core != "b" }).map(\.core), ["a"])
        let many = (0..<400).map { g("c\($0)", "T\($0)", crc: "\($0)") }
        XCTAssertEqual(LobbyLogic.common(host: many, guests: [many], allowed: { _ in true }).count, 300)
        XCTAssertTrue(LobbyLogic.common(host: many, guests: [[]], allowed: { _ in true }).isEmpty, "a player with no games leaves nothing in common")
    }

    func testSuggestAcceptsOnlyCommonReplacesAndWithdraws() {
        var r = room()
        let common = [g("fceumm", "One", crc: "aa"), g("mgba", "Two", crc: "bb")]
        XCTAssertFalse(r.suggest(token: "guest", core: "stella", crc: "", common: common), "not in common")
        XCTAssertFalse(r.suggest(token: "nobody", core: "mgba", crc: "bb", common: common), "not a member")
        XCTAssertTrue(r.suggest(token: "guest", core: "fceumm", crc: "AA", common: common))
        XCTAssertTrue(r.suggest(token: "host", core: "mgba", crc: "bb", common: common))
        XCTAssertTrue(r.suggest(token: "guest", core: "mgba", crc: "bb", common: common))
        XCTAssertEqual(r.picks.map(\.token), ["host", "guest"], "one per member, newest last")
        XCTAssertEqual(r.picks.last?.game.title, "Two", "title comes from the common entry, not the message")
        XCTAssertTrue(r.unsuggest(token: "host"))
        XCTAssertFalse(r.unsuggest(token: "host"))
        XCTAssertEqual(r.picks.count, 1)
    }

    func testPicksAreCappedAtEightAndPrunedWhenPeopleLeaveOrGamesVanish() {
        var r = Roster(maxPlayers: 4, pre: true)
        let common = [g("fceumm", "One", crc: "aa")]
        for i in 0..<10 { r.hello(token: "t\(i)", peerID: i, couch: 1, spectate: true, platform: "") }
        for i in 0..<10 { XCTAssertTrue(r.suggest(token: "t\(i)", core: "fceumm", crc: "aa", common: common)) }
        XCTAssertEqual(r.picks.count, Roster.maxPicks)
        XCTAssertEqual(r.picks.first?.token, "t2")
        r.members.removeAll { $0.token == "t9" }
        r.prunePicks(common: common, checkCommon: true)
        XCTAssertFalse(r.picks.contains { $0.token == "t9" })
        r.prunePicks(common: [], checkCommon: false)
        XCTAssertEqual(r.picks.count, 7, "common is not checked while someone's library is pending")
        r.prunePicks(common: [], checkCommon: true)
        XCTAssertTrue(r.picks.isEmpty)
    }

    func testChoosingSetsTheGameClearsPicksAndReadyAndReseats() {
        var r = room()
        r.hello(token: "third", peerID: 3, couch: 2, spectate: false, platform: "ios-arm64")
        let common = [g("mgba", "Two", crc: "bb")]
        r.suggest(token: "guest", core: "mgba", crc: "bb", common: common)
        r.setReady(token: "guest", true)
        XCTAssertFalse(r.choose(g("fceumm", "x"), maxPlayers: 2, common: common), "only a common game can be chosen")
        XCTAssertTrue(r.choose(g("mgba", "", crc: "bb"), maxPlayers: 2, common: common))
        XCTAssertFalse(r.pre); XCTAssertTrue(r.picks.isEmpty)
        XCTAssertEqual([r.core, r.title, r.crc, "\(r.maxPlayers)"], ["mgba", "Two", "bb", "2"])
        XCTAssertFalse(r.members.contains { !$0.spectator && $0.ready }, "ready is cleared for players")
        XCTAssertEqual(r.members[0].slots, [0]); XCTAssertEqual(r.members[1].slots, [1])
        XCTAssertTrue(r.members[2].spectator, "no seat left at a two-seat game")
        XCTAssertFalse(r.choose(g("mgba", "Two", crc: "bb"), maxPlayers: 2, common: common), "already chosen")
    }

    func testBackToPickingUntilStarted() {
        var r = room()
        let common = [g("fceumm", "One", crc: "aa")]
        XCTAssertFalse(r.backToPicking(), "still picking")
        r.choose(g("fceumm", "One", crc: "aa"), maxPlayers: 4, common: common)
        r.setReady(token: "host", true)
        XCTAssertTrue(r.backToPicking())
        XCTAssertTrue(r.pre); XCTAssertEqual(r.core, ""); XCTAssertEqual(r.maxPlayers, 4)
        XCTAssertFalse(r.members.contains { $0.ready })
        r.choose(g("fceumm", "One", crc: "aa"), maxPlayers: 4, common: common)
        r.started = true
        XCTAssertFalse(r.backToPicking())
    }

    func testRosterRoundTripsPreAndPicks() throws {
        var r = room()
        r.suggest(token: "guest", core: "fceumm", crc: "aa", common: [g("fceumm", "One", crc: "aa", sys: "nes")])
        let j = Control.roster(r)
        XCTAssertEqual(j["pre"]?.boolValue, true)
        XCTAssertEqual(j["game"]?["core"]?.string, ""); XCTAssertEqual(j["game"]?["max"]?.intValue, 4)
        XCTAssertEqual(j["started"]?.boolValue, false)
        XCTAssertEqual(j["picks"]?.array?.first?["sys"]?.string, "nes")
        let back = try XCTUnwrap(Roster.decode(JSONValue.parse(try XCTUnwrap(j.text())) ?? .null))
        XCTAssertEqual(back, r)
    }

    func testAnOlderRosterWithoutPreDecodesAsAChosenGame() throws {
        let j = JSONValue.parse(#"{"k":"pl","t":"roster","game":{"core":"fceumm","title":"T","crc":"aa","max":2},"started":false,"delay":2,"pred":12,"members":[]}"#)
        let r = try XCTUnwrap(Roster.decode(try XCTUnwrap(j)))
        XCTAssertFalse(r.pre); XCTAssertTrue(r.picks.isEmpty); XCTAssertEqual(r.core, "fceumm")
    }

    func testDecodeBoundsPicksAndIgnoresPreStarted() throws {
        var picks: [String] = []
        for i in 0..<12 { picks.append(#"{"tok":"t\#(i)","core":"c","crc":"1","title":"T","sys":"nes"}"#) }
        let text = #"{"k":"pl","t":"roster","pre":true,"picks":[\#(picks.joined(separator: ","))],"game":{"core":"","title":"","crc":"","max":4},"started":true,"members":[]}"#
        let r = try XCTUnwrap(Roster.decode(try XCTUnwrap(JSONValue.parse(text))))
        XCTAssertEqual(r.picks.count, 8); XCTAssertFalse(r.started)
    }

    func testLibMessageCarriesOnlyCoreCrcTitleSystemAndIsBounded() throws {
        let many = (0..<350).map { g("c\($0)", String(repeating: "x", count: 90), crc: "AB\($0)") }
        let pages = Control.pages("lib", token: "t", games: many)
        XCTAssertTrue(pages.allSatisfy { $0["t"]?.string == "lib" && $0["tok"]?.string == "t" })
        let games = pages.flatMap { $0["games"]?.array ?? [] }
        XCTAssertEqual(games.count, 300)
        XCTAssertEqual(games[0]["title"]?.string?.count, 60)
        XCTAssertEqual(Set(try XCTUnwrap(games[0].objectKeys)), ["core", "crc", "title", "sys"])
        XCTAssertEqual(NetGame.decodeList(.array(games + games)).count, 300)
    }

    // D2: wait for a joiner's list before recomputing, at most the grace period.
    func testCommonIsHeldWhileAListIsPendingAndReleasedAfterTheGrace() {
        let t0 = Date(timeIntervalSince1970: 1000)
        XCTAssertFalse(LobbyLogic.holdCommon(waiting: [:], now: t0), "nobody pending: compute")
        XCTAssertTrue(LobbyLogic.holdCommon(waiting: ["a": t0], now: t0.addingTimeInterval(0.5)))
        XCTAssertTrue(LobbyLogic.holdCommon(waiting: ["a": t0], now: t0.addingTimeInterval(2.9)))
        XCTAssertFalse(LobbyLogic.holdCommon(waiting: ["a": t0], now: t0.addingTimeInterval(3.0)), "gave up waiting")
        XCTAssertTrue(LobbyLogic.holdCommon(waiting: ["a": t0, "b": t0.addingTimeInterval(2)], now: t0.addingTimeInterval(4)), "a newer joiner is still within its wait")
    }

    // D3: who may send what.
    func testOnlyTheHostIsHeardForRosterAndCommonAndOnlyTheOwnerOfATokenCounts() {
        XCTAssertTrue(LobbyLogic.fromHost(5, hostID: 5))
        XCTAssertFalse(LobbyLogic.fromHost(6, hostID: 5))
        XCTAssertFalse(LobbyLogic.fromHost(5, hostID: nil), "host not known yet: refuse")
        let r = room()
        XCTAssertTrue(LobbyLogic.ownsToken(r, token: "guest", sender: 2))
        XCTAssertFalse(LobbyLogic.ownsToken(r, token: "guest", sender: 1), "another connection cannot speak for the token")
        XCTAssertFalse(LobbyLogic.ownsToken(r, token: "nobody", sender: 2))
    }

    // D4: spectators may suggest.
    func testASpectatorMaySuggest() {
        var r = room()
        r.hello(token: "watcher", peerID: 3, couch: 1, spectate: true, platform: "ios-arm64")
        XCTAssertTrue(r.suggest(token: "watcher", core: "mgba", crc: "", common: [g("mgba", "Two", crc: "bb")]))
    }

    // D5: an empty crc is unknown; crcs compare ignoring case.
    func testEmptyCrcMatchesAndCaseIsIgnored() {
        XCTAssertTrue(g("mgba", "A", crc: "").matches(g("mgba", "A", crc: "bb")))
        XCTAssertTrue(g("mgba", "A", crc: "bb").matches(g("mgba", "A", crc: "")))
        var upper = g("mgba", "A"); upper.crc = "BB"
        XCTAssertTrue(upper.matches(g("mgba", "A", crc: "bb")))
        XCTAssertFalse(g("mgba", "A", crc: "aa").matches(g("mgba", "A", crc: "bb")))
        XCTAssertFalse(g("mgba", "A").matches(g("fceumm", "A")), "different core never matches")
        XCTAssertTrue(NetGame.crcMatches("", "ab")); XCTAssertTrue(NetGame.crcMatches("AB", "ab")); XCTAssertFalse(NetGame.crcMatches("ab", "cd"))
        let common = LobbyLogic.common(host: [g("mgba", "A", crc: "bb")], guests: [[g("mgba", "A", crc: "")]], allowed: { _ in true })
        XCTAssertEqual(common.count, 1, "what was offered can be resolved")
    }

    // D6: a seat limit turns the surplus into watchers; the next choose seats them again, real watchers stay watchers.
    func testSeatLimitDemotesInJoinOrderAndTheNextChooseRestoresThem() {
        var r = Roster(maxPlayers: 4, pre: true)
        r.hello(token: "host", peerID: 1, couch: 1, spectate: false, platform: "macos-arm64")
        r.hello(token: "b", peerID: 2, couch: 2, spectate: false, platform: "macos-arm64")
        r.hello(token: "c", peerID: 3, couch: 1, spectate: false, platform: "macos-arm64")
        r.hello(token: "w", peerID: 4, couch: 1, spectate: true, platform: "macos-arm64")
        let one = g("a", "One", crc: "1"), two = g("b", "Two", crc: "2"), four = g("c", "Four", crc: "3")
        let common = [one, two, four]
        var demoted: [String: Int] = [:]
        XCTAssertTrue(r.choose(one, maxPlayers: 2, common: common, demoted: &demoted))
        XCTAssertEqual(r.members.map(\.slots), [[0], [1], [], []], "host keeps seat 0, b is cut to the one seat left")
        XCTAssertEqual(r.members.map(\.spectator), [false, false, true, true])
        XCTAssertEqual(demoted, ["c": 1], "only the player cut by the limit is remembered")
        XCTAssertTrue(r.backToPicking())
        XCTAssertTrue(r.members[2].spectator, "stays a watcher while picking")
        XCTAssertTrue(r.choose(four, maxPlayers: 4, common: common, demoted: &demoted))
        XCTAssertEqual(r.members.map(\.spectator), [false, false, false, true], "c is back; the real watcher is never promoted")
        XCTAssertEqual(r.members[2].slots, [2]); XCTAssertEqual(r.members[1].slots, [1])
        XCTAssertTrue(demoted.isEmpty)
    }

    func testCouchCountsAreKeptAcrossChooseAndRestore() {
        var r = Roster(maxPlayers: 4, pre: true)
        r.hello(token: "a", peerID: 1, couch: 2, spectate: false)
        r.hello(token: "b", peerID: 2, couch: 2, spectate: false)
        let x = g("a", "X", crc: "1"), y = g("b", "Y", crc: "2")
        var demoted: [String: Int] = [:]
        XCTAssertTrue(r.choose(x, maxPlayers: 2, common: [x, y], demoted: &demoted))
        XCTAssertEqual(r.members.map(\.slots), [[0, 1], []])
        XCTAssertEqual(demoted, ["b": 2])
        r.backToPicking()
        XCTAssertTrue(r.choose(y, maxPlayers: 4, common: [x, y], demoted: &demoted))
        XCTAssertEqual(r.members.map(\.slots), [[0, 1], [2, 3]], "keeps the couch count")
        // A departed watcher is forgotten rather than restored.
        var r2 = Roster(maxPlayers: 4, pre: true)
        r2.hello(token: "a", peerID: 1, couch: 1, spectate: false)
        var d2: [String: Int] = ["gone": 1]
        XCTAssertTrue(r2.choose(x, maxPlayers: 4, common: [x], demoted: &d2))
        XCTAssertTrue(d2.isEmpty)
    }

    func testSuggestUnsuggestAndCommonMessageShapes() {
        let s = Control.suggest(token: "t", core: "mgba", crc: "bb")
        XCTAssertEqual([s["t"]?.string, s["tok"]?.string, s["core"]?.string, s["crc"]?.string], ["suggest", "t", "mgba", "bb"])
        let u = Control.unsuggest(token: "t")
        XCTAssertEqual([u["t"]?.string, u["tok"]?.string], ["unsuggest", "t"])
        let c = Control.pages("common", games: [g("mgba", "Two", crc: "bb")])
        XCTAssertEqual(c.count, 1); XCTAssertEqual(c[0]["t"]?.string, "common"); XCTAssertEqual(c[0]["games"]?.array?.count, 1)
        XCTAssertNil(c[0]["n"], "one page is the message older builds know")
        XCTAssertTrue(NetGame.decodeList(.array([.object(["core": .string("")])])).isEmpty, "an entry without a core is ignored")
    }
}

/// Nothing in common: one player's game for the whole room (docs/NETPLAY.md, "Anyone's library"). The same rules, case for case, as
/// `roster.rs` and `RosterTest.kt`.
final class RoomShelfTests: XCTestCase {
    private let both = [RoomCap.seat, RoomCap.stream]
    private func g(_ core: String, _ title: String, crc: String = "", sys: String = "n64") -> NetGame { NetGame(core: core, crc: crc, title: title, sys: sys) }
    private func room(_ caps: [[String]?], couch: [Int] = []) -> Roster {
        var r = Roster(maxPlayers: 4, pre: true)
        for (i, c) in caps.enumerated() {
            r.hello(token: "p\(i)", peerID: i, couch: i < couch.count ? couch[i] : 1, spectate: false)
            r.setCaps(token: "p\(i)", c)
        }
        return r
    }

    func testTheShelvesOpenOnlyWhenNothingIsInCommonAndSayWhyWhenTheyCannot() {
        XCTAssertEqual(LobbyLogic.shelf(room([both, both]).members, shared: 0), .open)
        XCTAssertEqual(LobbyLogic.shelf(room([both, both]).members, shared: 1), .closed, "games in common: pick from those, as before")
        XCTAssertEqual(LobbyLogic.shelf(room([both]).members, shared: 0), .closed, "alone in the room")
        XCTAssertEqual(LobbyLogic.shelf(room([both, nil]).members, shared: 0), .old, "an older build at the table")
        XCTAssertEqual(LobbyLogic.shelf(room([both, []]).members, shared: 0), .tv, "a device that cannot take a streamed seat")
        XCTAssertEqual(LobbyLogic.shelf(room([[RoomCap.seat], [RoomCap.seat]]).members, shared: 0), .off, "nobody can stream")
        var r = room([both, both])
        r.hello(token: "w", peerID: 9, couch: 1, spectate: true)
        XCTAssertEqual(LobbyLogic.shelf(r.members, shared: 0), .open, "a watcher does not decide")
    }

    func testRowsSayWhoseLibraryAGameIsFrom() {
        var r = room([both, both, [RoomCap.seat]])
        let shelves = ["p0": [g("a", "Zed")], "p1": [g("a", "alpha"), g("b", "Zed")], "p2": [g("c", "Cannot stream")], "gone": [g("d", "Left")]]
        XCTAssertTrue(LobbyLogic.shelfRows(r, shelves: shelves).isEmpty, "closed")
        r.shelf = .open
        let rows = LobbyLogic.shelfRows(r, shelves: shelves)
        XCTAssertEqual(rows.map { "\($0.title) \($0.owner)" }, ["alpha p1", "Zed p0", "Zed p1"])
        XCTAssertEqual(LobbyLogic.shelfRows(r, shelves: shelves, common: [g("a", "Zed")]).map(\.title), ["alpha", "Zed"], "the free games everyone has are listed once")
        XCTAssertEqual(LobbyLogic.search(rows, " ZE ").count, 2)
        XCTAssertEqual(LobbyLogic.search(rows, "").count, 3)
    }

    func testOnlyAListedGameOfSomeoneWhoCanStreamItIsPicked() {
        var r = room([both, both, [RoomCap.seat]])
        let shelf = [g("pcsx_rearmed", "Disc one", sys: "psx"), g("pcsx_rearmed", "Disc two", sys: "psx")]
        let two = shelf[1].owned(by: "p1")
        XCTAssertFalse(r.suggest(token: "p0", from: two, shelf: shelf), "the shelves are not open")
        r.shelf = .open
        XCTAssertFalse(r.suggest(token: "p0", from: g("x", "Nope").owned(by: "p1"), shelf: shelf))
        XCTAssertFalse(r.suggest(token: "p0", from: shelf[1].owned(by: "p2"), shelf: shelf), "p2 cannot stream")
        XCTAssertTrue(r.suggest(token: "p0", from: two, shelf: shelf))
        XCTAssertEqual(r.picks.first?.game, two, "no crc: the title decides, and the owner rides along")
        r.prunePicks(common: [], checkCommon: true)
        XCTAssertEqual(r.picks.count, 1, "not in common is the point")
        var demoted: [String: Int] = [:], couches: [String: Int] = [:]
        XCTAssertFalse(r.chooseStream(shelf[1].owned(by: "p2"), maxPlayers: 2, shelf: shelf, demoted: &demoted, couches: &couches))
        XCTAssertTrue(r.chooseStream(two, maxPlayers: 2, shelf: shelf, demoted: &demoted, couches: &couches))
        XCTAssertEqual([r.title, r.owner], ["Disc two", "p1"])
        XCTAssertTrue(r.picks.isEmpty); XCTAssertFalse(r.pre); XCTAssertEqual(r.shelf, .closed)
        XCTAssertEqual(r.members.map(\.slots), [[1], [0], []], "the owner sits first; the third watches a two-player game")
        XCTAssertEqual(demoted, ["p2": 1])
    }

    func testAStreamedGameGivesOneControllerPerOtherDeviceAndTheCouchesBack() throws {
        var r = room([both, both, both], couch: [2, 1, 1])
        r.shelf = .open
        let four = g("n64", "Four player", crc: "1")
        var demoted: [String: Int] = [:], couches: [String: Int] = [:]
        XCTAssertTrue(r.chooseStream(four.owned(by: "p2"), maxPlayers: 4, shelf: [four], demoted: &demoted, couches: &couches))
        XCTAssertEqual(r.members.map(\.slots), [[1], [2], [0]])
        r.setCouch(token: "p2", n: 2); r.setCouch(token: "p0", n: 2)
        XCTAssertEqual(r.members[0].slots.count, 1, "a streamed seat is one controller")
        r.compactSeats()
        XCTAssertEqual(r.members.map(\.slots), [[2], [3], [0, 1]], "the owner's own controllers come first")
        XCTAssertEqual(try XCTUnwrap(Roster.decode(JSONValue.parse(try XCTUnwrap(Control.roster(r).text())) ?? .null)), r, "owner and abilities survive the wire")
        r.started = true
        r.disconnected(peerID: 1)
        XCTAssertTrue(r.endStream(couches: couches))
        XCTAssertTrue(r.pre); XCTAssertFalse(r.started); XCTAssertEqual(r.owner, "")
        XCTAssertEqual(r.members.map(\.token), ["p0", "p2"], "someone who dropped out is not held a seat")
        XCTAssertEqual(r.members[0].slots.count, 2, "p0's couch of two is back")
        XCTAssertFalse(r.endStream())
        r.shelf = .open
        let solo = g("mgba", "Solo", crc: "2", sys: "gba")
        XCTAssertTrue(r.chooseStream(solo.owned(by: "p2"), maxPlayers: 1, shelf: [solo], demoted: &demoted, couches: &couches))
        XCTAssertEqual(r.members.map(\.spectator), [true, false], "one player at a time: the rest watch")
        XCTAssertEqual(demoted, ["p0": 2])
        XCTAssertTrue(r.endStream(couches: couches))
        XCTAssertEqual(r.members.map(\.spectator), [false, false], "players again, or the shelves would close on a lone player")
        XCTAssertEqual(r.members.map(\.slots.count), [2, 1])
        XCTAssertEqual(LobbyLogic.shelf(r.members, shared: 0), .open)
    }

    /// The relay drops a message over 16 KB without a word: a big library used to vanish and leave the room with nothing in common.
    func testALongListGoesOutInPagesUnderTheRelaysLimitAndComesBackWhole() throws {
        let games = (0..<900).map { g("mednafen_supergrafx", String(format: "%04d ", $0) + String(repeating: "ゲ", count: 50), crc: String(format: "%08x", $0)) }
        let pages = Control.pages("shelf", token: "tok", games: games, max: NetGame.maxShelf)
        XCTAssertGreaterThan(pages.count, 5)
        for p in pages {
            let frame = JSONValue.object(["t": .string("msg"), "to": .int(3), "data": p])
            XCTAssertLessThan(try XCTUnwrap(frame.text()).utf8.count, 16 * 1024)
        }
        var rx = GamePages()
        var whole: [NetGame]?
        for (i, p) in pages.enumerated() {
            whole = rx.add(p, max: NetGame.maxShelf)
            XCTAssertEqual(whole != nil, i == pages.count - 1)
        }
        XCTAssertEqual(whole, games)
        XCTAssertNil(rx.add(pages[0], max: NetGame.maxShelf)); XCTAssertNil(rx.add(pages[1], max: NetGame.maxShelf))
        XCTAssertEqual(rx.add(Control.pages("shelf", games: Array(games.prefix(2)))[0], max: NetGame.maxShelf)?.count, 2, "a new list replaces one that was cut short")
        XCTAssertNil(rx.add(try XCTUnwrap(pages.last), max: NetGame.maxShelf), "a tail without its head is not a list")
        XCTAssertEqual(Control.pages("lib", games: []).count, 1, "an empty list is still told")
    }

    func testAnOlderRosterHasNoneOfIt() throws {
        let j = JSONValue.parse(#"{"k":"pl","t":"roster","game":{"core":"fceumm"},"members":[{"tok":"a","peer":1}]}"#)
        let r = try XCTUnwrap(Roster.decode(try XCTUnwrap(j)))
        XCTAssertFalse(r.isStream); XCTAssertEqual(r.shelf, .closed); XCTAssertNil(r.members[0].caps)
        XCTAssertNil(Control.roster(r)["shelf"]); XCTAssertNil(Control.roster(r)["game"]?["own"])
    }
}

private extension JSONValue {
    var objectKeys: [String]? { if case .object(let o) = self { return Array(o.keys) }; return nil }
}

/// iPhone and iPad make a second game view when a controller is noticed as a game opens, and either view can be the one that stays.
@MainActor
final class GameViewTests: XCTestCase {
    func testEveryGameViewOfASessionKeepsItsPicture() throws {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil, "no Metal here")
        let session = PlayerSession(game: Game(title: "Bumper Bash", systemID: "gba", fileName: "a.gba"))
        let first = MTKView(), second = MTKView()
        session.attach(view: first)
        session.attach(view: second)
        XCTAssertNotNil(first.delegate, "the first view still draws")
        XCTAssertNotNil(second.delegate)
        XCTAssertTrue(first.delegate === second.delegate, "both draw the same picture")
    }

    /// Upright on a skin the room beside the picture is see-through (the shell shows there, not a dark band); every other view stays opaque.
    func testOnlyAViewOnAShellIsSeeThrough() throws {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil, "no Metal here")
        let session = PlayerSession(game: Game(title: "Bumper Bash", systemID: "gba", fileName: "a.gba"))
        let onShell = GameView(), plain = GameView()
        onShell.onShell = true
        for v in [onShell, plain] { session.attach(view: v); v.delegate?.draw(in: v) }
        XCTAssertFalse(onShell.isOpaque); XCTAssertEqual(onShell.clearColor.alpha, 0)
        XCTAssertTrue(plain.isOpaque); XCTAssertEqual(plain.clearColor.alpha, 1)
        onShell.onShell = false   // turned sideways: the picture has the whole screen
        onShell.delegate?.draw(in: onShell)
        XCTAssertTrue(onShell.isOpaque); XCTAssertEqual(onShell.clearColor.alpha, 1)
    }
}
