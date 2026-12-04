// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest
import SwiftData
@testable import Parlor

/// Bundled starter covers: repaired at launch when missing, and never removed or replaced by automatic artwork or Identify.
@MainActor
final class StarterCoverTests: XCTestCase {
    private var dir: URL!
    private var savedArt: ArtworkService.Transport!
    nonisolated private static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data(repeating: 7, count: 200)
    nonisolated private static let bundled = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data(repeating: 3, count: 300)

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("parlor-starter-covers-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let d = dir!
        ArtworkService.coversDirectory = { d }
        savedArt = ArtworkService.transport
    }
    override func tearDown() {
        ArtworkService.transport = savedArt
        ArtworkService.coversDirectory = { LibraryPaths.covers }
        try? FileManager.default.removeItem(at: dir)
    }

    private func entry(_ id: String, system: String = "gb", native: Bool = false) -> StarterEntry {
        StarterEntry(id: id, title: id, systemID: system, collection: native ? GameCollection.arcade : "", file: native ? "" : "\(id).gb", core: native ? id : "",
                     cover: "cover-\(id).png", players: "1", author: "a", year: 2020, genre: "g", blurb: "b", license: "MIT", credit: "c", sourceURL: "https://x", sizeBytes: 1)
    }
    private func starterGame(_ e: StarterEntry, cover: String = "") -> Game {
        let g = Game(title: e.title, systemID: e.systemID, fileName: "")
        g.starterID = e.id
        g.coverFileName = cover
        return g
    }
    private var coverBytes: (StarterEntry) -> Data? { { _ in Self.bundled } }

    func testRepairsGameWithNoCover() throws {
        let e = entry("tobu"); let g = starterGame(e)
        XCTAssertEqual(StarterPack.repairCovers([g], entries: [e], cover: coverBytes), 1)
        XCTAssertEqual(g.coverFileName, "starter-tobu.png")
        XCTAssertTrue(g.coverFileExists)
        XCTAssertEqual(try Data(contentsOf: g.coverURL ?? URL(fileURLWithPath: "/")), Self.bundled)
        XCTAssertTrue(g.hasBundledCover)
    }

    func testRepairsMissingFileSyncedFromAnotherDevice() {
        let e = entry("bumperbash", system: "parlor", native: true)
        let g = starterGame(e, cover: "starter-bumperbash.png")   // the row says it has a cover; this device has no file
        XCTAssertFalse(g.coverFileExists)
        XCTAssertEqual(StarterPack.repairCovers([g], entries: [e], cover: coverBytes), 1)
        XCTAssertTrue(g.coverFileExists)
    }

    func testRepairsEmptyFile() throws {
        let e = entry("tobu"); let g = starterGame(e, cover: "starter-tobu.png")
        try Data().write(to: dir.appendingPathComponent("starter-tobu.png"))
        XCTAssertEqual(StarterPack.repairCovers([g], entries: [e], cover: coverBytes), 1)
        XCTAssertTrue(g.coverFileExists)
    }

    func testLeavesExistingAndPlayerOwnedCoversAlone() throws {
        let e = entry("tobu")
        let have = starterGame(e, cover: "starter-tobu.png")
        try Self.png.write(to: dir.appendingPathComponent("starter-tobu.png"))
        let custom = starterGame(e, cover: "custom.png"); custom.coverIsCustom = true; custom.customCoverData = Self.png
        let plain = Game(title: "Mine", systemID: "gb", fileName: "x.gb")      // not a starter game
        XCTAssertEqual(StarterPack.repairCovers([have, custom, plain], entries: [e], cover: coverBytes), 0)
        XCTAssertEqual(have.coverFileName, "starter-tobu.png")
        XCTAssertEqual(custom.coverFileName, "custom.png")
        XCTAssertTrue(custom.coverIsCustom)
        XCTAssertEqual(plain.coverFileName, "")
    }

    func testIdempotent() {
        let e = entry("tobu"); let g = starterGame(e)
        XCTAssertEqual(StarterPack.repairCovers([g], entries: [e], cover: coverBytes), 1)
        XCTAssertEqual(StarterPack.repairCovers([g], entries: [e], cover: coverBytes), 0)
    }

    func testUnknownStarterIDIsSkipped() {
        let g = starterGame(entry("gone"))
        XCTAssertEqual(StarterPack.repairCovers([g], entries: [entry("tobu")], cover: coverBytes), 0)
        XCTAssertEqual(g.coverFileName, "")
    }

    /// The real bundle: every catalog entry's cover is copied by install and restored by repair, for the games and the arcade alike.
    func testRealCatalogCoversInstallAndRepair() throws {
        let schema = Schema([Game.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let ctx = ModelContext(container)
        guard let cat = StarterPack.catalog() else { return XCTFail("catalog missing from the bundle") }
        StarterPack.install(cat.entries, into: ctx)
        let games = try ctx.fetch(FetchDescriptor<Game>())
        XCTAssertEqual(games.count, cat.entries.count)
        for g in games { XCTAssertTrue(g.coverFileExists, "\(g.starterID) has no cover after install"); XCTAssertTrue(g.hasBundledCover, g.starterID) }
        // wipe the covers folder, as a fresh device receiving the rows would have
        try FileManager.default.removeItem(at: dir)
        XCTAssertTrue(games.allSatisfy { !$0.coverFileExists })
        XCTAssertEqual(StarterPack.repairCovers(in: ctx), cat.entries.count)
        for g in games { XCTAssertTrue(g.coverFileExists, "\(g.starterID) was not repaired") }
    }

    func testAutomaticRefreshNeverReplacesOrRemovesBundledCover() async throws {
        let e = entry("tobu")
        let g = starterGame(e); StarterPack.repairCovers([g], entries: [e], cover: coverBytes)
        g.databaseTitle = "Tobu Tobu Girl (World)"
        let fetches = Box<Int>(0)
        ArtworkService.transport = { _ in fetches.value += 1; return (Self.png, 200) }
        // a successful fetch must not replace it
        var r = await ArtworkService.refresh(g)
        XCTAssertEqual(r, .keptBundled)
        XCTAssertEqual(g.coverFileName, "starter-tobu.png")
        XCTAssertEqual(fetches.value, 0, "no lookup for a game that ships with its art")
        // an Identify choice with no art for the new title must not remove it
        ArtworkService.transport = { _ in (Data(), 404) }
        r = await ArtworkService.refresh(g, identityChanged: true)
        XCTAssertEqual(g.coverFileName, "starter-tobu.png")
        XCTAssertTrue(g.coverFileExists)
        // nor does a network failure
        ArtworkService.transport = { _ in throw URLError(.notConnectedToInternet) }
        _ = await ArtworkService.refresh(g, identityChanged: true)
        XCTAssertTrue(g.coverFileExists)
        XCTAssertEqual(g.coverFileName, "starter-tobu.png")
    }

    func testRefreshStillReplacesAnAutomaticCoverOfAPlainGame() async {
        let g = Game(title: "Mine", systemID: "gb", fileName: "x.gb")
        g.databaseTitle = "Mine (World)"
        ArtworkService.transport = { _ in (Self.png, 200) }
        let r = await ArtworkService.refresh(g)
        guard case .fetched = r else { return XCTFail("\(r)") }
        XCTAssertTrue(g.coverFileExists)
    }
}
