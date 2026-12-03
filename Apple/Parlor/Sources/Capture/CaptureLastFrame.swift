// SPDX-License-Identifier: AGPL-3.0-or-later
import CoreGraphics
import CoreVideo
import ImageIO
import MetalKit
import UniformTypeIdentifiers

/// "The last frame the player saw", for library covers tied to auto-resume.
/// Same clean path as capture: the game texture only (a dual-screen core's single framebuffer already holds both screens),
/// drawn at the correct aspect with no letterbox, on the GPU at thumbnail size. Nothing runs on the emulation thread and
/// no full-size readback happens, so it is safe to call at pause, background or exit.
extension GameRenderer {
    /// Output size for a picture of this aspect whose longest edge is `maxEdge` (even, at least 2).
    static func thumbnailSize(aspect: Double, maxEdge: Int) -> (w: Int, h: Int) {
        let a = aspect > 0 ? aspect : 4.0 / 3.0
        func even(_ v: Double) -> Int { max(2, (Int(v.rounded()) + 1) & ~1) }
        return a >= 1 ? (even(Double(maxEdge)), even(Double(maxEdge) / a)) : (even(Double(maxEdge) * a), even(Double(maxEdge)))
    }

    /// A downscaled clean frame, or nil if no frame has been shown yet.
    func lastCleanFrame(maxEdge: Int = 480) async -> CGImage? {
        flushPending()
        guard let tex = texture else { return nil }
        let (w, h) = Self.thumbnailSize(aspect: Double(aspect), maxEdge: maxEdge)
        var pbOut: CVPixelBuffer?
        let attrs: [CFString: Any] = [kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()]
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pbOut)
        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
        guard let pb = pbOut else { return nil }
        var d = settings; d.look = .clean; d.curvature = 0; d.filter = .bilinear      // smooth downscale, no CRT/LCD look
        let g = CaptureGeometry(canvasWidth: w, canvasHeight: h, contentWidth: w, contentHeight: h)
        let ok = await withCheckedContinuation { (k: CheckedContinuation<Bool, Never>) in
            if !renderClean(texture: tex, into: pb, geometry: g, display: d, cache: cache, completion: { k.resume(returning: true) }) { k.resume(returning: false) }
        }
        guard ok else { return nil }
        CVPixelBufferLockBaseAddress(pb, .readOnly); defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb),
              let ctx = CGContext(data: base, width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue) else { return nil }
        return ctx.makeImage()
    }

    /// Writes a JPEG (`.jpg`/`.jpeg`) or PNG (anything else) thumbnail. Returns false if there was nothing to write.
    @discardableResult
    func writeLastFrameThumbnail(to url: URL, maxEdge: Int = 480) async -> Bool {
        guard let img = await lastCleanFrame(maxEdge: maxEdge) else { return false }
        let jpeg = ["jpg", "jpeg"].contains(url.pathExtension.lowercased())
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, (jpeg ? UTType.jpeg : UTType.png).identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(dest, img, jpeg ? [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary : nil)
        return CGImageDestinationFinalize(dest)
    }
}

extension CaptureController {
    /// Call from `PlayerSession` at pause / background / exit. Honours streamer mode: while it is on, no cover is written
    /// (and an old one is left alone), so a shared screen never gains a new picture of the game. Returns whether a file was written.
    @discardableResult
    func writeLastFrameThumbnail(to url: URL, maxEdge: Int = 480) async -> Bool {
        guard !settings.streamerMode, let r = renderer else { return false }
        return await r.writeLastFrameThumbnail(to: url, maxEdge: maxEdge)
    }

    /// The same frame as an image for in-memory use; nil in streamer mode or before the first frame.
    func lastCleanFrame(maxEdge: Int = 480) async -> CGImage? {
        guard !settings.streamerMode, let r = renderer else { return nil }
        return await r.lastCleanFrame(maxEdge: maxEdge)
    }
}
