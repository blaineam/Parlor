// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Fetches box art on demand (user-initiated) from the community libretro-thumbnails project and caches it on device.
/// Nothing is bundled or re-hosted; art belongs to its publishers. No accounts, no API keys.
enum ArtworkService {
    enum Outcome: Sendable, Equatable {
        case fetched(String)            // stored file name
        case notIdentified              // nothing to look up: the game has no database name yet
        case notAvailable               // reachable, but the project has no picture for this title
        case offline(String)            // could not reach the server
        case failed(String)             // wrote or decoded badly
        case keptCustom                 // the player chose this cover; automatic artwork never replaces it
        case keptBundled                // a starter game's own cover; automatic artwork never replaces it
        var reason: String {
            switch self {
            case .keptCustom: "You chose this cover yourself, so it was left as it is"
            case .keptBundled: "This game's own artwork ships with it, so it was left as it is"
            case .fetched: "Added"
            case .notIdentified: "Not identified yet, so there is no title to look up"
            case .notAvailable: "The artwork project has no picture for this title"
            case .offline(let m): "Could not reach the artwork server: \(m)"
            case .failed(let m): m
            }
        }
    }

    typealias Transport = @Sendable (URL) async throws -> (Data, Int)
    /// Network access, replaceable in tests.
    nonisolated(unsafe) static var transport: Transport = { url in
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, resp) = try await URLSession.shared.data(for: req)
        return (data, (resp as? HTTPURLResponse)?.statusCode ?? 0)
    }
    /// Where covers are stored, replaceable in tests.
    nonisolated(unsafe) static var coversDirectory: () -> URL = { LibraryPaths.covers }

    /// libretro-thumbnails file names replace these characters with "_".
    static func thumbnailName(_ name: String) -> String { ThumbnailNaming.fileName(name) }

    /// The first (thumbnail server) URL for a game, kept for callers that only need one.
    static func url(system: GameSystem, databaseName: String, kind: String = "Named_Boxarts") -> URL? {
        ThumbnailNaming.urls(system: system.libretroName, game: databaseName, kind: kind).first
    }

    private static func isPNG(_ d: Data) -> Bool { d.count > 100 && d.prefix(8) == Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) }

    /// Tries box art, then title screen, then in-game snap, for the identified name and then its other regions.
    static func fetch(system: GameSystem, names: [String]) async -> (data: Data?, outcome: Outcome) {
        var sawNetworkError: String?
        var consecutiveErrors = 0
        for kind in ThumbnailNaming.kinds {
            for name in names {
                for u in ThumbnailNaming.urls(system: system.libretroName, game: name, kind: kind) {
                    do {
                        let (data, status) = try await transport(u)
                        consecutiveErrors = 0
                        if status == 200, isPNG(data) { return (data, .fetched("")) }
                    } catch {
                        sawNetworkError = error.localizedDescription
                        consecutiveErrors += 1
                        if consecutiveErrors >= 2 { return (nil, .offline(error.localizedDescription)) }   // offline: stop instead of 30 timeouts
                    }
                }
            }
        }
        if let e = sawNetworkError { return (nil, .offline(e)) }
        return (nil, .notAvailable)
    }

    /// Downloads and stores the cover under a fresh file name (so the tile redraws), box art first, then title, then snap.
    /// `system` overrides the game's system for the lookup (an Identify choice from another system's list).
    /// Never touches a cover the player chose.
    static func fetchOutcome(for game: Game, using override: GameSystem? = nil) async -> Outcome {
        if game.coverIsCustom { return .keptCustom }
        if game.hasBundledCover && game.coverFileExists { return .keptBundled }
        guard let system = override ?? game.system, !game.databaseTitle.isEmpty else { return .notIdentified }
        var names = [game.databaseTitle]
        names += await GameDatabase.shared.siblings(of: game.databaseTitle, system: system).prefix(4)
        let r = await fetch(system: system, names: names)
        guard let data = r.data else { return r.outcome }
        let name = "\(game.id.uuidString)-\(UUID().uuidString.prefix(6).lowercased()).png"
        do {
            try FileManager.default.createDirectory(at: coversDirectory(), withIntermediateDirectories: true)
            try data.write(to: coversDirectory().appendingPathComponent(name), options: .atomic)
        } catch { return .failed("Could not save the picture: \(error.localizedDescription)") }
        return .fetched(name)
    }

    /// Downloads the automatic artwork and sets it as the game's cover. A custom cover is never replaced.
    /// With `identityChanged`, a stale automatic cover (it belonged to the old identity) is removed when the new title has none.
    @MainActor @discardableResult
    static func refresh(_ game: Game, using override: GameSystem? = nil, identityChanged: Bool = false) async -> Outcome {
        let r = await fetchOutcome(for: game, using: override)
        if game.hasBundledCover { return r }   // a starter game's cover is never removed or replaced by a lookup
        switch r {
        case .fetched(let name):
            removeOwned(game.coverFileName, for: game, except: name)
            game.coverFileName = name
        case .notAvailable where identityChanged && !game.coverIsCustom:
            removeOwned(game.coverFileName, for: game, except: "")
            if game.coverFileName.hasPrefix(game.id.uuidString) { game.coverFileName = "" }
        default: break
        }
        return r
    }

    /// Covers this game owns (named after its id: fetched or chosen). Bundled starter covers and other files are never deleted.
    static func removeOwned(_ file: String, for game: Game, except keep: String) {
        guard !file.isEmpty, file != keep, file.hasPrefix(game.id.uuidString) else { return }
        try? FileManager.default.removeItem(at: coversDirectory().appendingPathComponent(file))
    }

    // MARK: The player's own cover

    /// Stores already-processed bytes (see `CoverImage.process`) as the game's cover and flags it as chosen.
    @MainActor @discardableResult
    static func setCustomCover(_ rendered: Data, for game: Game) -> Bool {
        let name = "\(game.id.uuidString)-custom-\(UUID().uuidString.prefix(6).lowercased()).\(CoverImage.fileExtension(for: rendered))"
        do {
            try FileManager.default.createDirectory(at: coversDirectory(), withIntermediateDirectories: true)
            try rendered.write(to: coversDirectory().appendingPathComponent(name), options: .atomic)
        } catch { return false }
        removeOwned(game.coverFileName, for: game, except: name)
        game.coverFileName = name
        game.coverIsCustom = true
        game.customCoverData = rendered
        return true
    }

    /// Back to the automatic artwork: forgets the chosen cover (the file and the synced bytes).
    @MainActor
    static func clearCustomCover(_ game: Game) {
        removeOwned(game.coverFileName, for: game, except: "")
        game.coverFileName = ""
        game.coverIsCustom = false
        game.customCoverData = nil
    }

    /// A chosen cover that arrived with the library row (another device) has no file here yet: write it from the synced bytes.
    @MainActor @discardableResult
    static func restoreCustomCovers(_ games: [Game]) -> Int {
        var n = 0
        for g in games where g.coverIsCustom && !g.coverFileName.isEmpty {
            let url = coversDirectory().appendingPathComponent(g.coverFileName)
            guard !FileManager.default.fileExists(atPath: url.path), let data = g.customCoverData else { continue }
            try? FileManager.default.createDirectory(at: coversDirectory(), withIntermediateDirectories: true)
            if (try? data.write(to: url, options: .atomic)) != nil { n += 1 }
        }
        return n
    }
}
