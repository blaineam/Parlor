// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Puts a database identity on a game. One code path for the automatic matcher (imports, Settings > Library, bulk)
/// and for the player's own pick in the Identify sheet, so both leave the same fields behind.
@MainActor
enum GameIdentity {
    /// Sets title, database name, region, year, publisher and genre from `entry`; the file name is never touched.
    /// - Parameters:
    ///   - pin: the player chose this, so automatic identification never changes it again.
    ///   - keepManualTitle: the automatic matcher only replaces a title the player did not edit.
    @discardableResult
    static func apply(_ entry: DatEntry, to game: Game, pin: Bool, keepManualTitle: Bool = false) -> IdentityFields {
        let f = IdentityFields(entry)
        let previousAuto = game.title.isEmpty
            || game.title == TitleCleaner.fromFileName(Importer.originalName(of: game))
            || game.title == TitleCleaner.displayTitle(game.databaseTitle)
        game.databaseTitle = f.databaseTitle
        game.region = f.region
        if let y = f.year { game.releaseYear = y }
        if !f.publisher.isEmpty { game.publisher = f.publisher }
        if !f.genre.isEmpty { game.genre = f.genre }
        if !keepManualTitle || previousAuto { game.title = f.title }
        game.identified = true
        if pin { game.identityPinned = true }
        return f
    }

    /// "Not in the list": the title stays as the player has it, the game stays unidentified and automatic identification
    /// stops trying (Settings > Library would otherwise guess again).
    static func markNotListed(_ game: Game) {
        game.identified = false
        game.databaseTitle = ""
        game.identityPinned = true
    }

    /// Lets automatic identification look at the game again.
    static func releasePin(_ game: Game) { game.identityPinned = false }

    /// Applies a candidate and refreshes the artwork for the new identity: box art first, then title, then snap
    /// (that is the order `ArtworkService.fetch` tries). A cover the player chose is kept.
    @discardableResult
    static func applyAndRefreshArtwork(_ c: GameCandidate, to game: Game) async -> ArtworkService.Outcome {
        let oldName = game.databaseTitle
        apply(c.entry, to: game, pin: true)
        let other = c.systemID != game.systemID ? GameSystem.byID(c.systemID) : nil
        return await ArtworkService.refresh(game, using: other, identityChanged: oldName != c.entry.name)
    }
}
