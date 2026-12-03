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
    private(set) var aspect: Float = 4.0 / 3.0
    private(set) var presentedFrames = 0
    /// Clean capture / external output (Sources/Capture). Taps the finished game texture; never sees any UI.
    var captureTap: CaptureRenderTap?

    static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;
    struct U { float2 scale; float2 texSize; float2 outSize; float filter; float look; float scanlines; float curvature; float mask; float pad; };
    struct VOut { float4 pos [[position]]; float2 uv; };
    vertex VOut vs(uint vid [[vertex_id]], constant U &u [[buffer(0)]]) {
        float2 p[4] = { float2(-1,-1), float2(1,-1), float2(-1,1), float2(1,1) };
        float2 t[4] = { float2(0,1), float2(1,1), float2(0,0), float2(1,0) };
        VOut o; o.pos = float4(p[vid] * u.scale, 0, 1); o.uv = t[vid]; return o;
    }
    float2 curve(float2 uv, float k) {
        float2 c = uv * 2.0 - 1.0;
        c *= 1.0 + k * dot(c, c) * 0.25;
        return c * 0.5 + 0.5;
    }
    fragment float4 fs(VOut in [[stage_in]], texture2d<float> tex [[texture(0)]],
                       sampler lin [[sampler(0)]], sampler nea [[sampler(1)]], constant U &u [[buffer(0)]]) {
        float2 uv = in.uv;
        if (u.curvature > 0.0) {
            uv = curve(uv, u.curvature);
            if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) return float4(0, 0, 0, 1);
        }
        float4 c;
        if (u.filter > 1.5) {
            c = tex.sample(nea, uv);
        } else if (u.filter > 0.5) {
            c = tex.sample(lin, uv);
        } else {
            float2 px = uv * u.texSize;
            float2 f = floor(px), r = fract(px);
            // Sharp bilinear: the middle of every texel is sampled at its centre (a flat, crisp pixel); only the narrow band
            // (one output pixel wide) at a texel edge is blended with its neighbour.
            float2 fw = max(fwidth(px), float2(0.0001));
            float2 rr = max(0.5 - 0.5 * fw, float2(0.0));
            float2 cd = r - 0.5;
            float2 w = (cd - clamp(cd, -rr, rr)) / fw + 0.5;
            c = tex.sample(lin, (f + w) / u.texSize);
        }
        if (u.look > 0.5 && u.look < 1.5) {          // CRT: scanlines + aperture mask + vignette
            float y = uv.y * u.texSize.y;
            float s = 0.5 + 0.5 * cos(6.2831853 * y);
            c.rgb *= mix(1.0, 0.55 + 0.45 * s, u.scanlines);
            float m = fmod(in.pos.x, 3.0);
            float3 mk = float3(m < 1.0 ? 1.0 : 1.0 - u.mask, (m >= 1.0 && m < 2.0) ? 1.0 : 1.0 - u.mask, m >= 2.0 ? 1.0 : 1.0 - u.mask);
            c.rgb *= mk;
            float2 q = uv * 2.0 - 1.0;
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
        view.device = device
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0.03, green: 0.02, blue: 0.08, alpha: 1)
        view.preferredFramesPerSecond = 60
        view.framebufferOnly = true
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

    func configure(settings: DisplaySettings, aspect: Float) {
        lock.lock(); self.settings = settings; self.aspect = aspect; lock.unlock()
    }

    /// Called from the emulation thread; copies the pixels.
    func submit(_ pixels: UnsafeRawPointer, width: Int, height: Int) {
        let bytes = [UInt8](UnsafeRawBufferPointer(start: pixels, count: width * height * 4))
        lock.lock(); pending = (bytes, width, height); lock.unlock()
    }

    /// Size the picture is drawn at inside a view of `view` size. Shared by the draw pass and touch mapping.
    static func drawSize(view: (Float, Float), texture: (Float, Float), aspect: Float, scaling: DisplaySettings.Scaling) -> (Float, Float) {
        let (vw, vh) = view, (tw, th) = texture
        var w = min(vw, vh * aspect), h = w / aspect
        switch scaling {
        case .integer:
            let k = floor(min(vw / tw, vh / (th * (tw / th) / aspect)))
            if k >= 1 { w = tw * k; h = w / aspect }
        case .fill: w = vw; h = vh
        case .aspectFit: break
        }
        return (w, h)
    }

    /// Maps a point in the game view (any unit, `size` is the view's size in the same unit) to a position inside the
    /// core's whole video frame, 0...1 on both axes, clamped to the frame. nil before the first frame.
    func framePoint(_ p: CGPoint, viewSize size: CGSize) -> CGPoint? {
        lock.lock(); let s = settings, aspect = aspect; lock.unlock()
        guard let tex = texture, size.width > 0, size.height > 0 else { return nil }
        let (w, h) = GameRenderer.drawSize(view: (Float(size.width), Float(size.height)), texture: (Float(tex.width), Float(tex.height)), aspect: aspect, scaling: s.scaling)
        let x0 = (Float(size.width) - w) / 2, y0 = (Float(size.height) - h) / 2
        let nx = (Float(p.x) - x0) / w, ny = (Float(p.y) - y0) / h
        return CGPoint(x: Double(min(1, max(0, nx))), y: Double(min(1, max(0, ny))))
    }

    /// Where a frame position (0...1) lands in a view of `size`; the inverse of `framePoint` (for drawing a cursor).
    func viewPoint(frame f: CGPoint, viewSize size: CGSize) -> CGPoint? {
        lock.lock(); let s = settings, aspect = aspect; lock.unlock()
        guard let tex = texture, size.width > 0, size.height > 0 else { return nil }
        let (w, h) = GameRenderer.drawSize(view: (Float(size.width), Float(size.height)), texture: (Float(tex.width), Float(tex.height)), aspect: aspect, scaling: s.scaling)
        let x0 = (Float(size.width) - w) / 2, y0 = (Float(size.height) - h) / 2
        return CGPoint(x: Double(x0 + Float(f.x) * w), y: Double(y0 + Float(f.y) * h))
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
        lock.lock(); let s = settings; let aspect = aspect; lock.unlock()
        let newFrame = flushPending()
        defer { if let tap = captureTap, let t = texture { tap.afterDraw(renderer: self, texture: t, newFrame: newFrame) } }
        guard let tex = texture, let drawable = view.currentDrawable, let pass = view.currentRenderPassDescriptor,
              let cb = queue.makeCommandBuffer(), let enc = cb.makeRenderCommandEncoder(descriptor: pass) else { return }
        encodeGame(enc, tex: tex, target: (Float(view.drawableSize.width), Float(view.drawableSize.height)), settings: s, aspect: aspect)
        enc.endEncoding()
        cb.present(drawable)
        cb.commit()
    }

    /// The one draw call that puts the game picture on a target of `target` pixels (shared by the window and the debug snapshot).
    func encodeGame(_ enc: MTLRenderCommandEncoder, tex: MTLTexture, target: (Float, Float), settings s: DisplaySettings, aspect: Float) {
        let (vw, vh) = target
        let tw = Float(tex.width), th = Float(tex.height)
        let (w, h) = GameRenderer.drawSize(view: (vw, vh), texture: (tw, th), aspect: aspect, scaling: s.scaling)
        var u = GameRenderer.Uniforms(scale: SIMD2(w / vw, h / vh), texSize: SIMD2(tw, th), outSize: SIMD2(w, h))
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
        lock.lock(); let s = settings; let aspect = aspect; lock.unlock()
        guard let tex = texture else { return nil }
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        td.usage = [.renderTarget]; td.storageMode = .shared
        guard let out = device.makeTexture(descriptor: td) else { return nil }
        let pd = MTLRenderPassDescriptor()
        pd.colorAttachments[0].texture = out; pd.colorAttachments[0].loadAction = .clear; pd.colorAttachments[0].storeAction = .store
        pd.colorAttachments[0].clearColor = MTLClearColor(red: 0.03, green: 0.02, blue: 0.08, alpha: 1)
        guard let cb = queue.makeCommandBuffer(), let enc = cb.makeRenderCommandEncoder(descriptor: pd) else { return nil }
        encodeGame(enc, tex: tex, target: (Float(width), Float(height)), settings: s, aspect: aspect)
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
struct MetalGameView: UIViewRepresentable {
    let make: (MTKView) -> Void
    func makeUIView(context: Context) -> MTKView { let v = MTKView(); make(v); return v }
    func updateUIView(_ uiView: MTKView, context: Context) {}
}
#endif
