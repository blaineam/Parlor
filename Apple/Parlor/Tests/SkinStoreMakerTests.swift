// SPDX-License-Identifier: AGPL-3.0-or-later
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Parlor

/// The maker's save path and the share/import round trip through a real `SkinStore` on disk.
final class SkinStoreMakerTests: XCTestCase {
    private func tempStore() -> (SkinStore, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("skinstore-" + UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return (SkinStore(root: dir), dir)
    }

    private static func png(width: Int, height: Int) -> Data {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let out = NSMutableData()
        let d = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(d, ctx.makeImage()!, nil); CGImageDestinationFinalize(d)
        return out as Data
    }

    func testSaveAppearsInPickerAndSurvivesReload() throws {
        let (store, dir) = tempStore()
        var s = MakerTemplates.make(.fourButton, id: "user.abc", name: "Mine")
        s.systems = ["snes"]
        try store.save(s, assets: [:])
        XCTAssertEqual(store.skins(for: "snes").last?.id, "user.abc")
        XCTAssertEqual(SkinStore(root: dir).skin(id: "user.abc")?.name, "Mine")
        store.delete(store.skin(id: "user.abc")!)
        XCTAssertNil(store.skin(id: "user.abc"))
    }

    func testExportThenImportOnAnotherDeviceRoundTrips() throws {
        let (a, _) = tempStore(), (b, _) = tempStore()
        var s = MakerTemplates.make(.ds, id: "user.ds1", name: "Dual")
        s.layouts[0].background.asset = "bg-phone-portrait.jpg"
        let jpg = try XCTUnwrap(SkinImageTools.downsample(Self.png(width: 300, height: 200), maxDimension: 100))
        let saved = try a.save(s, assets: ["bg-phone-portrait.jpg": jpg])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(SkinArchive.fileName(for: saved))
        try a.exportData(saved).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let got = try b.importSkin(from: file)
        XCTAssertEqual(got.layouts, saved.layouts)
        XCTAssertEqual(b.assets(of: got), ["bg-phone-portrait.jpg": jpg])
    }

    func testImportNeverShadowsBuiltInAndRejectsHostileFile() throws {
        let (store, _) = tempStore()
        var s = MakerTemplates.make(.twoButton, id: BuiltInSkins.all[0].id, name: "Clash")
        s.origin = .installed
        let data = try SkinArchive.pack(skin: s, assets: [:])
        XCTAssertEqual(try store.install(zipData: data).id, "user." + BuiltInSkins.all[0].id)
        XCTAssertNotNil(BuiltInSkins.skin(id: BuiltInSkins.all[0].id))
        XCTAssertThrowsError(try store.install(zipData: Data("PK nope".utf8)))
        XCTAssertEqual(store.installed.count, 1)
    }
}
