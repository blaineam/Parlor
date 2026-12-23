// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

// The wall's drawn pieces: for a handheld system that handheld, for every other system a television of the right years carrying the cover,
// the console itself and its controller, cable and all. The drawings are data in the 100 x 168 grid of `CabinetView`, made by
// `scripts/console-art/gen.py` (shapes measured from real hardware, sources in `docs/CONSOLE-SHAPES.md`) and shared with the Windows and
// Linux app through `data/console-art.json`. Shapes, layouts and colours follow the real machines; there are no logos and no wordmarks.

/// One piece: two layers of plain paths with the picture between them.
struct ConsoleArt {
    struct Part {
        var path: Path
        var top: Color
        /// The lower end of a top-to-bottom gradient; nil for a flat fill or a stroke.
        var bottom: Color?
        /// A round-ended stroke this wide (grid units); nil for a fill.
        var stroke: Double?
        var bounds: CGRect
    }
    var back: [Part]
    var front: [Part]
    /// Where the cover goes, in the grid.
    var screen: CGRect
    var radius: Double

    static let grid = CGSize(width: 100, height: 168)
    /// The box round everything drawn, in the grid.
    var extent: CGRect

    init(back: [Part], front: [Part], screen: CGRect, radius: Double) {
        self.back = back; self.front = front; self.screen = screen; self.radius = radius
        extent = (back + front).reduce(.null) { $0.union($1.bounds) }
    }

    private static let source = (try? JSONSerialization.jsonObject(with: Data(ConsoleArtData.json.utf8))) as? [String: Any] ?? [:]
    @MainActor private static var ready: [String: ConsoleArt] = [:]
    /// The drawing for a system, decoded the first time that system is drawn so opening the wall never waits for all of them.
    @MainActor static func of(_ id: String) -> ConsoleArt? {
        if let art = ready[id] { return art }
        let art = decode(source[id])
        ready[id] = art
        return art
    }
    /// Every drawing, by system id.
    static var all: [String: ConsoleArt] { source.compactMapValues { decode($0) } }

    static func decode(_ any: Any?) -> ConsoleArt? {
        guard let d = any as? [String: Any], let s = d["screen"] as? [Double], s.count == 4, let r = d["radius"] as? Double,
              let back = d["back"] as? [[Any]], let front = d["front"] as? [[Any]] else { return nil }
        return ConsoleArt(back: back.compactMap(part), front: front.compactMap(part), screen: CGRect(x: s[0], y: s[1], width: s[2], height: s[3]), radius: r)
    }

    /// `[path, colour]`, `[path, top, bottom]` or, with a number last, `[path, colour, line width]`.
    private static func part(_ a: [Any]) -> Part? {
        guard a.count >= 2, let d = a[0] as? String, let c = a[1] as? String else { return nil }
        let p = path(d)
        let bottom = a.count > 2 ? a[2] as? String : nil
        return Part(path: p, top: color(c), bottom: bottom.map(color), stroke: bottom == nil && a.count > 2 ? a[2] as? Double : nil, bounds: p.boundingRect)
    }

    /// `#RRGGBB` or `#RRGGBBAA`.
    static func color(_ s: String) -> Color {
        let v = UInt64(s.dropFirst(), radix: 16) ?? 0
        let rgb = s.count > 7 ? v >> 8 : v, a = s.count > 7 ? Double(v & 255) / 255 : 1
        return Color(.sRGB, red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255, opacity: a)
    }

    /// Absolute `M`, `L`, `C`, `Z`, and `E cx cy rx ry` for an upright ellipse.
    static func path(_ d: String) -> Path {
        var p = Path()
        var cmd: Character = " "
        var n: [Double] = []
        func flush() {
            switch cmd {
            case "M" where n.count == 2: p.move(to: CGPoint(x: n[0], y: n[1]))
            case "L" where n.count == 2: p.addLine(to: CGPoint(x: n[0], y: n[1]))
            case "C" where n.count == 6: p.addCurve(to: CGPoint(x: n[4], y: n[5]), control1: CGPoint(x: n[0], y: n[1]), control2: CGPoint(x: n[2], y: n[3]))
            case "E" where n.count == 4: p.addEllipse(in: CGRect(x: n[0] - n[2], y: n[1] - n[3], width: n[2] * 2, height: n[3] * 2))
            case "Z": p.closeSubpath()
            default: break
            }
            n.removeAll(keepingCapacity: true)
        }
        var token = ""
        func number() { if let v = Double(token) { n.append(v) }; token = "" }
        for ch in d {
            if ch.isLetter { number(); flush(); cmd = ch } else if ch == " " { number() } else { token.append(ch) }
        }
        number(); flush()
        return p
    }
}

/// One layer of a piece, drawn once into a canvas and scaled to the cell. `origin` is the grid point at the canvas's top-left.
private struct ConsoleLayer: View {
    let parts: [ConsoleArt.Part]
    let origin: CGPoint
    let u: CGFloat
    var body: some View {
        Canvas { ctx, _ in
            ctx.scaleBy(x: u, y: u)
            ctx.translateBy(x: -origin.x, y: -origin.y)
            for p in parts {
                if let w = p.stroke {
                    ctx.stroke(p.path, with: .color(p.top), style: StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round))
                } else if let b = p.bottom {
                    ctx.fill(p.path, with: .linearGradient(Gradient(colors: [p.top, b]), startPoint: CGPoint(x: 0, y: p.bounds.minY), endPoint: CGPoint(x: 0, y: p.bounds.maxY)))
                } else {
                    ctx.fill(p.path, with: .color(p.top))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// A drawn piece with the game's cover on its screen; `lit` adds the only glow. It stands on the bottom edge of the wall cell. `top` cuts
/// that much empty space (grid units) off the cell's top: a wall of handhelds, or a screen that shows one piece by itself, needs less height.
struct ArtPieceView: View {
    let game: Game
    let artID: String
    var lit = false
    var top = 0.0

    var body: some View {
        let art = ConsoleArt.of(artID)
        let grid = CGRect(origin: .zero, size: ConsoleArt.grid)
        let box = CGRect(x: 0, y: top, width: grid.width, height: grid.height - top)
        Color.clear
            .aspectRatio(box.width / box.height, contentMode: .fit)
            .overlay {
                if let art {
                    GeometryReader { geo in
                        let u = geo.size.width / box.width
                        ZStack(alignment: .topLeading) {
                            ConsoleLayer(parts: art.back, origin: box.origin, u: u)
                            CoverTile(game: game, radius: art.radius * u, titleSize: art.screen.width * u * 0.17)
                                .frame(width: art.screen.width * u, height: art.screen.height * u)
                                .offset(x: art.screen.minX * u, y: (art.screen.minY - box.minY) * u)
                            ConsoleLayer(parts: art.front, origin: box.origin, u: u)
                        }
                        .frame(width: geo.size.width, height: box.height * u, alignment: .topLeading)
                        .neonGlow(game.system?.neon ?? Palette.violet, radius: 14, strength: lit ? 0.8 : 0)
                    }
                }
            }
            .accessibilityHidden(true)
    }
}

/// The cover on the piece's screen: the system's media frame may wrap it.
private struct CoverTile: View {
    let game: Game
    let radius: CGFloat
    let titleSize: CGFloat
    var body: some View {
        let base = AnyView(CoverView(game: game, radius: radius, titleSize: titleSize))
        if let framed = SystemPresentation.mediaFrame?(game, base) { framed } else { base }
    }
}
