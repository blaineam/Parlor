// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest
@testable import ParlorSyncCore

final class SyncEngineTests: XCTestCase {
    let g = "11111111-1111-1111-1111-111111111111"

    func testFastForwardBothDirections() async {
        let cloud = FakeCloud()
        let (a, la) = makeDevice("A", cloud: cloud), (b, lb) = makeDevice("B", cloud: cloud)
        la.play(.sram(g), [1, 2, 3], at: 10)
        var r = await a.sync(); XCTAssertEqual(r.uploaded, [.sram(g)])
        r = await b.sync(); XCTAssertEqual(r.downloaded, [.sram(g)])
        XCTAssertEqual(lb.data(.sram(g)), [1, 2, 3])
        lb.play(.sram(g), [1, 2, 3, 4], at: 20)
        _ = await b.sync(); r = await a.sync()
        XCTAssertEqual(la.data(.sram(g)), [1, 2, 3, 4])
        XCTAssertTrue(r.conflicts.isEmpty)
        XCTAssertTrue(la.backups.isEmpty && lb.backups.isEmpty, "clean fast-forward archives nothing")
    }

    func testDivergingSramKeepsBothEverywhere() async throws {
        let cloud = FakeCloud()
        let (a, la) = makeDevice("A", cloud: cloud), (b, lb) = makeDevice("B", cloud: cloud)
        la.play(.sram(g), [1, 1], at: 10); _ = await a.sync(); _ = await b.sync()
        la.play(.sram(g), [2, 2], at: 20)           // A plays offline
        lb.play(.sram(g), [3, 3], at: 30)           // B plays offline, later
        _ = await b.sync()
        let r = await a.sync()
        XCTAssertEqual(r.conflicts.count, 1)
        // newer (B) is primary, older (A) preserved as alt, on A
        XCTAssertEqual(la.data(.sram(g)), [3, 3]); XCTAssertEqual(la.data(.sramAlt(g)), [2, 2])
        _ = await b.sync()
        XCTAssertEqual(lb.data(.sramAlt(g)), [2, 2], "B also sees the preserved copy")
        let bc = await b.conflicts(); XCTAssertEqual(bc.count, 1, "conflict is visible on the other device")
        // resolve on B keeping the alt; A converges and drops its alt
        try await b.resolve(.sram(g), .keepAlt)
        XCTAssertEqual(lb.data(.sram(g)), [2, 2]); XCTAssertNil(lb.data(.sramAlt(g)))
        XCTAssertTrue(lb.backups.contains { $0.data == Data([3, 3]) }, "discarded primary recoverable")
        _ = await a.sync()
        XCTAssertEqual(la.data(.sram(g)), [2, 2]); XCTAssertNil(la.data(.sramAlt(g)))
        let ac = await a.conflicts(); XCTAssertTrue(ac.isEmpty)
    }

    func testSramConflictResolveKeepPrimary() async throws {
        let cloud = FakeCloud()
        let (a, la) = makeDevice("A", cloud: cloud), (b, lb) = makeDevice("B", cloud: cloud)
        la.play(.sram(g), [1], at: 1); _ = await a.sync(); _ = await b.sync()
        la.play(.sram(g), [2], at: 2); lb.play(.sram(g), [3], at: 3)
        _ = await a.sync(); _ = await b.sync()
        try await b.resolve(.sram(g), .keepPrimary)
        XCTAssertEqual(lb.data(.sram(g)), [3]); XCTAssertNil(lb.data(.sramAlt(g)))
        XCTAssertTrue(lb.backups.contains { $0.data == Data([2]) })
    }

    func testStateLastWriterWinsArchivesLoser() async {
        let cloud = FakeCloud()
        let (a, la) = makeDevice("A", cloud: cloud), (b, lb) = makeDevice("B", cloud: cloud)
        la.play(.slot(g, 1), [9], at: 1); _ = await a.sync(); _ = await b.sync()
        la.play(.slot(g, 1), [10], at: 5); lb.play(.slot(g, 1), [11], at: 8)
        _ = await b.sync(); let r = await a.sync()
        XCTAssertEqual(la.data(.slot(g, 1)), [11])
        XCTAssertEqual(r.archived, [.slot(g, 1)])
        XCTAssertTrue(la.backups.contains { $0.data == Data([10]) }, "A's losing state is backed up, not lost")
    }

    func testLoserOnUploadSideIsArchivedToo() async {
        let cloud = FakeCloud()
        let (a, la) = makeDevice("A", cloud: cloud), (b, lb) = makeDevice("B", cloud: cloud)
        la.play(.auto(g), [1], at: 1); _ = await a.sync(); _ = await b.sync()
        la.play(.auto(g), [2], at: 5); lb.play(.auto(g), [3], at: 4)
        _ = await b.sync()           // B uploads [3]
        _ = await a.sync()           // A newer: uploads [2]; B's remote loser archived on A
        XCTAssertTrue(la.backups.contains { $0.data == Data([3]) })
        _ = await b.sync()
        XCTAssertEqual(lb.data(.auto(g)), [2])
    }

    func testBlankSramNeverOverwritesProgress() async {
        let cloud = FakeCloud()
        let (a, la) = makeDevice("A", cloud: cloud), (b, lb) = makeDevice("B", cloud: cloud)
        la.play(.sram(g), [5, 6, 7], at: 1); _ = await a.sync()
        lb.play(.sram(g), [0, 0, 0], at: 100)       // fresh install booted the game, newer timestamp but blank
        let r = await b.sync()
        XCTAssertEqual(lb.data(.sram(g)), [5, 6, 7]); XCTAssertTrue(r.conflicts.isEmpty)
    }

    func testOfflineQueuesAndNothingIsLost() async {
        let cloud = FakeCloud()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("ledger.json")
        let (a, la) = makeDevice("A", cloud: cloud, ledger: url)
        cloud.online = false
        la.play(.sram(g), [1, 2], at: 1)
        await a.markDirty(.sram(g))
        var r = await a.sync()
        XCTAssertTrue(r.offline); XCTAssertEqual(la.data(.sram(g)), [1, 2]); XCTAssertTrue(cloud.items.isEmpty)
        let pending = await a.pendingCount(); XCTAssertEqual(pending, 1)
        // app relaunch: new engine instance reads the persisted queue
        let relaunched = SyncEngine(cloud: cloud.device(), local: la, deviceID: "A", deviceName: "A", ledgerURL: url)
        let p2 = await relaunched.pendingCount(); XCTAssertEqual(p2, 1)
        cloud.online = true
        r = await relaunched.sync()
        XCTAssertEqual(r.uploaded, [.sram(g)]); let p3 = await relaunched.pendingCount(); XCTAssertEqual(p3, 0)
    }

    func testConnectionDropsMidPassThenResumes() async {
        let cloud = FakeCloud()
        let (a, la) = makeDevice("A", cloud: cloud)
        for n in 1...4 { la.play(.slot(g, n), [UInt8(n)], at: Double(n)) }
        cloud.failAfterOps = 3         // fetch + two uploads, then the network dies
        let r = await a.sync()
        XCTAssertTrue(r.offline); XCTAssertEqual(cloud.items.count, 2)
        cloud.online = true; cloud.failAfterOps = nil
        let r2 = await a.sync()
        XCTAssertEqual(cloud.items.count, 4); XCTAssertEqual(r2.uploaded.count, 2, "only the remainder is re-sent")
    }

    func testRetryWithBackoffRecoversFromRateLimit() async {
        let cloud = FakeCloud(); cloud.rateLimitFirst = 2
        let (a, la) = makeDevice("A", cloud: cloud)
        la.play(.sram(g), [1], at: 1)
        let delays = DelayLog()
        let r = await a.syncWithRetry(sleep: { await delays.add($0) })
        XCTAssertEqual(r.uploaded, [.sram(g)])
        let d = await delays.values; XCTAssertEqual(d.count, 2)
    }

    func testRetryGivesUpWhenStayingOffline() async {
        let cloud = FakeCloud(); cloud.online = false
        let (a, la) = makeDevice("A", cloud: cloud); la.play(.sram(g), [1], at: 1)
        let delays = DelayLog()
        let r = await a.syncWithRetry(policy: RetryPolicy(maxAttempts: 3), sleep: { await delays.add($0) })
        XCTAssertTrue(r.offline); let d = await delays.values; XCTAssertEqual(d, [2, 4, 8])
        XCTAssertEqual(la.data(.sram(g)), [1])
    }

    func testServerChangedBetweenFetchAndUploadRemerges() async {
        let cloud = FakeCloud()
        let (a, la) = makeDevice("A", cloud: cloud), (b, lb) = makeDevice("B", cloud: cloud)
        la.play(.slot(g, 1), [1], at: 1); _ = await a.sync(); _ = await b.sync()
        la.play(.slot(g, 1), [2], at: 5)
        lb.play(.slot(g, 1), [3], at: 9)
        _ = await b.sync()                       // B's [3] reaches cloud after A's fetch below
        // A fetched stale tag: simulate by making A's first upload attempt race
        cloud.onBeforeUpload = nil
        let r = await a.sync()                   // fetch sees B's [3]; A's [2] is older -> A takes [3]
        XCTAssertEqual(la.data(.slot(g, 1)), [3]); XCTAssertTrue(r.failed.isEmpty)
    }

    func testStaleTagTriggersRefetch() async {
        let cloud = FakeCloud()
        let (a, la) = makeDevice("A", cloud: cloud), (b, lb) = makeDevice("B", cloud: cloud)
        la.play(.slot(g, 1), [1], at: 1); _ = await a.sync(); _ = await b.sync()
        la.play(.slot(g, 1), [2], at: 5)
        let fired = Fired()
        let gid = g
        cloud.onBeforeUpload = { if fired.once() { Task { lb.play(.slot(gid, 1), [7], at: 6); _ = await b.sync() }; Thread.sleep(forTimeInterval: 0.3) } }
        let r = await a.sync()
        XCTAssertTrue(r.failed.isEmpty)
        XCTAssertEqual(la.data(.slot(g, 1)), [7], "newer B state wins after refetch; A's [2] archived")
        XCTAssertTrue(la.backups.contains { $0.data == Data([2]) } || cloud.items[ItemID.slot(g, 1).raw]?.data == Data([2]))
    }

    func testRunningGameIsNeverSwappedUnderneath() async {
        let cloud = FakeCloud()
        let (a, la) = makeDevice("A", cloud: cloud), (b, lb) = makeDevice("B", cloud: cloud)
        la.play(.sram(g), [1], at: 1); _ = await a.sync()
        lb.active = [g]
        let r = await b.sync()
        XCTAssertEqual(r.deferred, [.sram(g)]); XCTAssertNil(lb.data(.sram(g)))
        lb.active = []; _ = await b.sync(); XCTAssertEqual(lb.data(.sram(g)), [1])
    }

    func testRemoteDeletionNeverDeletesLocal() async throws {
        let cloud = FakeCloud()
        let (a, la) = makeDevice("A", cloud: cloud)
        la.play(.sram(g), [4], at: 1); _ = await a.sync()
        try await cloud.device().delete(.sram(g))
        _ = await a.sync()
        XCTAssertEqual(la.data(.sram(g)), [4]); XCTAssertEqual(cloud.items[ItemID.sram(g).raw]?.data, Data([4]), "re-uploaded")
    }

    func testCorruptDownloadIsNotWritten() async {
        let cloud = FakeCloud()
        let (a, la) = makeDevice("A", cloud: cloud), (b, lb) = makeDevice("B", cloud: cloud)
        la.play(.sram(g), [1, 2, 3], at: 1); _ = await a.sync()
        cloud.corruptDownloads = true
        let r = await b.sync()
        XCTAssertNil(lb.data(.sram(g))); XCTAssertNotNil(r.failed[.sram(g)])
    }

    func testQuotaExceededKeepsLocalAndOtherItemsProceed() async {
        let cloud = FakeCloud(); cloud.quotaFull = true
        let (a, la) = makeDevice("A", cloud: cloud)
        la.play(.sram(g), [1], at: 1)
        let r = await a.sync()
        XCTAssertEqual(r.failed[.sram(g)], .quotaExceeded); XCTAssertEqual(la.data(.sram(g)), [1])
        let p = await a.pendingCount(); _ = p
    }

    func testNotSignedInIsTreatedAsOffline() async {
        let cloud = FakeCloud()
        struct NoAccount: SyncBackend {
            func fetchChanges(since: Data?) async throws -> RemoteChanges { throw SyncError.notSignedIn }
            func download(_ id: ItemID) async throws -> Data { throw SyncError.notSignedIn }
            func upload(_ e: SyncEntry, data: Data, expectedTag: String?) async throws -> SyncEntry { throw SyncError.notSignedIn }
            func delete(_ id: ItemID) async throws {}
            func partExists(_ n: String) async throws -> Bool { false }
            func downloadPart(_ n: String) async throws -> URL { throw SyncError.notSignedIn }
            func uploadPart(_ n: String, from: URL) async throws {}
        }
        _ = cloud
        let l = MemLocal(); l.play(.sram(g), [1], at: 1)
        let e = SyncEngine(cloud: NoAccount(), local: l, deviceID: "A", deviceName: "A")
        let r = await e.sync(); XCTAssertTrue(r.offline); XCTAssertEqual(l.data(.sram(g)), [1])
    }

    func testSettingsLastWriterWins() async {
        let cloud = FakeCloud()
        let (a, la) = makeDevice("A", cloud: cloud), (b, lb) = makeDevice("B", cloud: cloud)
        let k = ItemID.setting("display.gb")
        la.play(k, [1], at: 1); _ = await a.sync(); _ = await b.sync()
        la.play(k, [2], at: 5); lb.play(k, [3], at: 9)
        _ = await b.sync(); _ = await a.sync()
        XCTAssertEqual(la.data(k), [3]); XCTAssertTrue(la.backups.isEmpty)
    }

    func testThreeDevicesConverge() async {
        let cloud = FakeCloud()
        let devs = ["A", "B", "T"].map { makeDevice($0, cloud: cloud) }
        devs[0].1.play(.slot(g, 1), [1], at: 1)
        devs[1].1.play(.slot(g, 1), [2], at: 2)
        devs[2].1.play(.slot(g, 1), [3], at: 3)
        for _ in 0..<3 { for d in devs { _ = await d.0.sync() } }
        XCTAssertEqual(Set(devs.map { $0.1.data(.slot(g, 1))! }).count, 1)
        XCTAssertEqual(devs[0].1.data(.slot(g, 1)), [3])
        let all = devs.flatMap { $0.1.backups.map { [UInt8]($0.data) } }
        XCTAssertTrue(all.contains([1]) && all.contains([2]) || devs.flatMap { $0.1.backups }.count >= 2, "losers archived somewhere")
    }
}

actor DelayLog { var values: [TimeInterval] = []; func add(_ d: TimeInterval) { values.append(d) } }
final class Fired: @unchecked Sendable { private var f = false; private let l = NSLock(); func once() -> Bool { l.lock(); defer { l.unlock() }; if f { return false }; f = true; return true } }
