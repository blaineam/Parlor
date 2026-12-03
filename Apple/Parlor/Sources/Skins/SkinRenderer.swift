// SPDX-License-Identifier: AGPL-3.0-or-later
#if canImport(UIKit)
import UIKit
import CoreGraphics

extension RGBA {
    var ui: UIColor { UIColor(red: r, green: g, blue: b, alpha: a) }
    static func ui(_ hex: String, fallback: UIColor = .gray) -> UIColor { RGBA(hex: hex)?.ui ?? fallback }
}

/// Draws a skin's controls with CoreGraphics. Used by the live overlay, picker thumbnails and tests.
enum SkinRenderer {
    static func draw(controls: [SkinLayout.ResolvedControl], output: TouchOutput, alpha: Double, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setAlpha(alpha)
        for c in controls {
            let on = output.pressedControls.contains(c.index)
            switch c.control.kind {
            case .button: drawButton(c, pressed: on, in: ctx)
            case .dpad: drawDpad(c, mask: output.mask, in: ctx)
            case .stick: drawStick(c, offset: output.stickOffsets[c.index] ?? .zero, in: ctx)
            }
        }
        ctx.restoreGState()
    }

    private static func path(_ shape: ControlShape, _ r: CGRect) -> UIBezierPath {
        switch shape {
        case .circle: UIBezierPath(ovalIn: r)
        case .capsule: UIBezierPath(roundedRect: r, cornerRadius: min(r.width, r.height) / 2)
        case .roundRect: UIBezierPath(roundedRect: r, cornerRadius: min(r.width, r.height) * 0.22)
        case .rect: UIBezierPath(rect: r)
        }
    }

    private static func drawButton(_ c: SkinLayout.ResolvedControl, pressed: Bool, in ctx: CGContext) {
        let st = c.control.style
        let p = path(c.control.shape, c.frame)
        if st.hidden {
            if pressed { UIColor.white.withAlphaComponent(0.28).setFill(); p.fill() }
            return
        }
        RGBA.ui(pressed ? st.pressedFill : st.fill).setFill(); p.fill()
        if let s = st.stroke { RGBA.ui(s).setStroke(); p.lineWidth = 1.5; p.stroke() }
        if let label = st.label { drawLabel(label, in: c.frame, color: RGBA.ui(st.text), pressed: pressed) }
    }

    private static func drawLabel(_ s: String, in r: CGRect, color: UIColor, pressed: Bool) {
        let size = min(r.height * (r.width > r.height * 1.5 ? 0.42 : 0.4), 24)
        let font = UIFont.systemFont(ofSize: size, weight: .semibold)
        let a: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: pressed ? UIColor.white : color]
        let sz = (s as NSString).size(withAttributes: a)
        (s as NSString).draw(at: CGPoint(x: r.midX - sz.width / 2, y: r.midY - sz.height / 2), withAttributes: a)
    }

    private static func drawDpad(_ c: SkinLayout.ResolvedControl, mask: UInt16, in ctx: CGContext) {
        let st = c.control.style
        if st.hidden { return }
        let f = c.frame, t = f.width / 3
        let vertical = CGRect(x: f.midX - t / 2, y: f.minY, width: t, height: f.height)
        let horizontal = CGRect(x: f.minX, y: f.midY - t / 2, width: f.width, height: t)
        let cross = UIBezierPath(roundedRect: vertical, cornerRadius: t * 0.28)
        cross.append(UIBezierPath(roundedRect: horizontal, cornerRadius: t * 0.28))
        RGBA.ui(st.fill).setFill(); cross.fill()
        if let s = st.stroke { RGBA.ui(s).setStroke(); cross.lineWidth = 1.5; cross.stroke() }
        let arms: [(PadID, CGRect)] = [
            (.up, CGRect(x: vertical.minX, y: f.minY, width: t, height: t)),
            (.down, CGRect(x: vertical.minX, y: f.maxY - t, width: t, height: t)),
            (.left, CGRect(x: f.minX, y: horizontal.minY, width: t, height: t)),
            (.right, CGRect(x: f.maxX - t, y: horizontal.minY, width: t, height: t)),
        ]
        for (pad, r) in arms {
            if mask & pad.bit != 0 { RGBA.ui(st.pressedFill).setFill(); UIBezierPath(roundedRect: r.insetBy(dx: 2, dy: 2), cornerRadius: t * 0.22).fill() }
            // Small chevron so the arms read at a glance.
            let cx = r.midX, cy = r.midY, k = t * 0.16
            let ch = UIBezierPath()
            switch pad {
            case .up: ch.move(to: CGPoint(x: cx - k, y: cy + k * 0.6)); ch.addLine(to: CGPoint(x: cx, y: cy - k * 0.8)); ch.addLine(to: CGPoint(x: cx + k, y: cy + k * 0.6))
            case .down: ch.move(to: CGPoint(x: cx - k, y: cy - k * 0.6)); ch.addLine(to: CGPoint(x: cx, y: cy + k * 0.8)); ch.addLine(to: CGPoint(x: cx + k, y: cy - k * 0.6))
            case .left: ch.move(to: CGPoint(x: cx + k * 0.6, y: cy - k)); ch.addLine(to: CGPoint(x: cx - k * 0.8, y: cy)); ch.addLine(to: CGPoint(x: cx + k * 0.6, y: cy + k))
            default: ch.move(to: CGPoint(x: cx - k * 0.6, y: cy - k)); ch.addLine(to: CGPoint(x: cx + k * 0.8, y: cy)); ch.addLine(to: CGPoint(x: cx - k * 0.6, y: cy + k))
            }
            ch.lineWidth = max(2, t * 0.07); ch.lineCapStyle = .round; ch.lineJoinStyle = .round
            RGBA.ui(st.text).withAlphaComponent(0.8).setStroke(); ch.stroke()
        }
    }

    private static func drawStick(_ c: SkinLayout.ResolvedControl, offset: CGPoint, in ctx: CGContext) {
        let st = c.control.style
        if st.hidden { return }
        let f = c.frame
        let base = UIBezierPath(ovalIn: f)
        RGBA.ui(st.fill).withAlphaComponent(0.55).setFill(); base.fill()
        if let s = st.stroke { RGBA.ui(s).setStroke(); base.lineWidth = 1.5; base.stroke() }
        let r = f.width / 2, kd = f.width * 0.5
        let k = CGRect(x: f.midX + offset.x * (r - kd / 2) - kd / 2, y: f.midY + offset.y * (r - kd / 2) - kd / 2, width: kd, height: kd)
        RGBA.ui(offset == .zero ? st.fill : st.pressedFill).setFill(); UIBezierPath(ovalIn: k).fill()
        RGBA.ui(st.text).withAlphaComponent(0.35).setStroke(); let ring = UIBezierPath(ovalIn: k.insetBy(dx: kd * 0.22, dy: kd * 0.22)); ring.lineWidth = 1.5; ring.stroke()
        if let label = st.label, !label.isEmpty { drawLabel(label, in: k, color: RGBA.ui(st.text), pressed: offset != .zero) }
    }

    /// A static picture of a layout for pickers and documentation.
    static func preview(skin: Skin, orientation: SkinOrientation, size: CGSize, device: SkinDevice = .phone, store: SkinStore = .shared) -> UIImage? {
        guard let layout = skin.layout(device: device, orientation: orientation) else { return nil }
        let geo = SkinGeometry(layout: layout, container: size, safeInsets: .zero)
        return UIGraphicsImageRenderer(size: size).image { r in
            let top = RGBA.ui(layout.background.color, fallback: .black)
            if let c2 = layout.background.color2.flatMap({ RGBA(hex: $0)?.ui }),
               let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [top.cgColor, c2.cgColor] as CFArray, locations: [0, 1]) {
                r.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            } else { top.setFill(); r.cgContext.fill(CGRect(origin: .zero, size: size)) }
            if let a = layout.background.asset, let u = store.assetURL(skin: skin, name: a), let img = SkinAssets.image(at: u, size: geo.mappingRect.size) {
                img.draw(in: geo.mappingRect)
            }
            for s in layout.screenRects(in: geo) {
                UIColor(white: 0.02, alpha: 1).setFill(); UIBezierPath(roundedRect: s.rect, cornerRadius: 6).fill()
                UIColor(white: 1, alpha: 0.12).setStroke(); UIBezierPath(roundedRect: s.rect, cornerRadius: 6).stroke()
            }
            draw(controls: layout.resolve(in: geo), output: TouchOutput(), alpha: 0.95, in: r.cgContext)
        }
    }
}

/// Loads skin background art: PDF (first page, rendered at size) or raster.
enum SkinAssets {
    static func image(at url: URL, size: CGSize, scale: CGFloat = UIScreen.main.scale) -> UIImage? {
        if url.pathExtension.lowercased() == "pdf" {
            guard let doc = CGPDFDocument(url as CFURL), let page = doc.page(at: 1) else { return nil }
            let box = page.getBoxRect(.mediaBox)
            guard box.width > 0, box.height > 0, size.width > 0 else { return nil }
            let fmt = UIGraphicsImageRendererFormat(); fmt.scale = scale
            return UIGraphicsImageRenderer(size: size, format: fmt).image { r in
                let c = r.cgContext
                c.translateBy(x: 0, y: size.height); c.scaleBy(x: size.width / box.width, y: -size.height / box.height)
                c.translateBy(x: -box.minX, y: -box.minY)
                c.drawPDFPage(page)
            }
        }
        return UIImage(contentsOfFile: url.path)
    }
}
#endif
