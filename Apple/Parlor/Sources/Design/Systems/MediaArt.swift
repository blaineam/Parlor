// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

// Media silhouettes and construction details, one per named outline in `SystemLooks`.
//
// Owner brief: each system's media must be recognisable as the real physical object, in silhouette and in construction (grip ridges,
// notches, shell seams, label recess, contact edge). Everything here is original vector drawing in fractions of the object box:
// no logos, lettering or maker marks, and the label is a plain panel that carries the game's own cover.

/// One vertex of an outline: position as fractions of the box, and a corner radius as a fraction of the SHORT side.
struct MV {
    let x: Double, y: Double, r: Double
    init(_ x: Double, _ y: Double, _ r: Double = 0.012) { self.x = x; self.y = y; self.r = r }
}

enum MediaGeometry {
    /// Clockwise from the top-left; contact end at the bottom.
    static func vertices(_ o: MediaOutline) -> [MV] {
        switch o {
        case .nes:
            // Squarish body, small stepped shoulders at the top corners, the connector neck stepping in at the bottom.
            return [MV(0, 0.075, 0.008), MV(0.045, 0.075, 0.008), MV(0.045, 0, 0.02), MV(0.955, 0, 0.02), MV(0.955, 0.075, 0.008), MV(1, 0.075, 0.008),
                    MV(1, 0.83, 0.01), MV(0.935, 0.89, 0.01), MV(0.935, 1, 0.022), MV(0.065, 1, 0.022), MV(0.065, 0.89, 0.01), MV(0, 0.83, 0.01)]
        case .atari2600:
            // Tall, hooded top with rounded corners, waist, then the narrow connector neck.
            return [MV(0, 0.09, 0.06), MV(0.06, 0, 0.05), MV(0.94, 0, 0.05), MV(1, 0.09, 0.06), MV(1, 0.80, 0.012), MV(0.93, 0.865, 0.012),
                    MV(0.93, 1, 0.02), MV(0.07, 1, 0.02), MV(0.07, 0.865, 0.012), MV(0, 0.80, 0.012)]
        case .atari7800:
            // Wider, with a pronounced upper shoulder band and a narrower waist before the neck.
            return [MV(0, 0.07, 0.05), MV(0.05, 0, 0.04), MV(0.95, 0, 0.04), MV(1, 0.07, 0.05), MV(1, 0.40, 0.01), MV(0.955, 0.45, 0.01),
                    MV(0.955, 0.76, 0.01), MV(0.90, 0.82, 0.01), MV(0.90, 1, 0.02), MV(0.10, 1, 0.02), MV(0.10, 0.82, 0.01), MV(0.045, 0.76, 0.01),
                    MV(0.045, 0.45, 0.01), MV(0, 0.40, 0.01)]
        case .snes:
            // Stepped top (raised centre, lower shoulders), sloped lower corners into the contact recess.
            return [MV(0, 0.085, 0.07), MV(0.20, 0.085, 0.012), MV(0.27, 0, 0.025), MV(0.73, 0, 0.025), MV(0.80, 0.085, 0.012), MV(1, 0.085, 0.07),
                    MV(1, 0.75, 0.02), MV(0.915, 0.85, 0.02), MV(0.915, 1, 0.03), MV(0.085, 1, 0.03), MV(0.085, 0.85, 0.02), MV(0, 0.75, 0.02)]
        case .n64:
            // Wide with raised top shoulders and a dipped centre; sloped lower corners.
            return [MV(0, 0, 0.07), MV(0.31, 0, 0.012), MV(0.37, 0.085, 0.012), MV(0.63, 0.085, 0.012), MV(0.69, 0, 0.012), MV(1, 0, 0.07),
                    MV(1, 0.78, 0.02), MV(0.92, 0.87, 0.02), MV(0.92, 1, 0.03), MV(0.08, 1, 0.03), MV(0.08, 0.87, 0.02), MV(0, 0.78, 0.02)]
        case .gb:
            // Tall; clipped top-right corner; short stepped neck.
            return [MV(0, 0, 0.035), MV(0.78, 0, 0.012), MV(1, 0.2, 0.012), MV(1, 0.855, 0.01), MV(0.925, 0.915, 0.01), MV(0.925, 1, 0.02),
                    MV(0.075, 1, 0.02), MV(0.075, 0.915, 0.01), MV(0, 0.855, 0.01)]
        case .gba:
            // Short and wide; small clipped corner; the neck sits slightly proud at the bottom.
            return [MV(0.075, 0, 0.012), MV(0.97, 0, 0.04), MV(1, 0.05, 0.04), MV(1, 0.80, 0.01), MV(0.965, 0.84, 0.01), MV(0.965, 1, 0.02),
                    MV(0.035, 1, 0.02), MV(0.035, 0.84, 0.01), MV(0, 0.80, 0.01), MV(0, 0.18, 0.012)]
        case .genesis:
            // Wide; top corners slightly eased; the lower corners chamfered down to the connector block.
            return [MV(0, 0.05, 0.04), MV(0.03, 0, 0.03), MV(0.97, 0, 0.03), MV(1, 0.05, 0.04), MV(1, 0.78, 0.012), MV(0.935, 0.89, 0.012),
                    MV(0.935, 1, 0.02), MV(0.065, 1, 0.02), MV(0.065, 0.89, 0.012), MV(0, 0.78, 0.012)]
        case .gg:
            return [MV(0, 0.09, 0.03), MV(0.09, 0, 0.03), MV(0.91, 0, 0.03), MV(1, 0.09, 0.03), MV(1, 0.80, 0.012), MV(0.915, 0.88, 0.012),
                    MV(0.915, 1, 0.02), MV(0.085, 1, 0.02), MV(0.085, 0.88, 0.012), MV(0, 0.80, 0.012)]
        case .sms:
            // The thin card: soft top corners, nearly square bottom with the contact edge.
            return [MV(0, 0, 0.07), MV(1, 0, 0.07), MV(1, 0.965, 0.03), MV(0.94, 1, 0.012), MV(0.06, 1, 0.012), MV(0, 0.965, 0.03)]
        case .pce:
            // Thin card: clipped top-left corner, contact ledge a little narrower than the card.
            return [MV(0.40, 0, 0.012), MV(1, 0, 0.05), MV(1, 0.93, 0.012), MV(0.94, 0.965, 0.01), MV(0.94, 1, 0.02), MV(0.06, 1, 0.02),
                    MV(0.06, 0.965, 0.01), MV(0, 0.93, 0.012), MV(0, 0.26, 0.012)]
        case .lynx:
            // Card with a large wedge cut from the top-left, and a narrower contact tab.
            return [MV(0.20, 0, 0.012), MV(1, 0, 0.04), MV(1, 0.88, 0.01), MV(0.95, 0.925, 0.01), MV(0.95, 1, 0.02), MV(0.05, 1, 0.02),
                    MV(0.05, 0.925, 0.01), MV(0, 0.88, 0.01), MV(0, 0.34, 0.012)]
        case .ds:
            // Small near-square card, clipped top-right, chamfered bottom corners.
            return [MV(0, 0, 0.05), MV(0.77, 0, 0.012), MV(1, 0.24, 0.012), MV(1, 0.92, 0.02), MV(0.96, 1, 0.012), MV(0.04, 1, 0.012), MV(0, 0.92, 0.02)]
        case .umd:
            // Rounded square shell with one clipped corner.
            return [MV(0, 0, 0.10), MV(0.84, 0, 0.012), MV(1, 0.16, 0.012), MV(1, 1, 0.10), MV(0, 1, 0.10)]
        }
    }

    static func path(_ o: MediaOutline, in r: CGRect) -> Path {
        let w = r.width, h = r.height
        let vs = vertices(o)
        let pts = vs.map { CGPoint(x: $0.x * w, y: $0.y * h) }
        var p = Path()
        let last = pts[pts.count - 1], first = pts[0]
        p.move(to: CGPoint(x: (last.x + first.x) / 2, y: (last.y + first.y) / 2))
        for i in 0..<pts.count {
            p.addArc(tangent1End: pts[i], tangent2End: pts[(i + 1) % pts.count], radius: vs[i].r * min(w, h))
        }
        p.closeSubpath()
        return p.offsetBy(dx: r.minX, dy: r.minY)
    }

    /// Where the bottom contact strip sits: x0, x1, y0, y1 and the pin count.
    static func contacts(_ o: MediaOutline) -> (x0: Double, x1: Double, y0: Double, y1: Double, pins: Int) {
        switch o {
        case .nes: return (0.14, 0.86, 0.915, 0.975, 24)
        case .atari2600: return (0.16, 0.84, 0.895, 0.965, 10)
        case .atari7800: return (0.17, 0.83, 0.88, 0.96, 12)
        case .snes: return (0.16, 0.84, 0.895, 0.965, 20)
        case .n64: return (0.17, 0.83, 0.90, 0.965, 20)
        case .gb: return (0.15, 0.85, 0.925, 0.975, 16)
        case .gba: return (0.08, 0.92, 0.855, 0.965, 24)
        case .genesis: return (0.12, 0.88, 0.905, 0.97, 28)
        case .gg: return (0.15, 0.85, 0.90, 0.965, 16)
        case .sms: return (0.10, 0.90, 0.925, 0.985, 18)
        case .pce: return (0.10, 0.90, 0.925, 0.985, 18)
        case .lynx: return (0.10, 0.90, 0.935, 0.985, 24)
        case .ds: return (0.10, 0.90, 0.925, 0.985, 16)
        case .umd: return (0.3, 0.7, 0.93, 0.97, 0)
        }
    }

    /// Corner radius of the label panel, as a fraction of the box width.
    static func labelRadius(_ o: MediaOutline) -> Double {
        switch o {
        case .snes, .n64: return 0.045
        case .sms, .pce, .lynx, .ds: return 0.03
        default: return 0.02
        }
    }
}

// MARK: - Pen: material-aware strokes in box fractions

struct Pen {
    let ctx: GraphicsContext
    let w: CGFloat, h: CGFloat
    var u: CGFloat { min(w, h) }
    var hair: CGFloat { max(0.7, u * 0.009) }

    func R(_ x: Double, _ y: Double, _ ww: Double, _ hh: Double) -> CGRect { CGRect(x: x * w, y: y * h, width: ww * w, height: hh * h) }
    private func rr(_ r: CGRect, _ rad: CGFloat) -> Path { Path(roundedRect: r, cornerRadius: min(rad, min(r.width, r.height) / 2), style: .continuous) }

    /// A dark slot with a lit lower lip.
    func groove(_ r: CGRect, radius: CGFloat = 0) {
        ctx.fill(rr(r.offsetBy(dx: 0, dy: hair * 0.9), radius), with: .color(.white.opacity(0.16)))
        ctx.fill(rr(r, radius), with: .color(.black.opacity(0.55)))
    }
    /// A raised rib: lit on top, shadowed beneath.
    func rib(_ r: CGRect, radius: CGFloat = 0) {
        ctx.fill(rr(r.offsetBy(dx: 0, dy: hair * 0.9), radius), with: .color(.black.opacity(0.45)))
        ctx.fill(rr(r, radius), with: .color(.white.opacity(0.22)))
        ctx.fill(rr(CGRect(x: r.minX, y: r.minY, width: r.width, height: hair * 0.8), radius), with: .color(.white.opacity(0.38)))
    }
    /// A sunken panel: shadow along the top and left inside, a lit lip along the bottom.
    func recess(_ r: CGRect, radius: CGFloat, depth: CGFloat? = nil) {
        let d = depth ?? hair * 1.6
        ctx.fill(rr(r.offsetBy(dx: 0, dy: d * 0.8), radius), with: .color(.white.opacity(0.15)))
        ctx.fill(rr(r, radius), with: .color(.black.opacity(0.42)))
        var c = ctx
        c.clip(to: rr(r, radius))
        c.fill(Path(CGRect(x: r.minX, y: r.minY, width: r.width, height: d)), with: .color(.black.opacity(0.35)))
        c.fill(Path(CGRect(x: r.minX, y: r.minY, width: d * 0.8, height: r.height)), with: .color(.black.opacity(0.22)))
    }
    /// A raised plate (lit top edge, dark bottom edge), drawn over the body.
    func plate(_ r: CGRect, radius: CGFloat, tint: Double = 0.07) {
        ctx.fill(rr(r.offsetBy(dx: 0, dy: hair), radius), with: .color(.black.opacity(0.4)))
        ctx.fill(rr(r, radius), with: .color(.white.opacity(tint)))
        ctx.stroke(rr(r, radius), with: .color(.white.opacity(0.16)), lineWidth: hair * 0.7)
    }
    func hline(_ x0: Double, _ x1: Double, _ y: Double, dark: Double = 0.5) {
        let r = R(x0, y, x1 - x0, 0).insetBy(dx: 0, dy: 0)
        ctx.fill(Path(CGRect(x: r.minX, y: r.minY + hair * 0.9, width: r.width, height: hair)), with: .color(.white.opacity(0.15)))
        ctx.fill(Path(CGRect(x: r.minX, y: r.minY, width: r.width, height: hair)), with: .color(.black.opacity(dark)))
    }
    func vline(_ x: Double, _ y0: Double, _ y1: Double, dark: Double = 0.5) {
        let r = R(x, y0, 0, y1 - y0)
        ctx.fill(Path(CGRect(x: r.minX + hair * 0.9, y: r.minY, width: hair, height: r.height)), with: .color(.white.opacity(0.15)))
        ctx.fill(Path(CGRect(x: r.minX, y: r.minY, width: hair, height: r.height)), with: .color(.black.opacity(dark)))
    }
    /// Edge-connector strip: a dark window with pin tabs.
    func contacts(x0: Double, x1: Double, y0: Double, y1: Double, pins: Int) {
        let r = R(x0, y0, x1 - x0, y1 - y0)
        ctx.fill(rr(r, hair * 1.2), with: .color(.black.opacity(0.62)))
        guard pins > 0 else { return }
        let pw = r.width / CGFloat(pins)
        for i in 0..<pins {
            let px = r.minX + pw * (CGFloat(i) + 0.22)
            ctx.fill(Path(CGRect(x: px, y: r.minY + r.height * 0.18, width: max(0.7, pw * 0.56), height: r.height * 0.64)), with: .color(Color(.sRGB, red: 0.78, green: 0.82, blue: 0.86, opacity: 0.55)))
        }
    }
}

// MARK: - Construction details

enum MediaDetails {
    /// Draws the moulded construction of `o` over the body fill. `L` is the label rectangle (x, y, w, h fractions).
    static func draw(_ o: MediaOutline, _ p: Pen, label L: [Double]) {
        let lr = p.R(L[0], L[1], L[2], L[3])
        func bay(_ pad: CGFloat, radius: CGFloat? = nil) {
            p.recess(lr.insetBy(dx: -pad, dy: -pad), radius: radius ?? p.w * MediaGeometry.labelRadius(o) + pad * 0.6)
        }
        let pad = p.u * 0.03
        switch o {
        case .nes:
            // Three grip ribs across the top, a sunken face panel, label bay, the lower step line and side seams.
            for i in 0..<3 { p.groove(p.R(0.14, 0.040 + 0.032 * Double(i), 0.72, 0.013)) }
            p.recess(p.R(0.075, 0.175, 0.85, 0.625), radius: p.u * 0.03)
            bay(pad * 0.7)
            p.hline(0.075, 0.925, 0.835)
            p.vline(0.028, 0.14, 0.80, dark: 0.32); p.vline(0.972, 0.14, 0.80, dark: 0.32)
            // thumb notches in the corner shoulders
            p.groove(p.R(0.012, 0.012, 0.022, 0.05), radius: p.u * 0.006); p.groove(p.R(0.966, 0.012, 0.022, 0.05), radius: p.u * 0.006)
        case .atari2600:
            // Hooded top with a stack of horizontal grip ribs, label in a rounded bay, waist and contact neck.
            for i in 0..<7 { p.rib(p.R(0.12, 0.055 + 0.032 * Double(i), 0.76, 0.014)) }
            p.hline(0.04, 0.96, 0.285, dark: 0.55)
            bay(pad * 0.8, radius: p.w * 0.04)
            p.hline(0.04, 0.96, 0.80, dark: 0.45)
            p.vline(0.03, 0.30, 0.78, dark: 0.3); p.vline(0.97, 0.30, 0.78, dark: 0.3)
        case .atari7800:
            for i in 0..<4 { p.rib(p.R(0.10, 0.05 + 0.04 * Double(i), 0.80, 0.017)) }
            p.hline(0.0, 1.0, 0.40, dark: 0.5)
            bay(pad * 0.8, radius: p.w * 0.03)
            p.hline(0.045, 0.955, 0.76, dark: 0.45)
            p.groove(p.R(0.012, 0.50, 0.018, 0.22), radius: p.u * 0.01); p.groove(p.R(0.97, 0.50, 0.018, 0.22), radius: p.u * 0.01)
        case .snes:
            // Raised centre step with fine ribs, shoulders, sunken label bay, long lower seam and the recessed contact bay.
            for i in 0..<3 { p.groove(p.R(0.33, 0.028 + 0.026 * Double(i), 0.34, 0.011)) }
            p.hline(0.0, 0.215, 0.095, dark: 0.55); p.hline(0.785, 1.0, 0.095, dark: 0.55)
            p.vline(0.215, 0.09, 0.16, dark: 0.35); p.vline(0.785, 0.09, 0.16, dark: 0.35)
            p.recess(p.R(0.055, 0.205, 0.89, 0.59), radius: p.u * 0.05)
            bay(pad * 0.6)
            p.hline(0.04, 0.96, 0.83, dark: 0.5)
            p.recess(p.R(0.16, 0.855, 0.68, 0.075), radius: p.u * 0.012)
        case .n64:
            // Ribbed top shoulders either side of the dipped centre, label bay with a rounded crown, lower seam.
            for i in 0..<4 {
                let dx = 0.05 + 0.045 * Double(i)
                p.groove(p.R(dx, 0.02, 0.016, 0.12), radius: p.u * 0.004)
                p.groove(p.R(1 - dx - 0.016, 0.02, 0.016, 0.12), radius: p.u * 0.004)
            }
            p.hline(0.31, 0.69, 0.16, dark: 0.35)
            p.recess(p.R(0.05, 0.2, 0.90, 0.60), radius: p.u * 0.06)
            bay(pad * 0.6)
            p.hline(0.03, 0.97, 0.82, dark: 0.5)
        case .gb:
            // Five grip ribs across the top (clipped by the cut corner), label bay, mid seam.
            for i in 0..<5 { p.groove(p.R(0.12, 0.036 + 0.030 * Double(i), 0.60, 0.012)) }
            p.recess(p.R(0.075, 0.20, 0.85, 0.62), radius: p.u * 0.03)
            bay(pad * 0.6)
            p.hline(0.075, 0.925, 0.85, dark: 0.4)
            p.vline(0.03, 0.16, 0.82, dark: 0.3)
        case .gba:
            // Wide label bay, a block of upright grip ribs top-right, the proud neck at the bottom.
            for i in 0..<6 { p.groove(p.R(0.70 + 0.04 * Double(i), 0.04, 0.014, 0.11), radius: p.u * 0.004) }
            p.recess(p.R(0.04, 0.20, 0.92, 0.58), radius: p.u * 0.05)
            bay(pad * 0.6)
            p.hline(0.0, 1.0, 0.80, dark: 0.45)
        case .genesis:
            // The ribbed top block (a field of upright ribs), a step line, large label bay, side grooves, connector block.
            for i in 0..<14 { p.rib(p.R(0.085 + 0.0545 * Double(i), 0.03, 0.026, 0.13)) }
            p.hline(0.03, 0.97, 0.185, dark: 0.55)
            bay(pad * 0.9, radius: p.w * 0.015)
            p.groove(p.R(0.018, 0.30, 0.016, 0.40), radius: p.u * 0.006); p.groove(p.R(0.966, 0.30, 0.016, 0.40), radius: p.u * 0.006)
            p.hline(0.0, 1.0, 0.78, dark: 0.45)
        case .gg:
            for i in 0..<3 { p.rib(p.R(0.16, 0.035 + 0.04 * Double(i), 0.68, 0.016)) }
            p.hline(0.0, 1.0, 0.18, dark: 0.45)
            bay(pad * 0.8, radius: p.w * 0.03)
            p.hline(0.0, 1.0, 0.80, dark: 0.45)
        case .sms:
            // Thin card: a stepped finger-grip edge at the top and a bevelled rim.
            for i in 0..<3 { p.groove(p.R(0.28, 0.018 + 0.016 * Double(i), 0.44, 0.007)) }
            p.hline(0.0, 1.0, 0.915, dark: 0.45)
        case .pce:
            for i in 0..<3 { p.groove(p.R(0.52, 0.018 + 0.016 * Double(i), 0.40, 0.007)) }
            p.hline(0.0, 1.0, 0.915, dark: 0.45)
            // two small locating notches on the long edges
            p.groove(p.R(0.0, 0.40, 0.02, 0.05)); p.groove(p.R(0.98, 0.40, 0.02, 0.05))
        case .lynx:
            p.hline(0.0, 1.0, 0.915, dark: 0.45)
            for i in 0..<3 { p.groove(p.R(0.30 + 0.03 * Double(i), 0.035, 0.012, 0.06)) }
        case .ds:
            // Small card: grip ribs upper-left, recessed label, notched contact end.
            for i in 0..<4 { p.groove(p.R(0.06 + 0.045 * Double(i), 0.035, 0.014, 0.07), radius: p.u * 0.004) }
            p.recess(p.R(0.07, 0.12, 0.86, 0.70), radius: p.u * 0.04)
            bay(pad * 0.5)
            p.hline(0.04, 0.96, 0.87, dark: 0.4)
        case .umd:
            break
        }
        let c = MediaGeometry.contacts(o)
        if o != .umd { p.contacts(x0: c.x0, x1: c.x1, y0: c.y0, y1: c.y1, pins: c.pins) }
    }
}
