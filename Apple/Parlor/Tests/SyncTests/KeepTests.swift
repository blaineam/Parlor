// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest
@testable import ParlorSyncCore

private final class Log: @unchecked Sendable {
    private let lock = NSLock()
    var roms: [String] = []
    var saves: [String] = []
    var net = NetState(online: true, expensive: false)
    var free: Int64 = 100 << 30
    var cellular = false
    var failROM: Set<String> = []
    func add(rom: String) { lock.lock(); roms.append(rom); lock.unlock() }
    func add(save: String) { lock.lock(); saves.append(save); lock.unlock() }
}

private func game(_ id: String, size: Int64 = 100, local: Bool = false, cloud: Bool = true, pinned: Bool = false, played: TimeInterval? = nil, title: String? = nil) -> KeepGame {
    KeepGame(id: id, title: title ?? id, romEntry: "\(id).rom", cover: "\(id).png", size: size, local: local, inCloud: cloud, pinned: pinned,
             lastPlayed: played.map { Date(timeIntervalSince1970: $0) })
}

private func env(_ l: Log) -> KeepEnv {
    KeepEnv(network: { l.net }, freeBytes: { l.free }, allowCellular: { l.cellular },
            fetchROM: { g in if l.failROM.contains(g.id) { throw SyncError.transient("boom") }; l.add(rom: g.id) },
            fetchSaves: { g in l.add(save: g.id) })
}

final class KeepTests: XCTestCase {
    let g = "11111111-1111-1111-1111-111111111111"

    private func tmp() -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("keep-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    // MARK: pin / unpin

    func testPinUnpinPersistsAndPrunes() {
        let url = tmp().appendingPathComponent("Offline/pins.json")
        var p = PinStore.load(from: url); XCTAssertTrue(p.ids.isEmpty)
        p.pin("a"); p.pin("b"); p.pin("a"); p.save(to: url)
        var q = PinStore.load(from: url); XCTAssertEqual(q.ids, ["a", "b"])
        q.unpin("a"); q.save(to: url); XCTAssertEqual(PinStore.load(from: url).ids, ["b"])
        q.pin("gone"); q.prune(keeping: ["b"]); XCTAssertEqual(q.ids, ["b"])
        try? "not json".write(to: url, atomically: true, encoding: .utf8)
        XCTAssertTrue(PinStore.load(from: url).ids.isEmpty, "a damaged pin file never blocks the app")
    }

    func testKeptSelectionByMode() {
        let gs = [game("a", pinned: true), game("b"), KeepGame(id: "n", hasContent: false)]
        XCTAssertEqual(KeepPolicy.kept(gs, mode: .automatic).map(\.id), ["a"], "automatic still keeps pinned games")
        XCTAssertEqual(KeepPolicy.kept(gs, mode: .all).map(\.id), ["a", "b"], "native games have no file to keep")
    }

    // MARK: fetch-all ordering and size accounting

    func testFetchAllOrderingAndSizes() async {
        let gs = [game("old", size: 300, played: 10), game("new", size: 200, played: 99), game("pin", size: 50, pinned: true),
                  game("here", size: 999, local: true), game("zeta", size: 7), game("alpha", size: 5)]
        let l = Log()
        let r = await KeepRunner.run(gs, env: env(l))
        XCTAssertEqual(l.roms, ["pin", "new", "old", "alpha", "zeta"], "pinned, then recently played, then by title; local games are skipped")
        XCTAssertEqual(r.bytesFetched, 50 + 200 + 300 + 5 + 7)
        XCTAssertEqual(r.progress.bytesTotal, 562, "the total counts only what is missing")
        XCTAssertEqual(r.progress.bytesDone, 562)
        XCTAssertEqual(Set(l.saves), Set(gs.map(\.id)), "saves are made local for every kept game, ROM present or not")
        XCTAssertEqual(r.outcome, .complete)
        XCTAssertEqual(r.progress.done, 6)
        XCTAssertEqual(KeepPolicy.remainingBytes(gs), 562)
    }

    // MARK: cellular rules

    func testCellularRules() {
        XCTAssertEqual(KeepPolicy.gameFiles(.init(online: true, expensive: false), allowCellular: false), .ok)
        XCTAssertEqual(KeepPolicy.gameFiles(.init(online: true, expensive: true), allowCellular: false), .needsWiFi)
        XCTAssertEqual(KeepPolicy.gameFiles(.init(online: true, expensive: true), allowCellular: true), .ok)
        XCTAssertEqual(KeepPolicy.gameFiles(.init(online: false, expensive: false), allowCellular: true), .offline)
    }

    func testCellularWaitsForWiFiButStillFetchesSaves() async {
        let l = Log(); l.net = .init(online: true, expensive: true)
        var r = await KeepRunner.run([game("a")], env: env(l))
        XCTAssertTrue(l.roms.isEmpty); XCTAssertEqual(r.waitingForWiFi, ["a"]); XCTAssertEqual(r.outcome, .needsWiFi)
        XCTAssertEqual(l.saves, ["a"], "saves are tiny and always allowed while online")
        l.cellular = true
        r = await KeepRunner.run([game("a")], env: env(l))
        XCTAssertEqual(l.roms, ["a"]); XCTAssertEqual(r.outcome, .complete)
    }

    // MARK: low storage

    func testLowStorageSkipsWhatDoesNotFitAndSaysSo() async {
        let l = Log(); l.free = KeepPolicy.reserveBytes + 1000
        let r = await KeepRunner.run([game("big", size: 5000, played: 5), game("small", size: 400, played: 1)], env: env(l))
        XCTAssertEqual(l.roms, ["small"])
        XCTAssertEqual(r.skippedLowStorage, ["big"])
        XCTAssertEqual(r.outcome, .lowStorage(needed: 5000, free: KeepPolicy.reserveBytes + 1000))
        XCTAssertTrue(KeepPolicy.fits(size: 1000, free: KeepPolicy.reserveBytes + 1000))
        XCTAssertFalse(KeepPolicy.fits(size: 1001, free: KeepPolicy.reserveBytes + 1000))
    }

    // MARK: offline

    func testOfflineFetchesNothingAndNeverThrows() async {
        let l = Log(); l.net = .init(online: false, expensive: false)
        let r = await KeepRunner.run([game("a"), game("b", local: true)], env: env(l))
        XCTAssertEqual(r.outcome, .offline); XCTAssertTrue(l.roms.isEmpty); XCTAssertTrue(l.saves.isEmpty)
    }

    func testDroppedConnectionMidDownloadStopsAsOffline() async {
        let l = Log()
        let e = KeepEnv(network: { l.net }, freeBytes: { l.free }, allowCellular: { false },
                        fetchROM: { _ in throw SyncError.offline }, fetchSaves: { _ in })
        let r = await KeepRunner.run([game("a"), game("b")], env: e)
        XCTAssertEqual(r.outcome, .offline); XCTAssertTrue(r.failed.isEmpty)
    }

    func testOneFailureDoesNotStopTheRest() async {
        let l = Log(); l.failROM = ["a"]
        let r = await KeepRunner.run([game("a", played: 9), game("b", played: 1)], env: env(l))
        XCTAssertEqual(l.roms, ["b"]); XCTAssertEqual(r.failed.keys.sorted(), ["a"])
        if case .failed = r.outcome {} else { XCTFail("failure is reported") }
    }

    func testOfflinePlayPathNeedsNoNetworkForDownloadedGames() async {
        XCTAssertTrue(GameAvailability.resolve(hasContent: true, local: true, inCloud: true).playableOffline)
        XCTAssertTrue(GameAvailability.resolve(hasContent: false, local: false, inCloud: false).playableOffline, "native games have no file")
        XCTAssertFalse(GameAvailability.resolve(hasContent: true, local: false, inCloud: true).playableOffline)
        XCTAssertEqual(GameAvailability.resolve(hasContent: true, local: false, inCloud: true).label, "In iCloud")
        XCTAssertEqual(GameAvailability.resolve(hasContent: true, local: false, inCloud: true, progress: 0.426).label, "Downloading 43%")
        XCTAssertEqual(GameAvailability.resolve(hasContent: true, local: true, inCloud: false).label, "Downloaded")
        let l = Log()
        _ = await KeepRunner.run([game("a", local: true)], env: env(l))
        XCTAssertTrue(l.roms.isEmpty, "nothing to download for a game that is already here")
    }

    // MARK: pause / resume

    func testPauseStopsBetweenGamesAndResumeContinues() async {
        let l = Log()
        let started = expectation(description: "first download started")
        let e = KeepEnv(network: { l.net }, freeBytes: { l.free }, allowCellular: { false },
                        fetchROM: { gm in l.add(rom: gm.id); started.fulfill(); try await Task.sleep(for: .seconds(30)) },
                        fetchSaves: { gm in l.add(save: gm.id) })
        let t = Task { await KeepRunner.run([game("a", played: 9), game("b", played: 1)], env: e) }
        await fulfillment(of: [started], timeout: 5)
        t.cancel()
        let r = await t.value
        XCTAssertEqual(r.outcome, .paused); XCTAssertEqual(l.roms, ["a"])
        let again = await KeepRunner.run([game("a", played: 9), game("b", played: 1)], env: env(l))
        XCTAssertEqual(again.outcome, .complete); XCTAssertEqual(l.roms, ["a", "a", "b"])
    }

    // MARK: eviction protection and re-fetch after purge

    func testCleanupNeverEvictsKeptGamesAndTheirCovers() throws {
        let root = tmp(); let fm = FileManager.default
        for d in ["ROMs", "Covers", "States"] { try fm.createDirectory(at: root.appendingPathComponent(d), withIntermediateDirectories: true) }
        func put(_ p: String) { fm.createFile(atPath: root.appendingPathComponent(p).path, contents: Data(repeating: 1, count: 100)) }
        put("ROMs/kept.rom"); put("ROMs/other.rom"); put("Covers/kept.png"); put("Covers/other.png"); put("States/keep.state")
        try fm.createDirectory(at: root.appendingPathComponent("ROMs/DiscGame"), withIntermediateDirectories: true)
        put("ROMs/DiscGame/disc.bin")
        let kept = [game("kept", pinned: true), KeepGame(id: "d", romEntry: KeepPolicy.romEntry(fileName: "DiscGame/disc.m3u", romFolder: ""), pinned: true)]
        let p = KeepPolicy.protectedEntries(kept)
        let freed = ProfileLayout.clearCache(root: root, keeping: ["ROMs": p.roms, "Covers": p.covers])
        XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent("ROMs/kept.rom").path))
        XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent("ROMs/DiscGame/disc.bin").path), "disc folders are protected as a whole")
        XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent("Covers/kept.png").path))
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("ROMs/other.rom").path))
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("Covers/other.png").path))
        XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent("States/keep.state").path), "saves are never cache")
        XCTAssertGreaterThan(freed, 0)
        ProfileLayout.clearCache(root: root)   // nothing kept: the old behaviour holds
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("ROMs/kept.rom").path))
    }

    func testPurgedKeptGameIsRefetchedByTheNextRun() async throws {
        // Real RomSync + fake cloud: upload, lose the file (OS purge), then the keep run restores it byte for byte.
        let dir = tmp(); let cloud = FakeCloud()
        let rs = RomSync(cloud: cloud.device(), partSize: 64, deviceID: "A", deviceName: "A")
        let rom = dir.appendingPathComponent("ROMs/g.rom"); try FileManager.default.createDirectory(at: rom.deletingLastPathComponent(), withIntermediateDirectories: true)
        let bytes = Data((0..<300).map { UInt8($0 % 251) }); try bytes.write(to: rom)
        try await rs.upload(gameID: "g", file: rom, fileName: "g.rom", staging: dir.appendingPathComponent("up"))
        try FileManager.default.removeItem(at: rom)   // the purge
        let present = FileManager.default.fileExists(atPath: rom.path)
        XCTAssertFalse(present)
        let l = Log()
        var e = env(l)
        e.fetchROM = { gm in try await rs.download(gameID: gm.id, destination: rom, staging: dir.appendingPathComponent("dl")); l.add(rom: gm.id) }
        let r = await KeepRunner.run([KeepGame(id: "g", title: "g", romEntry: "g.rom", size: 300, local: present, inCloud: true, pinned: true)], env: e)
        XCTAssertEqual(r.outcome, .complete); XCTAssertEqual(try Data(contentsOf: rom), bytes)
    }

    func testRemoveDownloadsKeepsEntriesSavesAndLocalOnlyGames() throws {
        let root = tmp(); let fm = FileManager.default
        try fm.createDirectory(at: root.appendingPathComponent("ROMs"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("Saves"), withIntermediateDirectories: true)
        try Data(repeating: 1, count: 1000).write(to: root.appendingPathComponent("ROMs/cloud.rom"))
        try Data(repeating: 2, count: 1000).write(to: root.appendingPathComponent("ROMs/only.rom"))
        try Data([9]).write(to: root.appendingPathComponent("Saves/cloud.srm"))
        let r = DownloadCleaner.removeDownloads(roms: root.appendingPathComponent("ROMs"), games: [
            KeepGame(id: "cloud", romEntry: "cloud.rom", local: true, inCloud: true), KeepGame(id: "only", romEntry: "only.rom", local: true, inCloud: false)])
        XCTAssertEqual(r.removed, ["cloud"]); XCTAssertEqual(r.keptLocalOnly, 1); XCTAssertGreaterThan(r.freed, 0)
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("ROMs/cloud.rom").path))
        XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent("ROMs/only.rom").path), "the only copy is never deleted")
        XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent("Saves/cloud.srm").path))
    }

    // MARK: saves (engine)

    func testFetchAllMakesNewestSavesLocalIgnoringTheEagerLimit() async {
        let cloud = FakeCloud()
        let (a, la) = makeDevice("A", cloud: cloud)
        la.play(.sram(g), [1], at: 10); la.play(.auto(g), [2], at: 20); la.play(.slot(g, 1), [3], at: 30)
        _ = await a.sync()
        let lb = MemLocal()
        let b = SyncEngine(cloud: cloud.device(), local: lb, deviceID: "B", deviceName: "B", eagerStateLimit: 0)
        let got = await b.fetchAll([.sram(g), .auto(g), .slot(g, 1)])
        XCTAssertEqual(Set(got.map(\.raw)), Set([ItemID.sram(g), .auto(g), .slot(g, 1)].map(\.raw)))
        XCTAssertEqual(lb.data(.auto(g)), [2]); XCTAssertEqual(lb.data(.slot(g, 1)), [3])
    }

    func testFetchAllOfflineReturnsOnlyWhatIsAlreadyHere() async {
        let cloud = FakeCloud()
        let (a, la) = makeDevice("A", cloud: cloud); la.play(.sram(g), [1], at: 10); _ = await a.sync()
        let (b, lb) = makeDevice("B", cloud: cloud); lb.play(.auto(g), [5], at: 5)
        cloud.online = false
        let got = await b.fetchAll([.sram(g), .auto(g)])
        XCTAssertEqual(got.map(\.raw), [ItemID.auto(g).raw])
    }

    func testOfflineEditsQueueAcrossRelaunchAndUploadWhenBack() async throws {
        let cloud = FakeCloud()
        let ledger = tmp().appendingPathComponent("ledger.json")
        let l = MemLocal()
        let a = SyncEngine(cloud: cloud.device(), local: l, deviceID: "A", deviceName: "A", ledgerURL: ledger)
        l.play(.sram(g), [1, 2, 3], at: 10); l.play(.auto(g), [4], at: 11)
        await a.markDirty(.sram(g)); await a.markDirty(.auto(g))
        cloud.failAfterOps = 1                    // the network drops right after the pull, mid-upload
        let r = await a.sync()
        XCTAssertTrue(r.offline)
        let pending = await a.pendingCount()
        XCTAssertEqual(pending, 2, "nothing is marked uploaded until the cloud accepted it")
        XCTAssertNil(cloud.items[ItemID.sram(g).raw])
        // App relaunch: the queue and base come back from the atomically written ledger.
        let a2 = SyncEngine(cloud: cloud.device(), local: l, deviceID: "A", deviceName: "A", ledgerURL: ledger)
        let pending2 = await a2.pendingCount()
        XCTAssertEqual(pending2, 2)
        cloud.online = true; cloud.failAfterOps = nil
        let r2 = await a2.sync()
        XCTAssertEqual(Set(r2.uploaded.map(\.raw)), Set([ItemID.sram(g), .auto(g)].map(\.raw)))
        let pending3 = await a2.pendingCount()
        XCTAssertEqual(pending3, 0)
        XCTAssertEqual(Array(cloud.items[ItemID.sram(g).raw]!.data), [1, 2, 3])
    }

    func testOfflineEditsOnTwoDevicesMergeWithNoLoss() async {
        let cloud = FakeCloud()
        let (a, la) = makeDevice("A", cloud: cloud), (b, lb) = makeDevice("B", cloud: cloud)
        la.play(.auto(g), [1], at: 10); _ = await a.sync(); _ = await b.sync()
        cloud.online = false
        la.play(.sram(g), [7, 7], at: 20); lb.play(.slot(g, 2), [8], at: 21)   // each plays offline, different files
        _ = await a.sync(); _ = await b.sync()
        cloud.online = true
        _ = await a.sync(); _ = await b.sync(); _ = await a.sync()
        XCTAssertEqual(la.data(.slot(g, 2)), [8]); XCTAssertEqual(lb.data(.sram(g)), [7, 7])
    }
}
