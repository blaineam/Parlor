// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

// Media silhouettes and construction details, one per named outline in `SystemLooks`.
//
// Owner brief: each system's media must be recognisable as the real physical object, in silhouette and in construction (grip ridges,
// notches, shell seams, label recess, contact edge). Everything here is original vector drawing in fractions of the object box:
// no logos, lettering or maker marks, and the label is a plain panel that carries the game's own cover.

/// One vertex of an outline in MILLIMETRES of the real object (x right, y down from the top edge; the contact end is at the bottom),
/// with a corner radius in mm. r = 0 makes a hard corner (used for the sampled arch of the N64 and the chamfers).
struct MV {
    let x: Double, y: Double, r: Double
    init(_ x: Double, _ y: Double, _ r: Double = 0.8) { self.x = x; self.y = y; self.r = r }
}

// REAL OBJECT TABLE (front view, connector edge down). Sizes are the real width x height in mm; the key features are what the outline
// below reproduces. "Unsure" marks shapes drawn from memory without a reference photo, so verify them first.
//
//  format          W x H (mm)    aspect  defining features
//  NES Game Pak    120 x 135     0.89    TALL; flat top; a divot cut into the LEFT side by the top grip ribs; lower sides step in
//                                         (chamfer) to the narrower 72-pin neck. Unsure: which side the divot is on, and its depth.
//  SNES cart       130 x 100     1.30    low shoulders either side of a raised centre block on top; label bay; lower corners
//                                         chamfered in to a narrower connector neck. Unsure: exact proportion (1.30 vs 1.40).
//  N64 cart        115 x 100     1.15    plain RECTANGLE with a smooth ARCH across the whole top; lower corners step in to the neck;
//                                         short vertical grip ribs on each shoulder.
//  Game Boy (DMG)   58 x 65      0.89    top-right corner clipped; ribs across the top; lower sides step in to a short neck.
//                                         Unsure: clip on the top-right vs top-left.
//  Game Boy Color   (same outline as DMG, different colour/translucent shell)
//  GBA cart         65 x 36      1.81    wide and short; small clipped top-left corner; upright ribs top-right; narrower neck.
//  Genesis cart    110 x 78      1.41    wide; a broad band of upright ribs across the top; lower corners chamfered to the neck.
//  Master System    54 x 86      0.63    credit-card-sized Sega Card: rounded top corners, tiny chamfers on the contact end.
//  Game Gear       76 x 56       1.36    both top corners chamfered at 45 degrees, ribs on the top band, short narrower neck.
//                                         Unsure: proportion.
//  Atari 2600      86 x 92       0.93    hooded top with a stack of horizontal ribs, rounded top corners, shoulders in to the neck.
//  Atari 7800     104 x 86       1.21    wider than the 2600: a stepped upper band, narrower waist, then the neck.
//                                         Unsure: step positions.
//  Lynx card        80 x 58      1.38    flat card with a wedge cut off the top-left and a narrower contact tab at the bottom.
//                                         Unsure: proportion.
//  PC Engine HuCard 54 x 86      0.63    credit-card shape, clipped top-left corner, contact ledge slightly narrower. Unsure: clip.
//  Nintendo DS card 33 x 35      0.94    near-square thumbnail card, clipped top-right corner, chamfered lower corners.
//  PSP UMD          64 x 64      1.00    rounded-SQUARE plastic case, one clipped corner, round window showing the mini disc; shutter
//                                         slot along the bottom edge.
//  PlayStation CD  120 x 120     1.00    plain disc: centre hole, clear hub ring, gloss rings.
enum MediaGeometry {
    /// Real size (mm) of the object each outline draws.
    static func sizeMM(_ o: MediaOutline) -> (w: Double, h: Double) {
        switch o {
        case .nes: return (120, 135)
        case .snes: return (130, 100)
        case .n64: return (115, 100)
        case .gb: return (58, 65)
        case .gba: return (65, 36)
        case .genesis: return (110, 78)
        case .sms: return (54, 86)
        case .gg: return (76, 56)
        case .atari2600: return (86, 92)
        case .atari7800: return (104, 86)
        case .lynx: return (80, 58)
        case .pce: return (54, 86)
        case .ds: return (33, 35)
        case .umd: return (64, 64)
        }
    }
    static func aspect(_ o: MediaOutline) -> Double { let s = sizeMM(o); return s.w / s.h }

    /// A circular arch from (x0, yEdge) up to the crown and back to (x1, yEdge), sampled into hard vertices.
    private static func arch(_ x0: Double, _ x1: Double, edge: Double, rise: Double) -> [MV] {
        let c = (x0 + x1) / 2, half = (x1 - x0) / 2
        let rad = (half * half + rise * rise) / (2 * rise)
        return (1..<12).map { i in
            let x = x0 + (x1 - x0) * Double(i) / 12
            return MV(x, edge - rise + (rad - (rad * rad - (x - c) * (x - c)).squareRoot()), 0)
        }
    }

    /// Clockwise from the top-left; contact end at the bottom. Coordinates in mm (see `sizeMM`).
    static func vertices(_ o: MediaOutline) -> [MV] {
        switch o {
        case .nes:
            return [MV(0, 0, 4), MV(120, 0, 4), MV(120, 108, 1.5), MV(113, 115, 1.5), MV(113, 135, 3), MV(7, 135, 3), MV(7, 115, 1.5), MV(0, 108, 1.5),
                    // the divot cut into the left side beside the top grip ribs
                    MV(0, 50, 0), MV(7, 46, 3), MV(7, 28, 3), MV(0, 24, 0)]
        case .snes:
            return [MV(0, 10, 6), MV(22, 10, 1), MV(30, 0, 3), MV(100, 0, 3), MV(108, 10, 1), MV(130, 10, 6), MV(130, 76, 2), MV(118, 88, 2),
                    MV(118, 100, 3), MV(12, 100, 3), MV(12, 88, 2), MV(0, 76, 2)]
        case .n64:
            return [MV(0, 12, 5)] + arch(0, 115, edge: 12, rise: 12) + [MV(115, 12, 5), MV(115, 82, 1.5), MV(107, 90, 1.5), MV(107, 100, 3), MV(8, 100, 3), MV(8, 90, 1.5), MV(0, 82, 1.5)]
        case .gb:
            return [MV(0, 0, 3), MV(45, 0, 1), MV(58, 13, 1), MV(58, 56, 1.5), MV(54, 60, 1.5), MV(54, 65, 2), MV(4, 65, 2), MV(4, 60, 1.5), MV(0, 56, 1.5)]
        case .gba:
            return [MV(6, 0, 1), MV(62, 0, 2.5), MV(65, 3, 2.5), MV(65, 28, 1), MV(63, 30, 1), MV(63, 36, 1.5), MV(2, 36, 1.5), MV(2, 30, 1), MV(0, 28, 1), MV(0, 6, 1)]
        case .genesis:
            return [MV(0, 0, 4), MV(110, 0, 4), MV(110, 60, 2), MV(101, 69, 2), MV(101, 78, 3), MV(9, 78, 3), MV(9, 69, 2), MV(0, 60, 2)]
        case .sms:
            return [MV(0, 0, 5), MV(54, 0, 5), MV(54, 83, 3), MV(51, 86, 1.5), MV(3, 86, 1.5), MV(0, 83, 3)]
        case .gg:
            return [MV(0, 10, 2), MV(10, 0, 3), MV(66, 0, 3), MV(76, 10, 2), MV(76, 44, 1.5), MV(70, 50, 1.5), MV(70, 56, 2), MV(6, 56, 2), MV(6, 50, 1.5), MV(0, 44, 1.5)]
        case .atari2600:
            return [MV(0, 10, 6), MV(6, 0, 4), MV(80, 0, 4), MV(86, 10, 6), MV(86, 74, 1), MV(79, 81, 1), MV(79, 92, 2), MV(7, 92, 2), MV(7, 81, 1), MV(0, 74, 1)]
        case .atari7800:
            return [MV(0, 8, 5), MV(5, 0, 4), MV(99, 0, 4), MV(104, 8, 5), MV(104, 24, 1), MV(100, 28, 1), MV(100, 66, 1), MV(94, 72, 1), MV(94, 86, 2),
                    MV(10, 86, 2), MV(10, 72, 1), MV(4, 66, 1), MV(4, 28, 1), MV(0, 24, 1)]
        case .lynx:
            return [MV(14, 0, 1), MV(80, 0, 3), MV(80, 50, 1), MV(76, 54, 1), MV(76, 58, 1.5), MV(4, 58, 1.5), MV(4, 54, 1), MV(0, 50, 1), MV(0, 20, 1)]
        case .pce:
            return [MV(14, 0, 1), MV(54, 0, 3), MV(54, 80, 1), MV(51, 83, 1), MV(51, 86, 1.5), MV(3, 86, 1.5), MV(3, 83, 1), MV(0, 80, 1), MV(0, 14, 1)]
        case .ds:
            return [MV(0, 0, 2), MV(25, 0, 1), MV(33, 8, 1), MV(33, 32, 1.5), MV(31, 35, 1), MV(2, 35, 1), MV(0, 32, 1.5)]
        case .umd:
            return [MV(0, 0, 8), MV(54, 0, 1), MV(64, 10, 1), MV(64, 64, 8), MV(0, 64, 8)]
        }
    }

    static func path(_ o: MediaOutline, in r: CGRect) -> Path {
        let mm = sizeMM(o)
        let sx = r.width / mm.w, sy = r.height / mm.h
        let vs = vertices(o)
        let pts = vs.map { CGPoint(x: $0.x * sx, y: $0.y * sy) }
        var p = Path()
        let last = pts[pts.count - 1], first = pts[0]
        p.move(to: CGPoint(x: (last.x + first.x) / 2, y: (last.y + first.y) / 2))
        for i in 0..<pts.count {
            p.addArc(tangent1End: pts[i], tangent2End: pts[(i + 1) % pts.count], radius: vs[i].r * min(sx, sy))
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
            for i in 0..<3 { p.groove(p.R(0.14, 0.060 + 0.034 * Double(i), 0.72, 0.010)) }
            p.recess(p.R(0.075, 0.265, 0.85, 0.555), radius: p.u * 0.03)
            bay(pad * 0.7)
            p.hline(0.075, 0.925, 0.835)
            p.vline(0.972, 0.14, 0.78, dark: 0.32)
        case .atari2600:
            // Hooded top with a stack of horizontal grip ribs, label in a rounded bay, waist and contact neck.
            for i in 0..<7 { p.rib(p.R(0.12, 0.055 + 0.032 * Double(i), 0.76, 0.014)) }
            p.hline(0.04, 0.96, 0.285, dark: 0.55)
            bay(pad * 0.8, radius: p.w * 0.04)
            p.hline(0.04, 0.96, 0.80, dark: 0.45)
            p.vline(0.03, 0.30, 0.78, dark: 0.3); p.vline(0.97, 0.30, 0.78, dark: 0.3)
        case .atari7800:
            for i in 0..<4 { p.rib(p.R(0.10, 0.05 + 0.04 * Double(i), 0.80, 0.017)) }
            p.hline(0.0, 1.0, 0.31, dark: 0.5)
            bay(pad * 0.8, radius: p.w * 0.03)
            p.hline(0.045, 0.955, 0.775, dark: 0.45)
            p.groove(p.R(0.012, 0.50, 0.018, 0.22), radius: p.u * 0.01); p.groove(p.R(0.97, 0.50, 0.018, 0.22), radius: p.u * 0.01)
        case .snes:
            // Raised centre step with fine ribs, shoulders, sunken label bay, long lower seam and the recessed contact bay.
            for i in 0..<3 { p.groove(p.R(0.30, 0.025 + 0.025 * Double(i), 0.40, 0.010)) }
            p.hline(0.0, 0.17, 0.105, dark: 0.55); p.hline(0.83, 1.0, 0.105, dark: 0.55)
            p.vline(0.20, 0.01, 0.10, dark: 0.35); p.vline(0.80, 0.01, 0.10, dark: 0.35)
            p.recess(p.R(0.055, 0.20, 0.89, 0.60), radius: p.u * 0.05)
            bay(pad * 0.6)
            p.hline(0.05, 0.95, 0.83, dark: 0.5)
            p.recess(p.R(0.16, 0.855, 0.68, 0.075), radius: p.u * 0.012)
        case .n64:
            // Ribbed top shoulders either side of the dipped centre, label bay with a rounded crown, lower seam.
            for i in 0..<3 {
                let dx = 0.07 + 0.035 * Double(i)
                p.groove(p.R(dx, 0.14, 0.012, 0.12), radius: p.u * 0.004)
                p.groove(p.R(1 - dx - 0.012, 0.14, 0.012, 0.12), radius: p.u * 0.004)
            }
            p.recess(p.R(0.05, 0.21, 0.90, 0.59), radius: p.u * 0.06)
            bay(pad * 0.6)
            p.hline(0.03, 0.97, 0.84, dark: 0.5)
        case .gb:
            // Five grip ribs across the top (clipped by the cut corner), label bay, mid seam.
            for i in 0..<5 { p.groove(p.R(0.12, 0.036 + 0.030 * Double(i), 0.58, 0.012)) }
            p.recess(p.R(0.075, 0.20, 0.85, 0.62), radius: p.u * 0.03)
            bay(pad * 0.6)
            p.hline(0.075, 0.925, 0.865, dark: 0.4)
            p.vline(0.03, 0.18, 0.84, dark: 0.3)
        case .gba:
            // Wide label bay, a block of upright grip ribs top-right, the proud neck at the bottom.
            for i in 0..<6 { p.groove(p.R(0.70 + 0.04 * Double(i), 0.04, 0.014, 0.11), radius: p.u * 0.004) }
            p.recess(p.R(0.04, 0.20, 0.92, 0.58), radius: p.u * 0.05)
            bay(pad * 0.6)
            p.hline(0.0, 1.0, 0.805, dark: 0.45)
        case .genesis:
            // The ribbed top block (a field of upright ribs), a step line, large label bay, side grooves, connector block.
            for i in 0..<14 { p.rib(p.R(0.085 + 0.0545 * Double(i), 0.03, 0.026, 0.13)) }
            p.hline(0.03, 0.97, 0.185, dark: 0.55)
            bay(pad * 0.9, radius: p.w * 0.015)
            p.groove(p.R(0.018, 0.30, 0.016, 0.40), radius: p.u * 0.006); p.groove(p.R(0.966, 0.30, 0.016, 0.40), radius: p.u * 0.006)
            p.hline(0.0, 1.0, 0.80, dark: 0.45)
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
            p.recess(p.R(0.06, 0.20, 0.88, 0.62), radius: p.u * 0.04)
            bay(pad * 0.5)
            p.hline(0.04, 0.96, 0.87, dark: 0.4)
        case .umd:
            break
        }
        let c = MediaGeometry.contacts(o)
        if o != .umd { p.contacts(x0: c.x0, x1: c.x1, y0: c.y0, y1: c.y1, pins: c.pins) }
    }
}
