// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// The wall's piece for a game: an arcade cabinet, or a handheld for `Era.handheld` systems. Always exactly the cabinet's cell
/// (100 x 168 grid) so rows stay aligned; a handheld stands on the bottom edge, where the floor shadow is.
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
        }
    }
}

/// A handheld console drawn the way `CabinetView` draws a cabinet: flat vector parts, one colour each, the cover on the screen,
/// the system colour on the buttons and the stripe, and `lit` adds the only glow. Original shapes, no logos.
struct HandheldView: View {
    let game: Game
    let form: HandheldForm
    var lit = false
    private var color: Color { game.system?.neon ?? Palette.violet }
    @AppStorage(ClubThemes.defaultsKey) private var clubTheme = ""
    private var bodyColor: Color {
        if let t = ClubAppearance.theme(id: clubTheme) { return Color(clubHex: t.handheldBody) }   // Neon Club colourway, members only
        return Color(hex: (SystemLooks.look(game.systemID) ?? SystemLooks.fallback).shell.body)
    }

    var body: some View {
        GeometryReader { geo in
            let u = geo.size.width / 100
            let s = form.spec
            ZStack(alignment: .topLeading) {
                ForEach(Array(s.bodies.enumerated()), id: \.offset) { _, r in
                    let shape = UnevenRoundedRectangle(topLeadingRadius: s.radius * u, bottomLeadingRadius: s.radius * u,
                                                       bottomTrailingRadius: s.bottomTrailingRadius * u, topTrailingRadius: s.radius * u, style: .continuous)
                    shape.fill(bodyColor).overlay(shape.strokeBorder(Palette.line.opacity(0.7), lineWidth: max(0.75, u * 0.5))).placed(r, u)
                }
                Rectangle().fill((ClubAppearance.theme(id: clubTheme).map { Color(clubHex: $0.accent) } ?? color).opacity(0.9)).placed(s.stripe, u)
                ForEach(Array(s.bezels.enumerated()), id: \.offset) { i, r in
                    RoundedRectangle(cornerRadius: 3 * u, style: .continuous).fill(Color(hex: 0x07060F)).placed(r, u)
                    if i == 0 {
                        coverSlot(u).placed(s.screens[0], u)
                        LinearGradient(colors: [.white.opacity(0.14), .clear], startPoint: .topLeading, endPoint: .center)
                            .clipShape(RoundedRectangle(cornerRadius: 1.5 * u)).placed(s.screens[0], u).allowsHitTesting(false)
                    } else {
                        RoundedRectangle(cornerRadius: 1.5 * u, style: .continuous).fill(color.opacity(0.18)).placed(s.screens[i], u)
                    }
                }
                if let l = s.label {
                    Text(game.systemLabel).font(.system(size: max(5, 5.6 * u), weight: .heavy, design: .rounded)).tracking(u * 0.5)
                        .foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.5)
                        .placed(CGRect(x: l.x - 30, y: l.y - 4, width: 60, height: 8), u)
                }
                // d-pad: a plain cross
                Group {
                    RoundedRectangle(cornerRadius: 0.8 * u).fill(Palette.ink).frame(width: s.dpadArm * 2 * u, height: s.dpadArm * 0.9 * u)
                    RoundedRectangle(cornerRadius: 0.8 * u).fill(Palette.ink).frame(width: s.dpadArm * 0.9 * u, height: s.dpadArm * 2 * u)
                }.placedCenter(s.dpad, u)
                ForEach(Array(s.buttons.enumerated()), id: \.offset) { i, p in
                    Circle().fill(color.opacity(i == 0 ? 0.95 : 0.75)).frame(width: s.buttonRadius * 2 * u, height: s.buttonRadius * 2 * u).placedCenter(p, u)
                }
                ForEach(Array(s.pills.enumerated()), id: \.offset) { _, p in
                    Capsule().fill(Palette.ink.opacity(0.8)).frame(width: 9 * u, height: 2.6 * u).placedCenter(p, u)
                }
                ForEach(Array(s.dots.enumerated()), id: \.offset) { _, p in
                    Circle().fill(Palette.ink.opacity(0.7)).frame(width: 1.8 * u, height: 1.8 * u).placedCenter(p, u)
                }
            }
            .frame(width: geo.size.width, height: s.height * u, alignment: .topLeading)
            .neonGlow(color, radius: 14, strength: lit ? 0.8 : 0)
        }
        .aspectRatio(form.aspect, contentMode: .fit)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func coverSlot(_ u: CGFloat) -> some View {
        let base = AnyView(CoverView(game: game, radius: 1.5 * u))
        if let framed = SystemPresentation.mediaFrame?(game, base) { framed } else { base }
    }
}

private extension View {
    /// Fills a rect of the design grid (top-leading ZStack).
    func placed(_ r: CGRect, _ u: CGFloat) -> some View {
        frame(width: r.width * u, height: r.height * u).offset(x: r.minX * u, y: r.minY * u)
    }
    /// Centres the view on a point of the design grid.
    func placedCenter(_ p: CGPoint, _ u: CGFloat) -> some View {
        position(x: p.x * u, y: p.y * u)
    }
}
