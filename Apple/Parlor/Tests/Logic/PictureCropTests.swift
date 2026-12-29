// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest

final class PictureCropTests: XCTestCase {
    // MARK: synthetic frames (BGRA)

    /// A frame of `w` x `h` with mid-grey content, optionally black bars, and an optional per-pixel noise amplitude.
    private func frame(_ w: Int, _ h: Int, left: Int = 0, top: Int = 0, right: Int = 0, bottom: Int = 0, noise: Int = 0, content: UInt8 = 120) -> [UInt8] {
        var px = [UInt8](repeating: 0, count: w * h * 4)
        var seed: UInt32 = 12345
        for y in 0..<h { for x in 0..<w {
            let i = (y * w + x) * 4
            let inside = x >= left && x < w - right && y >= top && y < h - bottom
            var v: Int = inside ? Int(content) + (x * 3 + y * 5) % 40 : 0
            if noise > 0 { seed = seed &* 1664525 &+ 1013904223; v = inside ? v : Int((seed >> 24) % UInt32(noise + 1)) }
            let b = UInt8(clamping: v)
            px[i] = b; px[i + 1] = b; px[i + 2] = b; px[i + 3] = 255
        } }
        return px
    }

    func testMeasuresBlackBars() {
        let f = frame(640, 480, left: 0, top: 60, right: 0, bottom: 60)
        let b = BorderDetector.measure(bgra: f, width: 640, height: 480)
        XCTAssertEqual(b, BorderDetector.Bands(left: 0, top: 60, right: 0, bottom: 60))
    }

    func testMeasuresAllFourSidesAndAsymmetry() {
        let f = frame(320, 240, left: 8, top: 4, right: 16, bottom: 0)
        XCTAssertEqual(BorderDetector.measure(bgra: f, width: 320, height: 240), BorderDetector.Bands(left: 8, top: 4, right: 16, bottom: 0))
    }

    func testFullFrameHasNoBands() {
        XCTAssertEqual(BorderDetector.measure(bgra: frame(256, 224), width: 256, height: 224), BorderDetector.Bands())
    }

    func testBlackSceneIsNotABorder() {
        XCTAssertNil(BorderDetector.measure(bgra: [UInt8](repeating: 0, count: 256 * 224 * 4), width: 256, height: 224))
    }

    func testDimNoiseInTheBarStillCountsAsBlack() {
        let f = frame(256, 224, top: 12, bottom: 12, noise: 6)
        XCTAssertEqual(BorderDetector.measure(bgra: f, width: 256, height: 224)?.top, 12)
    }

    func testBrightNoiseIsNotABorder() {
        let f = frame(256, 224, top: 12, bottom: 12, noise: 80)
        XCTAssertEqual(BorderDetector.measure(bgra: f, width: 256, height: 224)?.top, 0)
    }

    func testBlackAreaThatDoesNotTouchTheEdgeIsNotMeasured() {
        var f = frame(100, 100)
        for y in 30..<60 { for x in 0..<100 { let i = (y * 100 + x) * 4; f[i] = 0; f[i + 1] = 0; f[i + 2] = 0 } }   // a black stripe in the middle
        XCTAssertEqual(BorderDetector.measure(bgra: f, width: 100, height: 100), BorderDetector.Bands())
    }

    func testSingleBrightPixelStopsTheBand() {
        var f = frame(200, 200, top: 20, bottom: 20)
        let i = (5 * 200 + 100) * 4; f[i] = 255; f[i + 1] = 255; f[i + 2] = 255
        XCTAssertEqual(BorderDetector.measure(bgra: f, width: 200, height: 200)?.top, 5)
    }

    // MARK: tracker

    private func run(_ t: inout BorderTracker, _ f: [UInt8], _ w: Int, _ h: Int, frames: Int) {
        for _ in 0..<frames { f.withUnsafeBufferPointer { _ = t.feed(bgra: $0, width: w, height: h) } }
    }

    func testTrimsOnlyAfterAFullWindow() {
        var t = BorderTracker(limit: 0.14, every: 1, window: 20)
        let f = frame(640, 480, top: 60, bottom: 60)
        run(&t, f, 640, 480, frames: 19)
        XCTAssertEqual(t.applied, .zero, "not yet")
        run(&t, f, 640, 480, frames: 2)
        XCTAssertEqual(t.applied, CropInsets(left: 0, top: 60, right: 0, bottom: 60))
    }

    func testLightInsideTheCropReleasesImmediately() {
        var t = BorderTracker(limit: 0.14, every: 1, window: 10)
        run(&t, frame(640, 480, top: 60, bottom: 60), 640, 480, frames: 30)
        XCTAssertEqual(t.applied.top, 60)
        run(&t, frame(640, 480, top: 20, bottom: 60), 640, 480, frames: 1)   // content now reaches into the old bar
        XCTAssertEqual(t.applied.top, 20)
        XCTAssertEqual(t.applied.bottom, 60)
    }

    func testNeverFlickersAfterARelease() {
        var t = BorderTracker(limit: 0.14, every: 1, window: 10)
        let bars = frame(640, 480, top: 60, bottom: 60), full = frame(640, 480)
        run(&t, bars, 640, 480, frames: 30)
        run(&t, full, 640, 480, frames: 1)
        XCTAssertTrue(t.applied.isZero)
        // Alternating scenes never re-trim: each bar run is shorter than the window plus cool-down.
        for _ in 0..<20 { run(&t, bars, 640, 480, frames: 6); run(&t, full, 640, 480, frames: 1); XCTAssertTrue(t.applied.isZero) }
        // A steady bar eventually comes back.
        run(&t, bars, 640, 480, frames: 60)
        XCTAssertEqual(t.applied.top, 60)
    }

    func testBlackSceneNeverCrops() {
        var t = BorderTracker(limit: 0.14, every: 1, window: 10)
        run(&t, [UInt8](repeating: 0, count: 256 * 224 * 4), 256, 224, frames: 200)
        XCTAssertTrue(t.applied.isZero)
    }

    func testDarkSceneWiderThanTheLimitIsNotABorder() {
        var t = BorderTracker(limit: 0.14, every: 1, window: 10)
        // Bottom 40% black (a dark scene), limit is 14%: that edge is left alone.
        run(&t, frame(256, 224, bottom: 90), 256, 224, frames: 100)
        XCTAssertEqual(t.applied.bottom, 0)
    }

    func testCropIsClampedToTheLimit() {
        var t = BorderTracker(limit: 0.10, every: 1, window: 5)
        t.sample(BorderDetector.Bands(left: 0, top: 48, right: 0, bottom: 48), width: 640, height: 480)   // exactly 10%
        for _ in 0..<10 { t.sample(BorderDetector.Bands(left: 0, top: 48, right: 0, bottom: 48), width: 640, height: 480) }
        XCTAssertEqual(t.applied.top, 48)
        for _ in 0..<10 { t.sample(BorderDetector.Bands(left: 0, top: 49, right: 0, bottom: 49), width: 640, height: 480) }   // over: ignored
        XCTAssertEqual(t.applied.top, 0)
    }

    func testResolutionChangeStartsOver() {
        var t = BorderTracker(limit: 0.14, every: 1, window: 5)
        run(&t, frame(640, 480, top: 60, bottom: 60), 640, 480, frames: 20)
        XCTAssertEqual(t.applied.top, 60)
        run(&t, frame(320, 240), 320, 240, frames: 1)
        XCTAssertTrue(t.applied.isZero)
        run(&t, frame(320, 240, top: 30, bottom: 30), 320, 240, frames: 20)
        XCTAssertEqual(t.applied, CropInsets(left: 0, top: 30, right: 0, bottom: 30))
    }

    func testSystemsWithoutAutoNeverCrop() {
        XCTAssertEqual(OverscanPresets.autoLimit(system: "nds"), 0)
        var t = BorderTracker(limit: OverscanPresets.autoLimit(system: "nds"), every: 1, window: 2)
        run(&t, frame(256, 384, top: 20, bottom: 20), 256, 384, frames: 20)
        XCTAssertTrue(t.applied.isZero)
    }

    func testSamplesOnlyEveryNthFrame() {
        var t = BorderTracker(limit: 0.14, every: 4, window: 3)
        let f = frame(256, 224, top: 12, bottom: 12)
        run(&t, f, 256, 224, frames: 11)   // 2 samples
        XCTAssertTrue(t.applied.isZero)
        run(&t, f, 256, 224, frames: 1)    // 3rd sample
        XCTAssertEqual(t.applied.top, 12)
    }

    // MARK: overscan presets and aspect math

    func testOverscanPresets() {
        XCTAssertEqual(OverscanPresets.insets(system: "nes", width: 256, height: 240), CropInsets(left: 0, top: 8, right: 0, bottom: 8))
        XCTAssertEqual(OverscanPresets.insets(system: "gba", width: 240, height: 160), .zero)
        XCTAssertEqual(OverscanPresets.insets(system: "nds", width: 256, height: 384), .zero)
        let psx = OverscanPresets.insets(system: "psx", width: 640, height: 480)   // scales with the frame
        XCTAssertEqual(psx.top, 16); XCTAssertEqual(psx.left, 16)
    }

    func testCropInsetsClampAndNormalize() {
        let c = CropInsets(left: 100, top: 100, right: 100, bottom: 100).clamped(width: 640, height: 480, fraction: 0.1)
        XCTAssertEqual(c, CropInsets(left: 64, top: 48, right: 64, bottom: 48))
        XCTAssertEqual(CropInsets(left: -5, top: 0, right: 0, bottom: 0).clamped(width: 10, height: 10, fraction: 0.5).left, 0)
        let n = CropInsets(left: 0, top: 60, right: 0, bottom: 60).normalized(width: 640, height: 480)
        XCTAssertEqual(n.oy, 0.125, accuracy: 1e-6); XCTAssertEqual(n.sy, 0.75, accuracy: 1e-6); XCTAssertEqual(n.sx, 1)
    }

    func testCroppedAspectKeepsPixelShape() {
        // 4:3 frame of 640x480 minus 60 rows top and bottom: 640x360 at square pixels is 16:9.
        let a = PictureGeometry.croppedAspect(frameAspect: 4.0 / 3.0, width: 640, height: 480, crop: CropInsets(left: 0, top: 60, right: 0, bottom: 60))
        XCTAssertEqual(a, 16.0 / 9.0, accuracy: 1e-4)
        // NES 8:7 pixel aspect: 256x240 shown at 8:7 * 256/240, minus 8 rows each: still 8:7 pixels.
        let nesAspect = Float(256) / 240 * 8 / 7
        let c = CropInsets(left: 0, top: 8, right: 0, bottom: 8)
        let cropped = PictureGeometry.croppedAspect(frameAspect: nesAspect, width: 256, height: 240, crop: c)
        XCTAssertEqual(cropped / (256.0 / 224.0), 8.0 / 7.0, accuracy: 1e-4)
        XCTAssertEqual(PictureGeometry.croppedAspect(frameAspect: 1.5, width: 240, height: 160, crop: .zero), 1.5, accuracy: 1e-6)
    }

    // MARK: scaling modes

    func testFitCentersAndLimitsByTheShortSide() {
        let r = PictureGeometry.place(view: (390, 600), texture: (256, 224), aspect: 4.0 / 3.0, scaling: .aspectFit)
        XCTAssertEqual(r.width, 390, accuracy: 0.01); XCTAssertEqual(r.height, 292.5, accuracy: 0.01)
        XCTAssertEqual(r.minY, (600 - 292.5) / 2, accuracy: 0.01)
    }

    func testFillWidthIsEdgeToEdgePinnedToTheTopAndNeverCrops() {
        let r = PictureGeometry.place(view: (390, 600), texture: (256, 224), aspect: 4.0 / 3.0, scaling: .fillWidth)
        XCTAssertEqual(r.width, 390, accuracy: 0.01); XCTAssertEqual(r.minX, 0); XCTAssertEqual(r.minY, 0)
        // Too short for the width: shrinks rather than cutting the picture.
        let s = PictureGeometry.place(view: (800, 300), texture: (256, 224), aspect: 4.0 / 3.0, scaling: .fillWidth)
        XCTAssertEqual(s.height, 300, accuracy: 0.01); XCTAssertEqual(s.width, 400, accuracy: 0.01)
    }

    func testFillScreenCoversAndCutsEvenly() {
        let r = PictureGeometry.place(view: (390, 844), texture: (256, 224), aspect: 4.0 / 3.0, scaling: .fillScreen)
        XCTAssertEqual(r.height, 844, accuracy: 0.01)
        XCTAssertEqual(r.width, 844 * 4.0 / 3.0, accuracy: 0.01)
        XCTAssertEqual(r.minX, (390 - r.width) / 2, accuracy: 0.01)     // overflow split evenly left and right
        let wide = PictureGeometry.place(view: (800, 300), texture: (256, 224), aspect: 4.0 / 3.0, scaling: .fillScreen)
        XCTAssertEqual(wide.width, 800, accuracy: 0.01); XCTAssertEqual(wide.minY, (300 - wide.height) / 2, accuracy: 0.01)
    }

    func testStretchFillsTheViewAndIntegerStaysWhole() {
        let st = PictureGeometry.place(view: (390, 844), texture: (256, 224), aspect: 4.0 / 3.0, scaling: .stretch)
        XCTAssertEqual(st.size, CGSize(width: 390, height: 844))
        let i = PictureGeometry.drawSize(view: (1170, 1200), texture: (160, 144), aspect: 160.0 / 144.0, scaling: .integer)
        XCTAssertEqual(i.0, 1120)                                        // 7x of 160
        let tiny = PictureGeometry.drawSize(view: (100, 100), texture: (160, 144), aspect: 160.0 / 144.0, scaling: .integer)
        XCTAssertEqual(tiny.0, 100, accuracy: 0.01)                      // smaller than 1x: falls back to fit
    }

    func testSavedSettingsFromOlderBuildsStillDecode() throws {
        let old = #"{"scaling":"Fill","filter":"Sharp pixels","look":"Clean","scanlineStrength":0.35,"curvature":0,"maskStrength":0.25}"#.data(using: .utf8)!
        struct Old: Decodable { var scaling: PictureScaling }
        XCTAssertEqual(try JSONDecoder().decode(Old.self, from: old).scaling, .stretch)
        XCTAssertEqual(PictureScaling.allCases.count, 5)
        XCTAssertEqual(PictureScaling.stretch.label, "Stretch")
    }

    // MARK: skin picture region

    private func region(_ system: String, _ size: CGSize, safe: SkinInsets, placement: ControlsPlacement = .skinDefault, device: SkinDevice = .phone) throws -> (CGRect, CGRect, [SkinLayout.ResolvedControl]) {
        let skin = try XCTUnwrap(BuiltInSkins.skins(for: system).first)
        let orientation: SkinOrientation = size.width > size.height ? .landscape : .portrait
        let layout = try XCTUnwrap(skin.layout(device: device, orientation: orientation))
        let g = SkinGeometry(layout: layout, container: size, safeInsets: safe)
        let controls = layout.resolve(in: g)
        let screen = layout.screenRects(in: g)[0].rect
        return (SkinPictureRegion.rect(layout: layout, geometry: g, container: size, safe: safe, controls: controls, skinScreen: screen, placement: placement), screen, controls)
    }

    func testPortraitPictureGrowsEdgeToEdgeDownToTheControls() throws {
        let safe = SkinInsets(top: 59, left: 0, bottom: 34, right: 0)
        let (r, screen, controls) = try region("snes", CGSize(width: 390, height: 844), safe: safe)
        XCTAssertEqual(r.width, 390, accuracy: 0.01)                      // edge to edge, no side margin
        XCTAssertGreaterThan(r.height, screen.height)                      // bigger than the skin's own rectangle
        XCTAssertGreaterThanOrEqual(r.minY, safe.top)                      // under the Dynamic Island
        let below = controls.filter { $0.frame.minY >= screen.midY }.map(\.frame.minY).min() ?? 844
        XCTAssertLessThanOrEqual(r.maxY, below)                           // never over a control
        XCTAssertGreaterThan(r.maxY, below - 12)                          // and no more than a sliver of shell above the pad
        for c in controls where c.frame.minY >= screen.midY { XCTAssertFalse(r.intersects(c.frame), c.control.id) }
    }

    func testLandscapeOverlayFillsTheScreenOrTheSafeArea() throws {
        let size = CGSize(width: 844, height: 390)
        let (full, _, _) = try region("snes", size, safe: .zero)
        XCTAssertEqual(full, CGRect(origin: .zero, size: size))
        let safe = SkinInsets(top: 0, left: 59, bottom: 21, right: 59)
        let (inset, _, _) = try region("snes", size, safe: safe)
        XCTAssertEqual(inset, CGRect(x: 59, y: 0, width: 726, height: 369))
        let (own, screen, _) = try region("snes", size, safe: .zero, placement: .skinFrame)
        XCTAssertEqual(own, screen)                                       // the player can keep the skin's frame
    }

    func testDualScreenGetsTheWholeAreaToPickStackedOrSideBySide() throws {
        let size = CGSize(width: 844, height: 390)
        let (r, _, _) = try region("nds", size, safe: .zero)
        XCTAssertEqual(r.size, size)
        let (p, _, _) = try region("nds", CGSize(width: 390, height: 844), safe: SkinInsets(top: 59, left: 0, bottom: 34, right: 0))
        XCTAssertEqual(p.width, 390, accuracy: 0.01)
    }

    func testSkinsWithArtKeepTheirFrameUnlessAskedOtherwise() throws {
        let skin = try XCTUnwrap(BuiltInSkins.skins(for: "snes").first)
        var layout = try XCTUnwrap(skin.layout(device: .phone, orientation: .landscape))
        layout.background.asset = "bezel.pdf"
        let size = CGSize(width: 844, height: 390)
        let g = SkinGeometry(layout: layout, container: size, safeInsets: .zero)
        let screen = layout.screenRects(in: g)[0].rect
        let controls = layout.resolve(in: g)
        XCTAssertEqual(SkinPictureRegion.rect(layout: layout, geometry: g, container: size, safe: .zero, controls: controls, skinScreen: screen), screen)
        XCTAssertEqual(SkinPictureRegion.rect(layout: layout, geometry: g, container: size, safe: .zero, controls: controls, skinScreen: screen, placement: .overPicture), CGRect(origin: .zero, size: size))
    }

    // MARK: the shell reaches the picture (no dark band above the pad)

    private let uprightRooms: [(String, CGSize, SkinInsets, SkinDevice)] = [
        ("SE", CGSize(width: 375, height: 667), SkinInsets(top: 20, left: 0, bottom: 0, right: 0), .phone),
        ("mini", CGSize(width: 375, height: 812), SkinInsets(top: 50, left: 0, bottom: 34, right: 0), .phone),
        ("6.1", CGSize(width: 390, height: 844), SkinInsets(top: 47, left: 0, bottom: 34, right: 0), .phone),
        ("Pro", CGSize(width: 402, height: 874), SkinInsets(top: 62, left: 0, bottom: 34, right: 0), .phone),
        ("Pro Max", CGSize(width: 440, height: 956), SkinInsets(top: 62, left: 0, bottom: 34, right: 0), .phone),
        ("iPad", CGSize(width: 820, height: 1180), SkinInsets(top: 24, left: 0, bottom: 20, right: 0), .pad),
    ]

    func testShellShowsAroundThePictureUprightOnEveryPadAndSize() {
        for (name, size, safe, device) in uprightRooms {
            for skin in BuiltInSkins.all {
                let l = skin.layout(device: device, orientation: .portrait)!
                let g = SkinGeometry(layout: l, container: size, safeInsets: safe)
                let controls = l.resolve(in: g)
                let room = SkinPictureRegion.rect(layout: l, geometry: g, container: size, safe: safe, controls: controls, skinScreen: l.screenRects(in: g)[0].rect)
                XCTAssertTrue(SkinPictureRegion.showsShell(layout: l, region: room, container: size, safe: safe), "\(name) \(skin.id)")
            }
        }
    }

    func testTheReportedN64ScreenLeavesAStripTheShellFills() {
        // Pro Max, 4:3 picture, Fill width: the strip between the picture and the pad that used to be a dark band.
        let (_, size, safe, _) = uprightRooms[4]
        let l = BuiltInSkins.classic(.n64).layout(device: .phone, orientation: .portrait)!
        let g = SkinGeometry(layout: l, container: size, safeInsets: safe)
        let room = SkinPictureRegion.rect(layout: l, geometry: g, container: size, safe: safe, controls: l.resolve(in: g), skinScreen: l.screenRects(in: g)[0].rect)
        let picture = PictureGeometry.place(view: (Float(room.width), Float(room.height)), texture: (640, 480), aspect: 4.0 / 3.0, scaling: .fillWidth)
        XCTAssertEqual(picture.width, 440, accuracy: 0.5)                 // the game still has the full width
        XCTAssertGreaterThan(room.height - picture.height, 60)            // and does not reach the pad
        XCTAssertTrue(SkinPictureRegion.showsShell(layout: l, region: room, container: size, safe: safe))
    }

    func testSidewaysTheWholeScreenIsThePicturesSoItStaysOpaque() {
        let size = CGSize(width: 956, height: 440), safe = SkinInsets(top: 0, left: 62, bottom: 21, right: 62)
        for skin in BuiltInSkins.all {
            for s in [safe, .zero] {
                let l = skin.layout(device: .phone, orientation: .landscape)!
                let g = SkinGeometry(layout: l, container: size, safeInsets: s)
                let room = SkinPictureRegion.rect(layout: l, geometry: g, container: size, safe: s, controls: l.resolve(in: g), skinScreen: l.screenRects(in: g)[0].rect)
                XCTAssertFalse(SkinPictureRegion.showsShell(layout: l, region: room, container: size, safe: s), skin.id)
            }
        }
    }

    func testBackgroundArtNeverShowsBesideThePicture() {
        var l = BuiltInSkins.classic(.n64).layout(device: .phone, orientation: .portrait)!
        l.background.asset = "bezel.pdf"
        XCTAssertFalse(SkinPictureRegion.showsShell(layout: l, region: CGRect(x: 40, y: 60, width: 300, height: 200), container: CGSize(width: 390, height: 844), safe: .zero))
    }

    func testAMovieOnAShellIsMadeItsOwnShape() {
        let box = PictureGeometry.fitted(aspect: 550.0 / 400.0, in: CGSize(width: 440, height: 410))
        XCTAssertEqual(box.width, 440, accuracy: 0.01); XCTAssertEqual(box.height, 320, accuracy: 0.01)
        XCTAssertEqual(PictureGeometry.fitted(aspect: 0.5, in: CGSize(width: 440, height: 400)), CGSize(width: 200, height: 400))
        XCTAssertEqual(PictureGeometry.fitted(aspect: nil, in: CGSize(width: 440, height: 400)), CGSize(width: 440, height: 400))
    }

    func testGuestChipRestsBetweenMenuAndFast() {
        for (name, size, safe, device) in uprightRooms {
            let hud = CGSize(width: size.width, height: size.height - safe.top - safe.bottom)
            for skin in BuiltInSkins.all {
                let l = skin.layout(device: device, orientation: .portrait)!
                let buttons = l.resolve(in: SkinGeometry(layout: l, container: size, safeInsets: safe)).filter { ["menu", "ff"].contains($0.control.id) }
                for corner in 0..<2 {
                    let c = RemoteSeatPolicy.chipCentre(corner: corner, in: hud, clearsTopButtons: true)
                    let chip = CGRect(x: c.x - 34, y: c.y + safe.top - 12, width: 68, height: 24)
                    for b in buttons { XCTAssertFalse(chip.intersects(b.frame), "\(name) \(skin.id) \(b.control.id)") }
                }
            }
        }
        // Without a skin, and in the bottom corners, it stays where it was.
        XCTAssertEqual(RemoteSeatPolicy.chipCentre(corner: 1, in: CGSize(width: 440, height: 860), clearsTopButtons: false), CGPoint(x: 400, y: 28))
        XCTAssertEqual(RemoteSeatPolicy.chipCentre(corner: 3, in: CGSize(width: 440, height: 860), clearsTopButtons: true), CGPoint(x: 400, y: 832))
    }
}
