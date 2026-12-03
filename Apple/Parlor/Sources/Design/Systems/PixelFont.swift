// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// Parlor's own 3x5 pixel alphabet, drawn for this project (no font file, no third-party glyph data). Used for the 8-bit voice,
/// boot cards and tiny spec plates. Each glyph is 5 rows of 3 columns (M and W are 5 wide); `#` is a lit pixel.
enum PixelFont {
    static let height = 5

    /// Rows are written as five 3-character strings joined with `|`.
    private static let table: [Character: [String]] = {
        let raw: [(Character, String)] = [
            ("A", ".#.|#.#|###|#.#|#.#"), ("B", "##.|#.#|##.|#.#|##."), ("C", ".##|#..|#..|#..|.##"), ("D", "##.|#.#|#.#|#.#|##."),
            ("E", "###|#..|##.|#..|###"), ("F", "###|#..|##.|#..|#.."), ("G", ".##|#..|#.#|#.#|.##"), ("H", "#.#|#.#|###|#.#|#.#"),
            ("I", "###|.#.|.#.|.#.|###"), ("J", "..#|..#|..#|#.#|.#."), ("K", "#.#|#.#|##.|#.#|#.#"), ("L", "#..|#..|#..|#..|###"),
            ("M", "#...#|##.##|#.#.#|#...#|#...#"), ("N", "##.|#.#|#.#|#.#|#.#"), ("O", ".#.|#.#|#.#|#.#|.#."), ("P", "##.|#.#|##.|#..|#.."),
            ("Q", ".#.|#.#|#.#|###|.##"), ("R", "##.|#.#|##.|#.#|#.#"), ("S", ".##|#..|.#.|..#|##."), ("T", "###|.#.|.#.|.#.|.#."),
            ("U", "#.#|#.#|#.#|#.#|###"), ("V", "#.#|#.#|#.#|#.#|.#."), ("W", "#...#|#...#|#.#.#|##.##|#...#"), ("X", "#.#|#.#|.#.|#.#|#.#"),
            ("Y", "#.#|#.#|.#.|.#.|.#."), ("Z", "###|..#|.#.|#..|###"),
            ("0", "###|#.#|#.#|#.#|###"), ("1", ".#.|##.|.#.|.#.|###"), ("2", "##.|..#|.#.|#..|###"), ("3", "##.|..#|.#.|..#|##."),
            ("4", "#.#|#.#|###|..#|..#"), ("5", "###|#..|##.|..#|##."), ("6", ".##|#..|###|#.#|###"), ("7", "###|..#|.#.|.#.|.#."),
            ("8", "###|#.#|###|#.#|###"), ("9", "###|#.#|###|..#|##."),
            ("-", "...|...|###|...|..."), (".", "...|...|...|...|.#."), ("/", "..#|..#|.#.|#..|#.."), (":", "...|.#.|...|.#.|..."),
            ("'", ".#.|.#.|...|...|..."), ("&", ".#.|#.#|.#.|#.#|.##"), ("!", ".#.|.#.|.#.|...|.#."), ("×", "...|#.#|.#.|#.#|..."),
            (" ", "...|...|...|...|..."),
        ]
        return Dictionary(uniqueKeysWithValues: raw.map { ($0.0, $0.1.split(separator: "|").map(String.init)) })
    }()
    /// Lit pixel coordinates (column, row) for a string, in glyph space.
    static func pixels(_ text: String) -> (points: [(Int, Int)], columns: Int) {
        var pts: [(Int, Int)] = []
        var x = 0
        for ch in text.uppercased() {
            let rows = table[ch] ?? table[" "]!
            for (y, r) in rows.enumerated() { for (dx, c) in r.enumerated() where c == "#" { pts.append((x + dx, y)) } }
            x += (rows.first?.count ?? 3) + 1
        }
        return (pts, max(0, x - 1))
    }
}

/// Pixel lettering at an integer pixel size so edges stay crisp.
struct PixelText: View {
    let text: String
    var unit: CGFloat = 2
    var color: Color = .white
    var shadow: Color?

    var body: some View {
        let p = PixelFont.pixels(text)
        let w = CGFloat(p.columns) * unit, h = CGFloat(PixelFont.height) * unit
        Canvas { ctx, _ in
            if let shadow {
                for (x, y) in p.points { ctx.fill(Path(CGRect(x: CGFloat(x) * unit + unit * 0.5, y: CGFloat(y) * unit + unit * 0.5, width: unit, height: unit)), with: .color(shadow)) }
            }
            for (x, y) in p.points { ctx.fill(Path(CGRect(x: CGFloat(x) * unit, y: CGFloat(y) * unit, width: unit, height: unit)), with: .color(color)) }
        }
        .frame(width: w + (shadow == nil ? 0 : unit * 0.5), height: h + (shadow == nil ? 0 : unit * 0.5))
        .accessibilityElement().accessibilityLabel(text)
    }
}
