// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest
import SwiftData
@testable import Parlor

final class LibraryLogicTests: XCTestCase {
    func testCRC32KnownVector() {
        XCTAssertEqual(CRC32.hex(Data("123456789".utf8)), "CBF43926")
        XCTAssertEqual(CRC32.hex(Data()), "00000000")
    }

    func testDATParsing() {
        let dat = """
        clrmamepro (
        \tname "Nintendo - Game Boy"
        )

        game (
        \tname "Tetris (World) (Rev 1)"
        \tregion "World"
        \trom ( name "Tetris (World) (Rev 1).gb" size 32768 crc 46DF91AD md5 AAAA sha1 BBBB )
        )
        game (
        \tname "Another (USA)"
        \trom ( name "Another (USA).gb" size 65536 crc 0C38A775 md5 CCCC )
        )
        """
        let parsed = GameDatabase.parse(dat)
        XCTAssertEqual(parsed.count, 2)
        XCTAssertEqual(parsed["46DF91AD"]?.name, "Tetris (World) (Rev 1)")
        XCTAssertEqual(parsed["46DF91AD"]?.region, "World")
        XCTAssertEqual(parsed["0C38A775"]?.name, "Another (USA)")
    }

    func testTitleCleaning() {
        XCTAssertEqual(TitleCleaner.displayTitle("Tetris (World) (Rev 1)"), "Tetris")
        XCTAssertEqual(TitleCleaner.displayTitle("Legend of Zelda, The - Link's Awakening (USA)"), "The Legend of Zelda: Link's Awakening")
        XCTAssertEqual(TitleCleaner.fromFileName("super_cool_game.gb"), "super cool game")
    }

    func testThumbnailNameEscaping() {
        XCTAssertEqual(ArtworkService.thumbnailName("Tom & Jerry: The Movie (USA)"), "Tom _ Jerry_ The Movie (USA)")
        let u = ArtworkService.url(system: GameSystem.byID("gb")!, databaseName: "Tetris (World)")
        XCTAssertEqual(u?.absoluteString, "https://thumbnails.libretro.com/Nintendo%20-%20Game%20Boy/Named_Boxarts/Tetris%20(World).png")
    }

    @MainActor func testSystemDetection() {
        var cgb = Data(count: 0x200); cgb[0x143] = 0x80
        XCTAssertEqual(Importer.detectSystem(fileName: "a.gb", data: cgb)?.id, "gbc")
        XCTAssertEqual(Importer.detectSystem(fileName: "a.gb", data: Data(count: 0x200))?.id, "gb")
        XCTAssertEqual(Importer.detectSystem(fileName: "a.NES", data: Data())?.id, "nes")
        XCTAssertEqual(Importer.detectSystem(fileName: "a.sfc", data: Data())?.id, "snes")
        XCTAssertNil(Importer.detectSystem(fileName: "a.txt", data: Data()))
    }

    @MainActor func testHeaderStrippedCRCs() {
        var rom = Data([0x4E, 0x45, 0x53, 0x1A]); rom.append(Data(count: 12)); rom.append(Data("body".utf8))
        let nes = Importer.crcCandidates(system: GameSystem.byID("nes")!, data: rom)
        XCTAssertEqual(nes.count, 2)
        XCTAssertEqual(nes[1], CRC32.hex(Data("body".utf8)))
        let snes = Importer.crcCandidates(system: GameSystem.byID("snes")!, data: Data(count: 1024 + 512))
        XCTAssertEqual(snes.count, 2)
    }

    func testDisplaySettingsRoundTrip() throws {
        var s = DisplaySettings(); s.look = .crt; s.scanlineStrength = 0.7
        let back = try JSONDecoder().decode(DisplaySettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(s, back)
    }

    func testEveryDefaultCoreIsInTheCatalog() {
        for s in GameSystem.all { XCTAssertNotNil(CoreInfo.byID(s.defaultCoreID), "\(s.id) -> \(s.defaultCoreID)") }
    }
}

/// Runs the embedded mGBA core on the bundled free homebrew through the real Rust host.
final class CoreIntegrationTests: XCTestCase {
    func testEmbeddedCoreRunsHomebrewAndRoundTripsState() throws {
        guard let core = CoreInfo.byID("mgba"), let path = core.path else { throw XCTSkip("mgba not embedded") }
        let rom = try XCTUnwrap(Bundle.main.url(forResource: "tobu.gb", withExtension: nil, subdirectory: "StarterPack"))
        let dir = NSTemporaryDirectory()
        let r = try CoreRunner(corePath: path, systemDir: dir, saveDir: dir)
        try r.load(path: rom.path, data: try Data(contentsOf: rom))
        XCTAssertEqual(r.av.width, 160)
        for _ in 0..<120 { r.run() }
        var distinct = Set<UInt8>()
        XCTAssertTrue(r.withFrame(after: 0) { p, f in
            let px = p.bindMemory(to: UInt8.self, capacity: f.width * f.height * 4)
            for i in stride(from: 0, to: f.width * f.height * 4, by: 4) { distinct.insert(px[i]) }
        })
        XCTAssertGreaterThan(distinct.count, 1, "frame is not blank")
        let state = try XCTUnwrap(r.serialize())
        XCTAssertEqual(state.count, 202_816)
        XCTAssertTrue(r.unserialize(state))
    }

    @MainActor func testPurgeRemovesImportedDocumentsOnly() throws {
        let c = try ModelContainer(for: Game.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let ctx = c.mainContext
        let docName = "purge-doc-\(UUID().uuidString).md", romName = "purge-rom-\(UUID().uuidString).md"
        let docURL = LibraryPaths.roms.appendingPathComponent(docName), romURL = LibraryPaths.roms.appendingPathComponent(romName)
        try Data("# Notes\nnot a game\n".utf8).write(to: docURL)
        var rom = Data(repeating: 0, count: 0x200); rom.replaceSubrange(0x100..<0x104, with: Data("SEGA".utf8)); try rom.write(to: romURL)
        defer { try? FileManager.default.removeItem(at: docURL); try? FileManager.default.removeItem(at: romURL) }
        ctx.insert(Game(title: "Notes", systemID: "genesis", fileName: docName)); ctx.insert(Game(title: "Real", systemID: "genesis", fileName: romName))
        XCTAssertEqual(Importer.purgeDocumentsImportedAsGames(from: ctx), 1)
        let left = try ctx.fetch(FetchDescriptor<Game>())
        XCTAssertEqual(left.map(\.title), ["Real"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: docURL.path)); XCTAssertTrue(FileManager.default.fileExists(atPath: romURL.path))
    }
}
