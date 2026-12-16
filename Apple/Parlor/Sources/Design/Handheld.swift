// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// The wall's piece for a game: a handheld for `Era.handheld` systems, a console set (TV, console, pad) for every other system,
/// and the arcade cabinet only for the Parlor Arcade shelf. Always exactly the cabinet's cell (100 x 168 grid) so rows stay
/// aligned; handhelds and consoles stand on the bottom edge, where the floor shadow is.
struct WallPieceView: View {
    let game: Game
    var lit = false
    var body: some View {
        switch WallPiece.of(systemID: game.systemID) {
        case .cabinet:
            CabinetView(game: game, lit: lit)
        case .handheld(let form):
            Color.clear
                .aspectRatio(CabinetView.aspect, contentMode: .fit)
                .overlay {
                    GeometryReader { geo in
                        let w = geo.size.width * form.widthFraction
                        HandheldView(game: game, form: form, lit: lit)
                            .frame(width: w, height: w / form.aspect)
                            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
                    }
                }
                .accessibilityHidden(true)
        case .console(let form):
            ConsoleSetView(game: game, form: form, lit: lit)
        }
    }
}

/// A handheld console drawn the way `CabinetView` draws a cabinet: flat vector parts with a soft bevel, the cover on the screen, the
/// system colour on the buttons, and `lit` adds the only glow. The shell colour and finish come from `SystemLooks`. Original shapes,
/// no logos and no maker's wordmark.
struct HandheldView: View {
    let game: Game
    let form: HandheldForm
    var lit = false
    private var color: Color { game.system?.neon ?? Palette.violet }
    private var look: SystemLook { SystemLooks.look(game.systemID) ?? SystemLooks.fallback }
    private var bodyColor: Color { Color(hex: look.shell.body) }
    private var shadeColor: Color { Color(hex: look.shell.shade) }

    var body: some View {
        GeometryReader { geo in
            let u = geo.size.width / 100
            let s = form.spec
            ZStack(alignment: .topLeading) {
                shell(s, u)
                if let st = s.stripe { Rectangle().fill(color.opacity(0.9)).placed(st, u) }
                screens(s, u)
                if let l = s.label {
                    Text(game.systemLabel).font(.system(size: max(5, 5.6 * u), weight: .heavy, design: .rounded)).tracking(u * 0.5)
                        .foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.5)
                        .placed(CGRect(x: l.x - 30, y: l.y - 4, width: 60, height: 8), u)
                }
                ForEach(Array(s.parts.enumerated()), id: \.offset) { _, part in
                    HandheldPartView(part: part, u: u, accent: color)
                }
            }
            .frame(width: geo.size.width, height: s.height * u, alignment: .topLeading)
            .neonGlow(color, radius: 14, strength: lit ? 0.8 : 0)
        }
        .aspectRatio(form.aspect, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func bodyShape(_ s: HandheldSpec, _ i: Int, _ u: CGFloat) -> UnevenRoundedRectangle {
        let c = s.corners
        // The second half of a clamshell is the first one turned over.
        let (tl, tr, br, bl) = i == 0 ? (c[0], c[1], c[2], c[3]) : (c[3], c[2], c[1], c[0])
        return UnevenRoundedRectangle(topLeadingRadius: tl * u, bottomLeadingRadius: bl * u, bottomTrailingRadius: br * u, topTrailingRadius: tr * u, style: .continuous)
    }

    /// The plastic: body colour, a soft top-to-bottom shading, a bevelled edge, a sheen on gloss and translucent shells.
    @ViewBuilder private func shell(_ s: HandheldSpec, _ u: CGFloat) -> some View {
        ForEach(Array(s.bodies.enumerated()), id: \.offset) { i, r in
            let shape = bodyShape(s, i, u)
            ZStack {
                shape.fill(bodyColor)
                shape.fill(LinearGradient(colors: [.white.opacity(0.12), .clear, .black.opacity(0.16)], startPoint: .top, endPoint: .bottom))
                if look.shell.material == .gloss || look.shell.material == .translucent || look.shell.material == .metal {
                    shape.fill(LinearGradient(colors: [.white.opacity(0.16), .clear], startPoint: .topLeading, endPoint: UnitPoint(x: 0.7, y: 0.45)))
                }
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.32), .black.opacity(0.4)], startPoint: .top, endPoint: .bottom), lineWidth: max(0.75, u * 0.6))
            }
            .placed(r, u)
        }
        ForEach(Array(s.shoulders.enumerated()), id: \.offset) { _, r in
            RoundedRectangle(cornerRadius: 1.2 * u, style: .continuous).fill(shadeColor).placed(r, u)
        }
        if let h = s.hinge {
            RoundedRectangle(cornerRadius: 3 * u, style: .continuous).fill(shadeColor)
                .overlay(RoundedRectangle(cornerRadius: 3 * u, style: .continuous).strokeBorder(.black.opacity(0.35), lineWidth: max(0.5, 0.4 * u)))
                .overlay(Capsule().fill(color.opacity(0.85)).frame(width: 14 * u, height: 1.8 * u))
                .placed(h, u)
        }
    }

    @ViewBuilder private func screens(_ s: HandheldSpec, _ u: CGFloat) -> some View {
        ForEach(Array(s.bezels.enumerated()), id: \.offset) { i, r in
            RoundedRectangle(cornerRadius: 3 * u, style: .continuous).fill(Color(hex: s.bezelTone)).placed(r, u)
            RoundedRectangle(cornerRadius: 3 * u, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: max(0.5, 0.4 * u)).placed(r, u)
            if i == 0 {
                coverSlot(u).placed(s.screens[0], u)
                LinearGradient(colors: [.white.opacity(0.14), .clear], startPoint: .topLeading, endPoint: .center)
                    .clipShape(RoundedRectangle(cornerRadius: 1.5 * u)).placed(s.screens[0], u).allowsHitTesting(false)
            } else {
                RoundedRectangle(cornerRadius: 1.5 * u, style: .continuous).fill(color.opacity(0.18)).placed(s.screens[i], u)
            }
        }
    }

    @ViewBuilder private func coverSlot(_ u: CGFloat) -> some View {
        let base = AnyView(CoverView(game: game, radius: 1.5 * u))
        if let framed = SystemPresentation.mediaFrame?(game, base) { framed } else { base }
    }
}

/// One control on a handheld: flat shapes with a small highlight and a dark edge so it reads as moulded plastic.
struct HandheldPartView: View {
    let part: HandheldPart
    let u: CGFloat
    let accent: Color

    private func tone(_ t: PartTone) -> Color {
        switch t {
        case .accent: return accent.opacity(0.95)
        case .accentDim: return accent.opacity(0.72)
        case .dark: return Palette.ink.opacity(0.85)
        case .light: return Color.white.opacity(0.85)
        case .recess: return Color.black.opacity(0.16)
        case .led: return Palette.red
        }
    }
    private var edge: CGFloat { max(0.5, 0.4 * u) }

    var body: some View {
        switch part {
        case .cross(let c, let arm):
            ZStack {
                RoundedRectangle(cornerRadius: 0.9 * u, style: .continuous).fill(Palette.ink.opacity(0.9)).frame(width: arm * 2 * u, height: arm * 0.78 * u)
                RoundedRectangle(cornerRadius: 0.9 * u, style: .continuous).fill(Palette.ink.opacity(0.9)).frame(width: arm * 0.78 * u, height: arm * 2 * u)
                Circle().fill(.white.opacity(0.10)).frame(width: arm * 0.5 * u, height: arm * 0.5 * u)
            }
            .shadow(color: .black.opacity(0.25), radius: 0.5 * u, y: 0.4 * u)
            .placedCenter(c, u)
        case .ring(let c, let r):
            Circle().fill(Color.black.opacity(0.13))
                .overlay(Circle().strokeBorder(LinearGradient(colors: [.black.opacity(0.3), .white.opacity(0.18)], startPoint: .top, endPoint: .bottom), lineWidth: edge))
                .frame(width: r * 2 * u, height: r * 2 * u).placedCenter(c, u)
        case .stick(let c, let r):
            Circle().fill(RadialGradient(colors: [Palette.ink.opacity(0.7), Palette.ink.opacity(0.95)], center: .center, startRadius: 0, endRadius: r * u))
                .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: edge))
                .frame(width: r * 2 * u, height: r * 2 * u).placedCenter(c, u)
        case .button(let c, let r, let t):
            Circle().fill(tone(t))
                .overlay(Circle().fill(LinearGradient(colors: [.white.opacity(0.30), .clear], startPoint: .top, endPoint: .center)))
                .overlay(Circle().strokeBorder(.black.opacity(0.28), lineWidth: edge))
                .frame(width: r * 2 * u, height: r * 2 * u).placedCenter(c, u)
        case .pill(let c, let w, let h, let angle, let t):
            Capsule().fill(tone(t))
                .overlay(Capsule().strokeBorder(t == .recess ? Color.white.opacity(0.12) : Color.black.opacity(0.25), lineWidth: edge))
                .frame(width: w * u, height: h * u).rotationEffect(.degrees(angle)).placedCenter(c, u)
        case .slits(let c, let count, let length, let angle):
            HStack(spacing: (HandheldPart.slitPitch - 1.5) * u) {
                ForEach(0..<count, id: \.self) { _ in Capsule().fill(Color.black.opacity(0.42)).frame(width: 1.5 * u, height: length * u).rotationEffect(.degrees(angle)) }
            }.placedCenter(c, u)
        case .grille(let c, let cols, let rows, let pitch):
            VStack(spacing: (pitch - 1.2) * u) {
                ForEach(0..<rows, id: \.self) { _ in
                    HStack(spacing: (pitch - 1.2) * u) { ForEach(0..<cols, id: \.self) { _ in Circle().fill(Color.black.opacity(0.45)).frame(width: 1.2 * u, height: 1.2 * u) } }
                }
            }.placedCenter(c, u)
        case .lamp(let c, let r):
            Circle().fill(Palette.red).overlay(Circle().fill(.white.opacity(0.35)).frame(width: r * u, height: r * u).offset(x: -r * 0.3 * u, y: -r * 0.3 * u))
                .frame(width: r * 2 * u, height: r * 2 * u).placedCenter(c, u)
        case .slot(let r, let t):
            RoundedRectangle(cornerRadius: 0.8 * u, style: .continuous).fill(tone(t)).placed(r, u)
        }
    }
}

extension View {
    /// Fills a rect of the design grid (top-leading ZStack).
    func placed(_ r: CGRect, _ u: CGFloat) -> some View {
        frame(width: r.width * u, height: r.height * u).offset(x: r.minX * u, y: r.minY * u)
    }
    /// Centres the view on a point of the design grid.
    func placedCenter(_ p: CGPoint, _ u: CGFloat) -> some View {
        position(x: p.x * u, y: p.y * u)
    }
}
