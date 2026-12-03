// SPDX-License-Identifier: AGPL-3.0-or-later
import MetalKit
import SwiftUI

/// Phase 0 renderer: uploads the core's software framebuffer to a texture and draws it with
/// nearest-neighbour scaling (integer when it fits) plus an optional scanline pass, which
/// proves the shader pipeline that Phase 1 grows into a multi-pass system.
final class GameRenderer: NSObject, MTKViewDelegate, @unchecked Sendable {
    struct Uniforms {
        var scale: SIMD2<Float>
        var texSize: SIMD2<Float>
        var scanlines: Float
        var _pad: Float = 0
    }

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let sampler: MTLSamplerState
    private var texture: MTLTexture?
    private let lock = NSLock()
    private var pending: LibretroCore.VideoFrame?
    var scanlines: Bool = false
    var aspect: Float = 1
    private(set) var presentedFrames = 0

    static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;
    struct U { float2 scale; float2 texSize; float scanlines; float pad; };
    struct VOut { float4 pos [[position]]; float2 uv; };
    vertex VOut vs(uint vid [[vertex_id]], constant U &u [[buffer(0)]]) {
        float2 p[4] = { float2(-1,-1), float2(1,-1), float2(-1,1), float2(1,1) };
        float2 t[4] = { float2(0,1), float2(1,1), float2(0,0), float2(1,0) };
        VOut o; o.pos = float4(p[vid] * u.scale, 0, 1); o.uv = t[vid]; return o;
    }
    fragment float4 fs(VOut in [[stage_in]], texture2d<float> tex [[texture(0)]],
                       sampler s [[sampler(0)]], constant U &u [[buffer(0)]]) {
        // Sharp-bilinear: snap to texel centres, blend only at edges.
        float2 px = in.uv * u.texSize;
        float2 f = floor(px), r = fract(px);
        float2 w = clamp((r - 0.5) / fwidth(px) + 0.5, 0.0, 1.0);
        float4 c = tex.sample(s, (f + w) / u.texSize);
        if (u.scanlines > 0.5) {
            float line = 0.75 + 0.25 * sin(px.y * 6.2831853);
            c.rgb *= line;
        }
        return c;
    }
    """

    init?(view: MTKView) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        self.device = device
        self.queue = queue
        view.device = device
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0.04, green: 0.04, blue: 0.06, alpha: 1)
        view.preferredFramesPerSecond = 60
        do {
            let lib = try device.makeLibrary(source: GameRenderer.shaderSource, options: nil)
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = lib.makeFunction(name: "vs")
            d.fragmentFunction = lib.makeFunction(name: "fs")
            d.colorAttachments[0].pixelFormat = view.colorPixelFormat
            pipeline = try device.makeRenderPipelineState(descriptor: d)
        } catch { return nil }
        let sd = MTLSamplerDescriptor()
        sd.minFilter = .linear; sd.magFilter = .linear
        sd.sAddressMode = .clampToEdge; sd.tAddressMode = .clampToEdge
        sampler = device.makeSamplerState(descriptor: sd)!
        super.init()
        view.delegate = self
    }

    /// Called from the emulation thread.
    func submit(_ frame: LibretroCore.VideoFrame) {
        lock.lock(); pending = frame; lock.unlock()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        lock.lock(); let frame = pending; pending = nil; lock.unlock()
        if let f = frame {
            if texture == nil || texture!.width != f.width || texture!.height != f.height {
                let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: f.width, height: f.height, mipmapped: false)
                texture = device.makeTexture(descriptor: td)
            }
            f.bgra.withUnsafeBytes {
                texture?.replace(region: MTLRegionMake2D(0, 0, f.width, f.height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: f.width * 4)
            }
            presentedFrames += 1
        }
        guard let tex = texture, let drawable = view.currentDrawable, let pass = view.currentRenderPassDescriptor,
              let cb = queue.makeCommandBuffer(), let enc = cb.makeRenderCommandEncoder(descriptor: pass) else { return }

        // Fit with core aspect; use integer scale when at least 1x fits.
        let vw = Float(view.drawableSize.width), vh = Float(view.drawableSize.height)
        let tw = Float(tex.width), th = Float(tex.height)
        let targetAspect = aspect > 0 ? aspect : tw / th
        var w = min(vw, vh * targetAspect), h = w / targetAspect
        let k = floor(min(vw / tw, vh / th))
        if k >= 1 && abs(targetAspect - tw / th) < 0.01 { w = tw * k; h = th * k }
        var u = Uniforms(scale: SIMD2(w / vw, h / vh), texSize: SIMD2(tw, th), scanlines: scanlines ? 1 : 0)
        enc.setRenderPipelineState(pipeline)
        enc.setVertexBytes(&u, length: MemoryLayout<Uniforms>.size, index: 0)
        enc.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.size, index: 0)
        enc.setFragmentTexture(tex, index: 0)
        enc.setFragmentSamplerState(sampler, index: 0)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        enc.endEncoding()
        cb.present(drawable)
        cb.commit()
    }
}

#if os(iOS) || os(tvOS)
struct MetalGameView: UIViewRepresentable {
    let renderer: (MTKView) -> GameRenderer?
    func makeUIView(context: Context) -> MTKView {
        let v = MTKView()
        context.coordinator.renderer = renderer(v)
        return v
    }
    func updateUIView(_ uiView: MTKView, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var renderer: GameRenderer? }
}
#else
struct MetalGameView: NSViewRepresentable {
    let renderer: (MTKView) -> GameRenderer?
    func makeNSView(context: Context) -> MTKView {
        let v = MTKView()
        context.coordinator.renderer = renderer(v)
        return v
    }
    func updateNSView(_ nsView: MTKView, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var renderer: GameRenderer? }
}
#endif
