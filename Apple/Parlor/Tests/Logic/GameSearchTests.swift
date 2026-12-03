// SPDX-License-Identifier: AGPL-3.0-or-later
import CoreGraphics
import XCTest

/// Search ranking, the fields an Identify choice sets, and cover framing. Synthetic data only: no real game, no network.
final class GameSearchTests: XCTestCase {
    private func index(_ names: [String]) -> DatIndex {
        DatIndex(entries: names.enumerated().map { DatEntry(name: $1, crc: String(format: "%08X", $0 + 1)) })
    }
    private func titles(_ q: String, _ idx: DatIndex, regions: [String] = []) -> [String] {
        GameSearch.rank(query: q, index: idx, systemID: "gba", preferredRegions: regions).map(\.entry.name)
    }

    func testExactTitleBeatsLongerTitles() {
        let idx = index(["Super Mario Bros. 3 (USA)", "Super Mario Bros. (World)", "Mario Kart (USA)", "Super Mario Bros. Deluxe (USA)"])
        XCTAssertEqual(titles("Super Mario Bros", idx).first, "Super Mario Bros. (World)")
        XCTAssertEqual(titles("mario kart", idx), ["Mario Kart (USA)"])
    }

    func testWordsNotCharactersAndAllWordsRequired() {
        let idx = index(["Super Mario Bros. 3 (USA)", "Super Mario World (USA)", "Mario Party (USA)"])
        XCTAssertEqual(titles("mario 3", idx), ["Super Mario Bros. 3 (USA)"])
        XCTAssertEqual(Set(titles("mar", idx)).count, 3)            // word prefix
        XCTAssertTrue(titles("zelda", idx).isEmpty)
        XCTAssertTrue(titles("   ", idx).isEmpty)
    }

    func testArticlesAndPunctuationAreIgnored() {
        let idx = index(["Legend of Zelda, The - A Link to the Past (USA)", "Legend of Zelda, The - Link's Awakening (USA, Europe)"])
        XCTAssertEqual(titles("the legend of zelda link's awakening", idx), ["Legend of Zelda, The - Link's Awakening (USA, Europe)"])
        XCTAssertEqual(titles("link to the past", idx), ["Legend of Zelda, The - A Link to the Past (USA)"])
        XCTAssertEqual(titles("Sonic_The_Hedgehog", index(["Sonic The Hedgehog (USA, Europe)"])).count, 1)
    }

    func testRegionPreferenceOrdersVariantsOfTheSameTitle() {
        let idx = index(["Tetris (Japan)", "Tetris (Europe)", "Tetris (USA)", "Tetris (World)"])
        XCTAssertEqual(titles("tetris", idx), ["Tetris (USA)", "Tetris (World)", "Tetris (Europe)", "Tetris (Japan)"])
        XCTAssertEqual(titles("tetris", idx, regions: ["Japan"]).first, "Tetris (Japan)")
        XCTAssertEqual(titles("tetris europe", idx).first, "Tetris (Europe)")
        XCTAssertEqual(titles("tetris (Japan)", idx).first, "Tetris (Japan)")
    }

    func testDuplicateRomRowsOfOneDiscAreListedOnce() {
        let idx = DatIndex(entries: [DatEntry(name: "Disc Game (USA)", crc: "00000001", serial: "SLUS-1"), DatEntry(name: "Disc Game (USA)", crc: "00000002")])
        XCTAssertEqual(GameSearch.rank(query: "disc", index: idx, systemID: "psx").count, 1)
    }

    func testTypoFallsBackToMostWordsMatching() {
        let idx = index(["Advance Wars 2 Black Hole Rising (USA)", "Advance Wars (USA)"])
        // "blak" matches nothing exactly; three of four words still do.
        let r = titles("advance wars 2 blak", idx)
        XCTAssertEqual(r.first, "Advance Wars 2 Black Hole Rising (USA)")
    }

    func testMergeAcrossSystemsKeepsBestFirst() {
        let a = GameSearch.rank(query: "sonic", index: index(["Sonic the Hedgehog (USA, Europe)"]), systemID: "genesis")
        let b = GameSearch.rank(query: "sonic", index: index(["Sonic Advance (USA)", "Sonic the Hedgehog (USA)"]), systemID: "gba")
        let m = GameSearch.merge([a, b])
        XCTAssertEqual(m.count, 3)
        XCTAssertEqual(Set(m.map(\.id)).count, 3)                   // same name, different systems: distinct rows
        XCTAssertEqual(m.map(\.score), m.map(\.score).sorted(by: >))
    }

    func testCandidateDisplayParts() {
        let e = DatEntry(name: "Legend of Zelda, The - Link's Awakening (USA, Europe) (1993)")
        let c = GameCandidate(entry: e, systemID: "gb")
        XCTAssertEqual(c.title, "The Legend of Zelda: Link's Awakening")
        XCTAssertEqual(c.region, "USA, Europe")
        XCTAssertEqual(c.year, 1993)
        XCTAssertNil(DatEntry(name: "Tetris (World)").year)
    }

    func testIdentityFieldsFromEntry() {
        var e = DatEntry(name: "Sonic the Hedgehog (USA, Europe)")
        e.publisher = "Sega"; e.genre = "Platform"; e.yearOverride = 1991
        let f = IdentityFields(e)
        XCTAssertEqual(f.title, "Sonic the Hedgehog"); XCTAssertEqual(f.databaseTitle, "Sonic the Hedgehog (USA, Europe)")
        XCTAssertEqual(f.region, "USA, Europe"); XCTAssertEqual(f.year, 1991)
        XCTAssertEqual(f.publisher, "Sega"); XCTAssertEqual(f.genre, "Platform")
        XCTAssertEqual(IdentityFields(DatEntry(name: "X (Japan)", region: "Japan")).region, "Japan")   // the DAT's own region wins
    }

    // MARK: Cover framing

    private func picture(_ w: Int, _ h: Int) -> Data? {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.9, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        guard let img = ctx.makeImage() else { return nil }
        return CoverImage.render(img, shape: .original, maxEdge: 5000)
    }

    func testCropRectsFollowShapeAndFocus() {
        XCTAssertEqual(CoverImage.cropRect(width: 400, height: 300, shape: .original), CGRect(x: 0, y: 0, width: 400, height: 300))
        XCTAssertEqual(CoverImage.cropRect(width: 400, height: 300, shape: .square), CGRect(x: 50, y: 0, width: 300, height: 300))
        XCTAssertEqual(CoverImage.cropRect(width: 400, height: 300, shape: .square, focusX: 0), CGRect(x: 0, y: 0, width: 300, height: 300))
        XCTAssertEqual(CoverImage.cropRect(width: 400, height: 300, shape: .square, focusX: 1).minX, 100)
        let p = CoverImage.cropRect(width: 300, height: 600, shape: .portrait, focusY: 1)       // taller than 3:4: full width, 400 high, bottom
        XCTAssertEqual(p, CGRect(x: 0, y: 200, width: 300, height: 400))
        XCTAssertEqual(CoverImage.cropRect(width: 100, height: 100, shape: .square, focusX: 9, focusY: -3), CGRect(x: 0, y: 0, width: 100, height: 100))   // focus clamped
    }

    func testProcessScalesDownAndKeepsSmallPictures() throws {
        let big = try XCTUnwrap(picture(1600, 1200))
        let out = try XCTUnwrap(CoverImage.process(big, shape: .square))
        let img = try XCTUnwrap(CoverImage.decode(out))
        XCTAssertEqual(img.width, CoverImage.maxEdge); XCTAssertEqual(img.height, CoverImage.maxEdge)
        XCTAssertLessThan(out.count, 400_000)
        let small = try XCTUnwrap(picture(200, 100))
        let kept = try XCTUnwrap(CoverImage.decode(try XCTUnwrap(CoverImage.process(small, shape: .original))))
        XCTAssertEqual(kept.width, 200); XCTAssertEqual(kept.height, 100)                    // never enlarged
        XCTAssertNil(CoverImage.process(Data("not a picture".utf8), shape: .original))
    }
}
