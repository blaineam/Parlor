// SPDX-License-Identifier: AGPL-3.0-or-later
import MetalKit
import SwiftUI

/// Metal renderer: uploads the core's software framebuffer and draws it through one configurable
/// fragment pass (scaling + sharp/bilinear/nearest + CRT or LCD look). Hardware-rendered cores are Phase 5.
final class GameRenderer: NSObject, MTKViewDelegate, @unchecked Sendable {
    struct Uniforms {
        var scale = SIMD2<Float>(1, 1)
        var texSize = SIMD2<Float>(1, 1)
        var outSize = SIMD2<Float>(1, 1)
        var offset = SIMD2<Float>(0, 0)       // picture centre in clip space (fill width pins to the top)
        var cropOrigin = SIMD2<Float>(0, 0)   // kept part of the frame, 0...1
        var cropSize = SIMD2<Float>(1, 1)
        var filter: Float = 0       // 0 sharp, 1 bilinear, 2 nearest
        var look: Float = 0         // 0 clean, 1 crt, 2 lcd
        var scanlines: Float = 0
        var curvature: Float = 0
        var mask: Float = 0
        var pad: Float = 0
    }

    let device: MTLDevice
    let queue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState
    let linear: MTLSamplerState
    let nearest: MTLSamplerState
    private(set) var texture: MTLTexture?
    private let lock = NSLock()
    private var pending: (bytes: [UInt8], w: Int, h: Int)?
    private(set) var settings = DisplaySettings()
    /// Display aspect of the core's whole frame (capture and recording use the whole, uncropped frame).
    private(set) var aspect: Float = 4.0 / 3.0
    private(set) var systemID: String?
    private var tracker = BorderTracker(limit: 0)
    /// What is trimmed from the core's frame for the on-screen picture right now.
    private(set) var crop = CropInsets.zero
    private(set) var presentedFrames = 0
    /// Set while the two DS screens are drawn apart (a half-open foldable). Capture keeps the whole frame.
    private var regions: [ScreenRegion]?
    func setRegions(_ r: [ScreenRegion]?) { lock.lock(); regions = r; lock.unlock() }

    /// Clean capture / external output (Sources/Capture). Taps the finished game texture; never sees any UI.
    var captureTap: CaptureRenderTap?

    static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;
    struct U { float2 scale; float2 texSize; float2 outSize; float2 offset; float2 cropOrigin; float2 cropSize; float filter; float look; float scanlines; float curvature; float mask; float pad; };
    struct VOut { float4 pos [[position]]; float2 uv; };
    vertex VOut vs(uint vid [[vertex_id]], constant U &u [[buffer(0)]]) {
        float2 p[4] = { float2(-1,-1), float2(1,-1), float2(-1,1), float2(1,1) };
        float2 t[4] = { float2(0,1), float2(1,1), float2(0,0), float2(1,0) };
        VOut o; o.pos = float4(p[vid] * u.scale + u.offset, 0, 1); o.uv = t[vid]; return o;
    }
    float2 curve(float2 uv, float k) {
        float2 c = uv * 2.0 - 1.0;
        c *= 1.0 + k * dot(c, c) * 0.25;
        return c * 0.5 + 0.5;
    }
    fragment float4 fs(VOut in [[stage_in]], texture2d<float> tex [[texture(0)]],
                       sampler lin [[sampler(0)]], sampler nea [[sampler(1)]], constant U &u [[buffer(0)]]) {
        float2 luv = in.uv;                               // 0...1 across the picture as drawn
        if (u.curvature > 0.0) {
            luv = curve(luv, u.curvature);
            if (luv.x < 0.0 || luv.x > 1.0 || luv.y < 0.0 || luv.y > 1.0) return float4(0, 0, 0, 1);
        }
        float2 uv = u.cropOrigin + luv * u.cropSize;      // position in the core's whole frame
        // Never blend in texels outside the kept part of the frame.
        float2 lo = u.cropOrigin + 0.5 / u.texSize, hi = u.cropOrigin + u.cropSize - 0.5 / u.texSize;
        float4 c;
        if (u.filter > 1.5) {
            c = tex.sample(nea, uv);
        } else if (u.filter > 0.5) {
            c = tex.sample(lin, clamp(uv, lo, hi));
        } else {
            float2 px = uv * u.texSize;
            float2 f = floor(px), r = fract(px);
            // Sharp bilinear: the middle of every texel is sampled at its centre (a flat, crisp pixel); only the narrow band
            // (one output pixel wide) at a texel edge is blended with its neighbour.
            float2 fw = max(fwidth(px), float2(0.0001));
            float2 rr = max(0.5 - 0.5 * fw, float2(0.0));
            float2 cd = r - 0.5;
            float2 w = (cd - clamp(cd, -rr, rr)) / fw + 0.5;
            c = tex.sample(lin, clamp((f + w) / u.texSize, lo, hi));
        }
        if (u.look > 0.5 && u.look < 1.5) {          // CRT: scanlines + aperture mask + vignette
            float y = uv.y * u.texSize.y;
            float s = 0.5 + 0.5 * cos(6.2831853 * y);
            c.rgb *= mix(1.0, 0.55 + 0.45 * s, u.scanlines);
            float m = fmod(in.pos.x, 3.0);
            float3 mk = float3(m < 1.0 ? 1.0 : 1.0 - u.mask, (m >= 1.0 && m < 2.0) ? 1.0 : 1.0 - u.mask, m >= 2.0 ? 1.0 : 1.0 - u.mask);
            c.rgb *= mk;
            float2 q = luv * 2.0 - 1.0;
            c.rgb *= 1.0 - 0.18 * dot(q, q) * 0.5;
            c.rgb *= 1.12;
        } else if (u.look >= 1.5) {                   // LCD: pixel grid with soft gaps
            float2 g = fract(uv * u.texSize);
            float2 d = abs(g - 0.5);
            float edge = smoothstep(0.38, 0.5, max(d.x, d.y));
            c.rgb *= 1.0 - 0.22 * edge * u.scanlines * 2.0;
            c.rgb = c.rgb * 0.94 + 0.02;
        }
        return float4(c.rgb, 1.0);
    }
    """

    init?(view: MTKView) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        self.device = device
        self.queue = queue
        Self.prepare(view, device: device)
        do {
            let lib = try device.makeLibrary(source: GameRenderer.shaderSource, options: nil)
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = lib.makeFunction(name: "vs")
            d.fragmentFunction = lib.makeFunction(name: "fs")
            d.colorAttachments[0].pixelFormat = view.colorPixelFormat
            pipeline = try device.makeRenderPipelineState(descriptor: d)
        } catch { return nil }
        func sampler(_ f: MTLSamplerMinMagFilter) -> MTLSamplerState {
            let sd = MTLSamplerDescriptor()
            sd.minFilter = f; sd.magFilter = f; sd.sAddressMode = .clampToEdge; sd.tAddressMode = .clampToEdge
            return device.makeSamplerState(descriptor: sd)!
        }
        linear = sampler(.linear); nearest = sampler(.nearest)
        super.init()
        view.delegate = self
    }

    private static func prepare(_ view: MTKView, device: MTLDevice) {
        view.device = device
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = surround
        view.preferredFramesPerSecond = 60
        view.framebufferOnly = true
    }

    /// Draws into this view too. SwiftUI can make a second game view (a controller is noticed while the skin's view is up) and keep either one
    /// on screen, in either order, so every view of a session shares the session's one renderer. A view does not keep its delegate alive:
    /// with a renderer per view, the one left on screen could lose its own and stay empty for the whole game.
    func adopt(_ view: MTKView) {
        Self.prepare(view, device: device)
        view.delegate = self
    }

    func configure(settings: DisplaySettings, aspect: Float, system: String? = nil) {
        lock.lock()
        self.settings = settings; self.aspect = aspect; if system != nil { systemID = system }
        let limit = OverscanPresets.autoLimit(system: systemID)
        if tracker.limit != limit { tracker = BorderTracker(limit: limit) }
        lock.unlock()
    }

    /// Called from the emulation thread; copies the pixels.
    func submit(_ pixels: UnsafeRawPointer, width: Int, height: Int) {
        let bytes = [UInt8](UnsafeRawBufferPointer(start: pixels, count: width * height * 4))
        lock.lock()
        pending = (bytes, width, height)
        if settings.crop == .auto { crop = bytes.withUnsafeBufferPointer { tracker.feed(bgra: $0, width: width, height: height) } }
        lock.unlock()
    }

    /// The crop for a frame of this size under the current settings. Call with the lock held.
    private func effectiveCrop(width: Int, height: Int) -> CropInsets {
        switch settings.crop {
        case .off: return .zero
        case .overscan: return OverscanPresets.insets(system: systemID, width: width, height: height)
        case .auto: return crop.clamped(width: width, height: height, fraction: OverscanPresets.autoLimit(system: systemID))
        }
    }

    /// Where the picture sits in a view of `view` (any unit) and which part of the core's frame it shows.
    struct Placement {
        var rect: CGRect
        var crop: CropInsets
        var frameSize: (w: Int, h: Int)
        /// 0...1 part of the whole frame that is shown.
        var kept: (ox: Float, oy: Float, sx: Float, sy: Float) { crop.normalized(width: frameSize.w, height: frameSize.h) }
    }

    private func placement(view: (Float, Float), frame: (w: Int, h: Int), settings s: DisplaySettings, aspect: Float, crop c: CropInsets) -> Placement {
        let kept = c.size(width: frame.w, height: frame.h)
        let a = PictureGeometry.croppedAspect(frameAspect: aspect, width: frame.w, height: frame.h, crop: c)
        let r = PictureGeometry.place(view: view, texture: (Float(kept.w), Float(kept.h)), aspect: a, scaling: s.scaling)
        return Placement(rect: r, crop: c, frameSize: frame)
    }

    /// Placement for the on-screen picture in a view of `size`. nil before the first frame.
    func currentPlacement(viewSize size: CGSize) -> Placement? {
        lock.lock(); defer { lock.unlock() }
        guard let tex = texture, size.width > 0, size.height > 0 else { return nil }
        return placement(view: (Float(size.width), Float(size.height)), frame: (tex.width, tex.height), settings: settings, aspect: aspect, crop: effectiveCrop(width: tex.width, height: tex.height))
    }

    /// Size the picture is drawn at inside a view of `view` size. Kept for callers that do not crop.
    static func drawSize(view: (Float, Float), texture: (Float, Float), aspect: Float, scaling: DisplaySettings.Scaling) -> (Float, Float) {
        PictureGeometry.drawSize(view: view, texture: texture, aspect: aspect, scaling: scaling)
    }

    /// Maps a point in the game view (any unit, `size` is the view's size in the same unit) to a position inside the
    /// core's whole video frame, 0...1 on both axes, clamped to the frame. nil before the first frame.
    func framePoint(_ p: CGPoint, viewSize size: CGSize) -> CGPoint? {
        lock.lock(); let split = regions; let tex = texture; lock.unlock()
        if let split, let tex { return ScreenRegion.framePoint(p, regions: split, frameWidth: tex.width, frameHeight: tex.height, view: size) }
        guard let pl = currentPlacement(viewSize: size), pl.rect.width > 0, pl.rect.height > 0 else { return nil }
        let nx = (Float(p.x) - Float(pl.rect.minX)) / Float(pl.rect.width), ny = (Float(p.y) - Float(pl.rect.minY)) / Float(pl.rect.height)
        let k = pl.kept
        return CGPoint(x: Double(min(1, max(0, k.ox + min(1, max(0, nx)) * k.sx))), y: Double(min(1, max(0, k.oy + min(1, max(0, ny)) * k.sy))))
    }

    /// Where a frame position (0...1) lands in a view of `size`; the inverse of `framePoint` (for drawing a cursor).
    func viewPoint(frame f: CGPoint, viewSize size: CGSize) -> CGPoint? {
        lock.lock(); let split = regions; let tex = texture; lock.unlock()
        if let split, let tex { return ScreenRegion.viewPoint(frame: f, regions: split, frameWidth: tex.width, frameHeight: tex.height, view: size) }
        guard let pl = currentPlacement(viewSize: size), pl.kept.sx > 0, pl.kept.sy > 0 else { return nil }
        let k = pl.kept
        let nx = (Float(f.x) - k.ox) / k.sx, ny = (Float(f.y) - k.oy) / k.sy
        return CGPoint(x: pl.rect.minX + Double(nx) * pl.rect.width, y: pl.rect.minY + Double(ny) * pl.rect.height)
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    /// Uploads the newest core frame (if any) to the GPU texture. Returns true when there was one.
    @discardableResult
    func flushPending() -> Bool {
        lock.lock(); let frame = pending; pending = nil; lock.unlock()
        guard let f = frame else { return false }
        if texture == nil || texture!.width != f.w || texture!.height != f.h {
            let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: f.w, height: f.h, mipmapped: false)
            texture = device.makeTexture(descriptor: td)
        }
        f.bytes.withUnsafeBytes { texture?.replace(region: MTLRegionMake2D(0, 0, f.w, f.h), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: f.w * 4) }
        presentedFrames += 1
        return true
    }

    func draw(in view: MTKView) {
        let newFrame = flushPending()
        lock.lock(); let s = settings; let aspect = aspect; let split = regions; let crop = texture.map { effectiveCrop(width: $0.width, height: $0.height) } ?? .zero; lock.unlock()
        defer { if let tap = captureTap, let t = texture { tap.afterDraw(renderer: self, texture: t, newFrame: newFrame) } }
        #if os(macOS)
        setSeeThrough(split != nil, view: view)
        #else
        setSeeThrough(split != nil || (view as? GameView)?.onShell == true, view: view)
        #endif
        guard let tex = texture, let drawable = view.currentDrawable, let pass = view.currentRenderPassDescriptor,
              let cb = queue.makeCommandBuffer(), let enc = cb.makeRenderCommandEncoder(descriptor: pass) else { return }
        let target = (Float(view.drawableSize.width), Float(view.drawableSize.height))
        if let split {
            for region in split {
                encodeRegion(enc, tex: tex, target: target, settings: s, region: region)
            }
        } else {
            encodeGame(enc, tex: tex, target: target, settings: s, aspect: aspect, crop: crop)
        }
        enc.endEncoding()
        cb.present(drawable)
        cb.commit()
    }

    /// With the two screens placed apart the view spans both and whatever lies between them (the skin's shell, its buttons),
    /// so everything outside the screens has to stay transparent. The stage draws the dark boxes behind the screens. A single
    /// picture on a skin's shell does the same with the room it does not fill.
    private func setSeeThrough(_ seeThrough: Bool, view: MTKView) {
        let alpha: Double = seeThrough ? 0 : 1
        guard view.clearColor.alpha != alpha else { return }
        view.clearColor = seeThrough ? MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0) : Self.surround
        #if !os(macOS)
        view.isOpaque = !seeThrough
        view.layer.isOpaque = !seeThrough
        #endif
    }

    /// The colour around the picture.
    static let surround = MTLClearColor(red: 0.03, green: 0.02, blue: 0.08, alpha: 1)

    /// The one draw call that puts the game picture on a target of `target` pixels (shared by the window and the debug snapshot).
    func encodeGame(_ enc: MTLRenderCommandEncoder, tex: MTLTexture, target: (Float, Float), settings s: DisplaySettings, aspect: Float, crop: CropInsets = .zero) {
        let (vw, vh) = target
        let tw = Float(tex.width), th = Float(tex.height)
        let pl = placement(view: target, frame: (tex.width, tex.height), settings: s, aspect: aspect, crop: crop)
        let k = pl.kept
        encodeQuad(enc, tex: tex, target: (vw, vh), settings: s, rect: pl.rect, origin: SIMD2(k.ox, k.oy), size: SIMD2(k.sx, k.sy), texSize: SIMD2(tw, th))
    }

    private func encodeRegion(_ enc: MTLRenderCommandEncoder, tex: MTLTexture, target: (Float, Float), settings s: DisplaySettings, region: ScreenRegion) {
        let src = region.source(frameWidth: tex.width, frameHeight: tex.height)
        let rect = region.rect(frameWidth: tex.width, frameHeight: tex.height, view: CGSize(width: Double(target.0), height: Double(target.1)))
        encodeQuad(enc, tex: tex, target: target, settings: s, rect: rect, origin: SIMD2(Float(src.minX), Float(src.minY)),
                   size: SIMD2(Float(src.width), Float(src.height)), texSize: SIMD2(Float(tex.width), Float(tex.height)))
    }

    private func encodeQuad(_ enc: MTLRenderCommandEncoder, tex: MTLTexture, target: (Float, Float), settings s: DisplaySettings, rect: CGRect,
                            origin: SIMD2<Float>, size: SIMD2<Float>, texSize: SIMD2<Float>) {
        let (vw, vh) = target
        let w = Float(rect.width), h = Float(rect.height)
        let cx = Float(rect.midX), cy = Float(rect.midY)
        var u = GameRenderer.Uniforms(scale: SIMD2(w / vw, h / vh), texSize: texSize, outSize: SIMD2(w, h),
                                      offset: SIMD2(cx / vw * 2 - 1, 1 - cy / vh * 2), cropOrigin: origin, cropSize: size)
        u.filter = s.filter == .sharp ? 0 : (s.filter == .bilinear ? 1 : 2)
        u.look = s.look == .clean ? 0 : (s.look == .crt ? 1 : 2)
        u.scanlines = Float(s.scanlineStrength); u.curvature = Float(s.curvature); u.mask = Float(s.maskStrength)
        enc.setRenderPipelineState(pipeline)
        enc.setVertexBytes(&u, length: MemoryLayout<Uniforms>.size, index: 0)
        enc.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.size, index: 0)
        enc.setFragmentTexture(tex, index: 0)
        enc.setFragmentSamplerState(linear, index: 0)
        enc.setFragmentSamplerState(nearest, index: 1)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }

    #if DEBUG
    /// Debug hook: the picture exactly as the window would present it at `width` x `height` (BGRA bytes), for the autoplay checks.
    func debugPresentedBGRA(width: Int, height: Int) -> [UInt8]? {
        flushPending()
        guard let tex = texture else { return nil }
        lock.lock(); let s = settings; let aspect = aspect; let crop = effectiveCrop(width: tex.width, height: tex.height); lock.unlock()
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        td.usage = [.renderTarget]; td.storageMode = .shared
        guard let out = device.makeTexture(descriptor: td) else { return nil }
        let pd = MTLRenderPassDescriptor()
        pd.colorAttachments[0].texture = out; pd.colorAttachments[0].loadAction = .clear; pd.colorAttachments[0].storeAction = .store
        pd.colorAttachments[0].clearColor = MTLClearColor(red: 0.03, green: 0.02, blue: 0.08, alpha: 1)
        guard let cb = queue.makeCommandBuffer(), let enc = cb.makeRenderCommandEncoder(descriptor: pd) else { return nil }
        encodeGame(enc, tex: tex, target: (Float(width), Float(height)), settings: s, aspect: aspect, crop: crop)
        enc.endEncoding(); cb.commit(); cb.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        out.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return bytes
    }
    #endif
}

#if os(macOS)
struct MetalGameView: NSViewRepresentable {
    let make: (MTKView) -> Void
    func makeNSView(context: Context) -> MTKView { let v = MTKView(); make(v); return v }
    func updateNSView(_ nsView: MTKView, context: Context) {}
}
#else
/// The view a game is drawn in. Views of one session share its renderer, so what lies behind each one is the view's own business.
final class GameView: MTKView {
    /// A skin's shell is behind this view: whatever the picture leaves free stays see-through, so the shell reaches the picture
    /// instead of a dark band.
    var onShell = false
}

struct MetalGameView: UIViewRepresentable {
    var onShell = false
    let make: (MTKView) -> Void
    func makeUIView(context: Context) -> GameView { let v = GameView(); v.onShell = onShell; make(v); return v }
    func updateUIView(_ uiView: GameView, context: Context) { uiView.onShell = onShell }
}
#endif
