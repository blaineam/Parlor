// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

// The wall's piece for every non-handheld system: a television of the right years carrying the cover, the console itself and its
// controller, cable and all. The drawings are data in the same 100 x 168 grid as `CabinetView` and `HandheldView`, made by
// `scripts/console-art/gen.py` (shapes measured from real hardware, sources in `docs/CONSOLE-SHAPES.md`) and shared with the Windows and
// Linux app through `data/console-art.json`. Shapes, layouts and colours follow the real machines; there are no logos and no wordmarks.

/// One console set: two layers of plain paths with the picture between them.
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
    /// Every set, by system id. Decoded once, the first time a console is drawn.
    static let all: [String: ConsoleArt] = decode(ConsoleArtData.json)
    static func of(_ form: ConsoleForm) -> ConsoleArt? { all[form.artID] }

    static func decode(_ json: String) -> [String: ConsoleArt] {
        guard let doc = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: [String: Any]] else { return [:] }
        return doc.compactMapValues { d in
            guard let s = d["screen"] as? [Double], s.count == 4, let r = d["radius"] as? Double,
                  let back = d["back"] as? [[Any]], let front = d["front"] as? [[Any]] else { return nil }
            return ConsoleArt(back: back.compactMap(part), front: front.compactMap(part), screen: CGRect(x: s[0], y: s[1], width: s[2], height: s[3]), radius: r)
        }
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

/// One layer of a set, drawn once into a canvas and scaled to the cell.
private struct ConsoleLayer: View {
    let parts: [ConsoleArt.Part]
    var body: some View {
        Canvas { ctx, size in
            let u = size.width / ConsoleArt.grid.width
            ctx.scaleBy(x: u, y: u)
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

/// A TV, a console and a pad standing on the bottom edge of the cabinet's cell; `lit` adds the only glow.
struct ConsoleSetView: View {
    let game: Game
    let form: ConsoleForm
    var lit = false

    var body: some View {
        Color.clear
            .aspectRatio(CabinetView.aspect, contentMode: .fit)
            .overlay {
                if let art = ConsoleArt.of(form) {
                    GeometryReader { geo in
                        let u = geo.size.width / ConsoleArt.grid.width
                        ZStack(alignment: .topLeading) {
                            ConsoleLayer(parts: art.back)
                            CoverTile(game: game, radius: art.radius * u).placed(art.screen, u)
                            ConsoleLayer(parts: art.front)
                        }
                        .frame(width: geo.size.width, height: ConsoleArt.grid.height * u, alignment: .topLeading)
                        .neonGlow(game.system?.neon ?? Palette.violet, radius: 14, strength: lit ? 0.8 : 0)
                    }
                }
            }
            .accessibilityHidden(true)
    }
}

/// The cover on the set's screen: the system's media frame may wrap it.
private struct CoverTile: View {
    let game: Game
    let radius: CGFloat
    var body: some View {
        let base = AnyView(CoverView(game: game, radius: radius))
        if let framed = SystemPresentation.mediaFrame?(game, base) { framed } else { base }
    }
}
