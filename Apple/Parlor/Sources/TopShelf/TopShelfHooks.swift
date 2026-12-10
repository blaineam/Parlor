// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// The library's two Top Shelf jobs: open the game a `neonparlor://play?id=` link names (every platform understands the link), and on
/// Apple TV republish the shelf whenever what it shows changes.
struct TopShelfHooks: ViewModifier {
    let games: [Game]
    let play: (Game) -> Void
    /// A linked game the library has not loaded yet (a cold start from the shelf).
    @State private var pending: UUID?

    func body(content: Content) -> some View {
        content
            .onOpenURL { url in if let id = TopShelfLink.gameID(from: url) { open(id) } }
            .onChange(of: games.count) { _, _ in if let id = pending { open(id) } }
            #if os(tvOS)
            .task(id: TopShelfPublisher.signature(games)) { TopShelfPublisher.publish(games) }
            #endif
    }

    private func open(_ id: UUID) {
        if let g = games.first(where: { $0.id == id }) { pending = nil; play(g) } else { pending = id }
    }
}
