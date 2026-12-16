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
            if let name = writeBundledCover(e) { game.coverFileName = name }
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

    /// The bundled cover bytes for an entry (nil when the entry has none or the bundle lacks the file).
    static func bundledCoverData(_ e: StarterEntry) -> Data? {
        guard !e.cover.isEmpty, let src = Bundle.main.url(forResource: e.cover, withExtension: nil, subdirectory: folder) else { return nil }
        return try? Data(contentsOf: src)
    }

    /// Copies the entry's bundled cover into the covers folder under its canonical name; returns that name on success.
    @discardableResult
    static func writeBundledCover(_ e: StarterEntry, data: Data? = nil) -> String? {
        guard let data = data ?? bundledCoverData(e), !data.isEmpty else { return nil }
        let name = Game.bundledCoverName(forStarterID: e.id)
        do {
            try FileManager.default.createDirectory(at: ArtworkService.coversDirectory(), withIntermediateDirectories: true)
            try data.write(to: ArtworkService.coversDirectory().appendingPathComponent(name), options: .atomic)
        } catch { return nil }
        return name
    }

    /// Launch-time repair: a starter game whose cover is unset or whose cover file is missing on this device (installed before covers
    /// were wired, a library row synced from another device, a wiped Covers folder) gets its cover copied from the bundle again.
    /// A cover the player chose (with its bytes) and any existing automatic cover are left alone. Returns how many were repaired.
    @discardableResult
    static func repairCovers(_ games: [Game], entries: [StarterEntry]? = nil, cover: ((StarterEntry) -> Data?)? = nil) -> Int {
        let withID = games.filter { !$0.starterID.isEmpty && !$0.coverFileExists }
        guard !withID.isEmpty, let entries = entries ?? catalog()?.entries else { return 0 }
        let byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var n = 0
        for g in withID {
            // A chosen cover that can still be rewritten from its synced bytes belongs to ArtworkService.restoreCustomCovers.
            if g.coverIsCustom && !g.coverFileName.isEmpty && g.customCoverData != nil { continue }
            guard let e = byID[g.starterID], let name = writeBundledCover(e, data: cover?(e)) else { continue }
            g.coverFileName = name
            g.coverIsCustom = false
            g.customCoverData = nil
            n += 1
        }
        return n
    }

    /// Repair for the whole library, saving when anything changed.
    @discardableResult
    static func repairCovers(in context: ModelContext) -> Int {
        let n = repairCovers((try? context.fetch(FetchDescriptor<Game>())) ?? [])
        if n > 0 { try? context.save() }
        return n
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
        // Aurora Veil, Gem Grotto, Meteor Parade, Ripple Duel, Prism Chase and Lantern Drift are full games now. A build that shelved them
        // as tech demos left them off the Arcade shelf: put them back.
        let realGames: Set<String> = ["aurora-veil", "gem-grotto", "meteor-parade", "ripple-duel", "prism-chase", "lantern-drift"]
        for g in games where realGames.contains(g.starterID) && g.collection != GameCollection.arcade { g.collection = GameCollection.arcade; changed = true }
        if changed { try? context.save() }
    }

    /// A starter game ships inside the app, so a missing file is copied back from the bundle: never fetched from iCloud (starter files are
    /// not uploaded, so a library row synced from another device would otherwise sit at "Downloading…" and never start). True when the file is there.
    @discardableResult
    static func restoreROM(for game: Game) -> Bool {
        guard !game.starterID.isEmpty, let url = game.romURL else { return false }
        if FileManager.default.fileExists(atPath: url.path) { return true }
        guard let e = catalog()?.entries.first(where: { $0.id == game.starterID }), !e.file.isEmpty,
              let src = Bundle.main.url(forResource: e.file, withExtension: nil, subdirectory: folder),
              let data = try? Data(contentsOf: src) else { return false }
        do { try data.write(to: url, options: .atomic); return true } catch { return false }
    }
}
