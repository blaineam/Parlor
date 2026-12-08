// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest

final class SkinTests: XCTestCase {
    func testBuiltInsCoverWave1TouchSystems() {
        for s in ["nes", "snes", "gb", "gbc", "gba", "psx", "pce", "atari2600"] {
            XCTAssertGreaterThanOrEqual(BuiltInSkins.skins(for: s).count, 3, s)
        }
        XCTAssertEqual(Set(BuiltInSkins.palettes.map(\.name)).count, 3)
    }

    func testBuiltInsHaveNoYellowOrBrandMarks() {
        func hue(_ h: String) -> Double? {
            guard let c = RGBA(hex: h) else { return nil }
            let mx = max(c.r, c.g, c.b), mn = min(c.r, c.g, c.b)
            guard mx - mn > 0.2 else { return nil }
            var hh: Double
            if mx == c.r { hh = (c.g - c.b) / (mx - mn) } else if mx == c.g { hh = 2 + (c.b - c.r) / (mx - mn) } else { hh = 4 + (c.r - c.g) / (mx - mn) }
            hh *= 60; if hh < 0 { hh += 360 }
            return hh
        }
        for skin in BuiltInSkins.all {
            for l in skin.layouts {
                var colors = [l.background.color] + [l.background.color2].compactMap { $0 }
                for c in l.controls { colors += [c.style.fill, c.style.pressedFill, c.style.text] + [c.style.stroke, c.style.captionColor].compactMap { $0 } }
                for d in l.decor ?? [] { colors += [d.fill] + [d.fill2, d.stroke].compactMap { $0 } }
                for c in colors { if let h = hue(c) { XCTAssertFalse((40...70).contains(h), "\(skin.id) uses yellow/gold \(c)") } }
                for c in l.controls { XCTAssertFalse((c.style.label ?? "").lowercased().contains("nintendo")) }
            }
        }
    }

    func testBuiltInLayoutsAreSane() {
        for skin in BuiltInSkins.all {
            XCTAssertEqual(skin.layouts.count, 4)
            for l in skin.layouts {
                let m = CGRect(x: 0, y: 0, width: l.mappingSize.w, height: l.mappingSize.h)
                XCTAssertTrue(l.screens.count == 1)
                XCTAssertTrue(m.contains(l.screens[0].frame.cg), "\(skin.id) \(l.orientation) screen outside mapping")
                var ids = Set<String>()
                for c in l.controls {
                    XCTAssertTrue(ids.insert(c.id).inserted, "duplicate id \(c.id)")
                    XCTAssertTrue(m.insetBy(dx: -1, dy: -1).contains(c.frame.cg), "\(skin.id) \(l.device) \(l.orientation) \(c.id) outside mapping \(c.frame)")
                    XCTAssertFalse(c.frame.cg.intersects(l.screens[0].frame.cg.insetBy(dx: 2, dy: 2)) && c.id != "menu" && c.id != "ff" && l.orientation == .landscape, "\(c.id) covers the screen")
                }
                // Controls must not overlap each other (so a thumb never triggers two by accident).
                for (i, a) in l.controls.enumerated() { for b in l.controls[(i + 1)...] where a.anchor == b.anchor || true {
                    let overlap: Bool
                    if a.shape == .circle && b.shape == .circle {
                        overlap = hypot(a.frame.cg.midX - b.frame.cg.midX, a.frame.cg.midY - b.frame.cg.midY) < (a.frame.w + b.frame.w) / 2
                    } else { overlap = a.frame.cg.intersects(b.frame.cg) }
                    XCTAssertFalse(overlap, "\(skin.id) \(l.device) \(l.orientation): \(a.id) overlaps \(b.id)")
                } }
                // Every pad button the system needs is reachable.
                let pads = Set(l.controls.flatMap(\.inputs).compactMap { i -> PadID? in if case .pad(let p) = i { p } else { nil } })
                // The Pokemon Mini has no Start button (its Select is the Power key), so there the buttons are B and Select.
                XCTAssertTrue(pads.isSuperset(of: skin.systems == ["pokemini"] ? [.b, .select] : [.b, .start]), skin.id)
                XCTAssertTrue(l.controls.contains { $0.kind == .dpad })
                XCTAssertTrue(l.controls.contains { $0.inputs.contains(.action(.menu)) }, "menu reachable on touch")
            }
        }
    }

    func testSkinJSONRoundTrip() throws {
        for s in BuiltInSkins.all.prefix(4) {
            let back = try Skin.decode(s.encoded())
            XCTAssertEqual(back, s)
        }
    }

    func testLayoutSelectionFallsBack() {
        let s = BuiltInSkins.skin(id: "parlor.slate.fourButton")!
        XCTAssertEqual(s.layout(device: .pad, orientation: .landscape)?.device, .pad)
        var phoneOnly = s; phoneOnly.layouts = s.layouts.filter { $0.device == .phone }
        XCTAssertEqual(phoneOnly.layout(device: .pad, orientation: .portrait)?.orientation, .portrait)
    }

    func testGeometrySafeAreaAndAnchors() {
        let l = BuiltInSkins.skin(id: "parlor.slate.fourButton")!.layout(device: .phone, orientation: .landscape)!
        // iPhone-like landscape: 874x402 with notch inset on the left and home bar at the bottom.
        let geo = SkinGeometry(layout: l, container: CGSize(width: 874, height: 402), safeInsets: SkinInsets(top: 0, left: 62, bottom: 21, right: 62))
        XCTAssertEqual(geo.fitRect, CGRect(x: 62, y: 0, width: 750, height: 381))
        XCTAssertEqual(geo.scale, min(750 / 844, 381 / 390), accuracy: 1e-9)
        let dpad = l.controls.first { $0.id == "dpad" }!
        let r = geo.rect(dpad.frame, anchor: dpad.anchor)
        XCTAssertGreaterThanOrEqual(r.minX, 62, "leading-anchored controls sit inside the safe area")
        let start = l.controls.first { $0.id == "start" }!
        XCTAssertLessThanOrEqual(geo.rect(start.frame, anchor: start.anchor).maxX, 812 + 0.001)
        // Full-screen fit ignores insets.
        var fs = l; fs.fit = .fullScreen
        XCTAssertEqual(SkinGeometry(layout: fs, container: CGSize(width: 874, height: 402), safeInsets: SkinInsets(top: 0, left: 62, bottom: 21, right: 62)).fitRect, CGRect(x: 0, y: 0, width: 874, height: 402))
    }

    func testPortraitControlsAnchorToBottomAndScreenToTop() {
        let l = BuiltInSkins.skin(id: "parlor.slate.twoButton")!.layout(device: .phone, orientation: .portrait)!
        let geo = SkinGeometry(layout: l, container: CGSize(width: 375, height: 667), safeInsets: SkinInsets(top: 20, left: 0, bottom: 0, right: 0))
        let screen = l.screenRects(in: geo)[0].rect
        XCTAssertEqual(screen.minY, 20 + 60 * geo.scale, accuracy: 0.01)
        let sel = l.controls.first { $0.id == "select" }!
        XCTAssertEqual(geo.rect(sel.frame, anchor: sel.anchor).maxY, 667 - (844 - (844 - 72 + 34)) * geo.scale, accuracy: 0.01)
        XCTAssertLessThan(screen.maxY, l.resolve(in: geo).first { $0.control.id == "dpad" }!.frame.minY, "screen never overlaps controls on a short phone")
    }

    func testControlScaleGrowsAboutCentre() {
        let l = BuiltInSkins.skin(id: "parlor.slate.twoButton")!.layout(device: .phone, orientation: .portrait)!
        let geo = SkinGeometry(layout: l, container: CGSize(width: 390, height: 844), safeInsets: .zero)
        let a = l.resolve(in: geo)[3], b = l.resolve(in: geo, controlScale: 1.2)[3]
        XCTAssertEqual(b.frame.midX, a.frame.midX, accuracy: 0.001)
        XCTAssertEqual(b.frame.width, a.frame.width * 1.2, accuracy: 0.001)
    }

    func testDualScreenModel() throws {
        var l = BuiltInSkins.skin(id: "parlor.slate.twoButton")!.layout(device: .phone, orientation: .portrait)!
        l.screens = [SkinScreen(index: 0, frame: SkinRect(x: 45, y: 40, w: 300, h: 225), source: SkinRect(x: 0, y: 0, w: 1, h: 0.5)),
                     SkinScreen(index: 1, frame: SkinRect(x: 45, y: 270, w: 300, h: 225), source: SkinRect(x: 0, y: 0.5, w: 1, h: 0.5))]
        var s = BuiltInSkins.skin(id: "parlor.slate.twoButton")!; s.layouts = [l]; s.id = "test.ds"
        let back = try Skin.decode(s.encoded())
        XCTAssertEqual(back.layouts[0].screens.count, 2)
        XCTAssertEqual(back.layouts[0].screens[1].source?.y, 0.5)
    }

    func testColorParsing() {
        XCTAssertEqual(RGBA(hex: "#FF0000"), RGBA(r: 1, g: 0, b: 0, a: 1))
        XCTAssertEqual(RGBA(hex: "00000080")?.a ?? 0, 128.0 / 255, accuracy: 1e-9)
        XCTAssertNil(RGBA(hex: "nope"))
    }

    func testUnknownInputRejected() {
        XCTAssertThrowsError(try JSONDecoder().decode([SkinInput].self, from: Data(#"["a","warp"]"#.utf8)))
        XCTAssertEqual(try JSONDecoder().decode([SkinInput].self, from: Data(#"["a","quickSave","menu"]"#.utf8)), [.pad(.a), .action(.saveState), .action(.menu)])
    }
}
