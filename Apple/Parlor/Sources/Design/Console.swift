// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

// The wall's piece for every non-handheld system: a small TV carrying the cover, the console itself in its own recognisable
// shape, and its controller on the floor with a cable to the front port. Pure vector in the same 100 x 168 grid as `CabinetView`
// and `HandheldView`; one flat colour per part with a soft bevel; the shell colour and finish come from `SystemLooks`; `lit` adds
// the only glow. Original shapes: no logos, no maker's wordmark, no copied trade dress.

/// A TV, a console and a pad standing on the bottom edge of the cabinet's cell.
struct ConsoleSetView: View {
    let game: Game
    let form: ConsoleForm
    var lit = false
    private var color: Color { game.system?.neon ?? Palette.violet }
    private var look: SystemLook { SystemLooks.look(game.systemID) ?? SystemLooks.fallback }

    var body: some View {
        Color.clear
            .aspectRatio(CabinetView.aspect, contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    let u = geo.size.width / 100
                    let hasPad = form.pad != .none
                    let consoleBottom = hasPad ? 140.0 : 164.0
                    let consoleTop = consoleBottom - form.height
                    let tvH = ConsoleLayout.tvHeight(form.tv)
                    let head = ConsoleLayout.headroom(form.tv)
                    let padX = form.portX < 50 ? 6.0 : 48.0
                    ZStack(alignment: .topLeading) {
                        if form.tv != .none {
                            TVView(game: game, style: form.tv, u: u, accent: color, look: look)
                                .offset(y: (consoleTop + 1 - tvH - head) * u)
                        }
                        ConsoleBodyView(form: form, look: look, accent: color, u: u)
                            .offset(y: consoleTop * u)
                        if form == .visor {
                            VisorCover(game: game, u: u, accent: color).offset(y: consoleTop * u)
                        }
                        if hasPad {
                            Path { p in
                                p.move(to: CGPoint(x: form.portX * u, y: (consoleBottom - 2) * u))
                                p.addQuadCurve(to: CGPoint(x: (padX + 23) * u, y: 145 * u), control: CGPoint(x: ((form.portX + padX + 23) / 2) * u, y: 160 * u))
                            }
                            .stroke(Color(hex: look.shell.shade).opacity(0.9), style: StrokeStyle(lineWidth: max(0.8, 1.1 * u), lineCap: .round))
                            PadView(style: form.pad, look: look, accent: color, u: u).offset(x: padX * u, y: 142 * u)
                        }
                    }
                    .frame(width: geo.size.width, height: 168 * u, alignment: .topLeading)
                    .neonGlow(color, radius: 14, strength: lit ? 0.8 : 0)
                }
            }
            .accessibilityHidden(true)
    }
}

// MARK: - Grid helpers

/// Drawing helpers in the 100-wide grid; every call returns a view placed in a top-leading ZStack.
private struct G {
    let u: CGFloat
    func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double, r: Double = 1, _ fill: Color) -> some View {
        RoundedRectangle(cornerRadius: r * u, style: .continuous).fill(fill).frame(width: w * u, height: h * u).offset(x: x * u, y: y * u)
    }
    func dot(_ cx: Double, _ cy: Double, _ r: Double, _ fill: Color) -> some View {
        Circle().fill(fill).frame(width: r * 2 * u, height: r * 2 * u).offset(x: (cx - r) * u, y: (cy - r) * u)
    }
    func ring(_ cx: Double, _ cy: Double, _ r: Double, _ stroke: Color, lw: Double = 1) -> some View {
        Circle().strokeBorder(stroke, lineWidth: max(0.5, lw * u)).frame(width: r * 2 * u, height: r * 2 * u).offset(x: (cx - r) * u, y: (cy - r) * u)
    }
    func poly(_ pts: [CGPoint], _ fill: Color) -> some View { GridPoly(pts: pts, scale: u).fill(fill) }
    /// Soft top-to-bottom shading over a moulded part.
    func sheen(_ x: Double, _ y: Double, _ w: Double, _ h: Double, r: Double = 1) -> some View {
        RoundedRectangle(cornerRadius: r * u, style: .continuous)
            .fill(LinearGradient(colors: [.white.opacity(0.14), .clear, .black.opacity(0.18)], startPoint: .top, endPoint: .bottom))
            .frame(width: w * u, height: h * u).offset(x: x * u, y: y * u)
    }
    func cross(_ cx: Double, _ cy: Double, _ arm: Double, _ fill: Color) -> some View {
        Group {
            box(cx - arm, cy - arm * 0.39, arm * 2, arm * 0.78, r: 0.8, fill)
            box(cx - arm * 0.39, cy - arm, arm * 0.78, arm * 2, r: 0.8, fill)
        }
    }
    func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
}

private struct GridPoly: Shape {
    var pts: [CGPoint]
    var scale: CGFloat
    func path(in rect: CGRect) -> Path {
        var p = Path()
        guard let f = pts.first else { return p }
        p.move(to: CGPoint(x: f.x * scale, y: f.y * scale))
        for q in pts.dropFirst() { p.addLine(to: CGPoint(x: q.x * scale, y: q.y * scale)) }
        p.closeSubpath()
        return p
    }
}

/// The cover on a screen of a TV: the system's media frame may wrap it.
private struct CoverTile: View {
    let game: Game
    let rect: CGRect
    let radius: Double
    let u: CGFloat
    var body: some View {
        let base = AnyView(CoverView(game: game, radius: radius * u))
        ZStack {
            if let framed = SystemPresentation.mediaFrame?(game, base) { framed } else { base }
            LinearGradient(colors: [.white.opacity(0.14), .clear], startPoint: .topLeading, endPoint: .center)
                .clipShape(RoundedRectangle(cornerRadius: radius * u)).allowsHitTesting(false)
        }
        .placed(rect, u)
    }
}

// MARK: - TV

/// The set a console is plugged into. Three tube and flat generations, a monitor for web games.
private struct TVView: View {
    let game: Game
    let style: TVStyle
    let u: CGFloat
    let accent: Color
    let look: SystemLook
    private var g: G { G(u: u) }
    private let casing = Color(hex: 0x23252F)
    private let glass = Color(hex: 0x07060F)

    var body: some View {
        let head = ConsoleLayout.headroom(style)
        ZStack(alignment: .topLeading) {
            if style == .tube8 { antenna }
            Group {
                switch style {
                case .tube8: tube8
                case .tube16: tube16
                case .slim: slim
                case .monitor: monitor
                case .none: EmptyView()
                }
            }.offset(y: head * u)
        }
        .frame(width: 100 * u, height: (ConsoleLayout.tvHeight(style) + head) * u, alignment: .topLeading)
    }

    /// Rabbit ears on the little tube set.
    private var antenna: some View {
        ZStack(alignment: .topLeading) {
            Path { p in
                p.move(to: CGPoint(x: 46 * u, y: 14 * u)); p.addLine(to: CGPoint(x: 26 * u, y: 1 * u))
                p.move(to: CGPoint(x: 54 * u, y: 14 * u)); p.addLine(to: CGPoint(x: 74 * u, y: 1 * u))
            }.stroke(Color(hex: look.shell.shade), style: StrokeStyle(lineWidth: max(0.8, 1.1 * u), lineCap: .round))
            g.dot(26, 1.5, 1.5, Color(hex: look.shell.ink).opacity(0.8))
            g.dot(74, 1.5, 1.5, Color(hex: look.shell.ink).opacity(0.8))
            g.box(40, 11, 20, 4, r: 2, casing)
        }
    }

    private var tube8: some View {
        ZStack(alignment: .topLeading) {
            Group {
                g.box(0, 0, 100, 72, r: 9, casing)
                g.sheen(0, 0, 100, 72, r: 9)
                g.box(5, 5, 76, 62, r: 7, glass)
                CoverTile(game: game, rect: CGRect(x: 8, y: 8, width: 70, height: 56), radius: 4, u: u)
                g.dot(91, 17, 4.6, Color(hex: 0x3A3D4A))
                g.dot(91, 17, 3.4, Color(hex: 0x555968))
                g.box(90.4, 13.6, 1.2, 3.4, r: 0.5, Color.white.opacity(0.7))
                g.dot(91, 31, 4.6, Color(hex: 0x3A3D4A))
            }
            Group {
                g.dot(91, 31, 3.4, Color(hex: 0x555968))
                g.box(90.4, 27.6, 1.2, 3.4, r: 0.5, Color.white.opacity(0.7))
                ForEach(0..<4, id: \.self) { i in g.box(85, 46 + Double(i) * 4.4, 12, 1.4, r: 0.7, Color.black.opacity(0.45)) }
                g.dot(91, 63, 1.2, accent)
            }
        }
    }

    private var tube16: some View {
        ZStack(alignment: .topLeading) {
            g.box(0, 0, 100, 72, r: 11, casing); g.sheen(0, 0, 100, 72, r: 11)
            g.box(5, 4, 90, 57, r: 9, glass)
            CoverTile(game: game, rect: CGRect(x: 10, y: 8, width: 80, height: 49), radius: 5, u: u)
            ForEach(0..<8, id: \.self) { i in g.box(10 + Double(i) * 3.4, 64, 1.5, 5, r: 0.7, Color.black.opacity(0.5)) }
            g.dot(78, 66.5, 2.3, Color(hex: 0x555968)); g.dot(87, 66.5, 2.3, Color(hex: 0x555968))
            g.dot(50, 66.5, 1.1, accent)
        }
    }

    private var slim: some View {
        ZStack(alignment: .topLeading) {
            g.box(0, 0, 100, 67, r: 6, Color(hex: 0x1E2028)); g.sheen(0, 0, 100, 67, r: 6)
            g.box(3, 3, 94, 56, r: 3, glass)
            CoverTile(game: game, rect: CGRect(x: 6, y: 6, width: 88, height: 50), radius: 2, u: u)
            g.box(3, 61, 94, 1, r: 0, accent.opacity(0.7))
            g.dot(92, 64.2, 1, accent)
            g.box(40, 67, 20, 5, r: 1, Color(hex: 0x15161C))
            g.box(27, 72, 46, 5, r: 2.5, Color(hex: 0x2A2C36))
        }
    }

    /// A flat monitor with a window title bar over the cover, for web games.
    private var monitor: some View {
        ZStack(alignment: .topLeading) {
            Group {
                g.box(0, 0, 100, 68, r: 6, Color(hex: 0x1E2028))
                g.sheen(0, 0, 100, 68, r: 6)
                g.box(3, 3, 94, 62, r: 3, glass)
                g.box(3, 3, 94, 7, r: 3, Color(hex: 0x2E3140))
                g.dot(8, 6.5, 1.3, accent)
                g.dot(12.5, 6.5, 1.3, Color.white.opacity(0.6))
                g.dot(17, 6.5, 1.3, Color.white.opacity(0.35))
                g.box(26, 4.8, 60, 3.4, r: 1.7, Color.black.opacity(0.4))
            }
            Group {
                CoverTile(game: game, rect: CGRect(x: 6, y: 12, width: 88, height: 50), radius: 2, u: u)
                g.box(43, 68, 14, 8, r: 1, Color(hex: 0x15161C))
                g.box(28, 76, 44, 5, r: 2.5, Color(hex: 0x2A2C36))
            }
        }
    }
}

/// The Virtual Boy's viewer: the cover sits behind the red-tinted eye shield.
private struct VisorCover: View {
    let game: Game
    let u: CGFloat
    let accent: Color
    var body: some View {
        ZStack(alignment: .topLeading) {
            CoverTile(game: game, rect: CGRect(x: 12, y: 11, width: 76, height: 44), radius: 14, u: u)
            RoundedRectangle(cornerRadius: 14 * u, style: .continuous).fill(accent.opacity(0.16)).placed(CGRect(x: 12, y: 11, width: 76, height: 44), u).allowsHitTesting(false)
        }
    }
}

// MARK: - Console bodies

/// The console itself in the 100-wide grid, `form.height` tall. Each form is its own drawing.
private struct ConsoleBodyView: View {
    let form: ConsoleForm
    let look: SystemLook
    let accent: Color
    let u: CGFloat
    private var g: G { G(u: u) }
    private var body_: Color { Color(hex: look.shell.body) }
    private var shade: Color { Color(hex: look.shell.shade) }
    private var plate: Color { Color(hex: look.shell.plate) }
    private var ink: Color { Color(hex: look.shell.ink) }
    private let slot = Color.black.opacity(0.8)
    private let red = Palette.red

    var body: some View {
        ZStack(alignment: .topLeading) {
            switch form {
            case .frontLoader: frontLoader
            case .softBox: softBox
            case .tripleLobe: tripleLobe
            case .discDeck: discDeck
            case .roundTop: roundTop
            case .wedge: wedge
            case .compactBox: compactBox
            case .woodSide: woodSide
            case .wideSlab: wideSlab
            case .keyboardComputer: keyboardComputer
            case .blackSlab: blackSlab
            case .card: card
            case .tower: tower
            case .winged: winged
            case .visor: visor
            case .hexBoard: hexBoard
            case .circuitBoard: circuitBoard
            case .browser: browser
            }
        }
        .frame(width: 100 * u, height: form.height * u, alignment: .topLeading)
    }

    private var frontLoader: some View {
        ZStack(alignment: .topLeading) {
            Group {
                g.box(0, 0, 100, 36, r: 3, body_)
                g.sheen(0, 0, 100, 36, r: 3)
                g.box(0, 0, 100, 5, r: 3, shade)
                g.box(14, 8, 72, 17, r: 2, plate)
                g.box(14, 8, 72, 1.4, r: 0, Color.white.opacity(0.12))
                g.box(18, 16.5, 64, 3, r: 1, slot)
                g.box(14, 26.5, 72, 1.2, r: 0, Color.black.opacity(0.3))
                g.box(7, 28.5, 12, 5, r: 1.2, slot)
            }
            Group {
                g.box(23, 28.5, 12, 5, r: 1.2, slot)
                g.box(66, 28.5, 9, 4.6, r: 1.5, accent.opacity(0.9))
                g.box(78, 28.5, 9, 4.6, r: 1.5, shade)
                g.dot(60, 31, 1.3, red)
            }
        }
    }

    private var softBox: some View {
        ZStack(alignment: .topLeading) {
            Group {
                g.box(0, 0, 100, 32, r: 9, body_)
                g.sheen(0, 0, 100, 32, r: 9)
                g.box(22, 3, 56, 14, r: 5, shade)
                g.box(28, 6, 44, 7, r: 2, slot)
                g.box(28, 14, 44, 1.4, r: 0.7, accent.opacity(0.85))
                g.box(10, 21, 11, 5.5, r: 1.5, slot)
                g.box(25, 21, 11, 5.5, r: 1.5, slot)
                g.box(60, 20.5, 9, 6.5, r: 3, shade)
            }
            Group {
                g.box(72, 20.5, 9, 6.5, r: 3, shade)
                g.box(84, 20.5, 9, 6.5, r: 3, accent.opacity(0.9))
            }
        }
    }

    private var tripleLobe: some View {
        ZStack(alignment: .topLeading) {
            Group {
                g.box(0, 9, 36, 29, r: 9, body_)
                g.box(64, 9, 36, 29, r: 9, body_)
                g.box(24, 0, 52, 38, r: 8, body_)
                g.sheen(0, 9, 36, 29, r: 9)
                g.sheen(64, 9, 36, 29, r: 9)
                g.sheen(24, 0, 52, 38, r: 8)
                g.box(36, 4, 28, 8, r: 2, slot)
                g.box(36, 12, 28, 1.2, r: 0, Color.white.opacity(0.15))
            }
            Group {
                g.dot(50, 23, 6, shade)
                g.dot(50, 23, 3.6, plate)
                g.ring(50, 23, 6, accent.opacity(0.8), lw: 0.8)
                g.box(11, 28, 11, 6, r: 1.4, slot)
                g.box(25, 28, 11, 6, r: 1.4, slot)
                g.box(64, 28, 11, 6, r: 1.4, slot)
                g.box(78, 28, 11, 6, r: 1.4, slot)
            }
        }
    }

    private var discDeck: some View {
        ZStack(alignment: .topLeading) {
            Group {
                g.box(0, 11, 100, 25, r: 3, body_)
                g.sheen(0, 11, 100, 25, r: 3)
                g.poly([g.pt(5, 0), g.pt(95, 0), g.pt(100, 13), g.pt(0, 13)], body_)
                g.poly([g.pt(5, 0), g.pt(95, 0), g.pt(100, 13), g.pt(0, 13)], Color.white.opacity(0.14))
                Ellipse().fill(shade).frame(width: 46 * u, height: 10 * u).offset(x: 27 * u, y: 1.5 * u)
                Ellipse().fill(slot).frame(width: 22 * u, height: 5.6 * u).offset(x: 39 * u, y: 3.7 * u)
                g.dot(50, 6.5, 1.5, ink.opacity(0.8))
                g.box(0, 13, 100, 1.2, r: 0, Color.black.opacity(0.3))
            }
            Group {
                g.box(8, 21, 8, 4.4, r: 1.2, slot)
                g.box(19, 21, 8, 4.4, r: 1.2, slot)
                g.box(32, 21, 6, 4.4, r: 1.2, slot)
                g.box(41, 21, 6, 4.4, r: 1.2, slot)
                g.dot(72, 23.2, 2.8, shade)
                g.dot(81, 23.2, 2.8, shade)
                g.dot(90, 23.2, 2.8, accent.opacity(0.9))
            }
        }
    }

    private var roundTop: some View {
        ZStack(alignment: .topLeading) {
            Group {
                g.box(0, 7, 100, 29, r: 10, body_)
                g.box(12, 0, 76, 20, r: 10, body_)
                g.sheen(0, 7, 100, 29, r: 10)
                g.dot(50, 12, 12, shade)
                g.ring(50, 12, 12, accent.opacity(0.85), lw: 1)
                g.box(31, 7, 38, 7, r: 2, slot)
                g.box(9, 25, 10, 5.5, r: 1.4, slot)
                g.box(23, 25, 10, 5.5, r: 1.4, slot)
            }
            Group {
                g.box(66, 22, 20, 3, r: 1.5, slot)
                g.box(72, 21.2, 5, 4.6, r: 1, ink.opacity(0.85))
                g.box(66, 29, 20, 2.6, r: 1.3, slot)
                g.box(78, 28.4, 4, 3.8, r: 1, ink.opacity(0.85))
                g.box(10, 33, 80, 1.2, r: 0.6, accent.opacity(0.8))
            }
        }
    }

    private var wedge: some View {
        ZStack(alignment: .topLeading) {
            g.poly([g.pt(0, 34), g.pt(0, 15), g.pt(14, 0), g.pt(86, 0), g.pt(100, 15), g.pt(100, 34)], body_)
            g.poly([g.pt(14, 0), g.pt(86, 0), g.pt(95, 10), g.pt(5, 10)], Color.white.opacity(0.12))
            g.box(0, 15, 100, 3, r: 0, accent.opacity(0.9))
            g.box(26, 2.5, 48, 5, r: 2, slot)
            g.box(8, 23, 30, 3.2, r: 1, slot)
            g.box(60, 22, 9, 5.5, r: 1.4, slot); g.box(73, 22, 9, 5.5, r: 1.4, slot)
            g.dot(90, 24.5, 2.6, red)
            g.box(0, 31, 100, 3, r: 1, Color.black.opacity(0.22))
        }
    }

    private var compactBox: some View {
        ZStack(alignment: .topLeading) {
            g.box(4, 0, 92, 30, r: 5, body_); g.sheen(4, 0, 92, 30, r: 5)
            g.box(10, 5, 32, 10, r: 2, shade)
            g.box(50, 5, 38, 5, r: 2, slot)
            g.box(12, 19, 10, 6, r: 1.4, slot); g.box(26, 19, 10, 6, r: 1.4, slot)
            g.box(62, 16, 5, 10, r: 1, accent.opacity(0.9)); g.box(70, 16, 5, 10, r: 1, accent.opacity(0.6)); g.box(78, 16, 5, 10, r: 1, accent.opacity(0.35))
        }
    }

    private var woodSide: some View {
        ZStack(alignment: .topLeading) {
            g.box(0, 0, 100, 38, r: 3, body_); g.sheen(0, 0, 100, 38, r: 3)
            g.box(0, 0, 100, 13, r: 3, shade)
            ForEach(0..<5, id: \.self) { i in g.box(5, 2 + Double(i) * 2.2, 48, 0.9, r: 0.4, Color.black.opacity(0.5)) }
            ForEach(0..<6, id: \.self) { i in g.box(60 + Double(i) * 6, 3, 4, 7, r: 1, i % 2 == 0 ? ink.opacity(0.85) : slot) }
            g.box(5, 15, 90, 19, r: 2, plate)
            ForEach(0..<3, id: \.self) { i in g.box(8, 19 + Double(i) * 4.6, 84, 0.8, r: 0.4, Color.black.opacity(0.25)) }
            g.box(5, 15, 90, 1.2, r: 0, Color.white.opacity(0.15))
        }
    }

    private var wideSlab: some View {
        ZStack(alignment: .topLeading) {
            Group {
                g.box(0, 0, 100, 36, r: 4, body_)
                g.sheen(0, 0, 100, 36, r: 4)
                g.box(0, 0, 100, 12, r: 4, shade)
                g.box(20, 3, 60, 6, r: 2, slot)
                g.box(0, 16, 100, 2.5, r: 0, accent.opacity(0.9))
                g.box(8, 24, 12, 6, r: 1.4, slot)
                g.box(24, 24, 12, 6, r: 1.4, slot)
                g.box(64, 24, 12, 6, r: 1.4, slot)
            }
            Group {
                g.box(80, 24, 12, 6, r: 1.4, slot)
                g.dot(50, 27, 2.6, red)
            }
        }
    }

    private var keyboardComputer: some View {
        ZStack(alignment: .topLeading) {
            g.poly([g.pt(0, 44), g.pt(0, 10), g.pt(6, 0), g.pt(94, 0), g.pt(100, 10), g.pt(100, 44)], body_)
            g.poly([g.pt(6, 0), g.pt(94, 0), g.pt(100, 10), g.pt(0, 10)], Color.white.opacity(0.1))
            g.box(8, 3, 84, 9, r: 2, shade)
            g.box(30, 5.2, 40, 4.6, r: 1.5, slot)
            ForEach(0..<42, id: \.self) { i in
                g.box(8 + Double(i % 14) * 6.1, 15 + Double(i / 14) * 5.2, 5, 4, r: 0.8, (i == 0 || i == 13) ? accent.opacity(0.9) : ink.opacity(0.85))
            }
            g.box(24, 30.6, 52, 4, r: 0.8, ink.opacity(0.85))
            g.box(0, 40, 100, 2, r: 0, accent.opacity(0.85))
        }
    }

    private var blackSlab: some View {
        ZStack(alignment: .topLeading) {
            g.box(0, 0, 100, 34, r: 3, body_); g.sheen(0, 0, 100, 34, r: 3)
            g.box(0, 0, 100, 2.4, r: 1, Color.white.opacity(0.55))
            g.box(22, 6, 56, 6, r: 2, slot)
            g.box(4, 16, 92, 14, r: 2, plate)
            ForEach(0..<4, id: \.self) { i in g.box(10 + Double(i) * 9, 19, 6, 8, r: 1.2, i == 0 ? accent.opacity(0.9) : ink.opacity(0.8)) }
            g.box(60, 19.5, 11, 7, r: 1.4, slot); g.box(75, 19.5, 11, 7, r: 1.4, slot)
            g.box(4, 31, 92, 1.2, r: 0, accent.opacity(0.85))
        }
    }

    private var card: some View {
        ZStack(alignment: .topLeading) {
            g.box(14, 0, 72, 28, r: 7, body_); g.sheen(14, 0, 72, 28, r: 7)
            g.box(24, 5, 52, 3.6, r: 1.6, slot)
            g.box(20, 12, 60, 11, r: 3, shade)
            g.box(26, 16, 28, 2, r: 1, accent.opacity(0.9))
            g.box(62, 15.5, 12, 4, r: 1.2, slot)
            g.dot(80, 17.5, 1.3, red)
            g.box(18, 26, 10, 2, r: 1, Color.black.opacity(0.5)); g.box(72, 26, 10, 2, r: 1, Color.black.opacity(0.5))
        }
    }

    private var tower: some View {
        ZStack(alignment: .topLeading) {
            g.box(8, 0, 84, 40, r: 8, body_); g.sheen(8, 0, 84, 40, r: 8)
            g.box(14, 2, 72, 3, r: 1.5, Color.white.opacity(0.16))
            ForEach(0..<3, id: \.self) { i in g.box(18, 7 + Double(i) * 3.2, 64, 1.2, r: 0.6, Color.black.opacity(0.5)) }
            g.box(28, 18, 44, 5, r: 2, slot)
            g.box(18, 27, 64, 2, r: 1, accent.opacity(0.9))
            g.box(16, 32, 11, 5, r: 1.4, slot); g.box(30, 32, 11, 5, r: 1.4, slot)
            g.dot(80, 34.5, 2.2, red)
        }
    }

    private var winged: some View {
        ZStack(alignment: .topLeading) {
            Group {
                g.box(0, 6, 34, 32, r: 16, body_)
                g.box(66, 6, 34, 32, r: 16, body_)
                g.box(22, 0, 56, 38, r: 9, body_)
                g.sheen(0, 6, 34, 32, r: 16)
                g.sheen(66, 6, 34, 32, r: 16)
                g.sheen(22, 0, 56, 38, r: 9)
                g.dot(50, 20, 12, shade)
                g.ring(50, 20, 12, accent.opacity(0.9), lw: 1.1)
            }
            Group {
                g.dot(50, 20, 5, plate)
                g.box(38, 3, 24, 4.5, r: 2, slot)
                g.box(36, 32, 8, 4, r: 1.2, slot)
                g.box(56, 32, 8, 4, r: 1.2, slot)
            }
        }
    }

    /// The Virtual Boy: the housing, the eye shield (the cover is laid over it) and a tripod stand.
    private var visor: some View {
        ZStack(alignment: .topLeading) {
            Group {
                g.poly([g.pt(44, 88), g.pt(50, 88), g.pt(24, 112), g.pt(10, 112)], shade)
                g.poly([g.pt(50, 88), g.pt(56, 88), g.pt(90, 112), g.pt(76, 112)], shade)
                g.box(44, 62, 12, 28, r: 2, shade)
                g.box(2, 0, 96, 68, r: 26, body_)
                g.sheen(2, 0, 96, 68, r: 26)
                g.box(9, 8, 82, 52, r: 20, Color(hex: 0x07060F))
                g.box(0, 22, 5, 26, r: 2, shade)
                g.box(95, 22, 5, 26, r: 2, shade)
            }
            Group {
                g.dot(50, 88, 4.5, plate)
                g.ring(50, 88, 4.5, accent.opacity(0.8), lw: 0.8)
            }
        }
    }

    private var hexBoard: some View {
        ZStack(alignment: .topLeading) {
            g.box(10, 0, 80, 44, r: 3, body_); g.sheen(10, 0, 80, 44, r: 3)
            ForEach(0..<16, id: \.self) { i in
                g.box(16 + Double(i % 4) * 8.4, 5 + Double(i / 4) * 8.4, 7, 7, r: 1.4, i % 5 == 0 ? accent.opacity(0.9) : ink.opacity(0.88))
            }
            g.box(56, 6, 12, 14, r: 1.5, slot); g.box(71, 6, 12, 14, r: 1.5, slot)
            g.box(59, 12, 6, 1.6, r: 0.5, accent); g.box(74, 12, 6, 1.6, r: 0.5, accent)
            ForEach(0..<8, id: \.self) { i in g.box(56 + Double(i) * 3.4, 27, 2, 6, r: 0.8, ink.opacity(0.85)) }
            g.dot(60, 38.5, 1.3, red)
        }
    }

    private var circuitBoard: some View {
        ZStack(alignment: .topLeading) {
            Group {
                g.box(0, 0, 100, 38, r: 3, body_)
                g.sheen(0, 0, 100, 38, r: 3)
                ForEach(0..<5, id: \.self) { i in g.box(6, 5 + Double(i) * 5, 88 - Double(i) * 6, 0.8, r: 0.4, accent.opacity(0.35)) }
                g.box(40, 9, 22, 14, r: 1, slot)
                g.box(68, 11, 14, 10, r: 1, slot)
                ForEach(0..<6, id: \.self) { i in
                    g.box(42 + Double(i) * 3.4, 7.2, 1.4, 1.8, r: 0, ink.opacity(0.8)); g.box(42 + Double(i) * 3.4, 23, 1.4, 1.8, r: 0, ink.opacity(0.8))
                }
                g.box(28, 13, 7, 3, r: 1, ink.opacity(0.8))
                g.box(8, 6, 6, 18, r: 0.8, slot)
            }
            Group {
                g.box(10, 28, 14, 7, r: 1, ink.opacity(0.75))
                g.box(12, 30, 10, 3, r: 0.5, slot)
                g.box(28, 28, 14, 7, r: 1, ink.opacity(0.75))
                g.box(30, 30, 10, 3, r: 0.5, slot)
                g.box(66, 28, 24, 6, r: 1, ink.opacity(0.7))
                g.box(70, 26.5, 14, 8, r: 1, accent.opacity(0.9))
                g.dot(90, 8, 2.4, ink.opacity(0.8))
            }
        }
    }

    private var browser: some View {
        ZStack(alignment: .topLeading) {
            g.box(2, 0, 96, 22, r: 3, body_); g.sheen(2, 0, 96, 22, r: 3)
            ForEach(0..<32, id: \.self) { i in
                g.box(5 + Double(i % 16) * 5.6, 2.5 + Double(i / 16) * 5.4, 4.6, 4.2, r: 0.8, i == 0 ? accent.opacity(0.9) : ink.opacity(0.75))
            }
            g.box(26, 13.6, 48, 4.2, r: 0.8, ink.opacity(0.75))
        }
    }
}

// MARK: - Pads

/// The controller on the floor in front of the console: 46 x 24 grid units.
private struct PadView: View {
    let style: PadStyle
    let look: SystemLook
    let accent: Color
    let u: CGFloat
    private var g: G { G(u: u) }
    private var body_: Color { Color(hex: look.shell.body) }
    private var shade: Color { Color(hex: look.shell.shade) }
    private var ink: Color { Color(hex: look.shell.ink) }
    private let dark = Palette.ink.opacity(0.9)

    var body: some View {
        ZStack(alignment: .topLeading) {
            switch style {
            case .rect: rect
            case .snes: snes
            case .trident: trident
            case .grips: grips
            case .boomerang: boomerang
            case .stick: stick
            case .keypad: keypad
            case .tentacle: tentacle
            case .visor: visorPad
            case .mouse: mouse
            case .none: EmptyView()
            }
        }
        .frame(width: 46 * u, height: 24 * u, alignment: .topLeading)
    }

    private var rect: some View {
        ZStack(alignment: .topLeading) {
            g.box(0, 3, 44, 19, r: 2, body_); g.sheen(0, 3, 44, 19, r: 2)
            g.box(3, 5.5, 38, 14, r: 1.5, dark)
            g.cross(11, 12.5, 4.6, ink.opacity(0.85))
            g.box(18.5, 14.5, 5, 2, r: 1, ink.opacity(0.6)); g.box(25, 14.5, 5, 2, r: 1, ink.opacity(0.6))
            g.dot(33, 13.5, 3.2, accent.opacity(0.95)); g.dot(39.2, 13.5, 3.2, accent.opacity(0.7))
        }
    }

    private var snes: some View {
        ZStack(alignment: .topLeading) {
            Group {
                g.box(0, 4, 44, 16, r: 8, body_)
                g.box(0, 2, 16, 20, r: 8, body_)
                g.box(28, 2, 16, 20, r: 8, body_)
                g.sheen(0, 2, 44, 20, r: 8)
                g.cross(9, 12, 4.2, dark)
                g.dot(35, 8.4, 2.3, accent.opacity(0.95))
                g.dot(31.2, 12, 2.3, accent.opacity(0.7))
                g.dot(38.8, 12, 2.3, accent.opacity(0.7))
            }
            Group {
                g.dot(35, 15.6, 2.3, accent.opacity(0.95))
                g.box(18, 14, 5, 1.8, r: 0.9, shade)
                g.box(24.5, 14, 5, 1.8, r: 0.9, shade)
            }
        }
    }

    private var trident: some View {
        ZStack(alignment: .topLeading) {
            Group {
                g.box(1, 5, 13, 19, r: 5, body_)
                g.box(30, 5, 13, 19, r: 5, body_)
                g.box(17, 0, 10, 24, r: 4, body_)
                g.sheen(1, 0, 42, 24, r: 5)
                g.cross(7.5, 11, 3.6, dark)
                g.dot(22, 8, 2.8, dark)
                g.ring(22, 8, 2.8, ink.opacity(0.5), lw: 0.5)
                g.dot(34, 15, 2.4, accent.opacity(0.95))
            }
            Group {
                g.dot(38.5, 12, 1.5, accent.opacity(0.7))
                g.dot(36, 8.5, 1.5, accent.opacity(0.7))
                g.dot(40, 16.5, 1.5, accent.opacity(0.7))
                g.dot(22, 16, 1.3, Palette.red)
            }
        }
    }

    private var grips: some View {
        ZStack(alignment: .topLeading) {
            Group {
                g.box(2, 10, 14, 14, r: 7, body_)
                g.box(28, 10, 14, 14, r: 7, body_)
                g.box(0, 2, 44, 14, r: 7, body_)
                g.sheen(0, 2, 44, 22, r: 7)
                g.cross(9, 9, 3.6, dark)
                g.dot(35, 5.3, 1.9, accent.opacity(0.95))
                g.dot(32, 8.5, 1.9, accent.opacity(0.7))
                g.dot(38, 8.5, 1.9, accent.opacity(0.7))
            }
            Group {
                g.dot(35, 11.7, 1.9, accent.opacity(0.95))
                g.dot(18, 14.5, 2.6, dark)
                g.dot(26, 14.5, 2.6, dark)
                g.box(19.5, 7, 3, 1.4, r: 0.7, shade)
                g.box(23.5, 7, 3, 1.4, r: 0.7, shade)
            }
        }
    }

    private var boomerang: some View {
        ZStack(alignment: .topLeading) {
            g.box(0, 5, 44, 14, r: 7, body_); g.box(0, 4, 14, 19, r: 7, body_); g.box(30, 4, 14, 19, r: 7, body_)
            g.sheen(0, 4, 44, 19, r: 7)
            g.cross(8, 12, 3.8, dark)
            g.dot(30, 14, 2.3, accent.opacity(0.95)); g.dot(35.5, 11.5, 2.3, accent.opacity(0.8)); g.dot(41, 14, 2.3, accent.opacity(0.65))
            g.box(18, 8, 8, 2, r: 1, shade)
        }
    }

    private var stick: some View {
        ZStack(alignment: .topLeading) {
            g.box(4, 13, 38, 9, r: 2, body_); g.sheen(4, 13, 38, 9, r: 2)
            g.box(4, 13, 38, 1.8, r: 0.9, Color.white.opacity(0.15))
            g.dot(10, 17.5, 2.3, Palette.red)
            g.box(21, 4, 3, 10, r: 1, ink.opacity(0.7))
            g.dot(22.5, 4, 3.4, dark); g.dot(21.7, 3.2, 1.1, Color.white.opacity(0.35))
        }
    }

    private var keypad: some View {
        ZStack(alignment: .topLeading) {
            g.box(0, 2, 44, 20, r: 3, body_); g.sheen(0, 2, 44, 20, r: 3)
            ForEach(0..<12, id: \.self) { i in g.box(4 + Double(i % 3) * 4.2, 4.5 + Double(i / 3) * 4, 3.4, 3, r: 0.6, dark) }
            g.dot(27, 12, 4.8, shade); g.dot(27, 12, 3.4, dark)
            g.dot(38.5, 8, 2.2, accent.opacity(0.95)); g.dot(38.5, 16, 2.2, accent.opacity(0.95))
        }
    }

    private var tentacle: some View {
        ZStack(alignment: .topLeading) {
            g.box(0, 2, 44, 20, r: 5, body_); g.sheen(0, 2, 44, 20, r: 5)
            g.cross(7.5, 9, 3.6, dark)
            ForEach(0..<12, id: \.self) { i in g.box(14.5 + Double(i % 3) * 4.6, 5 + Double(i / 3) * 3.7, 3.8, 2.8, r: 0.5, dark) }
            g.dot(37.5, 6.5, 2.2, accent.opacity(0.95)); g.dot(37.5, 11.5, 2.2, accent.opacity(0.8)); g.dot(37.5, 16.5, 2.2, accent.opacity(0.65))
        }
    }

    private var visorPad: some View {
        ZStack(alignment: .topLeading) {
            g.box(17, 0, 10, 6, r: 2, shade)
            g.box(0, 5, 44, 13, r: 6, body_); g.sheen(0, 5, 44, 13, r: 6)
            g.cross(9, 11.5, 3.4, Palette.ink.opacity(0.95)); g.cross(35, 11.5, 3.4, Palette.ink.opacity(0.95))
            g.dot(20, 9.5, 1.8, accent.opacity(0.95)); g.dot(24.5, 13.5, 1.8, accent.opacity(0.7))
        }
    }

    private var mouse: some View {
        ZStack(alignment: .topLeading) {
            g.box(13, 0, 18, 24, r: 9, body_); g.sheen(13, 0, 18, 24, r: 9)
            g.box(13, 10, 18, 0.8, r: 0, Color.black.opacity(0.3))
            g.box(21, 3.5, 2, 5, r: 1, ink.opacity(0.7))
            g.box(22, 10, 0.8, 8, r: 0, Color.black.opacity(0.0))
            g.dot(22, 16, 1.4, accent.opacity(0.9))
        }
    }
}
