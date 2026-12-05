// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest
import SwiftData
@testable import Parlor

/// Games that synced in from another device show their art on this one without tapping "Fetch missing artwork".
@MainActor
final class CoverBackfillTests: XCTestCase {
    private var dir: URL!
    private var savedArt: ArtworkService.Transport!
    nonisolated private static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data(repeating: 7, count: 200)

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("parlor-backfill-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let d = dir!
        ArtworkService.coversDirectory = { d }
        savedArt = ArtworkService.transport
        ArtworkService.transport = { _ in (Self.png, 200) }
    }
    override func tearDown() {
        ArtworkService.transport = savedArt
        ArtworkService.coversDirectory = { LibraryPaths.covers }
        try? FileManager.default.removeItem(at: dir)
    }

    private func synced(cover: String, db: String = "Super Example Land") -> Game {
        let g = Game(title: "Example", systemID: "gba", fileName: "abc.gba")
        g.databaseTitle = db; g.identified = true; g.coverFileName = cover
        return g
    }

    func testSyncedRowWithMissingCoverFileIsFetchedUnderTheSameName() async {
        let g = synced(cover: "\(UUID().uuidString)-a1b2c3.png")
        let name = g.coverFileName
        XCTAssertTrue(ArtworkService.needsBackfill(g))
        let n = await ArtworkService.backfill([g])
        XCTAssertEqual(n, 1)
        XCTAssertEqual(g.coverFileName, name, "the row is not rewritten, so it cannot ping-pong between devices")
        XCTAssertTrue(g.coverFileExists)
        XCTAssertFalse(ArtworkService.needsBackfill(g))
    }

    func testRowWithNoCoverAtAllGetsOne() async {
        let g = synced(cover: "")
        XCTAssertTrue(ArtworkService.needsBackfill(g))
        let n = await ArtworkService.backfill([g])
        XCTAssertEqual(n, 1); XCTAssertTrue(g.coverFileExists)
    }

    func testChosenAndBundledAndUnidentifiedCoversAreLeftAlone() {
        let custom = synced(cover: "x-custom.jpg"); custom.coverIsCustom = true
        XCTAssertFalse(ArtworkService.needsBackfill(custom), "chosen covers travel as bytes (restoreCustomCovers)")
        let starter = synced(cover: "starter-a.png"); starter.starterID = "a"
        XCTAssertFalse(ArtworkService.needsBackfill(starter))
        XCTAssertFalse(ArtworkService.needsBackfill(synced(cover: "x.png", db: "")))
    }

    func testOfflineStopsQuietlyAndRetriesLater() async {
        ArtworkService.transport = { _ in throw URLError(.notConnectedToInternet) }
        let g = synced(cover: "\(UUID().uuidString)-ffffff.png")
        let n = await ArtworkService.backfill([g])
        XCTAssertEqual(n, 0); XCTAssertFalse(g.coverFileExists)
        ArtworkService.transport = { _ in (Self.png, 200) }
        let again = await ArtworkService.backfill([g])
        XCTAssertEqual(again, 1, "an offline attempt does not use up the game's one try")
    }
}
