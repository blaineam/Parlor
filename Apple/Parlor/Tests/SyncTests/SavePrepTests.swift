// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest
@testable import ParlorSyncCore

/// Launch ordering for saves: the core must not start before the SRAM and auto state have been fetched (GBA on Apple TV
/// "loaded from the beginning"), slots all show up, and an unusable save always produces a visible reason.
final class SavePrepTests: XCTestCase {
    let g = "55555555-5555-5555-5555-555555555555"

    func seed(_ cloud: FakeCloud, tag: String = "mgba") async -> [SyncEntry] {
        let (a, la) = makeDevice("phone", cloud: cloud)
        la.play(.sram(g), [1, 2, 3], at: 10); la.play(.auto(g), [9, 9, 9, 9], at: 20)
        la.play(.slot(g, 1), [5], at: 11); la.play(.slot(g, 2), [6], at: 12); la.play(.slot(g, 3), [7], at: 13)
        for id in [ItemID.sram(g), .auto(g), .slot(g, 1), .slot(g, 2), .slot(g, 3)] {
            var e = SyncEntry(id: id, hash: "", size: 1, modifiedAt: Date(timeIntervalSince1970: 20), deviceID: "phone", deviceName: "iPhone", coreTag: tag)
            e.gameTitle = "Game"; try? la.write(id, data: la.files[id.raw]!.data, entry: e)
        }
        _ = await a.sync()
        let (tv, _) = makeDevice("tv-probe", cloud: cloud)
        _ = await tv.sync()
        return await tv.remoteEntries()
    }

    func testCoreDoesNotStartBeforeSavesArrive() async {
        let cloud = FakeCloud()
        let remote = await seed(cloud)
        let (tv, tvLocal) = makeDevice("tv", cloud: cloud)
        _ = await tv.sync()   // learns the ledger; eager limit is unlimited here so wipe local to simulate "not yet downloaded"
        try? tvLocal.remove(.sram(g)); try? tvLocal.remove(.auto(g))
        let order = Order()
        let r = await SavePrep.run(gameID: g, remote: remote, coreTag: "mgba") { ids in
            try? await Task.sleep(for: .milliseconds(200))
            order.add("fetch-done")
            return await tv.fetchAll(ids)
        }
        order.add("core-start")   // what the launch path does after `run` returns
        XCTAssertEqual(order.log, ["fetch-done", "core-start"])
        XCTAssertEqual(tvLocal.data(.sram(g)), [1, 2, 3], "battery save is local before the core starts")
        XCTAssertEqual(tvLocal.data(.auto(g)), [9, 9, 9, 9])
        XCTAssertNil(r.notice)
    }

    func testTimeoutNeverBlocksPlayAndSaysSo() async {
        let cloud = FakeCloud()
        let remote = await seed(cloud)
        let t0 = Date()
        let r = await SavePrep.run(gameID: g, remote: remote, coreTag: "mgba", timeout: 0.1) { _ in
            try? await Task.sleep(for: .seconds(3)); return []
        }
        XCTAssertLessThan(Date().timeIntervalSince(t0), 2)
        XCTAssertTrue(r.notice?.contains("couldn't be downloaded yet") == true, r.notice ?? "nil")
    }

    func testDifferentCoreVersionGivesVisibleReasonAndStillFetchesSRAM() async {
        let cloud = FakeCloud()
        let remote = await seed(cloud, tag: "ppsspp#2")
        let (tv, tvLocal) = makeDevice("tv", cloud: cloud)
        let r = await SavePrep.run(gameID: g, remote: remote, coreTag: "ppsspp") { await tv.fetchAll($0) }
        XCTAssertTrue(r.notice?.contains("different core version") == true)
        XCTAssertEqual(tvLocal.data(.sram(g)), [1, 2, 3], "falls back to the battery save")
    }

    func testSameTagHasNoNotice() {
        XCTAssertNil(SavePrep.incompatibility(stored: "mgba", current: "mgba", device: "x"))
        XCTAssertNil(SavePrep.incompatibility(stored: "", current: "mgba", device: "x"), "untagged states load")
        XCTAssertNotNil(SavePrep.incompatibility(stored: "ppsspp#2", current: "ppsspp", device: ""))
    }

    func testEverySlotIsListedNotJustTheNewest() async {
        let cloud = FakeCloud()
        let remote = await seed(cloud)
        let slots = SavePrep.slots(remote: remote, gameID: g)
        XCTAssertEqual(slots.map(\.slot), [1, 2, 3])
        XCTAssertEqual(slots.first?.deviceName, "phone")
        // and each can be fetched on demand
        let (tv, tvLocal) = makeDevice("tv", cloud: cloud, policy: .keepBoth)
        _ = tvLocal
        let got = await tv.fetchAll([.slot(g, 1), .slot(g, 2), .slot(g, 3)])
        XCTAssertEqual(Set(got.map(\.raw)), Set([ItemID.slot(g, 1), .slot(g, 2), .slot(g, 3)].map(\.raw)))
    }

    func testLaunchItemsAreSramAndAutoOnly() async {
        let remote = await seed(FakeCloud())
        XCTAssertEqual(Set(SavePrep.launchItems(remote: remote, gameID: g).map(\.raw)), [ItemID.sram(g).raw, ItemID.auto(g).raw])
    }
}

final class Order: @unchecked Sendable {
    private let l = NSLock(); private var a: [String] = []
    func add(_ s: String) { l.lock(); a.append(s); l.unlock() }
    var log: [String] { l.lock(); defer { l.unlock() }; return a }
}
