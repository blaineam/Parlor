// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import SwiftData

/// The opt-in starter pack: freely licensed homebrew plus Parlor's own arcade games, bundled with the app (nothing is downloaded).
/// Installing copies the chosen games into the library; each one keeps its real system and carries its credit and license.
@MainActor
enum StarterPack {
    static let folder = "StarterPack"

    static func catalog() -> StarterCatalog? {
        guard let url = Bundle.main.url(forResource: "catalog", withExtension: "json", subdirectory: folder),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? StarterCatalog.decode(data)
    }

    static func installedIDs(in context: ModelContext) -> Set<String> {
        Set(((try? context.fetch(FetchDescriptor<Game>())) ?? []).map(\.starterID).filter { !$0.isEmpty })
    }

    /// Installs the entries that are not already in the library. Returns how many were added.
    @discardableResult
    static func install(_ entries: [StarterEntry], into context: ModelContext) -> Int {
        let have = installedIDs(in: context)
        var added = 0
        for e in entries where !have.contains(e.id) {
            let game = Game(title: e.title, systemID: e.systemID, fileName: "")
            if !e.isNative {
                guard let src = Bundle.main.url(forResource: e.file, withExtension: nil, subdirectory: folder),
                      let data = try? Data(contentsOf: src) else { continue }
                let stored = "starter-\(e.id).\(e.ext)"
                do { try data.write(to: LibraryPaths.roms.appendingPathComponent(stored), options: .atomic) } catch { continue }
                game.fileName = stored
                game.crc32 = CRC32.hex(data)
                game.sizeBytes = data.count
            } else {
                game.coreOverride = e.core
            }
            if !e.cover.isEmpty, let src = Bundle.main.url(forResource: e.cover, withExtension: nil, subdirectory: folder),
               let data = try? Data(contentsOf: src) {
                let name = "starter-\(e.id).png"
                try? data.write(to: LibraryPaths.covers.appendingPathComponent(name), options: .atomic)
                game.coverFileName = name
            }
            game.starterID = e.id
            game.collection = e.collection
            game.publisher = e.author
            game.genre = e.genre
            game.releaseYear = e.year
            game.notes = e.blurb
            game.license = e.license
            game.credit = e.credit
            game.sourceURL = e.sourceURL
            game.identified = true // curated metadata; the database lookup is for files the user adds
            context.insert(game)
            added += 1
        }
        try? context.save()
        return added
    }

    /// Earlier builds seeded Bumper Bash under a fake "Originals" system with no collection tag: tag it so it shelves correctly.
    static func migrateLegacy(in context: ModelContext) {
        let games = (try? context.fetch(FetchDescriptor<Game>())) ?? []
        var changed = false
        for g in games where NativeRuntime.isNative(g.systemID) && g.collection.isEmpty {
            g.collection = GameCollection.arcade
            if g.coreOverride.isEmpty { g.coreOverride = "bumperbash" }
            if g.starterID.isEmpty { g.starterID = "bumperbash" }
            changed = true
        }
        if changed { try? context.save() }
    }
}
