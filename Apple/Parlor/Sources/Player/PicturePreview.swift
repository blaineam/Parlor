// SPDX-License-Identifier: AGPL-3.0-or-later
import CoreGraphics
import ImageIO
import MetalKit
import SwiftUI

/// A sample frame run through the real `GameRenderer` (the same Metal pass the game uses), so Scaling, Filter and the CRT / LCD looks
/// in the preview match what the game will show. The frame is the game's saved last frame when there is one, else a generated test
/// card (no bundled image). Redraws only when the settings change.
struct PicturePreview: View {
    let settings: DisplaySettings
    var system: GameSystem?
    var game: Game?

    var body: some View {
        let sample = PictureSample.make(system: system, game: game)
        PreviewMetalView(settings: settings, sample: sample, systemID: system?.id)
            .aspectRatio(CGFloat(sample.aspect), contentMode: .fit)
            #if os(tvOS)
            .frame(maxHeight: 430)   // at full width it filled the screen, and with the first control below the fold the page could not be moved
            #endif
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: Metrics.rSmall, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Metrics.rSmall, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
            .accessibilityLabel("Picture preview")
            .accessibilityHint("Shows how the game will look with these settings")
            .parlorReadable(radius: Metrics.rSmall)
    }
}

/// One BGRA frame plus the display aspect it should be shown at.
struct PictureSample {
    let width: Int, height: Int, aspect: Float
    let bgra: [UInt8]

    static func make(system: GameSystem?, game: Game?) -> PictureSample {
        let size = nativeSize(system)
        if let game, let s = fromLastFrame(game) { return s }
        let key = "\(size.w)x\(size.h)"
        if let c = cache[key] { return c }
        let c = PictureSample(width: size.w, height: size.h, aspect: size.aspect, bgra: testCard(size.w, size.h))
        cache[key] = c
        return c
    }
    nonisolated(unsafe) private static var cache: [String: PictureSample] = [:]

    private static func nativeSize(_ system: GameSystem?) -> (w: Int, h: Int, aspect: Float) {
        switch system?.id {
        case "gb", "gbc": return (160, 144, 160.0 / 144.0)
        case "gba": return (240, 160, 1.5)
        case "lynx": return (160, 102, 160.0 / 102.0)
        default: return (256, 224, 4.0 / 3.0)
        }
    }

    private static func fromLastFrame(_ game: Game) -> PictureSample? {
        guard let src = CGImageSourceCreateWithURL(LastFrame.url(for: game) as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        // Scale to a console-like height so scanlines and the grid have rows to work with.
        let h = min(img.height, 240), w = max(1, Int((Float(h) * Float(img.width) / Float(img.height)).rounded()))
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ok = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return false }
            ctx.interpolationQuality = .none
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? PictureSample(width: w, height: h, aspect: Float(w) / Float(h), bgra: px) : nil
    }

    /// Colour bars, a grey ramp, fine lines and a checker (they show scanlines, the LCD grid and scaling), a circle, and a pixel sprite. No yellow.
    static func testCard(_ w: Int, _ h: Int) -> [UInt8] {
        var px = [UInt8](repeating: 0, count: w * h * 4)
        func put(_ x: Int, _ y: Int, _ r: Int, _ g: Int, _ b: Int) {
            guard x >= 0, y >= 0, x < w, y < h else { return }
            let i = (y * w + x) * 4
            px[i] = UInt8(max(0, min(255, b))); px[i + 1] = UInt8(max(0, min(255, g))); px[i + 2] = UInt8(max(0, min(255, r))); px[i + 3] = 255
        }
        let bars: [(Int, Int, Int)] = [(255, 243, 234), (46, 230, 255), (61, 255, 176), (255, 77, 157), (255, 59, 78), (154, 107, 255), (40, 60, 220), (10, 10, 26)]
        let barH = h * 2 / 5, rampH = h / 10, bodyTop = barH + rampH
        for y in 0..<h { for x in 0..<w {
            if y < barH { let c = bars[x * bars.count / w]; put(x, y, c.0, c.1, c.2) }
            else if y < bodyTop { let v = x * 255 / max(1, w - 1); put(x, y, v, v, v) }
            else { let v = 22 + (y - bodyTop) * 28 / max(1, h - bodyTop); put(x, y, v, v, v + 24) }
        } }
        // Fine detail in the lower band: vertical and horizontal 1-pixel lines and a checker.
        let bandH = h - bodyTop, u = max(4, w / 32)
        for y in bodyTop..<h { for x in 0..<w {
            let lx = x - u, ly = y - bodyTop - u / 2
            if lx >= 0, lx < u * 6, ly >= 0, ly < bandH - u {
                if lx < u * 2 { if lx % 2 == 0 { put(x, y, 240, 240, 255) } }
                else if lx < u * 4 { if ly % 2 == 0 { put(x, y, 240, 240, 255) } }
                else if ((lx / 2) + (ly / 2)) % 2 == 0 { put(x, y, 240, 240, 255) }
            }
        } }
        // Circle and diagonal for edges at every angle.
        let cx = w / 2 + u, cy = bodyTop + bandH / 2, rad = max(6, bandH / 2 - 3)
        for a in 0..<720 {
            let t = Double(a) / 720 * 2 * .pi
            put(cx + Int(cos(t) * Double(rad)), cy + Int(sin(t) * Double(rad)), 46, 230, 255)
            put(cx + Int(cos(t) * Double(rad - 1)), cy + Int(sin(t) * Double(rad - 1)), 46, 230, 255)
        }
        for i in 0..<(rad * 2) { put(cx - rad + i, cy - rad + i, 255, 77, 157) }
        // Sprite: an 8x8 heart shape in the lower right, drawn at 2x.
        let sprite = ["00000000", "01100110", "11111111", "11111111", "11111111", "01111110", "00111100", "00011000"]
        let sx = w - 26 - u, sy = bodyTop + 6
        for (j, row) in sprite.enumerated() { for (i, ch) in row.enumerated() where ch == "1" {
            for dy in 0..<2 { for dx in 0..<2 { put(sx + i * 2 + dx, sy + j * 2 + dy, 255, 77, 157) } }
        } }
        return px
    }
}

private final class PreviewCoordinator {
    var renderer: GameRenderer?
    var sampleKey = ""
}

private func previewSampleKey(_ s: PictureSample) -> String { "\(s.width)x\(s.height)@\(s.aspect)#\(s.bgra.prefix(256).reduce(0) { $0 &+ Int($1) })" }

#if os(macOS)
private struct PreviewMetalView: NSViewRepresentable {
    let settings: DisplaySettings
    let sample: PictureSample
    var systemID: String?
    func makeCoordinator() -> PreviewCoordinator { PreviewCoordinator() }
    func makeNSView(context: Context) -> MTKView { let v = MTKView(); setup(v, context.coordinator); return v }
    func updateNSView(_ v: MTKView, context: Context) { update(v, context.coordinator) }
}
#else
private struct PreviewMetalView: UIViewRepresentable {
    let settings: DisplaySettings
    let sample: PictureSample
    var systemID: String?
    func makeCoordinator() -> PreviewCoordinator { PreviewCoordinator() }
    func makeUIView(context: Context) -> MTKView { let v = MTKView(); setup(v, context.coordinator); return v }
    func updateUIView(_ v: MTKView, context: Context) { update(v, context.coordinator) }
}
#endif

private extension PreviewMetalView {
    func setup(_ v: MTKView, _ c: PreviewCoordinator) {
        c.renderer = GameRenderer(view: v)
        v.isPaused = true; v.enableSetNeedsDisplay = true   // draw on demand, never per frame
        update(v, c)
    }
    func update(_ v: MTKView, _ c: PreviewCoordinator) {
        guard let r = c.renderer else { return }
        let key = previewSampleKey(sample)
        if key != c.sampleKey {
            c.sampleKey = key
            sample.bgra.withUnsafeBytes { r.submit($0.baseAddress!, width: sample.width, height: sample.height) }
        }
        r.configure(settings: settings, aspect: sample.aspect, system: systemID)
        #if os(macOS)
        v.setNeedsDisplay(v.bounds)
        #else
        v.setNeedsDisplay()
        #endif
    }
}
