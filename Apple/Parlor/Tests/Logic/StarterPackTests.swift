// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest

/// Checks the starter pack data on disk (Resources/StarterPack, built by scripts/build-starter-pack.py):
/// every game is legal-looking (license + credit + source), has its ROM and cover, sits on a real system,
/// and the whole pack stays inside the size budget.
final class StarterPackTests: XCTestCase {
    private var dir: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/StarterPack")
    }
    private func catalog() throws -> StarterCatalog { try StarterCatalog.decode(Data(contentsOf: dir.appendingPathComponent("catalog.json"))) }

    private static let realSystems: [String: Set<String>] = [
        "nes": ["nes"], "snes": ["sfc", "smc"], "gb": ["gb"], "gbc": ["gbc", "gb"], "gba": ["gba"], "atari2600": ["a26", "bin"],
        "atari7800": ["a78"], "lynx": ["lnx"], "pce": ["pce"], "genesis": ["md", "gen", "bin"], "sms": ["sms"], "gg": ["gg"],
        "n64": ["z64", "v64", "n64"], "psx": ["iso", "chd", "cue", "pbp"], "psp": ["iso", "cso", "pbp"], "nds": ["nds"],
    ]

    func testCatalogIsComplete() throws {
        let c = try catalog()
        XCTAssertGreaterThanOrEqual(c.entries.count, 15, "the starter pack should be a real library")
        XCTAssertEqual(Set(c.entries.map(\.id)).count, c.entries.count, "ids are unique")
        for e in c.entries {
            XCTAssertFalse(e.license.isEmpty, "\(e.id) needs a license summary")
            XCTAssertFalse(e.credit.isEmpty, "\(e.id) needs a credit line")
            XCTAssertFalse(e.author.isEmpty, e.id)
            XCTAssertTrue(e.sourceURL.hasPrefix("https://"), e.id)
            XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent(e.cover).path), "\(e.id) cover")
            if e.isNative {
                XCTAssertEqual(e.systemID, NativeRuntime.systemID, e.id)
                XCTAssertTrue(e.isArcade, "native games belong to the Parlor Arcade")
                XCTAssertFalse(e.core.isEmpty, e.id)
            } else {
                let exts = try XCTUnwrap(Self.realSystems[e.systemID], "\(e.id): \(e.systemID) is not a launch system")
                XCTAssertTrue(exts.contains(e.ext.lowercased()), "\(e.id): .\(e.ext) on \(e.systemID)")
                let size = try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent(e.file).path)[.size] as? Int
                XCTAssertEqual(size, e.sizeBytes, "\(e.id) size matches the catalog")
            }
        }
    }

    func testBudgetAndShelves() throws {
        let c = try catalog()
        XCTAssertLessThanOrEqual(c.romBytes, 15_000_000, "all sample ROMs stay under 15 MB")
        XCTAssertGreaterThanOrEqual(c.entries.filter(\.isArcade).count, 4, "Parlor Arcade has the four original games")
        let systems = Set(c.entries.filter { !$0.isNative }.map(\.systemID))
        XCTAssertGreaterThanOrEqual(systems.count, 8, "games are spread over many real systems")
    }

    /// App Review must be able to try every launch system with a bundled legal game, and marketing never needs protected IP.
    func testEveryLaunchSystemHasAHomebrewTitle() throws {
        let have = Set(try catalog().entries.filter { !$0.isNative }.map(\.systemID))
        for sys in Self.realSystems.keys {
            XCTAssertTrue(have.contains(sys), "\(sys) has no bundled homebrew title")
        }
    }

    func testArcadeIsACollectionNotASystem() {
        XCTAssertEqual(GameCollection.title(GameCollection.arcade), "Parlor Arcade")
        XCTAssertTrue(NativeRuntime.isNative("parlor"))
        XCTAssertFalse(NativeRuntime.isNative("nes"))
    }
}
