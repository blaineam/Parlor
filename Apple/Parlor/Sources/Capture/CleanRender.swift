// SPDX-License-Identifier: AGPL-3.0-or-later
import CoreGraphics
import CoreVideo
import ImageIO
import MetalKit
import UniformTypeIdentifiers

/// The capture tap on `GameRenderer`. It only ever receives the finished *game texture* (what the core produced),
/// so UI (SwiftUI overlays, touch skins, toasts, menus, HUDs) cannot be in the picture: they are never drawn into a
/// texture this code reads. The picture is drawn again by the same shader into a separate, encoder-owned buffer.
final class CaptureRenderTap: @unchecked Sendable {
    private let lock = NSLock()
    private var pipeline: CapturePipeline?
    private var integerScale = true
    private var includeShaders = false
    private var canvas = (w: 0, h: 0)
    private var lastEmit = 0.0
    private var keepAlive = CaptureCadence.recordKeepAlive
    private var overlay: CGImage?
    private var mirrors: [MTKView] = []
    private var mirrorInteger = false
    private var cache: CVMetalTextureCache?

    /// Start feeding `pipeline` (nil stops). The canvas is fixed for the pipeline's life.
    func attach(_ p: CapturePipeline?, integerScale: Bool, includeShaders: Bool) {
        lock.lock(); pipeline = p; self.integerScale = integerScale; self.includeShaders = includeShaders
        if let p { canvas = (p.config.geometry.canvasWidth, p.config.geometry.canvasHeight) }
        lastEmit = 0; lock.unlock()
    }

    /// Longest the capture may go without a picture when the game gives no new one (see `CaptureCadence`).
    func setKeepAlive(_ seconds: Double) { lock.lock(); keepAlive = seconds; lock.unlock() }

    /// A small capture-safe banner (no names, no avatars) drawn into the capture only, or nil.
    func setOverlay(_ image: CGImage?) { lock.lock(); overlay = image; lock.unlock() }

    func addMirror(_ v: MTKView, integer: Bool) { lock.lock(); mirrors.append(v); mirrorInteger = integer; lock.unlock() }
    func removeMirror(_ v: MTKView) { lock.lock(); mirrors.removeAll { $0 === v }; lock.unlock() }
    var hasMirrors: Bool { lock.lock(); defer { lock.unlock() }; return !mirrors.isEmpty }

    /// Called by the renderer at the end of each on-screen draw (main thread).
    func afterDraw(renderer: GameRenderer, texture: MTLTexture, newFrame: Bool) {
        lock.lock(); let ms = mirrors; let p = pipeline; let integer = integerScale; let shaders = includeShaders; let cv = canvas; let ov = overlay; let mi = mirrorInteger; let alive = keepAlive; lock.unlock()
        for m in ms { Self.drawMirror(renderer: renderer, texture: texture, into: m, integer: mi) }
        guard let p else { return }
        let now = CapturePipeline.now
        lock.lock(); let since = now - lastEmit; lock.unlock()
        // At the core's frame rate (never faster), plus a keep-alive so a still picture keeps streaming, and an immediate picture when a
        // keyframe is wanted (see CaptureCadence).
        guard CaptureCadence.shouldEmit(newFrame: newFrame, since: since, fps: p.config.fps, keepAlive: alive, keyframePending: p.keyframePending) else { return }
        guard let pb = p.nextBuffer() else { return }            // encoder is behind: this capture frame is dropped
        lock.lock(); lastEmit = now; lock.unlock()
        let g = CaptureGeometry.fit(canvasWidth: cv.w, canvasHeight: cv.h, texHeight: texture.height, aspect: Double(renderer.aspect), integerScale: integer)
        var d = renderer.settings
        if !shaders { d.look = .clean; d.curvature = 0 }
        let ok = renderer.renderClean(texture: texture, into: pb, geometry: g, display: d, cache: textureCache(renderer)) {
            if let ov { Self.composite(ov, onto: pb) }
            p.submit(pb, host: now)
        }
        _ = ok
    }

    private func textureCache(_ r: GameRenderer) -> CVMetalTextureCache? {
        lock.lock(); defer { lock.unlock() }
        if cache == nil { CVMetalTextureCacheCreate(nil, nil, r.device, nil, &cache) }
        return cache
    }

    /// Bottom-left banner drawn with CoreGraphics straight into the (finished) pixel buffer.
    static func composite(_ img: CGImage, onto pb: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let base = CVPixelBufferGetBaseAddress(pb),
              let ctx = CGContext(data: base, width: CVPixelBufferGetWidth(pb), height: CVPixelBufferGetHeight(pb), bitsPerComponent: 8,
                                  bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue) else { return }
        let margin = CGFloat(CVPixelBufferGetHeight(pb)) / 40
        let scale = CGFloat(CVPixelBufferGetHeight(pb)) / 1080
        ctx.draw(img, in: CGRect(x: margin, y: margin, width: CGFloat(img.width) * scale, height: CGFloat(img.height) * scale))
    }

    // MARK: mirror (external display / clean window)

    private static func drawMirror(renderer: GameRenderer, texture: MTLTexture, into view: MTKView, integer: Bool) {
        guard view.drawableSize.width > 0, let drawable = view.currentDrawable, let pass = view.currentRenderPassDescriptor,
              let cb = renderer.queue.makeCommandBuffer() else { return }
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        let g = CaptureGeometry.fit(canvasWidth: Int(view.drawableSize.width), canvasHeight: Int(view.drawableSize.height), texHeight: texture.height, aspect: Double(renderer.aspect), integerScale: integer)
        // Fit uses even sizes; the quad is drawn at the exact fractions.
        renderer.encodeClean(cb: cb, pass: pass, texture: texture, geometry: g, display: renderer.settings)
        cb.present(drawable)
        cb.commit()
    }
}

extension GameRenderer {
    /// One draw of the game texture with the renderer's own shader into any render target.
    func encodeClean(cb: MTLCommandBuffer, pass: MTLRenderPassDescriptor, texture tex: MTLTexture, geometry g: CaptureGeometry, display s: DisplaySettings) {
        guard let enc = cb.makeRenderCommandEncoder(descriptor: pass) else { return }
        let tw = Float(tex.width), th = Float(tex.height)
        var u = GameRenderer.Uniforms(scale: g.scale, texSize: SIMD2(tw, th), outSize: SIMD2(Float(g.contentWidth), Float(g.contentHeight)))
        u.filter = s.filter == .sharp ? 0 : (s.filter == .bilinear ? 1 : 2)
        u.look = s.look == .clean ? 0 : (s.look == .crt ? 1 : 2)
        u.scanlines = Float(s.scanlineStrength); u.curvature = Float(s.curvature); u.mask = Float(s.maskStrength)
        enc.setRenderPipelineState(pipeline)
        enc.setVertexBytes(&u, length: MemoryLayout<GameRenderer.Uniforms>.size, index: 0)
        enc.setFragmentBytes(&u, length: MemoryLayout<GameRenderer.Uniforms>.size, index: 0)
        enc.setFragmentTexture(tex, index: 0)
        enc.setFragmentSamplerState(linear, index: 0)
        enc.setFragmentSamplerState(nearest, index: 1)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        enc.endEncoding()
    }

    /// Draws the game (and only the game) into `pb`. `completion` runs when the GPU is done. False if it could not start.
    @discardableResult
    func renderClean(texture tex: MTLTexture, into pb: CVPixelBuffer, geometry g: CaptureGeometry, display: DisplaySettings,
                     cache: CVMetalTextureCache?, completion: @escaping () -> Void) -> Bool {
        guard let cache else { return false }
        var cv: CVMetalTexture?
        guard CVMetalTextureCacheCreateTextureFromImage(nil, cache, pb, nil, .bgra8Unorm, CVPixelBufferGetWidth(pb), CVPixelBufferGetHeight(pb), 0, &cv) == kCVReturnSuccess,
              let cv, let target = CVMetalTextureGetTexture(cv), let cb = queue.makeCommandBuffer() else { return false }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        encodeClean(cb: cb, pass: pass, texture: tex, geometry: g, display: display)
        cb.addCompletedHandler { _ in _ = cv; completion() }
        cb.commit()
        return true
    }

    /// A clean still of the current game picture at the capture resolution, as PNG data. Never includes UI.
    func cleanScreenshotPNG(settings c: CaptureSettings) async -> Data? {
        guard let tex = texture else { return nil }
        let g = CaptureGeometry.make(resolution: c.resolution, integerScale: c.integerScale, texWidth: tex.width, texHeight: tex.height, aspect: Double(aspect))
        var pbOut: CVPixelBuffer?
        let attrs: [CFString: Any] = [kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()]
        CVPixelBufferCreate(nil, g.canvasWidth, g.canvasHeight, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pbOut)
        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
        guard let pb = pbOut else { return nil }
        var d = settings
        if !c.includeShaders { d.look = .clean; d.curvature = 0 }
        let ok = await withCheckedContinuation { (k: CheckedContinuation<Bool, Never>) in
            if !renderClean(texture: tex, into: pb, geometry: g, display: d, cache: cache, completion: { k.resume(returning: true) }) { k.resume(returning: false) }
        }
        return ok ? Self.png(from: pb) : nil
    }

    static func png(from pb: CVPixelBuffer) -> Data? {
        CVPixelBufferLockBaseAddress(pb, .readOnly); defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb),
              let ctx = CGContext(data: base, width: CVPixelBufferGetWidth(pb), height: CVPixelBufferGetHeight(pb), bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue),
              let img = ctx.makeImage() else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, img, nil)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }
}
