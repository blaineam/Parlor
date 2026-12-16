// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// Review sheet of every wall piece: each system as the library wall draws it (handheld, console set or, for the Arcade shelf, the cabinet).
/// Opened with `--systems-gallery frames [--frames-group handhelds|consoles|all]` or `--screen frames`, and rendered headlessly by
/// `scripts/frames-preview.sh` so CI can publish pictures without a simulator.
struct FramesGallery: View {
    enum Show: String { case all, handhelds, consoles }
    var show: Show = .all
    var scale: CGFloat = 1
    /// Invented titles; no ROMs, no real game names.
    private static let titles = ["Nova Drift", "Lantern Run", "Tidepool", "Neon Alley", "Moonwake", "Pocket Orchard", "Brick Harbor", "Starlane"]

    private var handhelds: [SystemLook] { SystemLooks.all.filter { $0.era == .handheld } }
    private var consoles: [SystemLook] { SystemLooks.all.filter { $0.era != .handheld } }

    var body: some View {
        let cell = 150 * scale
        VStack(alignment: .leading, spacing: 22 * scale) {
            if show != .consoles { section("Handhelds", handhelds, cell) }
            if show != .handhelds { section("Consoles", consoles, cell) }
            if show == .all { section("Arcade shelf", [SystemLooks.fallback], cell) }
        }
        .padding(18 * scale)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Palette.floor)
    }

    private func section(_ title: String, _ looks: [SystemLook], _ cell: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12 * scale) {
            Text(title).font(.system(size: 18 * scale, weight: .bold, design: .rounded)).foregroundStyle(Palette.cyan)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: cell), spacing: 14 * scale, alignment: .bottom)], alignment: .leading, spacing: 18 * scale) {
                ForEach(Array(looks.enumerated()), id: \.element.id) { i, look in
                    let game = Game(title: Self.titles[i % Self.titles.count], systemID: look.id, fileName: "")
                    VStack(spacing: 4 * scale) {
                        WallPieceView(game: game).frame(width: cell)
                        Text(SystemRegistry.system(look.id)?.shortName ?? "Arcade").font(.system(size: 12 * scale, weight: .semibold, design: .rounded)).foregroundStyle(Palette.text)
                        Text(Self.pieceName(look.id)).font(.system(size: 10 * scale, design: .monospaced)).foregroundStyle(Palette.textFaint)
                    }
                }
            }
        }
    }

    /// What the wall draws for a system, as a word (for reviewing the mapping).
    static func pieceName(_ id: String) -> String {
        switch WallPiece.of(systemID: id) {
        case .cabinet: return "cabinet"
        case .handheld(let f): return "handheld · \(f.rawValue)"
        case .console(let f): return "console · \(f.rawValue)"
        }
    }
}
