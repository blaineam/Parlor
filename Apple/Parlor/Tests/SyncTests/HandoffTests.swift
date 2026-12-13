// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest
@testable import ParlorSyncCore

/// Seamless hand-off: upload cadence, push coalescing, pre-fetch, the "Continue on this device" offer, who owns a game two
/// devices have open, the receiver's wait, and a two-device run through the real engine on the in-memory cloud.
final class HandoffTests: XCTestCase {
    let g = "11111111-1111-1111-1111-111111111111"
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

    // MARK: cadence

    private func input(_ trigger: UploadCadence.Trigger, now: TimeInterval = 100, last: TimeInterval? = nil, dirty: Bool = true, bytes: Int = 200_000,
                       net: NetState = NetState(online: true, expensive: false), cellular: Bool = false, sync: Bool = true, yielded: Bool = false) -> UploadCadence.Input {
        .init(trigger: trigger, now: at(now), lastUploadAt: last.map(at), dirty: dirty, stateBytes: bytes, net: net, allowCellular: cellular, syncEnabled: sync, yielded: yielded)
    }

    func testPeriodicUploadEveryTwentySecondsOnWifi() {
        let c = UploadCadence()
        XCTAssertEqual(c.decide(input(.tick, now: 100, last: 85)), .skip(.tooSoon))
        XCTAssertEqual(c.decide(input(.tick, now: 100, last: 80)), .upload)
        XCTAssertEqual(c.decide(input(.tick, now: 100, last: nil)), .upload, "the first upload of a session is not delayed")
    }

    func testLargeStatesAreSentLessOften() {
        let c = UploadCadence()
        XCTAssertEqual(c.interval(forBytes: 1_000_000), 20)
        XCTAssertEqual(c.interval(forBytes: 30_000_000), 60)
        XCTAssertEqual(c.interval(forBytes: 120_000_000), 180)
        XCTAssertEqual(c.decide(input(.tick, now: 100, last: 70, bytes: 30_000_000)), .skip(.tooSoon))
        XCTAssertEqual(c.decide(input(.tick, now: 100, last: 40, bytes: 30_000_000)), .upload)
    }

    func testNothingNewMeansNothingSent() {
        let c = UploadCadence()
        XCTAssertEqual(c.decide(input(.tick, last: 0, dirty: false)), .skip(.nothingNew))
        XCTAssertEqual(c.decide(input(.paused, last: 0, dirty: false)), .skip(.nothingNew))
    }

    func testEveryLeavingMomentUploadsAtOnce() {
        let c = UploadCadence()
        for t in [UploadCadence.Trigger.paused, .backgrounded, .stopped] {
            XCTAssertEqual(c.decide(input(t, now: 100, last: 90)), .upload, "\(t)")
        }
        XCTAssertEqual(c.decide(input(.paused, now: 100, last: 98)), .skip(.tooSoon), "a pause menu opened and closed twice in a second sends once")
    }

    func testClaimAndHandoffRequestAreNeverHeldBack() {
        let c = UploadCadence()
        XCTAssertEqual(c.decide(input(.claimed, now: 100, last: 99)), .upload)
        XCTAssertEqual(c.decide(input(.handoffRequested, now: 100, last: 99, dirty: false)), .upload, "the system asked: send even if the last send was a second ago")
    }

    func testMeteredNetworkSendsSmallStatesOnEventsOnly() {
        let c = UploadCadence()
        let cell = NetState(online: true, expensive: true)
        XCTAssertEqual(c.decide(input(.tick, last: 0, net: cell)), .skip(.expensiveNetwork))
        XCTAssertEqual(c.decide(input(.backgrounded, last: 0, net: cell)), .upload)
        XCTAssertEqual(c.decide(input(.backgrounded, last: 0, bytes: 40_000_000, net: cell)), .skip(.expensiveNetwork))
        // with cellular allowed the timer runs, three times slower
        XCTAssertEqual(c.decide(input(.tick, now: 100, last: 60, net: cell, cellular: true)), .skip(.tooSoon))
        XCTAssertEqual(c.decide(input(.tick, now: 100, last: 40, net: cell, cellular: true)), .upload)
    }

    func testOfflineSyncOffAndYieldedSendNothing() {
        let c = UploadCadence()
        XCTAssertEqual(c.decide(input(.stopped, net: NetState(online: false, expensive: false))), .skip(.offline))
        XCTAssertEqual(c.decide(input(.stopped, sync: false)), .skip(.syncOff))
        XCTAssertEqual(c.decide(input(.handoffRequested, yielded: true)), .skip(.yielded), "a device that let go never writes the cloud's autosave")
    }

    // MARK: push gate

    func testBurstOfPushesIsOnePass() {
        var gate = PushGate()
        XCTAssertEqual(gate.received(at: at(0), passRunning: false), .runIn(0.4))
        XCTAssertEqual(gate.received(at: at(0.1), passRunning: false), .coalesced)
        XCTAssertEqual(gate.received(at: at(0.2), passRunning: false), .coalesced)
        gate.started()
        XCTAssertFalse(gate.finished(at: at(1)))
    }

    func testPushDuringAPassRunsAgainAfterIt() {
        var gate = PushGate()
        _ = gate.received(at: at(0), passRunning: false); gate.started()
        XCTAssertEqual(gate.received(at: at(0.5), passRunning: true), .afterCurrent)
        XCTAssertTrue(gate.finished(at: at(1)), "the change that arrived mid-pass is not lost")
        XCTAssertFalse(gate.finished(at: at(2)))
    }

    func testPushesAreSpacedAfterAFreshPass() {
        var gate = PushGate()
        _ = gate.received(at: at(0), passRunning: false); gate.started(); _ = gate.finished(at: at(10))
        XCTAssertEqual(gate.received(at: at(10.5), passRunning: false), .runIn(1.5), "at least 2 s between passes")
        gate.started(); _ = gate.finished(at: at(11))
        XCTAssertEqual(gate.received(at: at(60), passRunning: false), .runIn(0.4))
    }

    func testSubscriptionIsVerifiedOnFirstRunDailyAndOnAccountChange() {
        XCTAssertTrue(SubscriptionPolicy.shouldVerify(lastVerified: nil, now: at(0)))
        XCTAssertFalse(SubscriptionPolicy.shouldVerify(lastVerified: at(0), now: at(3600)))
        XCTAssertTrue(SubscriptionPolicy.shouldVerify(lastVerified: at(0), now: at(86_401)))
        XCTAssertTrue(SubscriptionPolicy.shouldVerify(lastVerified: at(0), now: at(60), accountChanged: true))
        XCTAssertTrue(SubscriptionPolicy.shouldVerify(lastVerified: at(5000), now: at(0)), "a clock that went backwards re-verifies")
    }

    // MARK: pre-fetch

    private func auto(_ game: String, dev: String, t: TimeInterval, tag: String = "core#1") -> SyncEntry {
        var e = SyncEntry(id: .auto(game), hash: "h\(t)", size: 100, modifiedAt: at(t), deviceID: dev, deviceName: dev)
        e.coreTag = tag; return e
    }
    private func game(_ id: String, rom: Bool = false, cloud: Bool = true, kept: Bool = false) -> PrefetchPlanner.Game {
        .init(id: id, coreTag: "core#1", romPresent: rom, romInCloud: cloud, kept: kept)
    }
    private let wifi = NetState(online: true, expensive: false)

    func testNewerStateFromAnotherDeviceFetchesAutoAndSram() {
        let p = PrefetchPlanner.plan(changed: [auto(g, dev: "B", t: 50)], thisDevice: "A", games: [game(g, rom: true)], localAutoAt: [g: at(10)], runningGameID: nil, net: wifi, allowCellular: false)
        XCTAssertEqual(p.states, [.auto(g), .sram(g)])
        XCTAssertTrue(p.roms.isEmpty, "the game file is already here")
    }

    func testKeptGameWithoutFileFetchesItNow() {
        let p = PrefetchPlanner.plan(changed: [auto(g, dev: "B", t: 50)], thisDevice: "A", games: [game(g, kept: true)], localAutoAt: [:], runningGameID: nil, net: wifi, allowCellular: false)
        XCTAssertEqual(p.roms, [g])
        let notKept = PrefetchPlanner.plan(changed: [auto(g, dev: "B", t: 50)], thisDevice: "A", games: [game(g)], localAutoAt: [:], runningGameID: nil, net: wifi, allowCellular: false)
        XCTAssertTrue(notKept.roms.isEmpty, "the file waits for a tap unless Keep games downloaded is on")
        let cell = PrefetchPlanner.plan(changed: [auto(g, dev: "B", t: 50)], thisDevice: "A", games: [game(g, kept: true)], localAutoAt: [:], runningGameID: nil, net: NetState(online: true, expensive: true), allowCellular: false)
        XCTAssertTrue(cell.roms.isEmpty); XCTAssertEqual(cell.states.count, 2, "small saves still come over cellular")
    }

    func testNothingFetchedForOwnWritesRunningGameOldStatesOrOtherCores() {
        let a = PrefetchPlanner.plan(changed: [auto(g, dev: "A", t: 50)], thisDevice: "A", games: [game(g)], localAutoAt: [:], runningGameID: nil, net: wifi, allowCellular: false)
        XCTAssertTrue(a.isEmpty, "own write")
        let b = PrefetchPlanner.plan(changed: [auto(g, dev: "B", t: 50)], thisDevice: "A", games: [game(g)], localAutoAt: [:], runningGameID: g, net: wifi, allowCellular: false)
        XCTAssertTrue(b.isEmpty, "running here: never swapped underneath")
        let c = PrefetchPlanner.plan(changed: [auto(g, dev: "B", t: 50)], thisDevice: "A", games: [game(g)], localAutoAt: [g: at(60)], runningGameID: nil, net: wifi, allowCellular: false)
        XCTAssertTrue(c.isEmpty, "this device already has a newer one")
        let d = PrefetchPlanner.plan(changed: [auto(g, dev: "B", t: 50, tag: "core#9")], thisDevice: "A", games: [game(g)], localAutoAt: [:], runningGameID: nil, net: wifi, allowCellular: false)
        XCTAssertTrue(d.isEmpty, "a different core build could not load it")
        let e = PrefetchPlanner.plan(changed: [auto(g, dev: "B", t: 50)], thisDevice: "A", games: [game(g)], localAutoAt: [:], runningGameID: nil, net: NetState(online: false, expensive: false), allowCellular: false)
        XCTAssertTrue(e.isEmpty, "offline")
    }

    func testPrefetchIsCappedToTheNewestGames() {
        let ids = (0..<6).map { "00000000-0000-0000-0000-00000000000\($0)" }
        let changed = ids.enumerated().map { auto($1, dev: "B", t: Double(10 + $0)) }
        let p = PrefetchPlanner.plan(changed: changed, thisDevice: "A", games: ids.map { game($0) }, localAutoAt: [:], runningGameID: nil, net: wifi, allowCellular: false)
        XCTAssertEqual(p.states.count, 6)
        XCTAssertEqual(p.states.first, .auto(ids[5]), "newest first")
    }

    // MARK: Continue on this device

    private func point(_ id: String, dev: String = "iPad", t: TimeInterval, mine: Bool = false, av: ResumePoint.Availability = .needsDownload) -> ResumePoint {
        ResumePoint(gameID: id, title: "T\(id.prefix(2))", systemID: "nes", modifiedAt: at(t), deviceName: dev, fromThisDevice: mine, thumbnail: nil, availability: av)
    }

    func testOfferIsTheNewestRecentStateFromAnotherDevice() {
        let o = ContinueOfferPolicy.evaluate(points: [point("aa", t: 100), point("bb", t: 300), point("cc", t: 200, mine: true)], runningGameID: nil, dismissed: [:], now: at(400))
        XCTAssertEqual(o?.gameID, "bb"); XCTAssertEqual(o?.deviceName, "iPad"); XCTAssertEqual(o?.needsDownload, true)
    }

    func testNoOfferForOwnStaleRunningDismissedOrIncompatible() {
        XCTAssertNil(ContinueOfferPolicy.evaluate(points: [point("aa", t: 100, mine: true)], runningGameID: nil, dismissed: [:], now: at(200)))
        XCTAssertNil(ContinueOfferPolicy.evaluate(points: [point("aa", t: 100)], runningGameID: nil, dismissed: [:], now: at(100 + 3 * 3600)), "older than the window")
        XCTAssertNil(ContinueOfferPolicy.evaluate(points: [point("aa", t: 100)], runningGameID: "aa", dismissed: [:], now: at(200)))
        XCTAssertNil(ContinueOfferPolicy.evaluate(points: [point("aa", t: 100, av: .incompatible)], runningGameID: nil, dismissed: [:], now: at(200)))
        XCTAssertNil(ContinueOfferPolicy.evaluate(points: [point("aa", t: 100)], runningGameID: nil, dismissed: ["aa": at(100)], now: at(200)), "dismissed")
    }

    func testDismissedGameOffersItselfAgainForANewerState() {
        let o = ContinueOfferPolicy.evaluate(points: [point("aa", t: 150)], runningGameID: nil, dismissed: ["aa": at(100)], now: at(200))
        XCTAssertEqual(o?.gameID, "aa")
    }

    // MARK: ownership

    private static func ctx(start: TimeInterval, last: TimeInterval? = nil, claimed: TimeInterval? = nil, dev: String = "A") -> HandoverContext {
        let base = Date(timeIntervalSince1970: 1_000_000)
        return .init(thisDevice: dev, sessionStartedAt: base.addingTimeInterval(start), lastLocalWriteAt: last.map { base.addingTimeInterval($0) }, claimedAt: claimed.map { base.addingTimeInterval($0) })
    }
    private func remote(dev: String, session: TimeInterval?, wrote: TimeInterval) -> SyncEntry {
        var e = auto(g, dev: dev, t: wrote); e.sessionStartedAt = session.map(at); return e
    }

    func testTheDeviceWhoseSessionStartedLaterOwnsTheGame() {
        // B has played since t=0; the player picked the game up on A at t=100. B sees A's autosave: B yields.
        XCTAssertEqual(HandoverPolicy.evaluate(Self.ctx(start: 0, last: 130, dev: "B"), remoteAuto: remote(dev: "A", session: 100, wrote: 110)), .yield(deviceID: "A", deviceName: "A", at: at(110)))
        // A sees B's older-session autosave (written after A's, B has not noticed yet): A keeps going, whatever the write times.
        XCTAssertEqual(HandoverPolicy.evaluate(Self.ctx(start: 100, last: 110, dev: "A"), remoteAuto: remote(dev: "B", session: 0, wrote: 130)), .continueHere)
    }

    func testTheSenderThatKeepsRunningAfterHandoffNeverStealsTheGameBack() {
        // The classic race: both write every 30 s. Whoever started later keeps it, on every observation order.
        for bWrote in stride(from: 105.0, through: 400, by: 37) {
            XCTAssertEqual(HandoverPolicy.evaluate(Self.ctx(start: 100, last: 140, dev: "A"), remoteAuto: remote(dev: "B", session: 0, wrote: bWrote)), .continueHere)
            if case .continueHere = HandoverPolicy.evaluate(Self.ctx(start: 0, last: bWrote, dev: "B"), remoteAuto: remote(dev: "A", session: 100, wrote: 140)) { XCTFail("B must yield") }
        }
    }

    func testPlayingHereInsteadClaimsTheGameBack() {
        // B yielded at 130, the player chose "Play here instead" at 200: B's epoch is now 200, so A yields to B.
        let b = Self.ctx(start: 0, last: 130, claimed: 200, dev: "B")
        XCTAssertEqual(HandoverPolicy.evaluate(b, remoteAuto: remote(dev: "A", session: 100, wrote: 190)), .continueHere)
        let a = Self.ctx(start: 100, last: 190, dev: "A")
        XCTAssertEqual(HandoverPolicy.evaluate(a, remoteAuto: remote(dev: "B", session: 200, wrote: 205)), .yield(deviceID: "B", deviceName: "B", at: at(205)))
    }

    func testOwnWritesAndNoRemoteStateNeverYield() {
        XCTAssertEqual(HandoverPolicy.evaluate(Self.ctx(start: 100), remoteAuto: nil), .continueHere)
        XCTAssertEqual(HandoverPolicy.evaluate(Self.ctx(start: 100), remoteAuto: remote(dev: "A", session: 500, wrote: 500)), .continueHere)
    }

    func testSameSessionStartTieBreaksTheSameWayOnBothDevices() {
        let a = HandoverPolicy.evaluate(Self.ctx(start: 100, dev: "A"), remoteAuto: remote(dev: "B", session: 100, wrote: 110))
        let b = HandoverPolicy.evaluate(Self.ctx(start: 100, dev: "B"), remoteAuto: remote(dev: "A", session: 100, wrote: 110))
        XCTAssertNotEqual(a == .continueHere, b == .continueHere, "exactly one of the two keeps the game")
    }

    func testPeerFromAnOlderBuildCountsOnlyIfItWroteAfterEverythingHere() {
        XCTAssertEqual(HandoverPolicy.evaluate(Self.ctx(start: 100, last: 150), remoteAuto: remote(dev: "B", session: nil, wrote: 120)), .continueHere)
        XCTAssertEqual(HandoverPolicy.evaluate(Self.ctx(start: 100, last: 150), remoteAuto: remote(dev: "B", session: nil, wrote: 160)), .yield(deviceID: "B", deviceName: "B", at: at(160)))
    }

    // MARK: the receiver's wait

    func testNoAnnouncedVersionStartsAtOnceAfterOneRefresh() async {
        nonisolated(unsafe) var refreshed = 0
        let o = await HandoffWait.run(want: nil, remoteModifiedAt: { nil }, refresh: { refreshed += 1 }, report: { _ in }, sleep: { _ in XCTFail("no wait") })
        XCTAssertTrue(o.arrived); XCTAssertEqual(refreshed, 1)
    }

    func testWaitEndsTheMomentTheSendersStateArrives() async {
        nonisolated(unsafe) var now: TimeInterval = 0
        nonisolated(unsafe) var stages: [HandoffStage] = []
        nonisolated(unsafe) var refreshes = 0
        let o = await HandoffWait.run(want: at(100),
                                      remoteModifiedAt: { now >= 4 ? self.at(101) : self.at(50) },
                                      refresh: { refreshes += 1 }, report: { stages.append($0) }, sleep: { now += $0 })
        XCTAssertTrue(o.arrived); XCTAssertEqual(o.waited, 4)
        XCTAssertEqual(stages.first, .checking)
        XCTAssertEqual(stages.last, .waiting(seconds: 3, of: 15))
        XCTAssertEqual(refreshes, 2, "a pass at the start and one after three polls, not one per second")
    }

    func testWaitGivesUpAfterTheLimitAndSaysSo() async {
        nonisolated(unsafe) var slept: TimeInterval = 0
        let o = await HandoffWait.run(want: at(100), remoteModifiedAt: { self.at(50) }, refresh: {}, report: { _ in }, sleep: { slept += $0 })
        XCTAssertFalse(o.arrived); XCTAssertEqual(o.waited, 15); XCTAssertEqual(slept, 15)
    }

    // MARK: engine: running-game upload and handover, two devices on one cloud

    private func write(_ l: MemLocal, _ bytes: [UInt8], at t: TimeInterval, device: String, session: TimeInterval) {
        var e = SyncEntry(id: .auto(g), hash: "", size: 0, modifiedAt: at(t), deviceID: device, deviceName: device)
        e.coreTag = "core#1"; e.sessionStartedAt = at(session)
        try? l.write(.auto(g), data: Data(bytes), entry: e)
    }

    func testRunningGameUploadsWhileTheNormalPassDefersIt() async {
        let cloud = FakeCloud()
        let (b, lb) = makeDevice("B", cloud: cloud)
        lb.active = [g]
        write(lb, [1], at: 10, device: "B", session: 0)
        let pass = await b.sync()
        XCTAssertEqual(pass.deferred, [.auto(g)]); XCTAssertNil(cloud.items[ItemID.auto(g).raw], "a pass never touches the running game")
        let r = await b.pushRunning(.auto(g)) { _ in true }
        XCTAssertEqual(r, .pushed)
        XCTAssertEqual(cloud.items[ItemID.auto(g).raw]?.data, Data([1]))
        XCTAssertEqual(cloud.items[ItemID.auto(g).raw]?.entry.sessionStartedAt, at(0), "the session start travels with the state")
        write(lb, [2], at: 30, device: "B", session: 0)
        let r2 = await b.pushRunning(.auto(g)) { _ in true }
        XCTAssertEqual(r2, .pushed)
        let r3 = await b.pushRunning(.auto(g)) { _ in true }
        XCTAssertEqual(r3, .unchanged, "sending the same state twice is free")
    }

    func testHandoffEndToEndSenderYieldsReceiverKeepsAndNothingIsLost() async {
        let cloud = FakeCloud()
        let (b, lb) = makeDevice("B", cloud: cloud), (a, la) = makeDevice("A", cloud: cloud)
        lb.active = [g]
        write(lb, [1], at: 10, device: "B", session: 0)
        _ = await b.pushRunning(.auto(g)) { _ in true }

        // The player picks the game up on A at t=100: A fetches B's state and starts a session.
        let got = await a.fetchAll([.auto(g)])
        XCTAssertEqual(got, [.auto(g)]); XCTAssertEqual(la.data(.auto(g)), [1], "A starts from B's exact state")
        la.active = [g]
        write(la, [5], at: 105, device: "A", session: 100)       // A's claim write, a few seconds in
        let ra = await a.pushRunning(.auto(g)) { e in HandoverPolicy.evaluate(Self.ctx(start: 100, dev: "A"), remoteAuto: e) == .continueHere }
        XCTAssertEqual(ra, .pushed, "A's first write goes through: A started later than B's session")

        // B did not stop (Handoff does not stop the sender) and writes again at t=110 with its older session.
        write(lb, [2], at: 110, device: "B", session: 0)
        let rb = await b.pushRunning(.auto(g)) { e in HandoverPolicy.evaluate(Self.ctx(start: 0, last: 110, dev: "B"), remoteAuto: e) == .continueHere }
        XCTAssertEqual(rb, .diverged, "B is not allowed to overwrite A's newer session")
        XCTAssertEqual(cloud.items[ItemID.auto(g).raw]?.data, Data([5]), "the cloud keeps A's state")

        // B notices (HandoverPolicy over the cached remote entry) and yields: its own state goes to Backups, A's state replaces it.
        let seen = await b.remoteEntry(.auto(g))
        guard case .yield(_, let name, _) = HandoverPolicy.evaluate(Self.ctx(start: 0, last: 110, dev: "B"), remoteAuto: seen) else { return XCTFail("B must yield") }
        XCTAssertEqual(name, "A")
        let adopted = await b.adoptRemote(.auto(g))
        XCTAssertTrue(adopted)
        XCTAssertEqual(lb.data(.auto(g)), [5])
        XCTAssertTrue(lb.backups.contains { $0.data == Data([2]) && $0.reason == "yielded-to-other-device" }, "B's last progress is recoverable")

        // After that both devices agree and a later pass has nothing to fight about.
        lb.active = []; la.active = []
        let r1 = await b.sync(), r2 = await a.sync()
        XCTAssertTrue(r1.conflicts.isEmpty && r2.conflicts.isEmpty)
        XCTAssertEqual(lb.data(.auto(g)), [5]); XCTAssertEqual(la.data(.auto(g)), [5])
    }

    func testPlayHereInsteadWinsAndTheOtherDeviceKeepsItsProgressInBackups() async {
        let cloud = FakeCloud()
        let (b, lb) = makeDevice("B", cloud: cloud), (a, la) = makeDevice("A", cloud: cloud)
        lb.active = [g]
        write(lb, [1], at: 10, device: "B", session: 0); _ = await b.pushRunning(.auto(g)) { _ in true }
        _ = await a.fetchAll([.auto(g)]); la.active = [g]
        write(la, [5], at: 105, device: "A", session: 100); _ = await a.pushRunning(.auto(g)) { _ in true }
        // B yielded, then the player chooses "Play here instead" at t=200: B claims and writes with a new epoch.
        _ = await b.adoptRemote(.auto(g))
        write(lb, [9], at: 205, device: "B", session: 200)
        let claimed = HandoverContext(thisDevice: "B", sessionStartedAt: at(0), lastLocalWriteAt: at(205), claimedAt: at(200))
        let r = await b.pushRunning(.auto(g)) { e in HandoverPolicy.evaluate(claimed, remoteAuto: e) == .continueHere }
        XCTAssertEqual(r, .pushed)
        XCTAssertEqual(cloud.items[ItemID.auto(g).raw]?.data, Data([9]))
        // A now sees B's later session and yields in turn; A's own progress goes to Backups, so neither side loses anything.
        let adopted = await a.adoptRemote(.auto(g))
        XCTAssertTrue(adopted)
        let seen = await a.remoteEntry(.auto(g))
        if case .continueHere = HandoverPolicy.evaluate(Self.ctx(start: 100, last: 105, dev: "A"), remoteAuto: seen) { XCTFail("A must yield to the newer claim") }
        XCTAssertTrue(la.backups.contains { $0.data == Data([5]) && $0.reason == "yielded-to-other-device" }, "A's progress is kept")
    }

    func testOfflineOnBothDevicesLaterSessionWinsTheMainLineEarlierIsBackedUp() async {
        let cloud = FakeCloud()
        let (b, lb) = makeDevice("B", cloud: cloud), (a, la) = makeDevice("A", cloud: cloud)
        lb.active = [g]
        write(lb, [1], at: 10, device: "B", session: 0); _ = await b.pushRunning(.auto(g)) { _ in true }
        _ = await a.fetchAll([.auto(g)]); la.active = [g]
        // both play offline; A's session is the later one
        write(lb, [2], at: 300, device: "B", session: 0)
        write(la, [7], at: 200, device: "A", session: 100)
        // A comes online first and sends: B's cloud version is unchanged since A's base, so it is a plain upload
        let ra = await a.pushRunning(.auto(g)) { e in HandoverPolicy.evaluate(Self.ctx(start: 100, dev: "A"), remoteAuto: e) == .continueHere }
        XCTAssertEqual(ra, .pushed)
        // B comes online: A's session is later, so B may not overwrite and yields
        let rb = await b.pushRunning(.auto(g)) { e in HandoverPolicy.evaluate(Self.ctx(start: 0, last: 300, dev: "B"), remoteAuto: e) == .continueHere }
        XCTAssertEqual(rb, .diverged)
        _ = await b.adoptRemote(.auto(g))
        XCTAssertTrue(lb.backups.contains { $0.data == Data([2]) }, "B's offline progress is not lost")
        XCTAssertEqual(lb.data(.auto(g)), [7])
    }

    func testOfflineRunningPushQueuesNothingAndReportsOffline() async {
        let cloud = FakeCloud(); cloud.online = false
        let (b, lb) = makeDevice("B", cloud: cloud); lb.active = [g]
        write(lb, [1], at: 10, device: "B", session: 0)
        let r = await b.pushRunning(.auto(g)) { _ in true }
        XCTAssertEqual(r, .offline)
        XCTAssertEqual(lb.data(.auto(g)), [1], "the local state is untouched")
    }
}
