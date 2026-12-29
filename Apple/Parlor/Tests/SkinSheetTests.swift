// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import XCTest
@testable import Parlor

/// Composes the player's stage offscreen (shell, picture box, controls) for every built-in skin on phones and foldables, with
/// the same layout and drawing code the player uses. With `PARLOR_SKIN_SHEETS=<folder>` set it also writes the pictures:
/// `TEST_RUNNER_PARLOR_SKIN_SHEETS=/tmp/sheets xcodebuild test -scheme Parlor -only-testing:ParlorTests/SkinSheetTests`.
final class SkinSheetTests: XCTestCase {
    private struct Room {
        let name: String, size: CGSize, safe: SkinInsets
        var hinge: CGRect?
    }
    private let phone = Room(name: "iphone-portrait", size: CGSize(width: 402, height: 874), safe: SkinInsets(top: 62, left: 0, bottom: 34, right: 0))
    private let phoneWide = Room(name: "iphone-landscape", size: CGSize(width: 874, height: 402), safe: SkinInsets(top: 0, left: 62, bottom: 21, right: 62))
    private let folded = Room(name: "duo-closed", size: CGSize(width: 466, height: 678), safe: SkinInsets(top: 50, left: 0, bottom: 24, right: 0))
    private let foldedWide = Room(name: "duo-closed-landscape", size: CGSize(width: 678, height: 466), safe: SkinInsets(top: 0, left: 50, bottom: 20, right: 24))
    private let openTall = Room(name: "duo-open-portrait", size: CGSize(width: 669, height: 951), safe: SkinInsets(top: 50, left: 0, bottom: 24, right: 0))
    private let openWide = Room(name: "duo-open-landscape", size: CGSize(width: 951, height: 669), safe: SkinInsets(top: 24, left: 0, bottom: 20, right: 0))
    private var half: Room {
        var r = openTall; r = Room(name: "duo-half-open", size: r.size, safe: r.safe, hinge: CGRect(x: 0, y: r.size.height / 2 - 10, width: r.size.width, height: 20)); return r
    }

    private var folder: URL? {
        ProcessInfo.processInfo.environment["PARLOR_SKIN_SHEETS"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }
    private let aspects: [String: CGFloat] = ["gb": 10.0 / 9, "gbc": 10.0 / 9, "gg": 10.0 / 9, "gba": 1.5, "lynx": 160.0 / 102, "psp": 480.0 / 272, "nds": 256.0 / 384]

    private func render(_ skin: Skin, system: String, room: Room, arranged: Bool = true) -> UIImage? {
        let ds = system == "nds"
        let layoutAndGeometry: (SkinLayout, SkinGeometry)?
        if arranged {
            layoutAndGeometry = SkinStage.stageLayout(skin: skin, size: room.size, safe: room.safe, hinge: room.hinge, dualScreen: ds)
        } else {   // how the player chose a layout before foldables were handled
            let o: SkinOrientation = room.size.width > room.size.height ? .landscape : .portrait
            layoutAndGeometry = skin.layout(device: min(room.size.width, room.size.height) >= 600 ? .pad : .phone, orientation: o)
                .map { ($0, SkinGeometry(layout: $0, container: room.size, safeInsets: room.safe)) }
        }
        guard let (layout, g) = layoutAndGeometry else { return nil }
        let controls = layout.resolve(in: g)
        let rects = layout.screenRects(in: g).map(\.rect)
        let own = ds ? rects.dropFirst().reduce(rects[0]) { $0.union($1) } : rects[0]
        let box = SkinPictureRegion.rect(layout: layout, geometry: g, container: room.size, safe: room.safe, controls: controls, skinScreen: own)
        let format = UIGraphicsImageRendererFormat(); format.scale = 2; format.opaque = true
        return UIGraphicsImageRenderer(size: room.size, format: format).image { context in
            let cg = context.cgContext, all = CGRect(origin: .zero, size: room.size)
            let top = RGBA.ui(layout.background.color, fallback: .black)
            top.setFill(); cg.fill(all)
            if let second = layout.background.color2.flatMap({ RGBA(hex: $0)?.ui }),
               let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [top.cgColor, second.cgColor] as CFArray, locations: [0, 1]) {
                cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: room.size.height), options: [])
            }
            if let decor = layout.decor { SkinRenderer.draw(decor: decor, geometry: g, in: cg) }
            let split = ds ? SkinStage.regions(layout: layout, rects: rects, in: box) : nil
            UIColor(red: 0.03, green: 0.02, blue: 0.08, alpha: 1).setFill()
            // As in the player: the shell shows around a single picture, and each of two separate screens keeps its dark surround.
            let shell = SkinPictureRegion.showsShell(layout: layout, region: box, container: room.size, safe: room.safe)
            for surround in split == nil ? (shell ? [] : [box]) : rects { cg.fill(surround) }
            let pictures: [CGRect]
            if let regions = split {
                pictures = regions.map { $0.rect(frameWidth: 256, frameHeight: 384, view: box.size).offsetBy(dx: box.minX, dy: box.minY) }
            } else {
                var aspect = aspects[system] ?? 4.0 / 3
                if ds, DSScreens.useSideBySide(.auto, viewSize: box.size) { aspect = 512.0 / 192 }
                var w = box.width, h = w / aspect
                if h > box.height { h = box.height; w = h * aspect }
                pictures = [CGRect(x: box.midX - w / 2, y: box.width < box.height * aspect && room.size.height > room.size.width ? box.minY : box.midY - h / 2, width: w, height: h)]
            }
            for p in pictures {   // stand-in for the game picture
                UIColor(red: 0.12, green: 0.2, blue: 0.42, alpha: 1).setFill(); cg.fill(p)
                UIColor(red: 0.17, green: 0.45, blue: 0.4, alpha: 1).setFill(); cg.fill(CGRect(x: p.minX, y: p.maxY - p.height * 0.3, width: p.width, height: p.height * 0.3))
                UIColor(white: 1, alpha: 0.5).setStroke(); cg.stroke(p.insetBy(dx: 0.5, dy: 0.5))
            }
            SkinRenderer.draw(controls: controls, output: TouchOutput(), alpha: TouchSettings().opacity, in: cg)
            if let hinge = room.hinge {
                UIColor(red: 1, green: 0.2, blue: 0.6, alpha: 0.8).setStroke(); cg.setLineDash(phase: 0, lengths: [6, 5])
                cg.stroke(CGRect(x: -2, y: hinge.minY, width: hinge.width + 4, height: hinge.height))
            }
        }
    }

    /// Pictures side by side with a caption each.
    private func sheet(_ items: [(String, UIImage)], columns: Int, name: String) throws {
        guard let folder, !items.isEmpty else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let cell = items.map(\.1.size).reduce(CGSize.zero) { CGSize(width: max($0.width, $1.width), height: max($0.height, $1.height)) }
        let rows = (items.count + columns - 1) / columns
        let size = CGSize(width: (cell.width + 16) * CGFloat(columns) + 16, height: (cell.height + 40) * CGFloat(rows) + 16)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(white: 0.5, alpha: 1).setFill(); context.fill(CGRect(origin: .zero, size: size))
            for (i, item) in items.enumerated() {
                let x = 16 + CGFloat(i % columns) * (cell.width + 16), y = 16 + CGFloat(i / columns) * (cell.height + 40)
                (item.0 as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 18), .foregroundColor: UIColor.black])
                item.1.draw(in: CGRect(x: x, y: y + 26, width: item.1.size.width, height: item.1.size.height))
            }
        }
        try XCTUnwrap(image.pngData()).write(to: folder.appendingPathComponent(name + ".png"))
    }

    private let systems = ["nes", "snes", "n64", "psx", "psp", "genesis", "sms", "sg1000", "gg", "atari2600", "atari800", "atari7800", "atari5200", "lynx", "gb", "gbc", "gba", "nds", "pce", "chip8", "uzebox", "supergrafx", "ngpc", "wswan", "vb", "pokemini", "jaguar", "flash"]
    private func before(_ system: String) -> Skin { BuiltInSkins.skins(for: system).first { $0.id.hasPrefix("parlor.slate.") }! }

    func testEverySystemOnAPhone() throws {
        for room in [phone, phoneWide] {
            var old: [(String, UIImage)] = [], new: [(String, UIImage)] = []
            for s in systems {
                old.append((s, try XCTUnwrap(render(before(s), system: s, room: room, arranged: false))))
                new.append((s, try XCTUnwrap(render(try XCTUnwrap(BuiltInSkins.defaultSkin(for: s)), system: s, room: room))))
            }
            let columns = room.size.width > room.size.height ? 4 : 8
            try sheet(old, columns: columns, name: "before-\(room.name)")
            try sheet(new, columns: columns, name: "after-\(room.name)")
        }
        let three = try XCTUnwrap(BuiltInSkins.skin(id: "parlor.classic.genesis3"))
        try sheet([("genesis 3-button", try XCTUnwrap(render(three, system: "genesis", room: phone)))], columns: 1, name: "after-genesis3")
    }

    func testFoldableRooms() throws {
        for room in [folded, foldedWide, openTall, openWide, half] {
            var old: [(String, UIImage)] = [], new: [(String, UIImage)] = []
            for s in ["nes", "snes", "n64", "psx", "psp", "genesis", "gba", "nds"] {
                old.append((s, try XCTUnwrap(render(before(s), system: s, room: room, arranged: false))))
                new.append((s, try XCTUnwrap(render(try XCTUnwrap(BuiltInSkins.defaultSkin(for: s)), system: s, room: room))))
            }
            try sheet(old, columns: 4, name: "before-\(room.name)")
            try sheet(new, columns: 4, name: "after-\(room.name)")
        }
    }

    func testPickerThumbnailsRender() {
        for skin in BuiltInSkins.all { XCTAssertNotNil(SkinRenderer.preview(skin: skin, orientation: .portrait, size: CGSize(width: 54, height: 117)), skin.id) }
    }
}
