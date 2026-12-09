// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

// Media silhouettes and construction details, one per named outline in `SystemLooks`.
//
// Owner brief: each system's media must match the real physical object, in silhouette and in construction (grip ribs, notches, shell seams,
// label recess, contact edge). Every outline below was TRACED FROM REFERENCE PHOTOS (front views, connector edge down), normalised to the
// real object's millimetre size, simplified, and checked against the photo (see docs/SYSTEMS-UX.md "Media shapes: sources"). The photos
// were used for measurement only and are not in the repo. Everything here is original vector drawing: no logos, lettering or maker marks,
// and the label is a plain panel that carries the game's own cover.

/// One vertex of an outline in MILLIMETRES of the real object (x right, y down from the top edge; the contact end is at the bottom),
/// with a corner radius in mm. r = 0 makes a hard corner (used for the sampled arcs and chamfers).
struct MV {
    let x: Double, y: Double, r: Double
    init(_ x: Double, _ y: Double, _ r: Double = 0.8) { self.x = x; self.y = y; self.r = r }
}

// REAL OBJECT TABLE (front view, connector edge down). W x H in mm is the size the outline is drawn at; "src" is what it was measured from.
// Proportion always comes from a straight-on photo; where a published dimension disagreed, the photo's proportion won.
//
//  format          W x H (mm)     aspect  traced features
//  NES Game Pak    120 x 134      0.90    flat top with tiny corner tabs; sides straight to the lower step; 6.6 mm step each side to the neck at 81% height.
//  SNES / Famicom  130 x 91       1.43    plain rectangle, rounded corners; side vent slits; two vertical plate seams; contact-cover slot low on the face.
//  N64 Game Pak    116 x 79       1.47    rectangle under ONE circular arch (rise 13.9 mm) across the whole top; straight sides; L-shaped step grooves low on both sides.
//  Game Boy        57 x 64.5      0.88    nameplate capsule top, ribbed shoulders both sides, right top corner chamfered, 1 mm step below the shoulders.
//  GBA             58.5 x 35      1.67    wide; top band with raised ears, body 1.2 mm in, neck 2 mm in, curved crown.
//  Mega Drive      108 x 75       1.44    wide rectangle, large rounded top corners, label panel with dark side lips.
//  Master System   54 x 85.5      0.63    Sega Card: ISO ID-1 credit-card outline (3.2 mm corners), pin window at the contact end.
//  Game Gear       70 x 71        0.99    near-square, small corner radii, raised U-shaped hood around the label, oval plate at the foot.
//  Atari 2600      82 x 98        0.84    rounded top corners; body 1.8 mm in; serrated ears flare out over the lowest 13%; side slots.
//  Atari 7800      81 x 96        0.84    rounded rectangle with a thick black frame and a near-full-face label plate.
//  Lynx            60 x 62.5      0.96    squarish card, near-full-width label, contact strip across the foot, rounded lower corners.
//  PC Engine HuCard 53.5 x 84     0.64    credit-card rectangle, 2.4 mm corners, ridged grip tab at the top centre.
//  Nintendo DS     33 x 35        0.94    rounded top corners, square lower right, notch in the lower left.
//  PSP UMD         64 x 64        1.00    semicircular dome top over straight sides, flat foot with rounded corners, round window onto the disc.
//  PlayStation CD  120 x 120      1.00    plain disc: 15 mm hole, 33 mm clear hub ring.
enum MediaGeometry {
    /// Real size (mm) of the object each outline draws.
    static func sizeMM(_ o: MediaOutline) -> (w: Double, h: Double) {
        switch o {
        case .nes: return (120, 134)
        case .snes: return (130, 91)
        case .n64: return (116, 79)
        case .gb: return (57, 64.5)
        case .gba: return (58.5, 35)
        case .genesis: return (108, 75)
        case .sms: return (54, 85.5)
        case .sg1000: return (63, 70)
        case .atari5200: return (110, 73)
        case .floppy: return (133, 133)
        case .hexcard: return (88, 56)
        case .ngp: return (49, 56)
        case .wswan: return (36, 56)
        case .vb: return (90, 54)
        case .minicart: return (26, 30)
        case .jaguar: return (106, 76)
        case .webcard: return (84, 58)
        case .sdcard: return (24, 32)
        case .gg: return (70, 71)
        case .atari2600: return (82, 98)
        case .atari7800: return (81, 96)
        case .lynx: return (60, 62.5)
        case .pce: return (53.5, 84)
        case .ds: return (33, 35)
        case .umd: return (64, 64)
        }
    }
    static func aspect(_ o: MediaOutline) -> Double { let s = sizeMM(o); return s.w / s.h }

    /// A circular arch from (x0, yEdge) up to the crown and back to (x1, yEdge), sampled into hard vertices.
    private static func arch(_ x0: Double, _ x1: Double, edge: Double, rise: Double) -> [MV] {
        let c = (x0 + x1) / 2, half = (x1 - x0) / 2
        let rad = (half * half + rise * rise) / (2 * rise)
        return (1..<16).map { i in
            let x = x0 + (x1 - x0) * Double(i) / 16
            return MV(x, edge - rise + (rad - (rad * rad - (x - c) * (x - c)).squareRoot()), 0)
        }
    }
    /// The upper half of a circle (centre cx, cy, radius r) from the left extreme to the right extreme, sampled.
    private static func dome(cx: Double, cy: Double, r: Double) -> [MV] {
        (0...24).map { i in
            let t = Double.pi * Double(i) / 24
            return MV(cx - r * cos(t), cy - r * sin(t), 0)
        }
    }

    /// Clockwise from the top-left; contact end at the bottom. Coordinates in mm (see `sizeMM`).
    static func vertices(_ o: MediaOutline) -> [MV] {
        switch o {
        case .nes:
            // Traced from a straight-on photo: a rectangle with tiny top-corner tabs, one 6.6 mm step each side to the narrow neck.
            return [MV(0, 1, 0.8), MV(10.6, 1, 0.4), MV(12.1, 0, 0.8), MV(108, 0, 0.8), MV(109.4, 1, 0.4), MV(120, 1, 0.8), MV(120, 107.4, 0.8),
                    MV(118.9, 108.5, 0.4), MV(113.4, 108.5, 0.4), MV(113.4, 134, 2.2), MV(6.6, 134, 2.2), MV(6.6, 108.5, 0.4), MV(1.1, 108.5, 0.4), MV(0, 107.4, 0.8)]
        case .snes:
            return [MV(0, 0, 2.2), MV(130, 0, 2.2), MV(130, 91, 3.2), MV(0, 91, 3.2)]
        case .n64:
            return [MV(0, 13.9, 3)] + arch(0, 116, edge: 13.9, rise: 13.9) + [MV(116, 13.9, 3), MV(116, 79, 2), MV(0, 79, 2)]
        case .gb:
            return [MV(1.2, 0, 1.2), MV(52.3, 0, 0.8), MV(56.4, 3.4, 1.0), MV(57, 4.5, 0.6), MV(57, 26.3, 0.5), MV(55.8, 27.5, 0.5), MV(55.8, 62.8, 1.2),
                    MV(54.6, 64.5, 1.5), MV(1.2, 64.5, 1.5), MV(1.2, 27.5, 0.5), MV(0, 26.3, 0.5), MV(0, 4.5, 0.8)]
        case .gba:
            return [MV(0, 1.6, 1.4), MV(1.6, 0, 1.4), MV(56.9, 0, 1.4), MV(58.5, 1.6, 1.4), MV(58.5, 6.8, 0.5), MV(57.3, 7.8, 0.5), MV(57.3, 29.5, 0.5),
                    MV(56.4, 30.6, 0.5), MV(56.4, 35, 1.5), MV(2.1, 35, 1.5), MV(2.1, 30.6, 0.5), MV(1.2, 29.5, 0.5), MV(1.2, 7.8, 0.5), MV(0, 6.8, 0.5)]
        case .genesis:
            return [MV(0, 0, 8), MV(108, 0, 8), MV(108, 75, 5), MV(0, 75, 5)]
        case .gg:
            return [MV(0, 0, 1.8), MV(70, 0, 1.8), MV(70, 71, 1.2), MV(0, 71, 1.2)]
        case .sms:
            return [MV(0, 0, 3.2), MV(54, 0, 3.2), MV(54, 85.5, 3.2), MV(0, 85.5, 3.2)]
        case .atari5200:
            // Wide shell with a narrower neck below the shoulders.
            return [MV(0, 1.5, 2), MV(110, 1.5, 2), MV(110, 56, 0.8), MV(105, 58, 0.5), MV(105, 73, 1.5), MV(5, 73, 1.5), MV(5, 58, 0.5), MV(0, 56, 0.8)]
        case .floppy:
            // A square jacket with a small chamfer at the top left and rounded corners.
            return [MV(0, 6, 1), MV(6, 0, 1), MV(133, 0, 3), MV(133, 133, 3), MV(0, 133, 3)]
        case .ngp:
            // Small cartridge with chamfered top corners and a squared foot.
            return [MV(0, 5, 1.2), MV(5, 0, 1.2), MV(44, 0, 1.2), MV(49, 5, 1.2), MV(49, 56, 1.5), MV(0, 56, 1.5)]
        case .wswan:
            // Narrow upright cartridge, rounded at the top.
            return [MV(0, 0, 3), MV(36, 0, 3), MV(36, 56, 1.5), MV(0, 56, 1.5)]
        case .vb:
            // Wide, flat cartridge with a shallow step at each shoulder.
            return [MV(0, 0, 3), MV(90, 0, 3), MV(90, 40, 1), MV(86, 42, 0.6), MV(86, 54, 2), MV(4, 54, 2), MV(4, 42, 0.6), MV(0, 40, 1)]
        case .minicart:
            // Tiny cartridge with chamfered top corners.
            return [MV(0, 3, 1.2), MV(3, 0, 1.2), MV(23, 0, 1.2), MV(26, 3, 1.2), MV(26, 30, 1.2), MV(0, 30, 1.2)]
        case .jaguar:
            // Large cartridge: wide shoulders over a narrower neck.
            return [MV(0, 0, 4), MV(106, 0, 4), MV(106, 62, 1), MV(100, 64, 0.8), MV(100, 76, 2), MV(6, 76, 2), MV(6, 64, 0.8), MV(0, 62, 1)]
        case .webcard:
            // A flat game card shaped like a small browser window: square body, soft corners, a slightly lifted title strip.
            return [MV(0, 3, 2.5), MV(3, 0, 2.5), MV(81, 0, 2.5), MV(84, 3, 2.5), MV(84, 58, 2.5), MV(0, 58, 2.5)]
        case .hexcard:
            // A small rectangular program card with one clipped corner.
            return [MV(0, 0, 1.5), MV(80, 0, 1.5), MV(88, 8, 1), MV(88, 56, 2), MV(0, 56, 2)]
        case .sdcard:
            // A small memory card with the clipped corner at the top right.
            return [MV(0, 0, 0.8), MV(18, 0, 0.8), MV(24, 6, 0.8), MV(24, 32, 1), MV(0, 32, 1)]
        case .sg1000:
            // Squarish shell with chamfered top corners and a narrower neck over the last 13 mm.
            return [MV(0, 4, 0.8), MV(4, 0, 0.8), MV(59, 0, 0.8), MV(63, 4, 0.8), MV(63, 56, 0.6), MV(60, 57, 0.4), MV(60, 70, 1.2), MV(3, 70, 1.2), MV(3, 57, 0.4), MV(0, 56, 0.6)]
        case .atari2600:
            return [MV(1.8, 0, 5), MV(80.2, 0, 5), MV(80.2, 84.5, 0.5), MV(82, 85.5, 0.5), MV(82, 98, 1.5), MV(0, 98, 1.5), MV(0, 85.5, 0.5), MV(1.8, 84.5, 0.5)]
        case .atari7800:
            return [MV(0, 0, 3.5), MV(81, 0, 3.5), MV(81, 96, 2.2), MV(0, 96, 2.2)]
        case .lynx:
            return [MV(0, 0, 1.2), MV(60, 0, 1.2), MV(60, 62.5, 3.2), MV(0, 62.5, 3.2)]
        case .pce:
            return [MV(0, 0, 2.4), MV(53.5, 0, 2.4), MV(53.5, 84, 2), MV(0, 84, 2)]
        case .ds:
            return [MV(0, 0, 1.8), MV(33, 0, 1.8), MV(33, 35, 0.6), MV(2.4, 35, 0.4), MV(2.4, 30.8, 0.4), MV(0, 30.8, 0.4)]
        case .umd:
            return dome(cx: 32, cy: 32, r: 32) + [MV(63.2, 54, 0), MV(62.2, 64, 7), MV(1.8, 64, 7), MV(0.8, 54, 0)]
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

    /// Edge-connector strips that are visible on the FRONT of the real object (the Lynx card and the Sega Card show theirs; cartridges hide it).
    static func contacts(_ o: MediaOutline) -> (x0: Double, x1: Double, y0: Double, y1: Double, pins: Int)? {
        switch o {
        case .lynx: return (0.04, 0.96, 0.82, 0.94, 50)
        case .sms: return (0.09, 0.91, 0.78, 0.93, 30)
        default: return nil
        }
    }

    /// Corner radius of the label panel, as a fraction of the box width.
    static func labelRadius(_ o: MediaOutline) -> Double {
        switch o {
        case .snes, .n64: return 0.03
        case .sms, .pce, .lynx, .ds: return 0.025
        case .gg: return 0.05
        default: return 0.015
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
    func contacts(x0: Double, x1: Double, y0: Double, y1: Double, pins: Int, rows: Int = 1) {
        let r = R(x0, y0, x1 - x0, y1 - y0)
        ctx.fill(rr(r, hair * 1.2), with: .color(.black.opacity(0.62)))
        guard pins > 0 else { return }
        let pw = r.width / CGFloat(pins)
        let rh = r.height / CGFloat(rows)
        for row in 0..<rows {
            for i in 0..<pins {
                let px = r.minX + pw * (CGFloat(i) + 0.22)
                ctx.fill(Path(CGRect(x: px, y: r.minY + rh * CGFloat(row) + rh * 0.2, width: max(0.7, pw * 0.56), height: rh * 0.6)), with: .color(Color(.sRGB, red: 0.78, green: 0.82, blue: 0.86, opacity: 0.55)))
            }
        }
    }
}

extension Pen {
    /// A small downward-pointing moulded arrow (the insertion mark on Game Boy / NES / DS shells): a plain triangle, no lettering.
    func tri(_ x0: Double, _ x1: Double, _ y0: Double, _ y1: Double) {
        var t = Path()
        t.move(to: CGPoint(x: x0 * w, y: y0 * h)); t.addLine(to: CGPoint(x: x1 * w, y: y0 * h)); t.addLine(to: CGPoint(x: (x0 + x1) / 2 * w, y: y1 * h)); t.closeSubpath()
        ctx.fill(t.offsetBy(dx: 0, dy: hair * 0.9), with: .color(.white.opacity(0.16)))
        ctx.fill(t, with: .color(.black.opacity(0.42)))
    }
    /// A recessed round hole (screw hole) centred at a box fraction.
    func hole(_ x: Double, _ y: Double, _ r: Double) {
        let c = CGRect(x: x * w - r * u, y: y * h - r * u, width: r * 2 * u, height: r * 2 * u)
        ctx.fill(Path(ellipseIn: c.offsetBy(dx: 0, dy: hair * 0.8)), with: .color(.white.opacity(0.18)))
        ctx.fill(Path(ellipseIn: c), with: .color(.black.opacity(0.6)))
    }
    func capsule(_ r: CGRect) { recess(r, radius: min(r.width, r.height) / 2) }
}

// MARK: - Construction details

enum MediaDetails {
    /// Draws the moulded construction of `o` over the body fill. `L` is the label rectangle (x, y, w, h fractions).
    /// Every position below is a fraction of the traced reference photo's object box (see the table at the top of this file).
    static func draw(_ o: MediaOutline, _ p: Pen, label L: [Double]) {
        let lr = p.R(L[0], L[1], L[2], L[3])
        func bay(_ pad: CGFloat, radius: CGFloat? = nil) {
            p.recess(lr.insetBy(dx: -pad, dy: -pad), radius: radius ?? p.w * MediaGeometry.labelRadius(o) + pad * 0.6)
        }
        let pad = p.u * 0.025
        switch o {
        case .nes:
            // Left: a recessed grip column of 19 horizontal ribs under a deeper pocket with five thin ribs; a foot tab. Right: the label panel.
            p.vline(0.145, 0.02, 0.88, dark: 0.35)
            p.recess(p.R(0.162, 0.004, 0.211, 0.89), radius: p.u * 0.004)
            for i in 0..<5 { p.rib(p.R(0.168, 0.012 + 0.021 * Double(i), 0.199, 0.009)) }
            for i in 0..<19 { p.rib(p.R(0.168, 0.162 + 0.0372 * Double(i), 0.199, 0.014)) }
            p.plate(p.R(0.162, 0.915, 0.211, 0.07), radius: p.u * 0.012)
            bay(pad * 0.6)
            p.tri(0.458, 0.548, 0.74, 0.808)
            p.vline(0.90, 0.02, 0.80, dark: 0.3)
        case .snes:
            // Two full-height plate seams, five vent slits on each side, the label bay, the low contact-cover slot (three segments), two screw holes.
            p.vline(0.174, 0.0, 1.0, dark: 0.35); p.vline(0.855, 0.0, 1.0, dark: 0.35)
            for i in 0..<5 {
                p.groove(p.R(0.006, 0.075 + 0.037 * Double(i), 0.035, 0.016), radius: p.u * 0.004)
                p.groove(p.R(0.959, 0.075 + 0.037 * Double(i), 0.035, 0.016), radius: p.u * 0.004)
            }
            bay(pad * 0.6)
            p.recess(p.R(0.232, 0.62, 0.563, 0.068), radius: p.u * 0.03)
            p.vline(0.41, 0.625, 0.68, dark: 0.35); p.vline(0.61, 0.625, 0.68, dark: 0.35)
            p.hole(0.064, 0.926, 0.017); p.hole(0.953, 0.926, 0.017)
        case .n64:
            // The centre plate sits between two seams that run from the arch to the foot; each side wing has an L-shaped step groove low down.
            p.vline(0.182, 0.06, 1.0, dark: 0.4); p.vline(0.80, 0.06, 1.0, dark: 0.4)
            p.hline(0.0, 0.06, 0.70, dark: 0.45); p.vline(0.06, 0.70, 1.0, dark: 0.35)
            p.hline(0.94, 1.0, 0.70, dark: 0.45); p.vline(0.94, 0.70, 1.0, dark: 0.35)
            bay(pad * 0.5)
        case .gb:
            // Nameplate capsule across the top, four ribs on each shoulder, a small step under the shoulders, the label window, the arrow mark.
            p.capsule(p.R(0.118, 0.03, 0.782, 0.215))
            for i in 0..<4 {
                p.groove(p.R(0.004, 0.065 + 0.038 * Double(i), 0.085, 0.013), radius: p.u * 0.003)
                p.groove(p.R(0.912, 0.065 + 0.038 * Double(i), 0.085, 0.013), radius: p.u * 0.003)
            }
            p.hline(0.0, 0.05, 0.405, dark: 0.4); p.hline(0.95, 1.0, 0.405, dark: 0.4)
            bay(pad * 0.5)
            p.tri(0.43, 0.53, 0.90, 0.96)
        case .gba:
            // Curved crown and a nameplate capsule on the top band, grip notches in both flanks, the label window, the arrow mark.
            p.hline(0.12, 0.88, 0.165, dark: 0.35)
            p.capsule(p.R(0.2, 0.045, 0.6, 0.085))
            p.groove(p.R(0.008, 0.22, 0.016, 0.30), radius: p.u * 0.004); p.groove(p.R(0.976, 0.22, 0.016, 0.30), radius: p.u * 0.004)
            bay(pad * 0.5)
            p.tri(0.46, 0.54, 0.885, 0.95)
        case .genesis:
            // A recessed face panel with dark side lips around the label; plain dark foot band under it (the real one carries a maker plate, left blank).
            p.recess(p.R(0.11, 0.015, 0.78, 0.94), radius: p.u * 0.07)
            bay(pad * 0.5)
        case .gg:
            // The raised U-shaped hood around the label, a row of fine dots across the top edge, the oval plate at the foot (left blank).
            p.plate(p.R(0.04, 0.085, 0.92, 0.72), radius: p.w * 0.12, tint: 0.09)
            for i in 0..<9 { p.groove(p.R(0.32 + 0.045 * Double(i), 0.033, 0.014, 0.012), radius: p.u * 0.002) }
            bay(pad * 0.4)
            p.capsule(p.R(0.30, 0.845, 0.40, 0.095))
        case .atari5200:
            // Five vertical grip ribs on each shoulder, the label bay, and a step under the shoulders.
            for i in 0..<5 { p.groove(p.R(0.03 + 0.016 * Double(i), 0.10, 0.007, 0.34), radius: p.u * 0.002); p.groove(p.R(0.91 + 0.016 * Double(i), 0.10, 0.007, 0.34), radius: p.u * 0.002) }
            p.hline(0.0, 0.05, 0.77, dark: 0.4); p.hline(0.95, 1.0, 0.77, dark: 0.4)
            bay(pad * 0.5)
            p.tri(0.46, 0.54, 0.76, 0.84)
        case .floppy:
            // Jacket: label bay up top, the centre hub ring, the oval head slot below it, the write-protect notch on the right edge.
            bay(pad * 0.4)
            p.hole(0.5, 0.56, 0.11)
            p.groove(p.R(0.435, 0.72, 0.13, 0.20), radius: p.u * 0.06)
            p.groove(p.R(0.965, 0.34, 0.035, 0.085), radius: 0)
        case .ngp:
            // Label bay, two grip ribs low in each flank, a step at the foot.
            for i in 0..<2 { p.groove(p.R(0.02, 0.60 + 0.05 * Double(i), 0.09, 0.014), radius: p.u * 0.003); p.groove(p.R(0.89, 0.60 + 0.05 * Double(i), 0.09, 0.014), radius: p.u * 0.003) }
            bay(pad * 0.5)
            p.hline(0.16, 0.84, 0.90, dark: 0.4)
        case .wswan:
            // A shallow ridge band at the top, the label bay, and a groove across the foot.
            for i in 0..<3 { p.groove(p.R(0.18, 0.035 + 0.025 * Double(i), 0.64, 0.01), radius: p.u * 0.003) }
            bay(pad * 0.5)
            p.groove(p.R(0.12, 0.88, 0.76, 0.02), radius: p.u * 0.004)
        case .vb:
            // Grip ribs on both shoulders and a long label bay; a step under the shoulders.
            for i in 0..<4 { p.groove(p.R(0.02 + 0.016 * Double(i), 0.08, 0.007, 0.5), radius: p.u * 0.002); p.groove(p.R(0.90 + 0.016 * Double(i), 0.08, 0.007, 0.5), radius: p.u * 0.002) }
            p.hline(0.0, 0.05, 0.75, dark: 0.4); p.hline(0.95, 1.0, 0.75, dark: 0.4)
            bay(pad * 0.5)
        case .minicart:
            // Label bay and a single groove above the contact edge.
            bay(pad * 0.5)
            p.groove(p.R(0.22, 0.78, 0.56, 0.05), radius: p.u * 0.01)
        case .jaguar:
            // Ribbed top band, the label bay, a step under the shoulders and the small insertion arrow.
            for i in 0..<5 { p.groove(p.R(0.30, 0.035 + 0.02 * Double(i), 0.40, 0.008), radius: p.u * 0.002) }
            p.hline(0.0, 0.06, 0.80, dark: 0.4); p.hline(0.94, 1.0, 0.80, dark: 0.4)
            bay(pad * 0.5)
            p.tri(0.46, 0.54, 0.84, 0.93)
        case .webcard:
            // A title strip with three small round dots, a long slot like an address bar, then the label bay and a small insertion arrow.
            p.hline(0.0, 1.0, 0.16, dark: 0.4)
            for i in 0..<3 { p.hole(0.065 + 0.06 * Double(i), 0.08, 0.016) }
            p.groove(p.R(0.28, 0.055, 0.64, 0.05), radius: p.u * 0.02)
            bay(pad * 0.5)
            p.tri(0.46, 0.54, 0.84, 0.93)
        case .hexcard:
            // Label bay over two rows of small punched holes, like the hex keys it is read with.
            bay(pad * 0.5)
            for r in 0..<2 { for c in 0..<8 { p.hole(0.12 + 0.108 * Double(c), 0.66 + 0.16 * Double(r), 0.022) } }
        case .sdcard:
            // Label bay above a row of contact pads along the foot.
            bay(pad * 0.5)
            for i in 0..<6 { p.groove(p.R(0.10 + 0.13 * Double(i), 0.80, 0.07, 0.15), radius: p.u * 0.002) }
        case .sg1000:
            // Label bay, two short grip ribs in each shoulder, a step under the shoulders and the small insertion arrow at the foot.
            for i in 0..<2 { p.groove(p.R(0.03, 0.12 + 0.05 * Double(i), 0.07, 0.014), radius: p.u * 0.003); p.groove(p.R(0.90, 0.12 + 0.05 * Double(i), 0.07, 0.014), radius: p.u * 0.003) }
            p.hline(0.0, 0.05, 0.80, dark: 0.4); p.hline(0.95, 1.0, 0.80, dark: 0.4)
            bay(pad * 0.5)
            p.tri(0.45, 0.55, 0.74, 0.82)
        case .sms:
            // Sega Card: dark pin window across the foot with two rows of contacts, light bevel line above it.
            p.hline(0.0, 1.0, 0.715, dark: 0.35)
        case .atari2600:
            // Label panel in a frame, two long slots down the flanks, and the serrated ears at the foot.
            bay(pad * 0.5, radius: p.w * 0.03)
            p.groove(p.R(0.028, 0.39, 0.02, 0.44), radius: p.u * 0.01); p.groove(p.R(0.952, 0.39, 0.02, 0.44), radius: p.u * 0.01)
            p.hline(0.0, 1.0, 0.867, dark: 0.45)
            for i in 0..<5 { p.hline(0.0, 0.03, 0.885 + 0.022 * Double(i), dark: 0.55); p.hline(0.97, 1.0, 0.885 + 0.022 * Double(i), dark: 0.55) }
        case .atari7800:
            // Thick frame round a near-full-face label plate.
            bay(pad * 0.7, radius: p.w * 0.025)
        case .lynx:
            // Near-full-width label above a dark text band; the contact strip below.
            p.recess(p.R(0.0, 0.70, 1.0, 0.10), radius: 0)
        case .pce:
            // Ridged grip tab at the top centre, label panel.
            for i in 0..<4 { p.groove(p.R(0.36, 0.012 + 0.012 * Double(i), 0.28, 0.006)) }
            bay(pad * 0.5)
        case .ds:
            // Label panel and the small arrow mark at the foot.
            bay(pad * 0.4)
            p.tri(0.47, 0.56, 0.925, 0.975)
        case .umd:
            break
        }
        if let c = MediaGeometry.contacts(o) { p.contacts(x0: c.x0, x1: c.x1, y0: c.y0, y1: c.y1, pins: c.pins, rows: o == .sms ? 2 : 1) }
    }
}
