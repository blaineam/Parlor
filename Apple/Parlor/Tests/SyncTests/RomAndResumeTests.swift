// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest
@testable import ParlorSyncCore

final class RomAndResumeTests: XCTestCase {
    let g = "22222222-2222-2222-2222-222222222222"
    func tmp() -> URL { let u = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u }
    func rom(_ n: Int) -> (URL, Data) { let d = Data((0..<n).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) }); let u = tmp().appendingPathComponent("game.bin"); try! d.write(to: u); return (u, d) }

    func testPlan() {
        XCTAssertEqual(RomSync.plan(size: 10, partSize: 4), [0..<4, 4..<8, 8..<10])
        XCTAssertEqual(RomSync.plan(size: 8, partSize: 4).count, 2); XCTAssertTrue(RomSync.plan(size: 0, partSize: 4).isEmpty)
    }

    func testAppleTVStandaloneDownload() async throws {
        let cloud = FakeCloud()
        let (src, data) = rom(1000)
        let phone = RomSync(cloud: cloud.device(), partSize: 300, deviceID: "phone", deviceName: "Phone")
        try await phone.upload(gameID: g, file: src, fileName: "game.bin", staging: tmp())
        XCTAssertEqual(cloud.parts.count, 4)
        let tv = RomSync(cloud: cloud.device(), partSize: 300, deviceID: "tv", deviceName: "TV")
        let dest = tmp().appendingPathComponent("ROMs/game.bin")
        let seen = ProgressLog()
        try await tv.download(gameID: g, destination: dest, staging: tmp(), progress: { seen.add($0) })
        XCTAssertEqual(try Data(contentsOf: dest), data); XCTAssertEqual(seen.values.last, 1.0)
    }

    func testDownloadResumesAfterConnectionDrop() async throws {
        let cloud = FakeCloud(); let (src, data) = rom(1000)
        try await RomSync(cloud: cloud.device(), partSize: 300, deviceID: "p", deviceName: "p").upload(gameID: g, file: src, fileName: "game.bin", staging: tmp())
        let tv = RomSync(cloud: cloud.device(), partSize: 300, deviceID: "tv", deviceName: "tv")
        let staging = tmp(); let dest = tmp().appendingPathComponent("game.bin")
        cloud.failAfterOps = 3                       // manifest + 2 parts, then offline
        do { try await tv.download(gameID: g, destination: dest, staging: staging); XCTFail("should fail") } catch { XCTAssertEqual(error as? SyncError, .offline) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.path), "no partial ROM is ever exposed")
        cloud.online = true; cloud.failAfterOps = nil; cloud.calls = 0
        try await tv.download(gameID: g, destination: dest, staging: staging)
        XCTAssertEqual(cloud.calls, 3, "manifest + the two missing parts only")
        XCTAssertEqual(try Data(contentsOf: dest), data)
    }

    func testUploadResumesSkippingExistingParts() async throws {
        let cloud = FakeCloud(); let (src, _) = rom(1000)
        let p = RomSync(cloud: cloud.device(), partSize: 300, deviceID: "p", deviceName: "p")
        cloud.failAfterOps = 5      // exists+upload x2, then fail
        do { try await p.upload(gameID: g, file: src, fileName: "g", staging: tmp()); XCTFail() } catch {}
        let have = cloud.parts.count; XCTAssertGreaterThan(have, 0); XCTAssertLessThan(have, 4)
        XCTAssertNotEqual(cloud.items[RomSync.manifestID(g).raw].map { RomRemote.parse($0.entry) }, .ready, "never marked ready until every part is in")
        cloud.online = true; cloud.failAfterOps = nil
        try await p.upload(gameID: g, file: src, fileName: "g", staging: tmp())
        XCTAssertEqual(cloud.parts.count, 4); XCTAssertEqual(RomRemote.parse(cloud.items[RomSync.manifestID(g).raw]!.entry), .ready)
    }

    func testCorruptDownloadRejected() async throws {
        let cloud = FakeCloud(); let (src, _) = rom(500)
        let p = RomSync(cloud: cloud.device(), partSize: 200, deviceID: "p", deviceName: "p")
        try await p.upload(gameID: g, file: src, fileName: "g", staging: tmp())
        cloud.corruptDownloads = true
        let dest = tmp().appendingPathComponent("g")
        do { try await p.download(gameID: g, destination: dest, staging: tmp()); XCTFail() } catch { XCTAssertNotNil(error) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.path))
    }

    func testMissingManifest() async {
        let cloud = FakeCloud()
        let p = RomSync(cloud: cloud.device(), deviceID: "p", deviceName: "p")
        do { try await p.download(gameID: g, destination: tmp().appendingPathComponent("x"), staging: tmp()); XCTFail() } catch { XCTAssertEqual(error as? RomSyncError, .missingManifest) }
    }

    // MARK: continuity
    func entry(_ game: String, t: Double, device: String, hash: String = "h", tag: String = "mgba") -> SyncEntry {
        SyncEntry(id: .auto(game), hash: hash, size: 1, modifiedAt: Date(timeIntervalSince1970: t), deviceID: device, deviceName: device, coreTag: tag, gameTitle: "Game \(game)", systemID: "gb")
    }
    let now = Date(timeIntervalSince1970: 1000)

    func testShelfPicksNewestAcrossDevices() {
        let local = [ResumeResolver.LocalAuto(gameID: "a", hash: "old", modifiedAt: Date(timeIntervalSince1970: 100), title: "A", systemID: "gb", coreTag: "mgba")]
        let remote = [entry("a", t: 500, device: "phone"), entry("b", t: 300, device: "ipad")]
        let pts = ResumeResolver.points(local: local, remote: remote, thisDevice: "tv", now: now, coreTag: { _ in "mgba" })
        XCTAssertEqual(pts.map(\.gameID), ["a", "b"])
        XCTAssertEqual(pts[0].availability, .needsDownload); XCTAssertEqual(pts[0].deviceName, "phone")
    }
    func testShelfLocalNewerWinsAndIsLocal() {
        let local = [ResumeResolver.LocalAuto(gameID: "a", hash: "new", modifiedAt: Date(timeIntervalSince1970: 900), title: "A", systemID: "gb", coreTag: "mgba")]
        let pts = ResumeResolver.points(local: local, remote: [entry("a", t: 500, device: "phone")], thisDevice: "tv", now: now, coreTag: { _ in "mgba" })
        XCTAssertEqual(pts.first?.availability, .local); XCTAssertTrue(pts.first!.fromThisDevice)
    }
    func testShelfIncompatibleCoreFallsBackToLocal() {
        let local = [ResumeResolver.LocalAuto(gameID: "a", hash: "x", modifiedAt: Date(timeIntervalSince1970: 100), title: "A", systemID: "gb", coreTag: "mgba")]
        let pts = ResumeResolver.points(local: local, remote: [entry("a", t: 500, device: "phone", tag: "other")], thisDevice: "tv", now: now, coreTag: { _ in "mgba" })
        XCTAssertEqual(pts.first?.availability, .local)
        let none = ResumeResolver.points(local: [], remote: [entry("a", t: 500, device: "phone", tag: "other")], thisDevice: "tv", now: now, coreTag: { _ in "mgba" })
        XCTAssertEqual(none.first?.availability, .incompatible)
    }
    func testShelfSameBytesIsLocalWithCloudMetadata() {
        let local = [ResumeResolver.LocalAuto(gameID: "a", hash: "h", modifiedAt: Date(timeIntervalSince1970: 500), title: "A", systemID: "gb", coreTag: "mgba")]
        let pts = ResumeResolver.points(local: local, remote: [entry("a", t: 500, device: "phone")], thisDevice: "tv", now: now, coreTag: { _ in "mgba" })
        XCTAssertEqual(pts.first?.availability, .local); XCTAssertEqual(pts.first?.deviceName, "phone")
    }
    func testShelfUnknownGameOnThisDeviceNotLoadable() {
        // ROM not in this library (yet): coreTag lookup nil -> incompatible rather than crash
        let pts = ResumeResolver.points(local: [], remote: [entry("z", t: 500, device: "phone")], thisDevice: "tv", now: now, coreTag: { _ in nil })
        XCTAssertEqual(pts.first?.availability, .incompatible)
    }
    func testShelfDropsStale() {
        let pts = ResumeResolver.points(local: [], remote: [entry("a", t: 1, device: "p")], thisDevice: "tv", now: Date(timeIntervalSince1970: 1 + 60 * 60 * 24 * 100), coreTag: { _ in "mgba" })
        XCTAssertTrue(pts.isEmpty)
    }
    func testStateCompat() {
        XCTAssertTrue(StateCompat.canLoad(stateTag: "mgba", currentTag: "mgba")); XCTAssertFalse(StateCompat.canLoad(stateTag: "a", currentTag: "b")); XCTAssertTrue(StateCompat.canLoad(stateTag: "", currentTag: "b"))
    }
}
final class ProgressLog: @unchecked Sendable { var values: [Double] = []; func add(_ d: Double) { values.append(d) } }

final class FolderStoreTests: XCTestCase {
    func testTwoEnginesOverSharedFolderAndEagerLimit() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let cloud = FolderCloudStore(root: dir)
        let la = MemLocal(), lb = MemLocal()
        let a = SyncEngine(cloud: cloud, local: la, deviceID: "A", deviceName: "A")
        let b = SyncEngine(cloud: cloud, local: lb, deviceID: "B", deviceName: "B", eagerStateLimit: 1)
        let g = "33333333-3333-3333-3333-333333333333"
        la.play(.sram(g), [1], at: 1); la.play(.slot(g, 1), [2], at: 2); la.play(.auto(g), [3], at: 3)
        _ = await a.sync()
        let r = await b.sync()
        XCTAssertEqual(lb.data(.sram(g)), [1], "SRAM always fetched")
        XCTAssertEqual(lb.data(.auto(g)), [3], "newest state eager")
        XCTAssertNil(lb.data(.slot(g, 1))); XCTAssertEqual(r.cloudOnly, [.slot(g, 1)])
        let ok = await b.fetchNow(.slot(g, 1)); XCTAssertTrue(ok); XCTAssertEqual(lb.data(.slot(g, 1)), [2])
    }
}
