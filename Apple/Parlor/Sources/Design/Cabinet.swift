// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// Cover art, or a generated placeholder (system colour + title) so the library looks good offline.
struct CoverView: View {
    let game: Game
    var radius: CGFloat = 10

    var body: some View {
        let c = game.system?.neon ?? Palette.violet
        ZStack {
            if let url = game.coverURL, let img = Self.load(url) {
                img.resizable().scaledToFill()
            } else {
                LinearGradient(colors: [c.opacity(0.9), c.opacity(0.35), Palette.ink], startPoint: .topLeading, endPoint: .bottomTrailing)
                VStack(spacing: 6) {
                    Text(game.system?.short.uppercased() ?? "").font(PFont.arcade(8)).lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, 6).padding(.vertical, 3).background(Palette.ink.opacity(0.55), in: Capsule())
                    Text(game.title).font(.system(.callout, design: .rounded, weight: .heavy)).multilineTextAlignment(.center).lineLimit(4).minimumScaleFactor(0.6).padding(.horizontal, 8)
                }
                .foregroundStyle(.white).shadow(color: .black.opacity(0.5), radius: 2)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 1))
        .accessibilityHidden(true)
    }

    private static func load(_ url: URL) -> Image? {
        #if os(macOS)
        NSImage(contentsOf: url).map(Image.init(nsImage:))
        #else
        UIImage(contentsOfFile: url.path).map(Image.init(uiImage:))
        #endif
    }
}

/// An arcade cabinet: marquee with the system's tag, the cover on the screen, control deck, coin door,
/// side-art in the system colour. Pure vector (shapes + gradients); `lit` adds a single glow (use for the focused/selected one).
struct CabinetView: View {
    let game: Game
    var lit = false

    private var color: Color { game.system?.neon ?? Palette.violet }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let u = w / 100            // design grid: cabinet is 100 wide x 150 tall
            ZStack(alignment: .top) {
                // side art + body
                RoundedRectangle(cornerRadius: 9 * u, style: .continuous)
                    .fill(LinearGradient(colors: [color.opacity(0.95), color.opacity(0.45), Palette.ink], startPoint: .top, endPoint: .bottom))
                RoundedRectangle(cornerRadius: 9 * u, style: .continuous)
                    .strokeBorder(Palette.cream.opacity(0.25), lineWidth: max(1, u * 0.8))
                // front panel
                RoundedRectangle(cornerRadius: 6 * u, style: .continuous).fill(Palette.ink)
                    .padding(.horizontal, 7 * u).padding(.top, 5 * u).padding(.bottom, 6 * u)

                // marquee
                ZStack {
                    RoundedRectangle(cornerRadius: 4 * u, style: .continuous).fill(LinearGradient(colors: [color.opacity(0.9), color.opacity(0.5)], startPoint: .top, endPoint: .bottom))
                    Text(game.system?.short.uppercased() ?? "ARCADE")
                        .font(.custom("PressStart2P-Regular", fixedSize: max(6, 7.2 * u))).foregroundStyle(Palette.ink).lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, 3 * u)
                }
                .frame(width: 80 * u, height: 14 * u).offset(y: 9 * u)

                // screen bezel + cover
                RoundedRectangle(cornerRadius: 5 * u, style: .continuous).fill(Color.black)
                    .frame(width: 78 * u, height: 62 * u).offset(y: 28 * u)
                CoverView(game: game, radius: 3 * u).frame(width: 72 * u, height: 56 * u).offset(y: 31 * u)
                    .overlay(alignment: .top) { // glass glare
                        LinearGradient(colors: [.white.opacity(0.22), .clear], startPoint: .topLeading, endPoint: .center)
                            .frame(width: 72 * u, height: 56 * u).clipShape(RoundedRectangle(cornerRadius: 3 * u)).offset(y: 31 * u).allowsHitTesting(false)
                    }

                // control deck
                DeckShape().fill(Palette.boothHi).frame(width: 84 * u, height: 14 * u).offset(y: 94 * u)
                Circle().fill(Palette.red).frame(width: 6 * u, height: 6 * u).offset(x: -22 * u, y: 99 * u)
                Circle().fill(Palette.cyan).frame(width: 5 * u, height: 5 * u).offset(x: 10 * u, y: 99.5 * u)
                Circle().fill(Palette.pink).frame(width: 5 * u, height: 5 * u).offset(x: 20 * u, y: 99.5 * u)
                Circle().fill(Palette.mint).frame(width: 5 * u, height: 5 * u).offset(x: 30 * u, y: 99.5 * u)

                // coin door
                RoundedRectangle(cornerRadius: 3 * u, style: .continuous).fill(Palette.booth)
                    .overlay(RoundedRectangle(cornerRadius: 3 * u, style: .continuous).strokeBorder(Palette.line, lineWidth: max(0.5, u * 0.5)))
                    .frame(width: 36 * u, height: 22 * u).offset(y: 117 * u)
                HStack(spacing: 6 * u) {
                    ForEach(0..<2, id: \.self) { _ in
                        VStack(spacing: 2 * u) {
                            Circle().fill(Palette.red).frame(width: 3 * u, height: 3 * u)
                            RoundedRectangle(cornerRadius: 0.5 * u).fill(Palette.ink).frame(width: 2 * u, height: 7 * u)
                        }
                    }
                }.offset(y: 122 * u)
            }
            .frame(width: w, height: w * 1.5)
            .neonGlow(color, radius: 14, strength: lit ? 0.9 : 0)
        }
        .aspectRatio(2.0 / 3.0, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

private struct DeckShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX + r.width * 0.06, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - r.width * 0.06, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// Soft floor shadow under cabinets and the neon baseboard line between rows.
struct CabinetFloorShadow: View {
    var color: Color = Palette.violet
    var body: some View {
        Ellipse().fill(RadialGradient(colors: [color.opacity(0.45), .clear], center: .center, startRadius: 0, endRadius: 60))
            .frame(height: 14).allowsHitTesting(false)
    }
}

/// Flat cover card (grid mode): cover with a coloured top rail and system tag.
struct CoverCard: View {
    let game: Game
    var body: some View {
        let c = game.system?.neon ?? Palette.violet
        VStack(alignment: .leading, spacing: 8) {
            CoverView(game: game, radius: 14).aspectRatio(1, contentMode: .fit)
                .overlay(alignment: .topLeading) {
                    Text(game.system?.short.uppercased() ?? "").font(PFont.arcade(7)).foregroundStyle(Palette.ink).padding(.horizontal, 6).padding(.vertical, 4)
                        .background(c, in: Capsule()).padding(6)
                }
                .overlay(alignment: .topTrailing) { if game.isFavorite { Image(systemName: "heart.fill").font(.caption).foregroundStyle(Palette.pink).padding(8) } }
            Text(game.title).font(PFont.callout).foregroundStyle(Palette.text).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(game.title), \(game.system?.name ?? "")")
        .accessibilityAddTraits(.isButton)
    }
}
