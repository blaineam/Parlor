// SPDX-License-Identifier: AGPL-3.0-or-later
import MetalKit
import XCTest
@testable import Parlor

/// The renderer end of cropping and scaling, on a real Metal device: what is drawn, and how touches map back to the core's frame.
final class PictureRenderTests: XCTestCase {
    private func makeRenderer() throws -> GameRenderer {
        try XCTUnwrap(GameRenderer(view: MTKView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))), "no Metal device")
    }

    /// 100x100 red frame with `bar` black rows at the top and bottom.
    private func barredFrame(bar: Int) -> [UInt8] {
        var px = [UInt8](repeating: 0, count: 100 * 100 * 4)
        for y in bar..<(100 - bar) { for x in 0..<100 { let i = (y * 100 + x) * 4; px[i + 2] = 255; px[i + 3] = 255 } }
        return px
    }

    private func red(_ bytes: [UInt8], _ w: Int, _ x: Int, _ y: Int) -> UInt8 { bytes[(y * w + x) * 4 + 2] }

    private func feed(_ r: GameRenderer, _ px: [UInt8], frames: Int) {
        px.withUnsafeBytes { for _ in 0..<frames { r.submit($0.baseAddress!, width: 100, height: 100) } }
    }

    func testAutoCropRemovesTheBarsFromThePresentedPicture() throws {
        var d = DisplaySettings(); d.scaling = .aspectFit; d.cropChoice = .auto
        let r = try makeRenderer()
        r.configure(settings: d, aspect: 1, system: "n64")
        feed(r, barredFrame(bar: 12), frames: 40)
        // Not long enough yet: bars still show (the top row of a 100x100 target is black).
        XCTAssertEqual(red(try XCTUnwrap(r.debugPresentedBGRA(width: 100, height: 100)), 100, 50, 2), 0)
        feed(r, barredFrame(bar: 12), frames: 400)
        XCTAssertEqual(r.crop, CropInsets(left: 0, top: 12, right: 0, bottom: 12))
        // Cropped 100x76 content fills a 100x76 target edge to edge.
        let out = try XCTUnwrap(r.debugPresentedBGRA(width: 100, height: 76))
        XCTAssertEqual(red(out, 100, 50, 0), 255)
        XCTAssertEqual(red(out, 100, 50, 75), 255)
        XCTAssertEqual(red(out, 100, 0, 38), 255)
        XCTAssertEqual(red(out, 100, 99, 38), 255)
    }

    func testCropOffShowsTheWholeFrameAndTheCleanFrameIsNeverCropped() throws {
        var d = DisplaySettings(); d.scaling = .aspectFit; d.cropChoice = .off
        let r = try makeRenderer()
        r.configure(settings: d, aspect: 1, system: "n64")
        feed(r, barredFrame(bar: 12), frames: 400)
        XCTAssertTrue(r.crop.isZero)
        XCTAssertEqual(red(try XCTUnwrap(r.debugPresentedBGRA(width: 100, height: 100)), 100, 50, 5), 0)
        XCTAssertEqual(r.aspect, 1)   // capture and recording keep reading the whole frame at its own aspect
    }

    func testTouchMappingFollowsTheCrop() throws {
        var d = DisplaySettings(); d.scaling = .aspectFit; d.cropChoice = .auto
        let r = try makeRenderer()
        r.configure(settings: d, aspect: 1, system: "n64")
        feed(r, barredFrame(bar: 12), frames: 400)
        _ = r.flushPending()
        // Picture fills a 100x76 view: its top edge is row 12 of the frame, its bottom row 88.
        let top = try XCTUnwrap(r.framePoint(CGPoint(x: 50, y: 0), viewSize: CGSize(width: 100, height: 76)))
        XCTAssertEqual(top.y, 0.12, accuracy: 0.001)
        let bottom = try XCTUnwrap(r.framePoint(CGPoint(x: 50, y: 76), viewSize: CGSize(width: 100, height: 76)))
        XCTAssertEqual(bottom.y, 0.88, accuracy: 0.001)
        // And back.
        let p = try XCTUnwrap(r.viewPoint(frame: CGPoint(x: 0.5, y: 0.5), viewSize: CGSize(width: 100, height: 76)))
        XCTAssertEqual(p.y, 38, accuracy: 0.01)
    }

    func testFillWidthPinsToTheTopAndFillScreenCoversTheView() throws {
        let r = try makeRenderer()
        var d = DisplaySettings(); d.cropChoice = .off; d.scaling = .fillWidth
        r.configure(settings: d, aspect: 1, system: nil)
        feed(r, barredFrame(bar: 0), frames: 1)
        _ = r.flushPending()
        let pinned = try XCTUnwrap(r.currentPlacement(viewSize: CGSize(width: 100, height: 200)))
        XCTAssertEqual(pinned.rect, CGRect(x: 0, y: 0, width: 100, height: 100))
        d.scaling = .fillScreen
        r.configure(settings: d, aspect: 1, system: nil)
        let cover = try XCTUnwrap(r.currentPlacement(viewSize: CGSize(width: 100, height: 200)))
        XCTAssertEqual(cover.rect, CGRect(x: -50, y: 0, width: 200, height: 200))
        // The touch screen still lands on the right pixel when the edges are cut.
        let mid = try XCTUnwrap(r.framePoint(CGPoint(x: 50, y: 100), viewSize: CGSize(width: 100, height: 200)))
        XCTAssertEqual(mid.x, 0.5, accuracy: 0.001); XCTAssertEqual(mid.y, 0.5, accuracy: 0.001)
    }

    func testDSAutomaticLayoutPicksTheLargerResultInTheWholeArea() {
        // Landscape phone with the picture filling the screen: side by side is larger.
        XCTAssertTrue(DSScreens.useSideBySide(.auto, viewSize: CGSize(width: 844, height: 390)))
        // Portrait region above the pad: stacked.
        XCTAssertFalse(DSScreens.useSideBySide(.auto, viewSize: CGSize(width: 390, height: 420)))
    }

    func testOldSavedSettingsStillDecode() throws {
        let json = #"{"scaling":"Integer","filter":"Sharp pixels","look":"CRT","scanlineStrength":0.5,"curvature":0,"maskStrength":0.25}"#.data(using: .utf8)!
        let d = try JSONDecoder().decode(DisplaySettings.self, from: json)
        XCTAssertEqual(d.scaling, .integer)
        XCTAssertEqual(d.crop, .auto); XCTAssertTrue(d.respectSafeAreas); XCTAssertEqual(d.controls, .skinDefault)
    }
}
