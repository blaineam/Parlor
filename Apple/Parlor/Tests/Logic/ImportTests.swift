// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest

final class ImportTests: XCTestCase {
    /// Build a ZIP with stored (uncompressed) entries.
    static func zip(_ files: [(String, Data)]) -> Data {
        var out = Data(), central = Data()
        func le16(_ v: Int) -> [UInt8] { [UInt8(v & 255), UInt8((v >> 8) & 255)] }
        func le32(_ v: Int) -> [UInt8] { le16(v & 0xFFFF) + le16((v >> 16) & 0xFFFF) }
        for (name, data) in files {
            let nm = Array(name.utf8)
            let offset = out.count
            out += Data(le32(0x04034b50) + le16(20) + le16(0) + le16(0) + le16(0) + le16(0) + le32(0) + le32(data.count) + le32(data.count) + le16(nm.count) + le16(0) + nm)
            out += data
            central += Data(le32(0x02014b50) + le16(20) + le16(20) + le16(0) + le16(0) + le16(0) + le16(0) + le32(0) + le32(data.count) + le32(data.count) + le16(nm.count) + le16(0) + le16(0) + le16(0) + le16(0) + le32(0) + le32(offset) + nm)
        }
        let cdOffset = out.count
        out += central
        out += Data(le32(0x06054b50) + le16(0) + le16(0) + le16(files.count) + le16(files.count) + le32(central.count) + le32(cdOffset) + le16(0))
        return out
    }

    static let info = """
    {
      "name": "Test Skin", "identifier": "com.example.test", "gameTypeIdentifier": "com.example.game.gbc", "debug": false,
      "representations": {
        "iphone": { "standard": {
          "portrait": {
            "assets": { "resizable": "p.pdf" }, "mappingSize": {"width": 375, "height": 667}, "translucent": true,
            "items": [
              {"inputs": ["a"], "frame": {"x": 300, "y": 400, "width": 60, "height": 60}, "extendedEdges": {"top": 5, "bottom": 5, "left": 5, "right": 5}},
              {"inputs": {"up": "up", "down": "down", "left": "left", "right": "right"}, "frame": {"x": 20, "y": 400, "width": 140, "height": 140}},
              {"inputs": {"x": "touchScreenX", "y": "touchScreenY"}, "frame": {"x": 20, "y": 560, "width": 100, "height": 100}},
              {"inputs": ["quickSave"], "frame": {"x": 0, "y": 0, "width": 10, "height": 10}},
              {"inputs": ["mystery"], "frame": {"x": 0, "y": 0, "width": 10, "height": 10}}
            ],
            "screens": [{"inputFrame": {"x": 0, "y": 0, "width": 160, "height": 144}, "outputFrame": {"x": 0, "y": 40, "width": 375, "height": 300}}]
          },
          "landscape": { "assets": {"large": "../evil.png"}, "mappingSize": {"width": 667, "height": 375},
            "items": [], "screens": [{"outputFrame": {"x": 100, "y": 0, "width": 467, "height": 375}}] }
        }, "edgeToEdge": {
          "portrait": { "assets": {"resizable": "e.pdf"}, "mappingSize": {"width": 375, "height": 812}, "items": [], "screens": [{"outputFrame": {"x": 0, "y": 40, "width": 375, "height": 300}}] }
        } }
      }
    }
    """

    func testConvertMapsItemsScreensAndFit() throws {
        let files: [String: Data] = ["p.pdf": Data("pdf".utf8), "e.pdf": Data("e".utf8), "../evil.png": Data("x".utf8)]
        let r = try DeltaSkinImporter.convert(infoJSON: Data(Self.info.utf8), idPrefix: "imp") { files[$0] }
        XCTAssertEqual(r.skin.systems, ["gb", "gbc"])
        XCTAssertEqual(r.skin.origin, .importedForeign)
        XCTAssertTrue(r.skin.translucent)
        let p = try XCTUnwrap(r.skin.layout(device: .phone, orientation: .portrait))
        XCTAssertEqual(p.fit, .safeArea, "standard wins over edgeToEdge for the same orientation")
        XCTAssertEqual(p.controls.map(\.kind), [.button, .dpad, .stick, .button], "unknown inputs are dropped")
        XCTAssertEqual(p.controls[0].inputs, [.pad(.a)]); XCTAssertEqual(p.controls[0].hitExtend.top, 5)
        XCTAssertEqual(p.controls[3].inputs, [.action(.saveState)])
        XCTAssertEqual(p.screens[0].frame, SkinRect(x: 0, y: 40, w: 375, h: 300))
        XCTAssertEqual(p.background.asset, "p.pdf")
        XCTAssertEqual(r.assets["p.pdf"], Data("pdf".utf8))
        let l = try XCTUnwrap(r.skin.layout(device: .phone, orientation: .landscape))
        XCTAssertNil(l.background.asset, "traversal asset names are refused")
        XCTAssertNil(r.assets["evil.png"])
    }

    func testUnsupportedSystemAndGarbage() {
        let n64 = #"{"name":"x","identifier":"i","gameTypeIdentifier":"com.example.game.n64","representations":{}}"#
        XCTAssertThrowsError(try DeltaSkinImporter.convert(infoJSON: Data(n64.utf8), idPrefix: "i") { _ in nil }) {
            XCTAssertEqual($0 as? DeltaSkinImporter.ImportError, .unsupportedSystem("com.example.game.n64"))
        }
        XCTAssertThrowsError(try DeltaSkinImporter.convert(infoJSON: Data("nope".utf8), idPrefix: "i") { _ in nil })
        let empty = #"{"name":"x","identifier":"i","gameTypeIdentifier":"com.example.game.nes","representations":{}}"#
        XCTAssertThrowsError(try DeltaSkinImporter.convert(infoJSON: Data(empty.utf8), idPrefix: "i") { _ in nil }) {
            XCTAssertEqual($0 as? DeltaSkinImporter.ImportError, .noUsableLayout)
        }
    }

    func testZipRoundTripAndImport() throws {
        let z = Self.zip([("info.json", Data(Self.info.utf8)), ("p.pdf", Data("pdf".utf8)), ("e.pdf", Data("e".utf8))])
        let r = try DeltaSkinImporter.importSkin(zipData: z)
        XCTAssertEqual(r.skin.name, "Test Skin")
        XCTAssertEqual(r.assets["p.pdf"], Data("pdf".utf8))
    }

    func testZipRejectsTraversalAndTruncation() throws {
        let z = Self.zip([("../escape.txt", Data("x".utf8)), ("ok.txt", Data("y".utf8))])
        let a = try ZipArchive(data: z)
        XCTAssertNil(a.entry(named: "../escape.txt")); XCTAssertNotNil(a.entry(named: "ok.txt"))
        XCTAssertThrowsError(try ZipArchive(data: z.prefix(20)))
        XCTAssertThrowsError(try DeltaSkinImporter.importSkin(zipData: Self.zip([("readme.txt", Data("hi".utf8))])))
    }

    func testDeflateEntryDecodes() throws {
        // "hello hello hello hello" raw-deflated with a fixed Huffman block (precomputed).
        let raw = Data([0xcb, 0x48, 0xcd, 0xc9, 0xc9, 0x57, 0xc8, 0x40, 0x27, 0x01])
        let plain = Data("hello hello hello hello".utf8)
        var z = Self.zip([("a.txt", Data())])
        // Patch: rebuild a single deflate entry manually.
        z = Data()
        func le16(_ v: Int) -> [UInt8] { [UInt8(v & 255), UInt8((v >> 8) & 255)] }
        func le32(_ v: Int) -> [UInt8] { le16(v & 0xFFFF) + le16((v >> 16) & 0xFFFF) }
        let nm = Array("a.txt".utf8)
        z += Data(le32(0x04034b50) + le16(20) + le16(0) + le16(8) + le16(0) + le16(0) + le32(0) + le32(raw.count) + le32(plain.count) + le16(nm.count) + le16(0) + nm) + raw
        let cd = Data(le32(0x02014b50) + le16(20) + le16(20) + le16(0) + le16(8) + le16(0) + le16(0) + le32(0) + le32(raw.count) + le32(plain.count) + le16(nm.count) + le16(0) + le16(0) + le16(0) + le16(0) + le32(0) + le32(0) + nm)
        let off = z.count
        z += cd + Data(le32(0x06054b50) + le16(0) + le16(0) + le16(1) + le16(1) + le32(cd.count) + le32(off) + le16(0))
        let a = try ZipArchive(data: z)
        XCTAssertEqual(try a.data(for: XCTUnwrap(a.entry(named: "a.txt"))), plain)
    }
}
