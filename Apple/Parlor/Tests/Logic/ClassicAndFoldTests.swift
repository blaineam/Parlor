// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest

/// The classic per-system skins, the foldable arrangements and the split DS picture.
final class ClassicAndFoldTests: XCTestCase {
    private let systems = ["nes", "snes", "n64", "psx", "psp", "genesis", "sms", "sg1000", "gg", "atari2600", "atari800", "atari7800", "atari5200", "lynx", "gb", "gbc", "gba", "nds", "pce", "chip8", "uzebox", "supergrafx", "ngpc", "wswan", "vb", "pokemini", "jaguar", "flash"]

    // iPhone Duo, in points (the simulator's 1398x2034 and 2007x2853 displays at 3x).
    private let folded = CGSize(width: 466, height: 678)
    private let openTall = CGSize(width: 669, height: 951)
    private let openWide = CGSize(width: 951, height: 669)
    private let safe = SkinInsets(top: 24, left: 0, bottom: 20, right: 0)

    private func hinge(_ canvas: CGSize) -> CGRect { CGRect(x: 0, y: canvas.height / 2 - 10, width: canvas.width, height: 20) }
    private func classic(_ system: String) -> Skin { BuiltInSkins.defaultSkin(for: system)! }
    private func pads(_ l: SkinLayout) -> Set<PadID> {
        Set(l.controls.flatMap(\.inputs).compactMap { i -> PadID? in if case .pad(let p) = i { p } else { nil } })
    }
    private func overlaps(_ a: SkinControl, _ b: SkinControl) -> Bool {
        if a.shape == .circle && b.shape == .circle {
            return hypot(a.frame.cg.midX - b.frame.cg.midX, a.frame.cg.midY - b.frame.cg.midY) < (a.frame.w + b.frame.w) / 2 - 0.5
        }
        return a.frame.cg.insetBy(dx: 0.5, dy: 0.5).intersects(b.frame.cg)
    }
    private func assertClean(_ l: SkinLayout, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        let bounds = CGRect(x: 0, y: 0, width: l.mappingSize.w, height: l.mappingSize.h).insetBy(dx: -1, dy: -1)
        for (i, a) in l.controls.enumerated() {
            XCTAssertTrue(bounds.contains(a.frame.cg), "\(what): \(a.id) off the canvas \(a.frame)", file: file, line: line)
            for b in l.controls[(i + 1)...] { XCTAssertFalse(overlaps(a, b), "\(what): \(a.id) overlaps \(b.id) \(a.frame) \(b.frame)", file: file, line: line) }
        }
    }

    func testEverySystemDefaultsToItsOwnClassicSkin() {
        for s in systems {
            let skin = classic(s)
            XCTAssertTrue(skin.id.hasPrefix("parlor.classic."), s)
            XCTAssertEqual(skin.layouts.count, 4)
            XCTAssertEqual(skin.systems, [s])
        }
        // Distinct from one another: no two share shell colour and button arrangement.
        var seen = Set<String>()
        for s in systems {
            let l = classic(s).layout(device: .phone, orientation: .portrait)!
            let key = l.background.color + l.controls.map { "\($0.id):\(Int($0.frame.x)),\(Int($0.frame.y))" }.sorted().joined()
            XCTAssertTrue(seen.insert(key).inserted, "\(s) looks like another system")
        }
    }

    func testPaletteSkinIdsAreStableSoSavedChoicesResolve() {
        for p in ["slate", "paper", "lagoon"] {
            for f in ["twoButton", "fourButton", "shoulders", "dualStick", "pce", "atari2600", "atari7800", "lynx", "genesis6", "genesis3", "master", "n64", "psp", "nds"] {
                XCTAssertNotNil(BuiltInSkins.skin(id: "parlor.\(p).\(f)"), "parlor.\(p).\(f)")
            }
        }
    }

    func testClassicTouchAreasStayComfortable() {
        for c in BuiltInSkins.Classic.allCases {
            for l in BuiltInSkins.classic(c).layouts {
                let small = SkinEditing.audit(l).filter { $0.kind == .smallTarget }
                XCTAssertTrue(small.isEmpty, "\(c) \(l.device) \(l.orientation): \(small.map(\.controlID))")
                assertClean(l, "\(c) \(l.device) \(l.orientation)")
            }
        }
    }

    func testPortraitShellNeverReachesThePicture() throws {
        for c in BuiltInSkins.Classic.allCases {
            for l in BuiltInSkins.classic(c).layouts where l.orientation == .portrait {
                let size = CGSize(width: l.mappingSize.w, height: l.mappingSize.h)
                let g = SkinGeometry(layout: l, container: size, safeInsets: .zero)
                let controls = l.resolve(in: g)
                let picture = SkinPictureRegion.rect(layout: l, geometry: g, container: size, safe: .zero, controls: controls, skinScreen: l.screenRects(in: g)[0].rect)
                XCTAssertLessThanOrEqual(picture.maxY, try XCTUnwrap(l.pictureLimit) + 0.5, "\(c)")
                for k in controls where k.control.id != "menu" && k.control.id != "ff" { XCTAssertFalse(picture.intersects(k.frame), "\(c) \(k.control.id)") }
            }
        }
    }

    func testPCEngineButtonOneIsOnTheRight() {
        // RetroPad A is button I: the right-hand button, as on the pad.
        for skin in BuiltInSkins.skins(for: "pce") {
            let l = skin.layout(device: .phone, orientation: .portrait)!
            let a = l.controls.first { $0.inputs == [.pad(.a)] }!, b = l.controls.first { $0.inputs == [.pad(.b)] }!
            XCTAssertEqual(a.style.label, "Ⅰ", skin.id); XCTAssertEqual(b.style.label, "Ⅱ", skin.id)
            XCTAssertGreaterThan(a.frame.x, b.frame.x, skin.id)
        }
    }

    func testN64CButtonsAreDigitalRightStick() {
        let l = classic("n64").layout(device: .phone, orientation: .portrait)!
        let g = SkinGeometry(layout: l, container: CGSize(width: 390, height: 844), safeInsets: .zero)
        let router = TouchRouter(); router.setControls(l.resolve(in: g))
        let c = router.controls.first { $0.control.id == "rstick" }!
        let up = router.update(touches: [1: CGPoint(x: c.frame.midX, y: c.frame.minY + c.frame.height * 0.18)])
        XCTAssertEqual(up.ry, -32767); XCTAssertEqual(up.rx, 0); XCTAssertEqual(up.mask, 0)
    }

    func testSlantedButtonsAreHitWhereTheyAreDrawn() {
        var c = SkinControl(id: "p", inputs: [.pad(.start)], frame: SkinRect(x: 100, y: 100, w: 80, h: 20), shape: .capsule)
        c.angle = -30
        let layout = SkinLayout(device: .phone, orientation: .portrait, mappingSize: SkinSize(w: 390, h: 844), screens: [], controls: [c])
        let router = TouchRouter()
        router.setControls(layout.resolve(in: SkinGeometry(layout: layout, container: CGSize(width: 390, height: 844), safeInsets: .zero)))
        // The right end rises: 35 along the slant from the centre is up and to the right.
        let along = CGPoint(x: 170.3, y: 92.5)
        XCTAssertNotNil(router.control(at: along))
        XCTAssertNil(router.control(at: CGPoint(x: 140 + 35, y: 110)))
    }

    func testClassicSkinsRoundTripAndShare() throws {
        for c in BuiltInSkins.Classic.allCases {
            var skin = BuiltInSkins.classic(c)
            XCTAssertEqual(try Skin.decode(skin.encoded()), skin)
            skin.id = "user.copy"
            let back = try SkinArchive.unpack(SkinArchive.pack(skin: skin, assets: [:])).skin
            XCTAssertEqual(back.layouts, skin.layouts, "a customised copy keeps its shell")
        }
    }

    func testBadShellShapesAreRefused() {
        var skin = BuiltInSkins.classic(.nes); skin.id = "user.bad"
        skin.layouts[0].decor = [SkinDecor(frame: SkinRect(x: 0, y: 0, w: 10, h: 10), fill: "nonsense")]
        XCTAssertThrowsError(try SkinValidator.validate(skin, assets: [:]))
        skin.layouts[0].decor = Array(repeating: SkinDecor(frame: SkinRect(x: 0, y: 0, w: 10, h: 10), fill: "#000000"), count: SkinLimits.decor + 1)
        XCTAssertThrowsError(try SkinValidator.validate(skin, assets: [:]))
    }

    // MARK: foldables

    func testOrdinaryPhonesAndIPadsKeepTheirLayouts() {
        let skin = classic("snes")
        for size in [CGSize(width: 375, height: 667), CGSize(width: 402, height: 874), CGSize(width: 874, height: 402), CGSize(width: 440, height: 956),
                     CGSize(width: 956, height: 440), CGSize(width: 744, height: 1133), CGSize(width: 1133, height: 744), CGSize(width: 1032, height: 1376)] {
            XCTAssertNil(SkinArranger.arrange(skin: skin, canvas: size, safe: .zero, hinge: nil, dualScreen: false), "\(size)")
        }
        for size in [folded, openTall, openWide] { XCTAssertTrue(SkinArranger.isCompactSquare(size), "\(size)") }
    }

    func testEveryBuiltInFitsTheDuoFoldedAndUnfolded() throws {
        for skin in BuiltInSkins.all {
            let needed = pads(skin.layout(device: .phone, orientation: .portrait)!)
            for size in [folded, CGSize(width: 678, height: 466), openTall, openWide] {
                let what = "\(skin.id) \(Int(size.width))x\(Int(size.height))"
                let l = try XCTUnwrap(SkinArranger.arrange(skin: skin, canvas: size, safe: safe, hinge: nil, dualScreen: skin.systems == ["nds"]), what)
                XCTAssertEqual(l.mappingSize, SkinSize(w: size.width, h: size.height))
                XCTAssertTrue(pads(l).isSuperset(of: needed), what)
                assertClean(l, what)
                guard size.width < size.height else { continue }
                let g = SkinGeometry(layout: l, container: size, safeInsets: safe)
                let controls = l.resolve(in: g)
                let picture = SkinPictureRegion.rect(layout: l, geometry: g, container: size, safe: safe, controls: controls, skinScreen: l.screenRects(in: g)[0].rect)
                XCTAssertGreaterThan(picture.height, size.height * 0.3, "\(what): the picture is small")
                for k in controls where k.control.id != "menu" && k.control.id != "ff" { XCTAssertFalse(picture.intersects(k.frame), "\(what) \(k.control.id) over the picture") }
            }
        }
    }

    func testHalfOpenPutsTheGameAboveTheFoldAndThePadBelow() throws {
        let h = hinge(openTall)
        for skin in BuiltInSkins.all {
            let ds = skin.systems == ["nds"]
            let l = try XCTUnwrap(SkinArranger.arrange(skin: skin, canvas: openTall, safe: safe, hinge: h, dualScreen: ds), skin.id)
            XCTAssertEqual(l.pinnedPicture, true)
            for c in l.controls {
                XCTAssertGreaterThanOrEqual(c.frame.y, h.maxY, "\(skin.id) \(c.id) is on or above the fold")
                XCTAssertLessThanOrEqual(c.frame.y + c.frame.h, openTall.height - safe.bottom + 1, "\(skin.id) \(c.id)")
            }
            assertClean(l, "\(skin.id) half open")
            XCTAssertLessThanOrEqual(l.screens[0].frame.cg.maxY, h.minY + 0.5, skin.id)
            if ds {
                XCTAssertEqual(l.screens.count, 2)
                let lower = l.screens[1].frame.cg
                XCTAssertGreaterThanOrEqual(lower.minY, h.maxY, skin.id)
                XCTAssertGreaterThan(lower.width, 200, "\(skin.id) touch screen too small")
                for c in l.controls { XCTAssertFalse(c.frame.cg.intersects(lower), "\(skin.id) \(c.id) covers the touch screen") }
            } else {
                XCTAssertEqual(l.screens.count, 1)
            }
        }
    }

    func testImportedSkinGoesBelowTheFoldAndArtSkinsAreLeftAlone() throws {
        var own = BuiltInSkins.skin(id: "parlor.slate.fourButton")!; own.origin = .installed; own.id = "user.x"
        let h = hinge(openTall)
        let l = try XCTUnwrap(SkinArranger.arrange(skin: own, canvas: openTall, safe: safe, hinge: h, dualScreen: false))
        XCTAssertTrue(l.controls.allSatisfy { $0.frame.y >= h.maxY })
        XCTAssertNil(SkinArranger.arrange(skin: own, canvas: openWide, safe: safe, hinge: nil, dualScreen: false), "flat, it keeps its own layout")
        for i in own.layouts.indices { own.layouts[i].background.asset = "art.png" }
        XCTAssertNil(SkinArranger.arrange(skin: own, canvas: openTall, safe: safe, hinge: h, dualScreen: false))
    }

    func testHeldLikeABookNothingSitsOnTheHinge() throws {
        let h = CGRect(x: openWide.width / 2 - 10, y: 0, width: 20, height: openWide.height)
        for skin in BuiltInSkins.all {
            let l = try XCTUnwrap(SkinArranger.arrange(skin: skin, canvas: openWide, safe: safe, hinge: h, dualScreen: false), skin.id)
            for c in l.controls { XCTAssertFalse(c.frame.cg.intersects(h), "\(skin.id) \(c.id) on the hinge") }
        }
    }

    func testBookPutsThePictureOnOnePageAndNeverAcrossTheCrease() throws {
        let h = CGRect(x: openWide.width / 2 - 20, y: 0, width: 40, height: openWide.height)
        for skin in BuiltInSkins.all {
            let ds = skin.systems == ["nds"]
            let needed = pads(skin.layout(device: .phone, orientation: .portrait)!)
            let l = try XCTUnwrap(SkinArranger.arrange(skin: skin, canvas: openWide, safe: safe, hinge: h, dualScreen: ds), skin.id)
            XCTAssertTrue(pads(l).isSuperset(of: needed), skin.id)
            assertClean(l, skin.id)
            XCTAssertEqual(l.screens.count, ds ? 2 : 1, skin.id)
            for s in l.screens {
                XCTAssertFalse(s.frame.cg.intersects(h), "\(skin.id) screen \(s.index) across the crease")
                for c in l.controls where c.id != "menu" && c.id != "ff" { XCTAssertFalse(s.frame.cg.intersects(c.frame.cg), "\(skin.id) \(c.id) over the picture") }
            }
            if ds { XCTAssertLessThan(l.screens[0].frame.cg.maxX, h.minX); XCTAssertGreaterThan(l.screens[1].frame.cg.minX, h.maxX) }
            let g = SkinGeometry(layout: l, container: openWide, safeInsets: safe)
            let picture = SkinPictureRegion.rect(layout: l, geometry: g, container: openWide, safe: safe, controls: l.resolve(in: g), skinScreen: l.screenRects(in: g)[0].rect)
            XCTAssertFalse(picture.intersects(h), "\(skin.id) picture across the crease")
        }
    }

    func testUnfoldedUprightDSStacksItsScreensInTheRoom() throws {
        let skin = classic("nds")
        let l = try XCTUnwrap(SkinArranger.arrange(skin: skin, canvas: openTall, safe: safe, hinge: nil, dualScreen: true))
        assertClean(l, "nds tall")
        let box = try XCTUnwrap(l.screens.first).frame
        XCTAssertGreaterThan(box.h, box.w, "a tall box, so the two screens stack"); XCTAssertEqual(l.pinnedPicture, true)
    }

    // MARK: split DS picture

    func testSplitScreensMapTouchesToTheLowerScreenOnly() throws {
        let view = CGSize(width: 600, height: 900)
        let regions = [ScreenRegion(source: CGRect(x: 0, y: 0, width: 1, height: 0.5), dest: CGRect(x: 0, y: 0, width: 1, height: 0.5)),
                       ScreenRegion(source: CGRect(x: 0, y: 0.5, width: 1, height: 0.5), dest: CGRect(x: 0.25, y: 0.6, width: 0.5, height: 0.25))]
        let lower = regions[1].rect(frameWidth: 256, frameHeight: 384, view: view)
        XCTAssertEqual(lower.width / lower.height, 256.0 / 192.0, accuracy: 0.001)
        let middle = try XCTUnwrap(ScreenRegion.framePoint(CGPoint(x: lower.midX, y: lower.midY), regions: regions, frameWidth: 256, frameHeight: 384, view: view))
        XCTAssertEqual(middle.x, 0.5, accuracy: 0.001); XCTAssertEqual(middle.y, 0.75, accuracy: 0.001)
        XCTAssertNil(ScreenRegion.framePoint(CGPoint(x: 300, y: 200), regions: regions, frameWidth: 256, frameHeight: 384, view: view), "the upper screen is not touch")
        let off = try XCTUnwrap(ScreenRegion.framePoint(CGPoint(x: 0, y: 899), regions: regions, frameWidth: 256, frameHeight: 384, view: view))
        XCTAssertEqual(off.x, 0, accuracy: 0.001); XCTAssertEqual(off.y, 1, accuracy: 0.001)
        let back = try XCTUnwrap(ScreenRegion.viewPoint(frame: middle, regions: regions, frameWidth: 256, frameHeight: 384, view: view))
        XCTAssertEqual(back.x, lower.midX, accuracy: 0.001); XCTAssertEqual(back.y, lower.midY, accuracy: 0.001)
    }

    func testSplitScreensReadAFrameThatIsStillSideBySide() {
        let bottom = ScreenRegion(source: CGRect(x: 0, y: 0.5, width: 1, height: 0.5), dest: CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertEqual(bottom.source(frameWidth: 512, frameHeight: 192), CGRect(x: 0.5, y: 0, width: 0.5, height: 1))
        XCTAssertEqual(bottom.source(frameWidth: 256, frameHeight: 384), bottom.source)
    }

    func testTheLibraryGivesTheShelvesTheWholeUprightInnerScreen() {
        XCTAssertFalse(LibraryRoom.usesSidebar(folded, regularWidth: false))
        XCTAssertFalse(LibraryRoom.usesSidebar(openTall, regularWidth: true))
        XCTAssertTrue(LibraryRoom.usesSidebar(openWide, regularWidth: true))
        // Ordinary devices keep what they had.
        XCTAssertFalse(LibraryRoom.usesSidebar(CGSize(width: 402, height: 874), regularWidth: false))
        XCTAssertTrue(LibraryRoom.usesSidebar(CGSize(width: 956, height: 440), regularWidth: true))
        XCTAssertTrue(LibraryRoom.usesSidebar(CGSize(width: 744, height: 1133), regularWidth: true))
        XCTAssertTrue(LibraryRoom.usesSidebar(CGSize(width: 1366, height: 1024), regularWidth: true))
        XCTAssertTrue(LibraryRoom.usesSidebar(.zero, regularWidth: true), "before the first measurement the size class decides")
    }

    /// A tall sideways room brings the stick systems' D-pad and face buttons down to the thumbs.
    func testUnfoldedSidewaysStickControlsComeWithinThumbReach() throws {
        for system in ["n64", "psx", "psp"] {
            let layout = try XCTUnwrap(SkinArranger.arrange(skin: classic(system), canvas: openWide, safe: safe, hinge: nil, dualScreen: false), system)
            let dpad = try XCTUnwrap(layout.controls.first { $0.id == "dpad" }, system)
            XCTAssertGreaterThan(dpad.frame.y + dpad.frame.h / 2, layout.mappingSize.h / 2, system)
        }
    }
}
