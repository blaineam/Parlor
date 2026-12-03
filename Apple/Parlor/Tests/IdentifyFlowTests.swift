// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest
@testable import Parlor

/// The per-game Identify flow and the player's own cover, against a fake network and a temporary cache.
@MainActor
final class IdentifyFlowTests: XCTestCase {
    private var dir: URL!
    private var savedDB: GameDatabase.Transport!
    private var savedArt: ArtworkService.Transport!

    nonisolated private static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data(repeating: 7, count: 200)
    nonisolated private static let dat = """
    game (
     name "Fake Quest (USA)"
     rom ( name "Fake Quest (USA).gba" size 4 crc 0000AAAA )
    )
    game (
     name "Fake Quest (Europe)"
     rom ( name "Fake Quest (Europe).gba" size 4 crc 0000BBBB )
    )
    game (
     name "Other Game (USA)"
     rom ( name "Other Game (USA).gba" size 4 crc 0000CCCC )
    )
    """

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("parlor-flow-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        savedDB = GameDatabase.transport; savedArt = ArtworkService.transport
        let d = dir!
        GameDatabase.directory = { d.appendingPathComponent("db") }
        ArtworkService.coversDirectory = { d.appendingPathComponent("covers") }
        GameDatabase.transport = { _ in (Data(Self.dat.utf8), 200) }
        ArtworkService.transport = { _ in (Self.png, 200) }
    }
    override func tearDown() {
        GameDatabase.transport = savedDB; ArtworkService.transport = savedArt
        GameDatabase.directory = { LibraryPaths.databases }; ArtworkService.coversDirectory = { LibraryPaths.covers }
        try? FileManager.default.removeItem(at: dir)
    }

    private func game() -> Game { Game(title: "fake_quest", systemID: "gba", fileName: "abcd1234-fake_quest.gba") }
    private func cover(_ g: Game) -> URL? { g.coverURL }
    private var covers: URL { dir.appendingPathComponent("covers") }
    private func files() -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: covers.path)) ?? [] }

    func testSearchOfflineNeedsListThenDownloadsThenWorksOffline() async {
        let db = GameDatabase()
        let gba = GameSystem.byID("gba")!
        let none = await db.search("fake", scope: .system(gba), download: false)
        XCTAssertTrue(none.candidates.isEmpty); XCTAssertEqual(none.needsDownload.map(\.id), ["gba"])
        let got = await db.search("fake quest", scope: .system(gba), download: true)
        XCTAssertEqual(got.candidates.map(\.entry.name), ["Fake Quest (USA)", "Fake Quest (Europe)"])
        GameDatabase.transport = { _ in throw URLError(.notConnectedToInternet) }
        let offline = await GameDatabase().search("other", scope: .system(gba), download: false)
        XCTAssertEqual(offline.candidates.map(\.entry.name), ["Other Game (USA)"])
        let all = await GameDatabase().search("fake", scope: .allSystems, download: false)   // only lists already on the device
        XCTAssertEqual(all.searched.map(\.id), ["gba"])
        XCTAssertEqual(all.candidates.count, 2)
    }

    func testOfflineDownloadReportsWhy() async {
        GameDatabase.transport = { _ in throw URLError(.notConnectedToInternet) }
        let r = await GameDatabase().search("x", scope: .system(GameSystem.byID("gba")!), download: true)
        XCTAssertEqual(r.failures.count, 1)
        XCTAssertTrue(r.failures[0].failure.description.contains("Could not reach"))
    }

    func testApplyingAMatchSetsDetailsKeepsFileAndRefreshesArtwork() async throws {
        let g = game()
        g.publisher = "Mine"
        // An automatic cover from a previous (wrong) identity.
        try FileManager.default.createDirectory(at: covers, withIntermediateDirectories: true)
        let stale = "\(g.id.uuidString).png"
        try Self.png.write(to: covers.appendingPathComponent(stale))
        g.coverFileName = stale
        let c = GameCandidate(entry: DatEntry(name: "Fake Quest (Europe)", crc: "0000BBBB"), systemID: "gba")
        let outcome = await GameIdentity.applyAndRefreshArtwork(c, to: g)
        guard case .fetched(let name) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(g.title, "Fake Quest"); XCTAssertEqual(g.databaseTitle, "Fake Quest (Europe)"); XCTAssertEqual(g.region, "Europe")
        XCTAssertTrue(g.identified); XCTAssertTrue(g.identityPinned)
        XCTAssertEqual(g.fileName, "abcd1234-fake_quest.gba")           // the file name is never touched
        XCTAssertEqual(g.publisher, "Mine")                              // lists without a publisher do not blank it
        XCTAssertEqual(g.coverFileName, name); XCTAssertNotEqual(name, stale)   // new name, so the tile redraws
        XCTAssertEqual(files(), [name])                                  // the stale automatic cover is gone
    }

    func testNewIdentityWithoutArtworkDropsTheStaleAutomaticCover() async throws {
        let g = game()
        try FileManager.default.createDirectory(at: covers, withIntermediateDirectories: true)
        let stale = "\(g.id.uuidString)-aaaaaa.png"
        try Self.png.write(to: covers.appendingPathComponent(stale))
        g.coverFileName = stale
        ArtworkService.transport = { _ in (Data(), 404) }
        let r = await GameIdentity.applyAndRefreshArtwork(GameCandidate(entry: DatEntry(name: "Rare Thing (USA)", crc: "1"), systemID: "gba"), to: g)
        XCTAssertEqual(r, .notAvailable)
        XCTAssertEqual(g.coverFileName, ""); XCTAssertTrue(files().isEmpty)
        XCTAssertTrue(g.identified)
    }

    func testCandidateFromAnotherSystemKeepsSystemButUsesItsArtwork() async {
        let g = game()
        let seen = Box<[String]>([])
        ArtworkService.transport = { u in seen.value.append(u.path); return (Self.png, 200) }
        _ = await GameIdentity.applyAndRefreshArtwork(GameCandidate(entry: DatEntry(name: "Fake Quest DX (USA)", crc: "1"), systemID: "gbc"), to: g)
        XCTAssertEqual(g.systemID, "gba")
        XCTAssertTrue(seen.value.first?.contains(GameSystem.byID("gbc")!.libretroName.replacingOccurrences(of: " ", with: "%20")) == true || seen.value.first?.contains("Game Boy Color") == true, "\(seen.value)")
    }

    func testCustomCoverIsNeverReplacedByAutomaticArtwork() async throws {
        let g = game()
        let called = Box(0)
        ArtworkService.transport = { _ in called.value += 1; return (Self.png, 200) }
        XCTAssertTrue(ArtworkService.setCustomCover(Data(repeating: 9, count: 300), for: g))
        let custom = g.coverFileName
        XCTAssertTrue(g.coverIsCustom); XCTAssertNotNil(g.customCoverData)
        XCTAssertTrue(custom.contains("-custom-"))
        g.databaseTitle = "Fake Quest (USA)"
        let r1 = await ArtworkService.refresh(g)
        let r2 = await GameIdentity.applyAndRefreshArtwork(GameCandidate(entry: DatEntry(name: "Fake Quest (Europe)", crc: "1"), systemID: "gba"), to: g)
        XCTAssertEqual(r1, .keptCustom); XCTAssertEqual(r2, .keptCustom)
        XCTAssertEqual(g.coverFileName, custom); XCTAssertEqual(called.value, 0)
        XCTAssertTrue(g.identified)                                      // identity still applied
        // Choosing another custom cover replaces the old file.
        XCTAssertTrue(ArtworkService.setCustomCover(Data(repeating: 8, count: 300), for: g))
        XCTAssertEqual(files().count, 1); XCTAssertNotEqual(g.coverFileName, custom)
    }

    func testResetRemovesCustomCoverAndAutomaticArtworkReturns() async {
        let g = game()
        ArtworkService.setCustomCover(Data(repeating: 9, count: 300), for: g)
        ArtworkService.clearCustomCover(g)
        XCTAssertFalse(g.coverIsCustom); XCTAssertNil(g.customCoverData); XCTAssertEqual(g.coverFileName, ""); XCTAssertTrue(files().isEmpty)
        g.databaseTitle = "Fake Quest (USA)"
        guard case .fetched = await ArtworkService.refresh(g) else { return XCTFail() }
        XCTAssertFalse(g.coverFileName.isEmpty)
    }

    func testChosenCoverSyncedFromAnotherDeviceIsWrittenHere() throws {
        let g = game()
        g.coverFileName = "\(g.id.uuidString)-custom-zzzzzz.jpg"; g.coverIsCustom = true; g.customCoverData = Data(repeating: 5, count: 50)
        XCTAssertEqual(ArtworkService.restoreCustomCovers([g]), 1)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(g.coverURL.map { covers.appendingPathComponent($0.lastPathComponent) })), g.customCoverData)
        XCTAssertEqual(ArtworkService.restoreCustomCovers([g]), 0)       // already there
    }

    func testNotInTheListStaysUnidentifiedAndAutomaticIdentifyLeavesItAlone() async {
        let g = game()
        g.title = "My Hack"
        GameIdentity.markNotListed(g)
        XCTAssertFalse(g.identified); XCTAssertTrue(g.identityPinned); XCTAssertEqual(g.title, "My Hack")
        let r = await Importer.identify(g, download: false)
        XCTAssertEqual(r.kind, .userChosen)
        XCTAssertEqual(LibraryMaintenance.candidates([g]).filter { !$0.identified && !$0.identityPinned }.count, 0)
        GameIdentity.releasePin(g)
        XCTAssertFalse(g.identityPinned)
    }

    func testAutomaticMatcherStillKeepsAManuallyEditedTitle() {
        let g = game()
        g.title = "My Own Name"
        GameIdentity.apply(DatEntry(name: "Fake Quest (USA)", crc: "1"), to: g, pin: false, keepManualTitle: true)
        XCTAssertEqual(g.title, "My Own Name"); XCTAssertEqual(g.databaseTitle, "Fake Quest (USA)"); XCTAssertFalse(g.identityPinned)
        let fresh = game()
        fresh.title = TitleCleaner.fromFileName("fake_quest.gba")        // what an import gives an unidentified game
        GameIdentity.apply(DatEntry(name: "Fake Quest (USA)", crc: "1"), to: fresh, pin: false, keepManualTitle: true)
        XCTAssertEqual(fresh.title, "Fake Quest")                         // an unedited file-name title is replaced
    }
}
