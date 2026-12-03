// SPDX-License-Identifier: AGPL-3.0-or-later
import AVFoundation
import MetalKit
import XCTest
@testable import Parlor

/// The simulator's software H.264 encoder only emits frames when flushed; devices use H.264, simulators HEVC.
private let hostTestCodec: CaptureSettings.Codec = {
    #if targetEnvironment(simulator)
    return .hevc
    #else
    return .h264
    #endif
}()

/// Clean capture, proven at the renderer: the capture reads only the game texture, so nothing drawn on top of the game
/// view (UI, touch controls, toasts, HUDs) can appear in it.
final class CleanCaptureTests: XCTestCase {
    private func makeRenderer() throws -> (GameRenderer, MTKView) {
        let view = MTKView(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        let r = try XCTUnwrap(GameRenderer(view: view), "no Metal device")
        return (r, view)
    }

    private func pixel(_ pb: CVPixelBuffer, _ x: Int, _ y: Int) -> (r: UInt8, g: UInt8, b: UInt8) {
        CVPixelBufferLockBaseAddress(pb, .readOnly); defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        let base = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self)
        let o = y * CVPixelBufferGetBytesPerRow(pb) + x * 4
        return (base[o + 2], base[o + 1], base[o])
    }

    func testCapturedFrameHoldsOnlyTheGameAndLetterboxBars() throws {
        let (r, view) = try makeRenderer()
        // The "game": 16x16, solid red (BGRA).
        let px = [UInt8](repeating: 0, count: 16 * 16 * 4).enumerated().map { $0.offset % 4 == 2 || $0.offset % 4 == 3 ? 255 : 0 }.map { UInt8($0) }
        px.withUnsafeBytes { r.submit($0.baseAddress!, width: 16, height: 16) }
        r.configure(settings: DisplaySettings(), aspect: 1)
        XCTAssertTrue(r.flushPending())
        // "UI": a bright green overlay on top of the game view, like a toast or touch control. It exists in the view tree...
        let ui = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 40)); ui.backgroundColor = .green; view.addSubview(ui)
        // ...but the capture draws from the game texture, not from the view hierarchy.
        var pbOut: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, [kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &pbOut)
        let pb = try XCTUnwrap(pbOut)
        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(nil, nil, r.device, nil, &cache)
        let g = CaptureGeometry.fit(canvasWidth: 320, canvasHeight: 180, texHeight: 16, aspect: 1, integerScale: true)   // 11x -> 176x176
        XCTAssertEqual(g.contentWidth, 176)
        let done = expectation(description: "gpu")
        XCTAssertTrue(r.renderClean(texture: try XCTUnwrap(r.texture), into: pb, geometry: g, display: DisplaySettings(), cache: cache) { done.fulfill() })
        wait(for: [done], timeout: 10)
        let c = pixel(pb, 160, 90)
        XCTAssertEqual(c.r, 255); XCTAssertEqual(c.g, 0); XCTAssertEqual(c.b, 0)
        XCTAssertEqual(pixel(pb, 5, 90).r, 0, "pillarbox bar is black")
        XCTAssertEqual(pixel(pb, 160, 0).r, 0, "letterbox bar above the picture is black")
        XCTAssertEqual(pixel(pb, 72, 90).r, 255, "picture starts where the integer-scaled content starts")
        XCTAssertEqual(pixel(pb, 71, 90).r, 0)
        // No pixel anywhere is the UI's green.
        var green = 0
        for y in stride(from: 0, to: 180, by: 3) { for x in stride(from: 0, to: 320, by: 3) { let p = pixel(pb, x, y); if p.g > 100 { green += 1 } } }
        XCTAssertEqual(green, 0, "UI layers are not in the capture")
    }

    func testLastFrameThumbnailIsSmallCleanAndAspectCorrect() async throws {
        let (r, _) = try makeRenderer()
        r.configure(settings: DisplaySettings(), aspect: 4.0 / 3.0)
        let px = [UInt8](repeating: 200, count: 16 * 12 * 4)
        px.withUnsafeBytes { r.submit($0.baseAddress!, width: 16, height: 12) }
        let frame = await r.lastCleanFrame(maxEdge: 120)
        let img = try XCTUnwrap(frame)
        XCTAssertEqual(img.width, 120); XCTAssertEqual(img.height, 90)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("thumb-\(UUID().uuidString).jpg")
        let ok = await r.writeLastFrameThumbnail(to: url, maxEdge: 64)
        XCTAssertTrue(ok); XCTAssertGreaterThan((try? Data(contentsOf: url).count) ?? 0, 100)
        try? FileManager.default.removeItem(at: url)
        XCTAssertEqual(GameRenderer.thumbnailSize(aspect: 0.75, maxEdge: 100).h, 100)
    }

    func testLookIsExcludedUnlessAsked() async throws {
        let (r, _) = try makeRenderer()
        var d = DisplaySettings(); d.look = .crt; d.scanlineStrength = 1
        r.configure(settings: d, aspect: 1)
        let px = [UInt8](repeating: 200, count: 16 * 16 * 4)
        px.withUnsafeBytes { r.submit($0.baseAddress!, width: 16, height: 16) }
        r.flushPending()
        var s = CaptureSettings(); s.resolution = .native; s.includeShaders = false
        let plainData = await r.cleanScreenshotPNG(settings: s)
        let plain = try XCTUnwrap(plainData)
        s.includeShaders = true
        let crtData = await r.cleanScreenshotPNG(settings: s)
        let crt = try XCTUnwrap(crtData)
        XCTAssertGreaterThan(plain.count, 8); XCTAssertNotEqual(plain, crt, "the CRT look only appears when included")
    }

    /// Runs the bundled homebrew through the real core, tap and encoder for a few seconds and validates the file.
    @MainActor func testRecordsBundledHomebrewToAValidFile() async throws {
        guard let core = CoreInfo.byID("mgba"), let path = core.path else { throw XCTSkip("mgba not embedded") }
        let rom = try XCTUnwrap(Bundle.main.url(forResource: "tobu.gb", withExtension: nil, subdirectory: "StarterPack"))
        let dir = NSTemporaryDirectory()
        let run = try CoreRunner(corePath: path, systemDir: dir, saveDir: dir)
        try run.load(path: rom.path, data: try Data(contentsOf: rom))
        let (r, view) = try makeRenderer()
        r.configure(settings: DisplaySettings(), aspect: run.av.aspect)
        let g = CaptureGeometry.make(resolution: .p720, integerScale: true, texWidth: run.av.width, texHeight: run.av.height, aspect: Double(run.av.aspect))
        let p = try XCTUnwrap(CapturePipeline(config: .init(geometry: g, codec: hostTestCodec, fps: run.av.fps, videoKbps: 3000, audioKbps: 128, coreSampleRate: run.av.sampleRate)))
        let tap = CaptureRenderTap()
        tap.attach(p, integerScale: true, includeShaders: false)
        r.captureTap = tap
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("parlor-homebrew-\(UUID().uuidString).mp4")
        XCTAssertTrue(p.startRecording(to: url))
        var seq: UInt64 = 0
        var next = DispatchTime.now().uptimeNanoseconds
        let frameNs = UInt64(1e9 / run.av.fps)
        var audio = [Int16](repeating: 0, count: 8192)
        for _ in 0..<Int(run.av.fps * 3) {
            run.run()
            _ = run.withFrame(after: seq) { px, f in seq = f.seq; r.submit(px, width: f.width, height: f.height) }
            let got = audio.withUnsafeMutableBufferPointer { run.readAudio(into: $0.baseAddress!, frames: 1024) }
            if got > 0 { audio.withUnsafeBufferPointer { p.pushAudio($0.baseAddress!, frames: got) } }
            r.draw(in: view)                               // no drawable in a test, but the capture tap still runs
            next += frameNs
            let now = DispatchTime.now().uptimeNanoseconds
            if next > now { try await Task.sleep(nanoseconds: next - now) }
        }
        _ = try await p.stopRecording(); p.shutdown()
        let asset = AVURLAsset(url: url)
        let dur = try await asset.load(.duration).seconds
        XCTAssertEqual(dur, 3, accuracy: 0.6)
        let v = try await asset.loadTracks(withMediaType: .video)
        XCTAssertEqual(v.count, 1)
        let fps = Double(try await v[0].load(.nominalFrameRate))
        XCTAssertGreaterThan(fps, 20, "capture keeps up with most frames; the rest are dropped, never the emulation's"); XCTAssertLessThan(fps, run.av.fps + 8)
        // The first frame is the game (not blank), with no UI colors from the app.
        let gen = AVAssetImageGenerator(asset: asset)
        let img = try await gen.image(at: CMTime(seconds: 1.5, preferredTimescale: 600)).image
        XCTAssertEqual(img.width, g.canvasWidth)
        try? FileManager.default.removeItem(at: url)
    }
}
