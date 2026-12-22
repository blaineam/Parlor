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
        case .cabinet: CabinetView(game: game, lit: lit)
        case .handheld(let form): ArtPieceView(game: game, artID: form.artID, lit: lit)
        case .console(let form): ArtPieceView(game: game, artID: form.artID, lit: lit)
        }
    }
}
