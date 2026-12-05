// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest
@testable import ParlorSyncCore

/// Disc folders (PS1 cue+bin, multi-disc m3u, PSP/PS1 single images placed in their own folder) and very large files.
final class RomFolderTests: XCTestCase {
    let g = "44444444-4444-4444-4444-444444444444"
    func tmp() -> URL { let u = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u }
    func bytes(_ n: Int, _ seed: Int) -> Data { Data((0..<n).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ seed) }) }
    func fast(_ cloud: FakeCloud, _ id: String = "p", part: Int = 700) -> RomSync {
        var r = RomSync(cloud: cloud.device(), partSize: part, deviceID: id, deviceName: id)
        r.sleep = { _ in }
        return r
    }
    /// Writes files (relative path -> data) under a fresh folder.
    func folder(_ files: [String: Data]) -> URL {
        let d = tmp().appendingPathComponent("Game", isDirectory: true)
        for (p, data) in files {
            let u = d.appendingPathComponent(p)
            try! FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try! data.write(to: u)
        }
        return d
    }
    func read(_ d: URL) -> [String: Data] {
        var out: [String: Data] = [:]
        for f in try! FolderArchive.files(in: d) { out[f] = try! Data(contentsOf: d.appendingPathComponent(f)) }
        return out
    }

    var cueBin: [String: Data] {
        ["Game (Track 1).bin": bytes(2500, 1), "Game (Track 2).bin": bytes(1700, 2), "Game (Track 3).bin": bytes(900, 3),
         "Game.cue": Data("FILE \"Game (Track 1).bin\" BINARY\n  TRACK 01 MODE2/2352\n    INDEX 01 00:00:00\nFILE \"Game (Track 2).bin\" BINARY\n  TRACK 02 AUDIO\n    INDEX 01 00:00:00\nFILE \"Game (Track 3).bin\" BINARY\n  TRACK 03 AUDIO\n    INDEX 01 00:00:00\n".utf8)]
    }
    var multiDisc: [String: Data] {
        ["Game.m3u": Data("Game (Disc 1).cue\nGame (Disc 2).cue\n".utf8),
         "Game (Disc 1).cue": Data("FILE \"Game (Disc 1).bin\" BINARY\n".utf8), "Game (Disc 1).bin": bytes(1800, 4),
         "Game (Disc 2).cue": Data("FILE \"Game (Disc 2).bin\" BINARY\n".utf8), "Game (Disc 2).bin": bytes(1600, 5),
         "sub/Disc.chd": bytes(300, 6)]
    }

    func testArchiveRoundTripIsDeterministicAndKeepsRelativePaths() throws {
        let src = folder(multiDisc)
        let a = tmp().appendingPathComponent("a.pack"), b = tmp().appendingPathComponent("b.pack")
        XCTAssertEqual(try FolderArchive.pack(folder: src, to: a), 6)
        try FolderArchive.pack(folder: src, to: b)
        XCTAssertEqual(try RomSync.sha256(of: a), try RomSync.sha256(of: b), "same folder, same bytes")
        let dst = tmp().appendingPathComponent("out")
        try FolderArchive.unpack(archive: a, into: dst)
        XCTAssertEqual(read(dst), multiDisc)
    }

    func testArchiveRejectsTraversal() throws {
        var d = FolderArchive.magic
        let p = Data("../evil".utf8)
        withUnsafeBytes(of: UInt32(p.count).littleEndian) { d.append(contentsOf: $0) }; d.append(p)
        withUnsafeBytes(of: UInt64(1).littleEndian) { d.append(contentsOf: $0) }; d.append(1)
        withUnsafeBytes(of: UInt32(0).littleEndian) { d.append(contentsOf: $0) }
        let f = tmp().appendingPathComponent("x.pack"); try d.write(to: f)
        XCTAssertThrowsError(try FolderArchive.unpack(archive: f, into: tmp().appendingPathComponent("o"))) { XCTAssertEqual($0 as? FolderArchive.Failure, .unsafePath("../evil")) }
    }

    func testCueWithSeveralBinsSyncsToAnotherDevice() async throws {
        let cloud = FakeCloud(); let src = folder(cueBin)
        try await fast(cloud).upload(gameID: g, file: src, fileName: "abcd-Game/Game.cue", staging: tmp())
        XCTAssertGreaterThan(cloud.parts.count, 3, "several 700-byte parts")
        XCTAssertEqual(RomRemote.parse(cloud.items[RomSync.manifestID(g).raw]!.entry), .ready)
        let dest = tmp().appendingPathComponent("ROMs/abcd-Game")
        let seen = ProgressLog()
        try await fast(cloud, "tv").download(gameID: g, destination: dest, staging: tmp(), progress: { seen.add($0) })
        XCTAssertEqual(read(dest), cueBin, "cue and bins keep their names and relative layout")
        XCTAssertEqual(seen.values.last, 1.0)
    }

    func testMultiDiscM3USyncsAndReplacesOldFolder() async throws {
        let cloud = FakeCloud(); let src = folder(multiDisc)
        try await fast(cloud).upload(gameID: g, file: src, fileName: "abcd-Game/Game.m3u", staging: tmp())
        let dest = tmp().appendingPathComponent("ROMs/abcd-Game")
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        try Data("stale".utf8).write(to: dest.appendingPathComponent("stale.txt"))
        try await fast(cloud, "tv").download(gameID: g, destination: dest, staging: tmp())
        XCTAssertEqual(read(dest), multiDisc)
    }

    func testSingleLargeFileManyPartsBoundedStaging() async throws {
        let cloud = FakeCloud(); let data = bytes(10_000, 9)
        let src = tmp().appendingPathComponent("Game.iso"); try data.write(to: src)
        try await fast(cloud, part: 512).upload(gameID: g, file: src, fileName: "x/Game.iso", staging: tmp())
        XCTAssertEqual(cloud.parts.count, 20)
        let stage = tmp(), dest = tmp().appendingPathComponent("Game.iso")
        try await fast(cloud, "tv", part: 512).download(gameID: g, destination: dest, staging: stage)
        XCTAssertEqual(try Data(contentsOf: dest), data)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: stage.path), [], "staging is empty afterwards")
    }

    func testFolderDownloadResumesAfterInterruption() async throws {
        let cloud = FakeCloud(); let src = folder(cueBin)
        try await fast(cloud).upload(gameID: g, file: src, fileName: "f/Game.cue", staging: tmp())
        let tv = fast(cloud, "tv"); let stage = tmp(); let dest = tmp().appendingPathComponent("ROMs/f")
        cloud.failAfterOps = 4
        do { try await tv.download(gameID: g, destination: dest, staging: stage); XCTFail() } catch { XCTAssertEqual(error as? SyncError, .offline) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.path))
        cloud.online = true; cloud.failAfterOps = nil; cloud.calls = 0
        try await tv.download(gameID: g, destination: dest, staging: stage)
        XCTAssertLessThan(cloud.calls, 1 + cloud.parts.count, "parts already staged are not fetched again")
        XCTAssertEqual(read(dest), cueBin)
    }

    func testTransientErrorsRetryWithBackoff() async throws {
        let cloud = FakeCloud(); let src = folder(cueBin)
        cloud.rateLimitFirst = 3
        try await fast(cloud).upload(gameID: g, file: src, fileName: "f/Game.cue", staging: tmp())
        XCTAssertEqual(RomRemote.parse(cloud.items[RomSync.manifestID(g).raw]!.entry), .ready, "backoff retries got through the rate limit")
    }

    func testQuotaFailureIsThrownNotSwallowed() async throws {
        let full = FakeCloud(); full.quotaFull = true
        let src = folder(cueBin)
        do { try await fast(full).upload(gameID: g, file: src, fileName: "f/Game.cue", staging: tmp()); XCTFail() } catch { XCTAssertEqual(error as? SyncError, .quotaExceeded) }
    }

    func testReceiverSeesUploadingThenNotUploadedError() async throws {
        let cloud = FakeCloud(); let src = folder(cueBin)
        let p = fast(cloud)
        cloud.failAfterOps = 8     // dies partway
        do { try await p.upload(gameID: g, file: src, fileName: "f/Game.cue", staging: tmp()) } catch {}
        cloud.online = true; cloud.failAfterOps = nil
        let e = cloud.items[RomSync.manifestID(g).raw]!.entry
        if case .uploading = RomRemote.parse(e) {} else { XCTFail("receiver should see uploading, got \(RomRemote.parse(e))") }
        do { try await fast(cloud, "tv").download(gameID: g, destination: tmp().appendingPathComponent("d"), staging: tmp()); XCTFail() }
        catch { guard case RomSyncError.notUploaded = error else { return XCTFail("\(error)") } }
    }

    func testUploadFailureIsPublishedForReceiverThenRecovers() async throws {
        let cloud = FakeCloud(); let src = folder(cueBin)
        // A part that keeps hitting transient errors exhausts its retries: thrown, and the entry says failed.
        cloud.rateLimitFirst = 10_000
        var p = fast(cloud); p.retry = RetryPolicy(base: 0, cap: 0, maxAttempts: 2)
        do { try await p.upload(gameID: g, file: src, fileName: "f/Game.cue", staging: tmp()); XCTFail() } catch { XCTAssertEqual(error as? SyncError, .rateLimited(retryAfter: 1)) }
        cloud.rateLimitFirst = 0
        try await p.upload(gameID: g, file: src, fileName: "f/Game.cue", staging: tmp())
        XCTAssertEqual(RomRemote.parse(cloud.items[RomSync.manifestID(g).raw]!.entry), .ready)
    }

    func testFailedStateRoundTripsThroughEntry() {
        var e = SyncEntry(id: RomSync.manifestID(g), hash: "", size: 1, modifiedAt: Date(), deviceID: "p", deviceName: "p")
        RomRemote.failed("iCloud storage is full").apply(to: &e)
        XCTAssertEqual(RomRemote.parse(e), .failed("iCloud storage is full"))
        RomRemote.uploading(0.25).apply(to: &e)
        XCTAssertEqual(RomRemote.parse(e), .uploading(0.25))
        RomRemote.ready.apply(to: &e)
        XCTAssertEqual(RomRemote.parse(e), .ready)
    }

    func testInsufficientSpaceIsReportedBeforeDownloading() async throws {
        let cloud = FakeCloud(); let src = folder(cueBin)
        try await fast(cloud).upload(gameID: g, file: src, fileName: "f/Game.cue", staging: tmp())
        var tv = fast(cloud, "tv"); tv.freeBytes = { _ in 1000 }
        do { try await tv.download(gameID: g, destination: tmp().appendingPathComponent("d"), staging: tmp()); XCTFail() }
        catch { guard case RomSyncError.insufficientSpace = error else { return XCTFail("\(error)") }; XCTAssertTrue((error as! RomSyncError).errorDescription!.contains("free space")) }
    }

    func testEngineIgnoresRomManifestEntries() async {
        let cloud = FakeCloud(); let dev = fast(cloud)
        let f = folder(cueBin)
        try? await dev.upload(gameID: g, file: f, fileName: "f/Game.cue", staging: tmp())
        let (eng, local) = makeDevice("tv", cloud: cloud)
        let r = await eng.sync()
        XCTAssertTrue(r.downloaded.isEmpty && r.failed.isEmpty)
        XCTAssertNil(local.data(RomSync.manifestID(g)))
    }
}
