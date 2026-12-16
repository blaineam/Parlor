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

    /// The Arcade shelf holds real games, never a "Toy" or "Demo".
    func testArcadeShelfHoldsRealGames() throws {
        let c = try catalog()
        for e in c.entries where e.isArcade { for bad in ["Demo", "Toy", "Tech demo"] { XCTAssertNotEqual(e.genre, bad, "\(e.id) is not a real game") } }
        let own = Set(["aurora-veil", "gem-grotto", "meteor-parade", "ripple-duel", "prism-chase", "lantern-drift"])
        for e in c.entries where own.contains(e.id) { XCTAssertTrue(e.isArcade, "\(e.id) belongs on the Arcade shelf") }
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

    /// Third-party ports that really are the same author's game on two systems keep the author's title and tell the systems
    /// apart in a trailing "(System)" subtitle. Only these base titles may appear more than once. Parlor's own originals never
    /// share a title: every system gets its own game.
    private static let sharedBaseTitles: Set<String> = ["the royal game of ur", "waternet"]

    private static func folded(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private static func baseTitle(_ s: String) -> String {
        var t = folded(s)
        if t.hasSuffix(")"), let open = t.lastIndex(of: "(") { t = String(t[..<open]).trimmingCharacters(in: .whitespaces) }
        return t
    }

    /// A library must never show the same game under two system labels (the Glimmer Dash duplicate and the three "Orbs" demos
    /// are why this test exists).
    func testBundledTitlesAreUnique() throws {
        let entries = try catalog().entries
        var seen: [String: String] = [:]
        for e in entries {
            let key = Self.folded(e.title)
            XCTAssertNil(seen[key], "\(e.id) repeats the title of \(seen[key] ?? "?"): \(e.title)")
            seen[key] = e.id
        }
        var bases: [String: [String]] = [:]
        for e in entries { bases[Self.baseTitle(e.title), default: []].append(e.id) }
        for (base, ids) in bases where ids.count > 1 {
            XCTAssertTrue(Self.sharedBaseTitles.contains(base), "\(ids.joined(separator: ", ")) share the title \"\(base)\" but it is not an allow-listed third-party port")
        }
        for allowed in Self.sharedBaseTitles { XCTAssertNotNil(bases[allowed], "allow-list entry \"\(allowed)\" no longer matches a bundled title; remove it") }
    }

    /// Our own originals (author "The Parlor project") must be distinct games: no two share a first word run like "X Orbs" either.
    func testOwnOriginalsHaveDistinctNames() throws {
        let own = try catalog().entries.filter { $0.author == "The Parlor project" }
        XCTAssertGreaterThanOrEqual(own.count, 10)
        let names = own.map { Self.folded($0.title) }
        XCTAssertEqual(Set(names).count, names.count)
        let lastWords = own.map { Self.folded($0.title).split(separator: " ").last.map(String.init) ?? "" }
        let counts = Dictionary(lastWords.map { ($0, 1) }, uniquingKeysWith: +)
        for (w, n) in counts where n > 1 { XCTFail("\(n) of our originals end in \"\(w)\": give each game its own name") }
    }

    func testArcadeIsACollectionNotASystem() {
        XCTAssertEqual(GameCollection.title(GameCollection.arcade), "Parlor Arcade")
        XCTAssertTrue(NativeRuntime.isNative("parlor"))
        XCTAssertFalse(NativeRuntime.isNative("nes"))
    }
}
