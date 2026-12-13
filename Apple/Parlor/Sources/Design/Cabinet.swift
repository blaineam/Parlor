// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// Cover art (or the last frame, when the user chose that), or a calm generated placeholder: system tint, title, nothing else.
/// It is always exactly the size it is given: art of any shape is clipped (or fitted) inside, never spilling onto its neighbours.
struct CoverView: View {
    let game: Game
    var radius: CGFloat = Metrics.rSmall
    var allowLastFrame = true
    /// Show the whole picture, standing on the bottom edge of the space, instead of filling the space and cutting the edges.
    var whole = false
    @AppStorage(LastFrame.coverModeKey) private var coverMode = LastFrame.Mode.artwork.rawValue

    var body: some View {
        let c = game.system?.neon ?? Palette.violet
        let _ = ArtworkRevision.shared.value   // redraw when a synced game's cover arrives
        if let img = picture {
            if whole {
                Color.clear.overlay(alignment: .bottom) { framed(img.resizable().scaledToFit()) }.accessibilityHidden(true)
            } else {
                framed(Color.clear.overlay { img.resizable().scaledToFill().allowsHitTesting(false) }).accessibilityHidden(true)
            }
        } else {
            framed(ZStack {
                LinearGradient(colors: [c.opacity(0.55), Palette.ink], startPoint: .topLeading, endPoint: .bottomTrailing)
                Text(game.title).font(.system(.callout, design: .rounded, weight: .semibold)).multilineTextAlignment(.center).lineLimit(4).minimumScaleFactor(0.6).padding(8)
                    .foregroundStyle(Palette.text)
            }).accessibilityHidden(true)
        }
    }

    private var picture: Image? {
        if allowLastFrame, LastFrame.shows(game, mode: coverMode), let img = LastFrame.image(for: game) { return img }
        return game.coverURL.flatMap(Self.load)
    }

    private func framed(_ v: some View) -> some View {
        v.clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.white.opacity(radius > 0 ? 0.10 : 0), lineWidth: 1))
    }

    private static func load(_ url: URL) -> Image? {
        #if os(macOS)
        NSImage(contentsOf: url).map(Image.init(nsImage:))
        #else
        UIImage(contentsOfFile: url.path).map(Image.init(uiImage:))
        #endif
    }
}

/// The library wall's signature piece: a real-proportioned upright cabinet. Backlit marquee, black bezel around the cover (the star),
/// a plain control panel with one stick and two buttons, coin door with two lit slots, and the system colour as thin side art.
/// Pure vector, one flat colour per part, no gradients except the marquee backlight; `lit` adds the only glow (focus or hover).
struct CabinetView: View {
    /// Width / height of the cabinet's design grid; every wall piece fills this cell.
    static let aspect: CGFloat = 100.0 / 168.0
    let game: Game
    var lit = false
    @AppStorage(ClubThemes.defaultsKey) private var clubTheme = ""
    private var color: Color { game.system?.neon ?? Palette.violet }

    var body: some View {
        let theme = ClubAppearance.theme(id: clubTheme)   // Neon Club colourway (members only): body, panel and accent
        let side = theme.map { Color(clubHex: $0.accent) } ?? color
        GeometryReader { geo in
            let u = geo.size.width / 100       // design grid: 100 wide x 168 tall
            ZStack(alignment: .top) {
                // cabinet body with side art
                RoundedRectangle(cornerRadius: 5 * u, style: .continuous).fill(theme.map { Color(clubHex: $0.cabinetBody) } ?? Color(hex: 0x07060F))
                RoundedRectangle(cornerRadius: 5 * u, style: .continuous).strokeBorder(Palette.line.opacity(0.7), lineWidth: max(0.75, u * 0.5))
                HStack { Rectangle().fill(side.opacity(0.85)).frame(width: 3 * u); Spacer(); Rectangle().fill(side.opacity(0.85)).frame(width: 3 * u) }
                    .clipShape(RoundedRectangle(cornerRadius: 5 * u, style: .continuous)).padding(.top, 14 * u)

                // marquee: backlit, system name in plain tracked caps
                RoundedRectangle(cornerRadius: 2 * u, style: .continuous)
                    .fill(LinearGradient(colors: [color.opacity(0.95), color.opacity(0.6)], startPoint: .top, endPoint: .bottom))
                    .overlay(Text(game.systemLabel).font(.system(size: max(6, 6.6 * u), weight: .heavy, design: .rounded)).tracking(u * 0.5).foregroundStyle(Palette.ink.opacity(0.85)).lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, 3 * u))
                    .frame(width: 80 * u, height: 13 * u).offset(y: 6 * u)

                // bezel and screen
                RoundedRectangle(cornerRadius: 3 * u, style: .continuous).fill(Color.black).frame(width: 84 * u, height: 72 * u).offset(y: 23 * u)
                coverSlot(u).frame(width: 76 * u, height: 64 * u).offset(y: 27 * u)
                LinearGradient(colors: [.white.opacity(0.14), .clear], startPoint: .topLeading, endPoint: .center)
                    .frame(width: 76 * u, height: 64 * u).clipShape(RoundedRectangle(cornerRadius: 1.5 * u)).offset(y: 27 * u).allowsHitTesting(false)

                // control panel: angled, one stick, two buttons
                Panel().fill(theme.map { Color(clubHex: $0.cabinetPanel) } ?? Palette.boothHi).frame(width: 88 * u, height: 17 * u).offset(y: 100 * u)
                Circle().fill(Palette.cream.opacity(0.85)).frame(width: 5 * u, height: 5 * u).offset(x: -24 * u, y: 107 * u)
                Circle().fill((theme.map { Color(clubHex: $0.accent) } ?? Palette.pink).opacity(0.9)).frame(width: 4.5 * u, height: 4.5 * u).offset(x: 14 * u, y: 108 * u)
                Circle().fill(Palette.cream.opacity(0.85)).frame(width: 4.5 * u, height: 4.5 * u).offset(x: 25 * u, y: 108 * u)

                // coin door: two slots with a small red lamp each
                RoundedRectangle(cornerRadius: 2 * u, style: .continuous).fill(Palette.booth).frame(width: 34 * u, height: 26 * u).offset(y: 128 * u)
                HStack(spacing: 7 * u) {
                    ForEach(0..<2, id: \.self) { _ in
                        VStack(spacing: 2 * u) {
                            Circle().fill(Palette.red.opacity(0.9)).frame(width: 2.6 * u, height: 2.6 * u)
                            RoundedRectangle(cornerRadius: 0.5 * u).fill(Color.black).frame(width: 2 * u, height: 8 * u)
                        }
                    }
                }.offset(y: 134 * u)
            }
            .frame(width: geo.size.width, height: 168 * u)
            .neonGlow(color, radius: 14, strength: lit ? 0.8 : 0)
        }
        .aspectRatio(Self.aspect, contentMode: .fit)
        .accessibilityHidden(true)
    }

    /// The cover on the screen; a system-identity branch may wrap it in a media frame via `SystemPresentation.mediaFrame`.
    @ViewBuilder private func coverSlot(_ u: CGFloat) -> some View {
        let base = AnyView(CoverView(game: game, radius: 1.5 * u))
        if let framed = SystemPresentation.mediaFrame?(game, base) { framed } else { base }
    }

    private struct Panel: Shape {
        func path(in r: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: r.minX + r.width * 0.05, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX - r.width * 0.05, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY)); p.closeSubpath()
            return p
        }
    }
}

/// Flat cover card (grid mode): the cover, then title and system. No frame.
struct CoverCard: View {
    let game: Game
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CoverView(game: game, radius: Metrics.rCard, whole: true).aspectRatio(1, contentMode: .fit)
            VStack(alignment: .leading, spacing: 2) {
                Text(game.title).font(PFont.callout).foregroundStyle(Palette.text).lineLimit(2)
                HStack(spacing: 5) { Circle().fill(game.system?.neon ?? Palette.violet).frame(width: 6, height: 6); Text(game.systemLabel).font(PFont.caption).foregroundStyle(Palette.textMuted) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(game.title), \(game.system?.name ?? "")")
        .accessibilityAddTraits(.isButton)
    }
}

extension Game {
    /// Short system name for tags (the games branch replaces this with `systemShort`).
    var systemLabel: String { systemShort }
}

/// Faint contact shadow so cabinets sit on the wall's floor.
struct CabinetFloorShadow: View {
    var color: Color = Palette.violet
    var body: some View {
        Ellipse().fill(RadialGradient(colors: [Color.black.opacity(0.5), .clear], center: .center, startRadius: 0, endRadius: 56)).frame(height: 10).allowsHitTesting(false)
    }
}
