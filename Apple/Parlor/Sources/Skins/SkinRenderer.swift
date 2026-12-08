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
            let look = c.control.style.look.flatMap(ControlLook.init(rawValue:))
            ctx.saveGState()
            if let deg = c.control.angle, deg != 0 { rotate(ctx, deg, about: c.frame) }
            // A shaded control is composed first, so the opacity setting fades it as one piece.
            if look != nil { ctx.beginTransparencyLayer(auxiliaryInfo: nil) }
            switch c.control.kind {
            case .button:
                if let look, !c.control.style.hidden { drawShaded(c, look: look, pressed: on, in: ctx) } else { drawButton(c, pressed: on, in: ctx) }
            case .dpad:
                if let look, !c.control.style.hidden { drawPad(c, look: look, mask: output.mask, in: ctx) } else { drawDpad(c, mask: output.mask, in: ctx) }
            case .stick:
                let offset = output.stickOffsets[c.index] ?? .zero
                if let look, !c.control.style.hidden { drawThumb(c, look: look, offset: offset, in: ctx) } else { drawStick(c, offset: offset, in: ctx) }
            }
            if let caption = c.control.style.caption, !caption.isEmpty, !c.control.style.hidden { drawCaption(caption, under: c) }
            if look != nil { ctx.endTransparencyLayer() }
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }

    private static func rotate(_ ctx: CGContext, _ degrees: Double, about r: CGRect) {
        ctx.translateBy(x: r.midX, y: r.midY); ctx.rotate(by: degrees * .pi / 180); ctx.translateBy(x: -r.midX, y: -r.midY)
    }

    /// The shell's shapes (face plates, grooves, speaker slots). Drawn behind the game picture, so they can never cover it.
    static func draw(decor: [SkinDecor], geometry g: SkinGeometry, in ctx: CGContext) {
        for d in decor {
            let r = g.rect(d.frame, anchor: d.anchor)
            ctx.saveGState()
            if let deg = d.angle, deg != 0 { rotate(ctx, deg, about: r) }
            // Large plates keep a moulded corner rather than turning into a pill.
            let p = d.shape == .roundRect ? UIBezierPath(roundedRect: r, cornerRadius: min(min(r.width, r.height) * 0.22, 16)) : path(d.shape, r)
            if let second = d.fill2 { gradient(ctx, clip: p, [RGBA.ui(d.fill), RGBA.ui(second)], from: r.minY, to: r.maxY) }
            else { RGBA.ui(d.fill).setFill(); p.fill() }
            if let stroke = d.stroke { RGBA.ui(stroke).setStroke(); p.lineWidth = 1.5; p.stroke() }
            ctx.restoreGState()
        }
    }

    // MARK: shaded looks

    private static func gradient(_ ctx: CGContext, clip: UIBezierPath, _ colors: [UIColor], from: CGFloat, to: CGFloat) {
        guard let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors.map(\.cgColor) as CFArray, locations: nil) else { return }
        ctx.saveGState()
        clip.addClip()
        ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: from), end: CGPoint(x: 0, y: to), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }

    /// A moulded piece of plastic: a soft shadow, the colour, light from above and an edge.
    private static func mould(_ ctx: CGContext, _ p: UIBezierPath, fill: String, stroke: String?, gloss: CGFloat, drop: CGFloat) {
        let r = p.bounds
        ctx.saveGState()
        if drop > 0 { ctx.setShadow(offset: CGSize(width: 0, height: drop), blur: drop * 1.8, color: UIColor.black.withAlphaComponent(0.45).cgColor) }
        RGBA.ui(fill).setFill(); p.fill()
        ctx.restoreGState()
        gradient(ctx, clip: p, [UIColor.white.withAlphaComponent(gloss), UIColor.white.withAlphaComponent(0), UIColor.black.withAlphaComponent(gloss)], from: r.minY, to: r.maxY)
        if let stroke { RGBA.ui(stroke).setStroke(); p.lineWidth = 1.5; p.stroke() }
    }

    private static func drawShaded(_ c: SkinLayout.ResolvedControl, look: ControlLook, pressed: Bool, in ctx: CGContext) {
        let st = c.control.style
        let f = pressed ? c.frame.offsetBy(dx: 0, dy: 1) : c.frame
        let drop = pressed ? 0.5 : max(1.5, min(f.width, f.height) * (look == .dome ? 0.055 : 0.04))
        let p = path(c.control.shape, f)
        mould(ctx, p, fill: pressed ? st.pressedFill : st.fill, stroke: st.stroke, gloss: look == .dome ? 0.2 : 0.09, drop: drop)
        if look == .dome, c.control.shape == .circle {   // the dished highlight of a round button
            let inner = UIBezierPath(ovalIn: f.insetBy(dx: f.width * 0.14, dy: f.height * 0.14))
            gradient(ctx, clip: inner, [UIColor.white.withAlphaComponent(0.1), UIColor.white.withAlphaComponent(0)], from: inner.bounds.minY, to: inner.bounds.midY)
        }
        guard st.caption == nil, let label = st.label, !label.isEmpty else { return }
        if !drawSymbol(label, in: f, color: RGBA.ui(st.text)) { drawLabel(label, in: f, color: RGBA.ui(st.text), pressed: false) }
    }

    /// The four face symbols, drawn as lines so they stay the same size and weight (font glyphs do not).
    private static func drawSymbol(_ s: String, in r: CGRect, color: UIColor) -> Bool {
        let k = min(r.width, r.height) * 0.22, cx = r.midX, cy = r.midY
        let p: UIBezierPath
        switch s {
        case "△":
            p = UIBezierPath(); p.move(to: CGPoint(x: cx, y: cy - k * 1.12)); p.addLine(to: CGPoint(x: cx + k * 1.1, y: cy + k * 0.78)); p.addLine(to: CGPoint(x: cx - k * 1.1, y: cy + k * 0.78)); p.close()
        case "○": p = UIBezierPath(ovalIn: CGRect(x: cx - k, y: cy - k, width: 2 * k, height: 2 * k))
        case "□": p = UIBezierPath(rect: CGRect(x: cx - k * 0.88, y: cy - k * 0.88, width: 1.76 * k, height: 1.76 * k))
        case "✕":
            p = UIBezierPath()
            p.move(to: CGPoint(x: cx - k * 0.86, y: cy - k * 0.86)); p.addLine(to: CGPoint(x: cx + k * 0.86, y: cy + k * 0.86))
            p.move(to: CGPoint(x: cx + k * 0.86, y: cy - k * 0.86)); p.addLine(to: CGPoint(x: cx - k * 0.86, y: cy + k * 0.86))
        default: return false
        }
        p.lineWidth = max(2, min(r.width, r.height) * 0.055); p.lineCapStyle = .round; p.lineJoinStyle = .round
        color.setStroke(); p.stroke()
        return true
    }

    private static func drawCaption(_ s: String, under c: SkinLayout.ResolvedControl) {
        let big = min(c.frame.width, c.frame.height) > 80
        let size: CGFloat = s.count <= 2 ? (big ? 17 : 15) : 10
        let font = UIFont.systemFont(ofSize: size, weight: .heavy)
        let a: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: RGBA.ui(c.control.style.captionColor ?? c.control.style.text), .kern: 0.4]
        let sz = (s as NSString).size(withAttributes: a)
        (s as NSString).draw(at: CGPoint(x: c.frame.midX - sz.width / 2, y: c.frame.maxY + (s.count <= 2 ? 4 : 3)), withAttributes: a)
    }

    private static let arms: [(PadID, CGFloat, CGFloat)] = [(.up, 0, -1), (.down, 0, 1), (.left, -1, 0), (.right, 1, 0)]

    private static func crossPath(_ f: CGRect, arm t: CGFloat, radius k: CGFloat) -> UIBezierPath {
        let a = f.midX - t / 2, b = f.midX + t / 2, c = f.midY - t / 2, d = f.midY + t / 2
        let p = CGMutablePath()
        let points = [CGPoint(x: a, y: f.minY), CGPoint(x: b, y: f.minY), CGPoint(x: b, y: c), CGPoint(x: f.maxX, y: c), CGPoint(x: f.maxX, y: d), CGPoint(x: b, y: d),
                      CGPoint(x: b, y: f.maxY), CGPoint(x: a, y: f.maxY), CGPoint(x: a, y: d), CGPoint(x: f.minX, y: d), CGPoint(x: f.minX, y: c), CGPoint(x: a, y: c)]
        p.move(to: CGPoint(x: (points[11].x + points[0].x) / 2, y: (points[11].y + points[0].y) / 2))
        for i in 0..<points.count { p.addArc(tangent1End: points[i], tangent2End: points[(i + 1) % points.count], radius: k) }
        p.closeSubpath()
        return UIBezierPath(cgPath: p)
    }

    private static func triangle(_ centre: CGPoint, dx: CGFloat, dy: CGFloat, size k: CGFloat) -> UIBezierPath {
        let p = UIBezierPath()
        p.move(to: CGPoint(x: centre.x + dx * k, y: centre.y + dy * k))
        p.addLine(to: CGPoint(x: centre.x - dx * k * 0.5 + dy * k * 0.8, y: centre.y - dy * k * 0.5 + dx * k * 0.8))
        p.addLine(to: CGPoint(x: centre.x - dx * k * 0.5 - dy * k * 0.8, y: centre.y - dy * k * 0.5 - dx * k * 0.8))
        p.close()
        return p
    }

    private static func drawPad(_ c: SkinLayout.ResolvedControl, look: ControlLook, mask: UInt16, in ctx: CGContext) {
        let st = c.control.style, f = c.frame
        let mark = RGBA.ui(st.text).withAlphaComponent(0.75)
        let drop = max(2, f.width * 0.022)
        func lit(_ pad: PadID) -> Bool { mask & pad.bit != 0 }
        switch look {
        case .split:   // four separate keys pointing in
            let w = f.width * 0.31, len = f.width * 0.42
            for (pad, dx, dy) in arms {
                let tip = CGPoint(x: f.midX + dx * f.width * 0.055, y: f.midY + dy * f.height * 0.055)
                let shoulder = CGPoint(x: tip.x + dx * w * 0.55, y: tip.y + dy * w * 0.55)
                let end = CGPoint(x: tip.x + dx * len, y: tip.y + dy * len)
                let side = CGPoint(x: abs(dy) * w / 2, y: abs(dx) * w / 2)
                let key = CGMutablePath()
                let points = [tip, CGPoint(x: shoulder.x + side.x, y: shoulder.y + side.y), CGPoint(x: end.x + side.x, y: end.y + side.y),
                              CGPoint(x: end.x - side.x, y: end.y - side.y), CGPoint(x: shoulder.x - side.x, y: shoulder.y - side.y)]
                key.move(to: CGPoint(x: (points[4].x + points[0].x) / 2, y: (points[4].y + points[0].y) / 2))
                for i in 0..<points.count { key.addArc(tangent1End: points[i], tangent2End: points[(i + 1) % points.count], radius: w * 0.16) }
                key.closeSubpath()
                mould(ctx, UIBezierPath(cgPath: key), fill: lit(pad) ? st.pressedFill : st.fill, stroke: st.stroke, gloss: 0.1, drop: drop)
                mark.setFill(); triangle(CGPoint(x: f.midX + dx * f.width * 0.33, y: f.midY + dy * f.height * 0.33), dx: dx, dy: dy, size: f.width * 0.045).fill()
            }
        case .joystick:   // a stick in a square boot; it leans the way it is pushed
            let base = UIBezierPath(roundedRect: f.insetBy(dx: f.width * 0.06, dy: f.height * 0.06), cornerRadius: f.width * 0.16)
            mould(ctx, base, fill: st.fill, stroke: st.stroke, gloss: 0.1, drop: drop)
            let collar = UIBezierPath(ovalIn: f.insetBy(dx: f.width * 0.19, dy: f.height * 0.19))
            collar.lineWidth = f.width * 0.045
            RGBA.ui(st.captionColor ?? st.text).setStroke(); collar.stroke()
            for (_, dx, dy) in arms { mark.setFill(); triangle(CGPoint(x: f.midX + dx * f.width * 0.37, y: f.midY + dy * f.height * 0.37), dx: dx, dy: dy, size: f.width * 0.035).fill() }
            var lean = CGPoint.zero
            for (pad, dx, dy) in arms where lit(pad) { lean.x += dx; lean.y += dy }
            let d = f.width * 0.42
            let knob = CGRect(x: f.midX - d / 2 + lean.x * f.width * 0.11, y: f.midY - d / 2 + lean.y * f.height * 0.11, width: d, height: d)
            mould(ctx, UIBezierPath(ovalIn: knob), fill: lean == .zero ? st.fill : st.pressedFill, stroke: st.stroke, gloss: 0.22, drop: drop * 2)
            let ring = UIBezierPath(ovalIn: knob.insetBy(dx: d * 0.2, dy: d * 0.2)); ring.lineWidth = 1.5
            mark.withAlphaComponent(0.3).setStroke(); ring.stroke()
        default:   // a cross; the square pad is the same cross raised on its plate
            let square = look == .square
            let r = square ? f.insetBy(dx: f.width * 0.07, dy: f.height * 0.07) : f
            if square { mould(ctx, UIBezierPath(roundedRect: f, cornerRadius: f.width * 0.07), fill: st.fill, stroke: st.stroke, gloss: 0.1, drop: drop) }
            let t = r.width * 0.33
            let cross = crossPath(r, arm: t, radius: t * (square ? 0.08 : 0.16))
            mould(ctx, cross, fill: st.fill, stroke: st.stroke, gloss: square ? 0.2 : 0.12, drop: square ? 1 : drop)
            ctx.saveGState(); cross.addClip()
            for (pad, dx, dy) in arms where lit(pad) {
                RGBA.ui(st.pressedFill).setFill()
                UIBezierPath(rect: CGRect(x: r.midX + dx * t - t / 2, y: r.midY + dy * t - t / 2, width: t, height: t)).fill()
            }
            ctx.restoreGState()
            for (_, dx, dy) in arms { mark.setFill(); triangle(CGPoint(x: r.midX + dx * (r.width / 2 - t * 0.42), y: r.midY + dy * (r.height / 2 - t * 0.42)), dx: dx, dy: dy, size: t * 0.15).fill() }
            let hub = UIBezierPath(ovalIn: CGRect(x: r.midX - t * 0.34, y: r.midY - t * 0.34, width: t * 0.68, height: t * 0.68))
            gradient(ctx, clip: hub, [UIColor.black.withAlphaComponent(0.22), UIColor.white.withAlphaComponent(0.14)], from: hub.bounds.minY, to: hub.bounds.maxY)
        }
    }

    private static func drawThumb(_ c: SkinLayout.ResolvedControl, look: ControlLook, offset: CGPoint, in ctx: CGContext) {
        let st = c.control.style, f = c.frame
        let moved = offset != .zero
        if look == .cButtons {   // four small buttons in a diamond
            let d = f.width * 0.37
            for (_, dx, dy) in arms {
                let on = (dx != 0 && offset.x * dx > 0.4) || (dy != 0 && offset.y * dy > 0.4)
                let r = CGRect(x: f.midX + dx * (f.width - d) / 2 - d / 2, y: f.midY + dy * (f.height - d) / 2 - d / 2, width: d, height: d)
                mould(ctx, UIBezierPath(ovalIn: r), fill: on ? st.pressedFill : st.fill, stroke: st.stroke, gloss: 0.18, drop: on ? 0.5 : 2)
                RGBA.ui(st.text).setFill(); triangle(CGPoint(x: r.midX, y: r.midY), dx: dx, dy: dy, size: d * 0.24).fill()
            }
            drawLabel("C", in: f.insetBy(dx: f.width * 0.36, dy: f.height * 0.36), color: UIColor.white.withAlphaComponent(0.85), pressed: false)
            return
        }
        // The well the stick sits in (octagonal for the three-pronged pad).
        let well: UIBezierPath
        if look == .octagon {
            well = UIBezierPath()
            for i in 0..<8 {
                let a = CGFloat(i) * .pi / 4, q = CGPoint(x: f.midX + cos(a) * f.width / 2, y: f.midY + sin(a) * f.height / 2)
                if i == 0 { well.move(to: q) } else { well.addLine(to: q) }
            }
            well.close()
        } else { well = UIBezierPath(ovalIn: f) }
        RGBA.ui(st.fill).withAlphaComponent(0.4).setFill(); well.fill()
        RGBA.ui(st.stroke ?? "#00000055").setStroke(); well.lineWidth = 1.5; well.stroke()
        let kd = f.width * (look == .nub ? 0.62 : 0.58), travel = f.width / 2 - kd / 2
        let knob = CGRect(x: f.midX + offset.x * travel - kd / 2, y: f.midY + offset.y * travel - kd / 2, width: kd, height: kd)
        mould(ctx, UIBezierPath(ovalIn: knob), fill: moved ? st.pressedFill : st.fill, stroke: st.stroke, gloss: 0.2, drop: 3)
        if look == .nub {   // a flat textured pad: rows of dimples
            UIColor.black.withAlphaComponent(0.35).setFill()
            for row in -2...2 {
                for col in -2...2 where row * row + col * col <= 5 {
                    UIBezierPath(ovalIn: CGRect(x: knob.midX + CGFloat(col) * kd * 0.13 - 1.5, y: knob.midY + CGFloat(row) * kd * 0.13 - 1.5, width: 3, height: 3)).fill()
                }
            }
        } else {
            for inset in (look == .octagon ? [0.13, 0.25, 0.37] : [0.17]) {
                let ring = UIBezierPath(ovalIn: knob.insetBy(dx: kd * inset, dy: kd * inset)); ring.lineWidth = 1.5
                UIColor.black.withAlphaComponent(0.28).setStroke(); ring.stroke()
            }
            let dish = UIBezierPath(ovalIn: knob.insetBy(dx: kd * 0.17, dy: kd * 0.17))
            gradient(ctx, clip: dish, [UIColor.black.withAlphaComponent(0.25), UIColor.white.withAlphaComponent(0.08)], from: dish.bounds.minY, to: dish.bounds.maxY)
        }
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

    /// A static picture of a layout for pickers and documentation. Drawn at the layout's own size and shrunk, so lettering
    /// keeps its proportions in a thumbnail.
    static func preview(skin: Skin, orientation: SkinOrientation, size: CGSize, device: SkinDevice = .phone, store: SkinStore = .shared) -> UIImage? {
        guard let layout = skin.layout(device: device, orientation: orientation) else { return nil }
        let full = CGSize(width: layout.mappingSize.w, height: layout.mappingSize.h)
        let geo = SkinGeometry(layout: layout, container: full, safeInsets: .zero)
        let format = UIGraphicsImageRendererFormat.preferred()
        return UIGraphicsImageRenderer(size: size, format: format).image { r in
            r.cgContext.scaleBy(x: size.width / full.width, y: size.height / full.height)
            let top = RGBA.ui(layout.background.color, fallback: .black)
            if let c2 = layout.background.color2.flatMap({ RGBA(hex: $0)?.ui }),
               let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [top.cgColor, c2.cgColor] as CFArray, locations: [0, 1]) {
                r.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: full.height), options: [])
            } else { top.setFill(); r.cgContext.fill(CGRect(origin: .zero, size: full)) }
            if let a = layout.background.asset, let u = store.assetURL(skin: skin, name: a), let img = SkinAssets.image(at: u, size: geo.mappingRect.size, scale: format.scale) {
                img.draw(in: geo.mappingRect)
            }
            if let decor = layout.decor { draw(decor: decor, geometry: geo, in: r.cgContext) }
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
    static func image(at url: URL, size: CGSize, scale: CGFloat) -> UIImage? {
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
