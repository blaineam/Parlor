// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// The wall's piece for a game: a handheld for `Era.handheld` systems, a console set (TV, console, pad) for every other system,
/// and the arcade cabinet only for the Parlor Arcade shelf. Always exactly the cabinet's cell (100 x 168 grid) so rows stay
/// aligned; handhelds and consoles stand on the bottom edge, where the floor shadow is. `top` cuts empty space off the cell's top
/// (see `headroom`).
struct WallPieceView: View {
    let game: Game
    var lit = false
    var top = 0.0

    /// The empty space, in grid units, above the tallest piece among these systems: 0 as soon as one is a cabinet.
    @MainActor static func headroom(_ systemIDs: Set<String>) -> Double {
        systemIDs.map { id in
            switch WallPiece.of(systemID: id) {
            case .cabinet: return 0
            case .handheld(let form): return room(form.artID)
            case .console(let form): return room(form.artID)
            }
        }.min() ?? 0
    }
    /// The empty space above one drawing.
    @MainActor static func room(_ artID: String) -> Double { max(0, (ConsoleArt.of(artID)?.extent.minY ?? 0) - 1) }

    var body: some View {
        switch WallPiece.of(systemID: game.systemID) {
        case .cabinet: CabinetView(game: game, lit: lit)
        case .handheld(let form): ArtPieceView(game: game, artID: form.artID, lit: lit, top: top)
        case .console(let form): ArtPieceView(game: game, artID: form.artID, lit: lit, top: top)
        }
    }
}
