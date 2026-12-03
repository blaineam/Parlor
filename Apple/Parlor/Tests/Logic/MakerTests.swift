// SPDX-License-Identifier: AGPL-3.0-or-later
import ImageIO
import UniformTypeIdentifiers
import XCTest

final class MakerTests: XCTestCase {
    private func template(_ f: MakerFamily = .fourButton) -> Skin { MakerTemplates.make(f, id: "user.test", name: "Test") }

    static func png(width: Int, height: Int) -> Data {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let out = NSMutableData()
        let d = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(d, ctx.makeImage()!, nil); CGImageDestinationFinalize(d)
        return out as Data
    }
    private func withAsset(_ s: Skin, _ name: String = "bg.png") -> Skin {
        var s = s; s.layouts[0].background.asset = name; return s
    }

    // MARK: Templates and validation

    func testEveryTemplateValidatesAndHasItsSystems() throws {
        for f in MakerFamily.allCases where f != .blank {
            let s = template(f)
            XCTAssertEqual(s.systems, f.systems.isEmpty ? ["nes"] : f.systems)
            XCTAssertEqual(s.layouts.count, 4, f.rawValue)
            _ = try SkinValidator.validate(s, assets: [:])
            for l in s.layouts {
                let m = CGRect(x: 0, y: 0, width: l.mappingSize.w, height: l.mappingSize.h)
                for c in l.controls { XCTAssertTrue(m.insetBy(dx: -1, dy: -1).contains(c.frame.cg), "\(f) \(l.orientation) \(c.id) outside") }
                for sc in l.screens { XCTAssertTrue(m.contains(sc.frame.cg), "\(f) screen outside") }
            }
        }
        _ = try SkinValidator.validate(template(.blank), assets: [:]).layouts.count
    }

    func testTemplateShapes() {
        XCTAssertEqual(template(.ds).layouts.allSatisfy { $0.screens.count == 2 && $0.screens[1].source?.y == 0.5 }, true)
        XCTAssertEqual(Set(template(.threeButton).layouts[0].controls.compactMap(\.style.label)).isSuperset(of: ["A", "B", "C"]), true)
        XCTAssertNotNil(template(.n64).layouts[0].controls.first { $0.id == "z" })
        XCTAssertNil(template(.psp).layouts[0].controls.first { $0.id == "rstick" })
    }

    func testValidatorRejectsBadSkins() {
        func rejects(_ edit: (inout Skin) -> Void, _ why: String, file: StaticString = #filePath, line: UInt = #line) {
            var s = template(); edit(&s)
            XCTAssertThrowsError(try SkinValidator.validate(s, assets: [:]), why, file: file, line: line)
        }
        rejects({ $0.format = 2 }, "future format")
        rejects({ $0.id = "../x" }, "traversal id")
        rejects({ $0.id = "" }, "empty id")
        rejects({ $0.name = "  " }, "blank name")
        rejects({ $0.systems = [] }, "no systems")
        rejects({ $0.systems = ["NES;rm"] }, "odd system")
        rejects({ $0.layouts[0].mappingSize = SkinSize(w: .nan, h: 100) }, "nan")
        rejects({ $0.layouts[0].controls[0].frame.w = .infinity }, "inf")
        rejects({ $0.layouts[0].controls[0].frame.x = 1e9 }, "far away")
        rejects({ $0.layouts[0].controls[0].style.fill = "red" }, "bad colour")
        rejects({ $0.layouts[0].controls[1].id = $0.layouts[0].controls[0].id }, "dup id")
        rejects({ $0.layouts[0].controls[0].id = "a/b" }, "slash id")
        rejects({ $0.layouts[0].controls += Array(repeating: $0.layouts[0].controls[0], count: 80) }, "too many")
        rejects({ $0.layouts[0].background.asset = "../bg.png" }, "asset traversal")
        rejects({ $0.layouts[0].background.asset = "run.sh" }, "asset ext")
        rejects({ $0.layouts[0].background.asset = "missing.png" }, "asset missing")
        rejects({ $0.layouts[1] = $0.layouts[0] }, "duplicate layout")
        rejects({ $0.layouts[0].controls[0].style.label = String(repeating: "x", count: 40) }, "long label")
    }

    // MARK: Archive

    func testPackUnpackRoundTripWithAssetIsDeterministic() throws {
        let skin = withAsset(template())
        let img = Self.png(width: 64, height: 32)
        let a = try SkinArchive.pack(skin: skin, assets: ["bg.png": img, "unused.png": img])
        let b = try SkinArchive.pack(skin: skin, assets: ["bg.png": img])
        XCTAssertEqual(a, b, "unreferenced files are dropped; output is reproducible")
        let r = try SkinArchive.unpack(a)
        XCTAssertEqual(r.skin, skin)
        XCTAssertEqual(r.assets, ["bg.png": img])
    }

    func testAllTemplatesRoundTripThroughArchive() throws {
        for f in MakerFamily.allCases {
            let s = template(f)
            XCTAssertEqual(try SkinArchive.unpack(SkinArchive.pack(skin: s, assets: [:])).skin, s, f.rawValue)
        }
    }

    func testTamperedArchiveIsRejected() throws {
        let img = Self.png(width: 8, height: 8)
        let data = try SkinArchive.pack(skin: withAsset(template()), assets: ["bg.png": img])
        // Swap the picture for a different (valid) one: manifest hash no longer matches.
        let other = Self.png(width: 9, height: 9)
        let zip = try ZipArchive(data: data)
        var files: [(String, Data)] = []
        for e in zip.entries { files.append((e.name, e.name == "bg.png" ? other : try zip.data(for: e))) }
        XCTAssertThrowsError(try SkinArchive.unpack(ZipWriter.write(files)))
    }

    func testHostileArchivesAreRefused() throws {
        let good = try SkinArchive.pack(skin: template(), assets: [:])
        let json = try template().encoded()
        // A native file with no manifest is accepted (older files), but still validated.
        XCTAssertNoThrow(try SkinArchive.unpack(ZipWriter.write([("skin.json", json)])))
        var bad = template(); bad.layouts[0].controls[0].frame.w = .nan
        XCTAssertThrowsError(try SkinArchive.unpack(ZipWriter.write([("skin.json", (try? JSONEncoder().encode(["format": 1])) ?? Data())])))
        _ = bad
        // Executable bytes dressed as a picture.
        let s = withAsset(template(), "bg.png")
        XCTAssertThrowsError(try SkinArchive.unpack(ZipWriter.write([("skin.json", try s.encoded()), ("bg.png", Data("#!/bin/sh\nrm -rf /\n".utf8))])))
        // Oversized picture dimensions.
        XCTAssertThrowsError(try SkinArchive.unpack(ZipWriter.write([("skin.json", try s.encoded()), ("bg.png", Self.png(width: 5000, height: 10))])))
        // Path traversal and nested names are never read as assets.
        let evil = ZipWriter.write([("skin.json", json), ("../evil.png", Self.png(width: 4, height: 4)), ("sub/x.png", Self.png(width: 4, height: 4))])
        XCTAssertEqual(try SkinArchive.unpack(evil).assets, [:])
        // Garbage and truncation.
        XCTAssertThrowsError(try SkinArchive.unpack(Data("not a zip".utf8)))
        XCTAssertThrowsError(try SkinArchive.unpack(good.prefix(good.count / 2)))
        // Oversized skin.json.
        XCTAssertThrowsError(try SkinArchive.unpack(ZipWriter.write([("skin.json", Data(repeating: 0x20, count: SkinLimits.skinJSONBytes + 10))])))
    }

    func testZipWriterReadsBackAndCRCMatchesKnownValue() throws {
        XCTAssertEqual(ZipWriter.crc32(Data("123456789".utf8)), 0xCBF4_3926)
        let big = Data(repeating: 0x41, count: 5000)
        let z = try ZipArchive(data: ZipWriter.write([("a.json", big), ("b.png", Data([1, 2, 3]))]))
        XCTAssertEqual(try z.data(for: z.entry(named: "a.json")!), big)
        XCTAssertEqual(try z.data(for: z.entry(named: "b.png")!), Data([1, 2, 3]))
    }

    func testDownsampleCapsSizeAndStaysValid() throws {
        let src = Self.png(width: 3000, height: 1500)
        let small = try XCTUnwrap(SkinImageTools.downsample(src, maxDimension: 800))
        try SkinValidator.validateAsset(name: "bg.jpg", data: small)
        let props = CGImageSourceCopyPropertiesAtIndex(CGImageSourceCreateWithData(small as CFData, nil)!, 0, nil) as! [CFString: Any]
        XCTAssertEqual(props[kCGImagePropertyPixelWidth] as? Int, 800)
        XCTAssertLessThan(small.count, src.count)
        XCTAssertNil(SkinImageTools.downsample(Data("junk".utf8)))
    }

    // MARK: Editing

    func testUndoRedo() {
        var u = UndoStack<Int>()
        u.record(1); u.record(2)
        XCTAssertEqual(u.undo(current: 3), 2)
        XCTAssertEqual(u.undo(current: 2), 1)
        XCTAssertNil(u.undo(current: 1))
        XCTAssertEqual(u.redo(current: 1), 2)
        u.record(9)
        XCTAssertFalse(u.canRedo, "a new edit clears redo")
    }

    func testAddDuplicateAndUniqueIDs() throws {
        var l = template(.twoButton).layouts[0]
        let id = SkinEditing.add(ControlPreset.all.first { $0.id == "a" }!, to: &l)
        XCTAssertEqual(id, "a2")
        let d = try XCTUnwrap(SkinEditing.duplicate("a2", in: &l))
        XCTAssertEqual(d, "a3")
        for p in ControlPreset.all { SkinEditing.add(p, to: &l) }
        var s = template(.twoButton); s.layouts[0] = l
        XCTAssertNoThrow(try SkinValidator.validate(s, assets: [:]))
        XCTAssertEqual(Set(l.controls.map(\.id)).count, l.controls.count)
    }

    func testSnapAndGuides() {
        let m = SkinSize(w: 390, h: 844)
        let other = SkinRect(x: 100, y: 500, w: 60, h: 60)
        let (f, g) = SkinEditing.move(SkinRect(x: 0, y: 0, w: 60, h: 60), to: CGPoint(x: 103, y: 640), others: [other], mapping: m, grid: 0, threshold: 6)
        XCTAssertEqual(f.x, 100); XCTAssertTrue(g.contains(.init(axis: .vertical, position: 100)))
        XCTAssertEqual(f.y, 640)
        let (c, g2) = SkinEditing.move(SkinRect(x: 0, y: 0, w: 60, h: 60), to: CGPoint(x: 163, y: 20), others: [], mapping: m, grid: 0, threshold: 6)
        XCTAssertEqual(c.x + 30, 195, "centres on the canvas"); XCTAssertEqual(g2.first?.position, 195)
        let (gr, _) = SkinEditing.move(SkinRect(x: 0, y: 0, w: 60, h: 60), to: CGPoint(x: 47, y: 83), others: [], mapping: m, grid: 20, threshold: 0)
        XCTAssertEqual(gr.x, 40); XCTAssertEqual(gr.y, 80)
        let (cl, _) = SkinEditing.move(SkinRect(x: 0, y: 0, w: 60, h: 60), to: CGPoint(x: -50, y: 9000), others: [], mapping: m, grid: 0, threshold: 0)
        XCTAssertEqual(cl.x, 0); XCTAssertEqual(cl.y, 784)
    }

    func testResizeKeepsSquareAndBounds() {
        let r = SkinEditing.resize(SkinRect(x: 300, y: 100, w: 50, h: 50), corner: CGPoint(x: 900, y: 140), square: true, mapping: SkinSize(w: 390, h: 844), grid: 0)
        XCTAssertEqual(r.w, r.h); XCTAssertLessThanOrEqual(r.x + r.w, 390)
    }

    func testAutoAnchor() {
        let m = SkinSize(w: 390, h: 844)
        XCTAssertEqual(SkinEditing.autoAnchor(SkinRect(x: 0, y: 700, w: 50, h: 50), mapping: m, orientation: .portrait).v, .bottom)
        XCTAssertEqual(SkinEditing.autoAnchor(SkinRect(x: 0, y: 10, w: 50, h: 50), mapping: m, orientation: .portrait).v, .top)
        let ml = SkinSize(w: 844, h: 390)
        XCTAssertEqual(SkinEditing.autoAnchor(SkinRect(x: 10, y: 100, w: 50, h: 50), mapping: ml, orientation: .landscape).h, .leading)
        XCTAssertEqual(SkinEditing.autoAnchor(SkinRect(x: 780, y: 100, w: 50, h: 50), mapping: ml, orientation: .landscape).h, .trailing)
    }

    func testAdaptScalesIntoNewMapping() throws {
        let s = template(.fourButton)
        let phone = s.layouts[0]
        let pad = SkinEditing.adapt(phone, to: SkinSize(w: 744, h: 1133), device: .pad, orientation: .portrait)
        var t = s; t.layouts = [pad]
        XCTAssertNoThrow(try SkinValidator.validate(t, assets: [:]))
        XCTAssertEqual(pad.controls.count, phone.controls.count)
    }

    func testAuditFlagsSmallTargetsContrastAndOverlap() {
        var l = template(.twoButton).layouts[0]
        XCTAssertTrue(SkinEditing.audit(l).filter { $0.kind == .lowContrast || $0.kind == .outside }.isEmpty, "built-in look is accessible")
        l.controls[0].frame.w = 20; l.controls[0].frame.h = 20; l.controls[0].hitExtend = .zero
        l.controls[0].style.label = "X"; l.controls[0].style.fill = "#FFFFFF"; l.controls[0].style.text = "#F0F0F0"
        let w = SkinEditing.audit(l).filter { $0.controlID == l.controls[0].id }.map(\.kind)
        XCTAssertTrue(w.contains(.smallTarget)); XCTAssertTrue(w.contains(.lowContrast))
        var o = template(.twoButton).layouts[0]
        o.controls[1].frame = o.controls[0].frame
        XCTAssertTrue(SkinEditing.audit(o).contains { $0.kind == .overlap })
        XCTAssertGreaterThan(SkinEditing.contrast(RGBA(hex: "#FFFFFF")!, RGBA(hex: "#000000")!, backdrop: RGBA(hex: "#000000")!), 20)
    }

    // MARK: Parity with the runtime

    /// What the player's finger does on a skin the maker produced: the same geometry and router the app runs.
    func testMakerOutputHitTestsLikeTheRuntime() {
        for f in MakerFamily.allCases {
            var skin = template(f)
            skin.layouts[0].controls.append(contentsOf: [])
            for l in skin.layouts {
                // Container deliberately a different size from the mapping, to exercise anchors and scale.
                let container = CGSize(width: l.mappingSize.w * 1.1, height: l.mappingSize.h * 0.95)
                let geo = SkinGeometry(layout: l, container: container, safeInsets: SkinInsets(top: 20, left: 0, bottom: 10, right: 0))
                let resolved = l.resolve(in: geo)
                let router = TouchRouter(); router.setControls(resolved)
                for c in resolved where c.control.kind == .button {
                    let o = router.update(touches: [1: CGPoint(x: c.frame.midX, y: c.frame.midY)])
                    var expected: UInt16 = 0; var acts: Set<HotkeyAction> = []
                    for i in c.control.inputs { switch i { case .pad(let p): expected |= p.bit; case .action(let a): acts.insert(a) } }
                    // A neighbouring control may legitimately win an overlap; the maker's own audit reports those.
                    if SkinEditing.audit(l).contains(where: { $0.kind == .overlap && ($0.controlID == c.control.id || $0.message.contains(c.control.id)) }) { continue }
                    XCTAssertEqual(o.mask, expected, "\(f) \(l.orientation) \(c.control.id)")
                    XCTAssertEqual(o.actions, acts, "\(f) \(c.control.id)")
                    _ = router.update(touches: [:])
                }
                if let d = resolved.first(where: { $0.control.kind == .dpad }) {
                    let o = router.update(touches: [1: CGPoint(x: d.frame.midX, y: d.frame.minY + d.frame.height * 0.08)])
                    XCTAssertEqual(o.mask & PadID.up.bit, PadID.up.bit, "\(f) dpad up")
                    _ = router.update(touches: [:])
                }
            }
        }
    }

    func testBackgroundGradientSurvivesEncoding() throws {
        var s = template(); s.layouts[0].background.color2 = "#102030"
        XCTAssertEqual(try Skin.decode(s.encoded()).layouts[0].background.color2, "#102030")
        s.layouts[0].background.color2 = "nope"
        XCTAssertThrowsError(try SkinValidator.validate(s, assets: [:]))
        // A file written before gradients existed still decodes.
        XCTAssertNil(try Skin.decode(template().encoded()).layouts[0].background.color2)
    }
}
