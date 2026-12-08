// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

// MARK: - Colour helpers

enum Tone {
    /// Blend a `#RRGGBB` toward white (t > 0) or black (t < 0).
    static func color(_ hex: String, _ t: Double = 0, opacity: Double = 1) -> Color {
        let v = UInt32(hex.dropFirst(), radix: 16) ?? 0
        var c = [Double((v >> 16) & 255), Double((v >> 8) & 255), Double(v & 255)].map { $0 / 255 }
        let target: Double = t >= 0 ? 1 : 0
        c = c.map { $0 + (target - $0) * abs(t) }
        return Color(.sRGB, red: c[0], green: c[1], blue: c[2], opacity: opacity)
    }
    static func luminance(_ hex: String) -> Double {
        let v = UInt32(hex.dropFirst(), radix: 16) ?? 0
        return 0.2126 * Double((v >> 16) & 255) / 255 + 0.7152 * Double((v >> 8) & 255) / 255 + 0.0722 * Double(v & 255) / 255
    }
}

extension SystemLook {
    var body: Color { Tone.color(shell.body) }
    var shade: Color { Tone.color(shell.shade) }
    var plate: Color { Tone.color(shell.plate) }
    var ink: Color { Tone.color(shell.ink) }
    /// Body colour lifted enough to read on the dark wall (matte black cartridges become charcoal-silver in icons).
    var iconTone: Color { Tone.luminance(shell.body) < 0.45 ? Tone.color(shell.body, 0.6) : Tone.color(shell.body) }
}

extension GameSystem {
    /// The presentation data for this system (a neutral card for unknown systems and the Arcade shelf).
    var look: SystemLook { SystemLooks.look(id) ?? SystemLooks.fallback }
}

// MARK: - Shapes

/// Cartridge / card outline: the named silhouette from `MediaGeometry` when the spec has one, otherwise a rounded polygon with
/// optional shoulders and one cut corner (the neutral card).
struct MediaBody: Shape {
    let spec: MediaSpec

    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height
        if let o = spec.outline { return MediaGeometry.path(o, in: r) }
        let s = spec.shoulder * w, n = 0.17 * min(w, h)
        var pts: [CGPoint] = []
        switch spec.notch {
        case .topLeft: pts += [CGPoint(x: 0, y: n), CGPoint(x: n, y: 0)]
        default: pts += s > 0 ? [CGPoint(x: 0, y: s), CGPoint(x: s, y: 0)] : [CGPoint(x: 0, y: 0)]
        }
        switch spec.notch {
        case .topRight: pts += [CGPoint(x: w - n, y: 0), CGPoint(x: w, y: n)]
        default: pts += s > 0 ? [CGPoint(x: w - s, y: 0), CGPoint(x: w, y: s)] : [CGPoint(x: w, y: 0)]
        }
        pts += [CGPoint(x: w, y: h), CGPoint(x: 0, y: h)]
        let radius = min(w, h) * 0.05
        var p = Path()
        let last = pts[pts.count - 1], first = pts[0]
        p.move(to: CGPoint(x: (last.x + first.x) / 2, y: (last.y + first.y) / 2))
        for i in 0..<pts.count { p.addArc(tangent1End: pts[i], tangent2End: pts[(i + 1) % pts.count], radius: radius) }
        p.closeSubpath()
        return p.offsetBy(dx: r.minX, dy: r.minY)
    }
}

/// A disc with a centre hole (even-odd fill).
struct DiscShape: Shape {
    var hole: CGFloat = 0.0625  // CD centre hole: 15 mm on a 120 mm disc
    func path(in r: CGRect) -> Path {
        let d = min(r.width, r.height), c = CGPoint(x: r.midX, y: r.midY)
        var p = Path()
        p.addEllipse(in: CGRect(x: c.x - d / 2, y: c.y - d / 2, width: d, height: d))
        let hd = d * hole * 2
        p.addEllipse(in: CGRect(x: c.x - hd / 2, y: c.y - hd / 2, width: hd, height: hd))
        return p
    }
}

// MARK: - The object

/// A game's media drawn as an original object: era-accurate proportion, the system's colour story and material, and the
/// game's own cover on the label. `art` is the cover; without it a generated label is printed.
struct MediaObject: View {
    let look: SystemLook
    var art: AnyView?
    var title = ""
    /// Accent for the printed label, taken from the cover (nil = the neutral one).
    var accent: LabelColors.Accent?
    /// A scan of the real cartridge or disc (opt-in, `MediaScanService`): drawn instead of the generated object.
    var scan: Image?

    var body: some View {
        Group {
            if let scan {
                scan.resizable().scaledToFit()
                    .shadow(color: .black.opacity(0.4), radius: 5, y: 3)
            } else {
                switch look.media.kind {
                case .disc: DiscMedia(look: look, art: art, title: title, accent: accent)
                case .caddy: CaddyMedia(look: look, art: art, title: title, accent: accent)
                case .cart, .card: CartMedia(look: look, art: art, title: title, accent: accent)
                }
            }
        }
        .aspectRatio(look.media.aspect, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

private struct CartMedia: View {
    let look: SystemLook
    let art: AnyView?
    let title: String
    var accent: LabelColors.Accent?

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height, spec = look.media
            let body = MediaBody(spec: spec)
            ZStack(alignment: .topLeading) {
                body.fill(LinearGradient(colors: [Tone.color(look.shell.body, 0.12), look.body, Tone.color(look.shell.body, -0.14)], startPoint: .top, endPoint: .bottom))
                materialLayer.clipShape(body)
                if let o = spec.outline {
                    Canvas { ctx, size in MediaDetails.draw(o, Pen(ctx: ctx, w: size.width, h: size.height), label: spec.label) }.clipShape(body)
                } else {
                    gripLayer(w: w, h: h).clipShape(body)
                    contacts(h: h).clipShape(body)
                }
                label(w: w, h: h, spec: spec)
                // Moulded edge: a lit rim along the top, a shaded one along the bottom, so the shell reads as thick plastic.
                body.stroke(LinearGradient(colors: [.white.opacity(0.40), .white.opacity(0.06), .black.opacity(0.35)], startPoint: .top, endPoint: .bottom), lineWidth: max(1, w * 0.016)).clipShape(body)
                body.stroke(look.shade, lineWidth: max(1, w * 0.008))
            }
            .shadow(color: .black.opacity(0.4), radius: w * 0.04, y: w * 0.025)
        }
    }

    @ViewBuilder private var materialLayer: some View {
        switch look.shell.material {
        case .gloss:
            LinearGradient(colors: [.white.opacity(0.26), .white.opacity(0)], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.5))
        case .translucent:
            LinearGradient(colors: [.white.opacity(0.20), .clear, .white.opacity(0.07)], startPoint: .topLeading, endPoint: .bottomTrailing)
        default: Color.clear
        }
    }

    /// Fallback grip texture for the neutral card (named outlines draw their own).
    @ViewBuilder private func gripLayer(w: CGFloat, h: CGFloat) -> some View {
        switch look.media.grip {
        case .ridges:
            Canvas { ctx, _ in
                for i in 0..<5 {
                    let y = h * (0.075 + 0.036 * CGFloat(i))
                    ctx.fill(Path(CGRect(x: w * 0.12, y: y, width: w * 0.76, height: max(1, h * 0.014))), with: .color(look.shade.opacity(0.95)))
                }
            }
        case .lip:
            VStack(spacing: 0) {
                Rectangle().fill(look.shade.opacity(0.55)).frame(height: h * 0.11)
                Spacer()
            }
        default: Color.clear
        }
    }

    private func label(w: CGFloat, h: CGFloat, spec: MediaSpec) -> some View {
        let l = spec.label
        let rw = w * l[2], rh = h * l[3]
        let rad = w * (spec.outline.map(MediaGeometry.labelRadius) ?? 0.02)
        return ZStack {
            Rectangle().fill(look.plate)
            if let art { PrintedLabel(art: art, title: title, look: look, accent: accent ?? LabelColors.fallback) } else { GeneratedLabel(title: title, look: look) }
        }
        .frame(width: rw, height: rh)
        .clipShape(RoundedRectangle(cornerRadius: rad, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: rad, style: .continuous).strokeBorder(.black.opacity(0.4), lineWidth: max(1, w * 0.008)))
        .offset(x: w * l[0], y: h * l[1])
    }

    private func contacts(h: CGFloat) -> some View {
        VStack(spacing: 0) {
            Spacer()
            Rectangle().fill(.black.opacity(0.5)).frame(height: h * 0.075)
        }
    }
}

private struct DiscMedia: View {
    let look: SystemLook
    let art: AnyView?
    let title: String
    var accent: LabelColors.Accent?
    var inset: CGFloat = 0

    var body: some View {
        GeometryReader { g in
            let d = min(g.size.width, g.size.height) * (1 - inset)
            let l = look.media.label
            let ld = d * l[2]
            ZStack {
                DiscShape().fill(AngularGradient(colors: [look.body, Tone.color(look.shell.body, 0.55), look.body, look.shade, look.body, Tone.color(look.shell.body, 0.45), look.body], center: .center), style: FillStyle(eoFill: true))
                DiscShape().stroke(look.shade, lineWidth: max(1, d * 0.008))
                Canvas { ctx, size in
                    // fine data tracks outside the label and a soft cross-glint, so it reads as polished disc
                    for i in 0..<5 { let r = size.width * (0.485 - 0.012 * CGFloat(i)); ctx.stroke(Path(ellipseIn: CGRect(x: size.width / 2 - r, y: size.height / 2 - r, width: r * 2, height: r * 2)), with: .color(.white.opacity(0.07)), lineWidth: 0.6) }
                }.frame(width: d, height: d)
                Circle().strokeBorder(look.plate.opacity(0.22), lineWidth: d * 0.04).frame(width: d * 0.96, height: d * 0.96)
                ZStack {
                    Circle().fill(look.plate)
                    if let art { PrintedDiscLabel(art: art, look: look, accent: accent ?? LabelColors.fallback).frame(width: ld, height: ld) } else { GeneratedLabel(title: title, look: look, round: true) }
                }
                .frame(width: ld, height: ld).clipShape(Circle())
                .mask(DiscShape(hole: 0.0625 / l[2]).fill(style: FillStyle(eoFill: true)).frame(width: ld, height: ld))
                // Clear stacking ring around the hub and a bevelled rim, so a disc reads as a disc and not a coaster.
                DiscShape(hole: 0.227).fill(.white.opacity(0.16), style: FillStyle(eoFill: true)).frame(width: d * 0.27, height: d * 0.27)
                Circle().strokeBorder(.white.opacity(0.35), lineWidth: max(1, d * 0.012)).frame(width: d * 0.27, height: d * 0.27)
                Circle().strokeBorder(.white.opacity(0.22), lineWidth: max(1, d * 0.014)).frame(width: d * 0.99, height: d * 0.99)
            }
            .frame(width: d, height: d)
            .position(x: g.size.width / 2, y: g.size.height / 2)
            .shadow(color: .black.opacity(0.4), radius: d * 0.04, y: d * 0.025)
        }
    }
}

private struct CaddyMedia: View {
    let look: SystemLook
    let art: AnyView?
    let title: String
    var accent: LabelColors.Accent?

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let body = MediaBody(spec: { var s = look.media; s.notch = .topRight; return s }())
            ZStack {
                body.fill(LinearGradient(colors: [Tone.color(look.shell.body, 0.12), look.body, Tone.color(look.shell.body, -0.15)], startPoint: .topLeading, endPoint: .bottomTrailing))
                LinearGradient(colors: [.white.opacity(0.22), .clear, .white.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing).clipShape(body)
                // UMD (traced from photos): a dome-topped case with a flat foot; a clear round window shows the mini disc.
                Circle().fill(.black.opacity(0.55)).frame(width: w * 0.86, height: w * 0.86).position(x: w * 0.5, y: h * 0.5)
                DiscMedia(look: discLook, art: art, title: title, accent: accent, inset: 0.0)
                    .frame(width: w * 0.80, height: w * 0.80).position(x: w * 0.5, y: h * 0.5)
                Circle().strokeBorder(.white.opacity(0.30), lineWidth: max(1, w * 0.012)).frame(width: w * 0.86, height: w * 0.86).position(x: w * 0.5, y: h * 0.5)
                body.stroke(look.shade, lineWidth: max(1, w * 0.01))
            }
            .shadow(color: .black.opacity(0.4), radius: w * 0.04, y: w * 0.025)
        }
    }

    /// The disc inside the caddy: bright silver regardless of the caddy's smoky shell.
    private var discLook: SystemLook {
        var d = look
        d.media.kind = .disc
        d.media.label = [0.14, 0.14, 0.72, 0.72]
        d.shell = ShellSpec(body: "#C9CDD6", shade: "#7C8392", plate: look.shell.plate, ink: look.shell.ink, material: .metal)
        return d
    }
}

// MARK: - Generated label (no cover art yet)

/// Original label art for a game without a cover: system plate colour, a hash-seeded arrangement of three simple shapes, and the
/// title in the system's voice. Hues skip yellow and gold.
struct GeneratedLabel: View {
    let title: String
    let look: SystemLook
    var round = false

    private static let hues: [Double] = [0.00, 0.03, 0.55, 0.60, 0.66, 0.74, 0.82, 0.90, 0.47, 0.34, 0.27]

    var body: some View {
        var h: UInt32 = 5381
        for b in title.utf8 { h = h &* 33 &+ UInt32(b) }
        let hue = Self.hues[Int(h % UInt32(Self.hues.count))]
        let hue2 = Self.hues[Int((h >> 5) % UInt32(Self.hues.count))]
        let a = Color(hue: hue, saturation: 0.55, brightness: 0.85)
        let b = Color(hue: hue2, saturation: 0.45, brightness: 0.55)
        let ox = Double((h >> 9) % 40) / 100, oy = Double((h >> 13) % 40) / 100
        return GeometryReader { g in
            let w = g.size.width, ht = g.size.height
            ZStack {
                LinearGradient(colors: [b, look.plate], startPoint: .top, endPoint: .bottom)
                Circle().fill(a).frame(width: min(w, ht) * 0.42).position(x: w * (0.3 + ox), y: ht * (0.28 + oy * 0.3))
                Rectangle().fill(a.opacity(0.45)).frame(width: w * 1.6, height: ht * 0.12).rotationEffect(.degrees(-18)).position(x: w * 0.5, y: ht * (0.5 + oy * 0.3))
                if !title.isEmpty && !round {
                    VStack { Spacer(); Text(title).font(.system(size: max(5, ht * 0.15), weight: .heavy, design: .rounded)).lineLimit(2).minimumScaleFactor(0.4)
                        .multilineTextAlignment(.center).foregroundStyle(look.ink).padding(.horizontal, w * 0.06).padding(.bottom, ht * 0.07).shadow(color: .black.opacity(0.5), radius: 1) }
                }
            }
        }
    }
}

// MARK: - Icon for chips, filters, sidebars (reads at 20 px)

/// Flat, single-tone media silhouette: the same outline data as the object, simplified. Never a logo or a console shape.
struct SystemIcon: View {
    let look: SystemLook
    var size: CGFloat = 20
    init(_ system: GameSystem, size: CGFloat = 20) { look = system.look; self.size = size }
    init(look: SystemLook, size: CGFloat = 20) { self.look = look; self.size = size }

    var body: some View {
        let spec = look.media
        let w = spec.aspect >= 1 ? size : size * spec.aspect
        let h = spec.aspect >= 1 ? size / spec.aspect : size
        let plate = Tone.color(look.shell.plate, -0.25)
        ZStack {
            switch spec.kind {
            case .disc:
                DiscShape(hole: 0.14).fill(look.iconTone, style: FillStyle(eoFill: true))
                Circle().strokeBorder(plate, lineWidth: size * 0.08).frame(width: size * 0.62, height: size * 0.62)
            case .caddy:
                MediaBody(spec: { var s = spec; s.notch = .topRight; return s }()).fill(look.iconTone)
                Circle().fill(plate).frame(width: size * 0.66, height: size * 0.66)
                Circle().fill(look.iconTone.opacity(0.35)).frame(width: size * 0.56, height: size * 0.56)
                Circle().fill(look.iconTone).frame(width: size * 0.2, height: size * 0.2)
            case .cart, .card:
                MediaBody(spec: spec).fill(look.iconTone)
                RoundedRectangle(cornerRadius: size * 0.05).fill(plate)
                    .frame(width: w * spec.label[2], height: h * spec.label[3])
                    .offset(x: w * (spec.label[0] + spec.label[2] / 2 - 0.5), y: h * (spec.label[1] + spec.label[3] / 2 - 0.5))
                // Grip hint so cartridge families stay apart at 20 px.
                switch spec.grip {
                case .ridges: VStack(spacing: size * 0.05) { ForEach(0..<2, id: \.self) { _ in Rectangle().fill(plate).frame(width: w * 0.6, height: max(1, size * 0.04)) } }.offset(y: -h * 0.36)
                case .lip: Rectangle().fill(plate.opacity(0.7)).frame(width: w * 0.9, height: h * 0.1).offset(y: -h * 0.4)
                case .grooves: HStack(spacing: 0) { Rectangle().fill(plate).frame(width: max(1, size * 0.07)); Spacer(minLength: 0); Rectangle().fill(plate).frame(width: max(1, size * 0.07)) }.frame(width: w * 0.86, height: h * 0.45).offset(y: -h * 0.02)
                case .none: EmptyView()
                }
            }
        }
        .frame(width: w, height: h)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
