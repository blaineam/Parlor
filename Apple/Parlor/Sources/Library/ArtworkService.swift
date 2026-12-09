// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

import Observation

/// Bumped when a cover file appears under a name the row already carried (synced games), so tiles redraw.
@MainActor @Observable final class ArtworkRevision { static let shared = ArtworkRevision(); var value = 0 }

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
        if system.id == "flash" { return (nil, .notAvailable) }   // no community art project covers Flash movies: nothing to ask the network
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
    /// `fileName` stores the picture under a name the library row already carries (a synced row names a file another device
    /// wrote); without it a fresh name is used so the tile redraws.
    static func fetchOutcome(for game: Game, using override: GameSystem? = nil, fileName: String? = nil) async -> Outcome {
        if game.coverIsCustom { return .keptCustom }
        if game.hasBundledCover && game.coverFileExists { return .keptBundled }
        guard let system = override ?? game.system, !game.databaseTitle.isEmpty else { return .notIdentified }
        var names = [game.databaseTitle]
        names += await GameDatabase.shared.siblings(of: game.databaseTitle, system: system).prefix(4)
        let r = await fetch(system: system, names: names)
        guard let data = r.data else { return r.outcome }
        let name = fileName ?? "\(game.id.uuidString)-\(UUID().uuidString.prefix(6).lowercased()).png"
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

    // MARK: Covers for games that arrived from another device

    /// Games whose row names a fetched cover this device doesn't have (synced from the iPhone/Mac, or a cleared cache), that can be
    /// looked up automatically: identified, not a chosen cover (those travel as bytes), not a bundled starter cover.
    @MainActor
    static func needsBackfill(_ g: Game) -> Bool {
        guard !g.fileName.isEmpty, !g.isNative, !g.coverIsCustom, !g.hasBundledCover, !g.databaseTitle.isEmpty, g.system != nil else { return false }
        return !g.coverFileExists
    }

    @MainActor private static var backfillRunning = false
    @MainActor private static var backfillTried: [UUID: Date] = [:]   // last attempt; a miss is retried after `backfillRetry`
    private static let backfillRetry: TimeInterval = 300

    /// Fetches the same libretro art for synced games that show no picture, once per game per launch, with no tap on "Fetch missing
    /// artwork". The picture is stored under the name the row already carries, so the row does not change and nothing ping-pongs
    /// between devices. Stops quietly when the network is unreachable (the next library change retries). Never blocks game files.
    @MainActor @discardableResult
    static func backfill(_ games: [Game], limit: Int = 60) async -> Int {
        guard !backfillRunning else { return 0 }
        backfillRunning = true; defer { backfillRunning = false }
        var added = 0, tried = 0
        for g in games where needsBackfill(g) && (backfillTried[g.id].map { Date().timeIntervalSince($0) > backfillRetry } ?? true) {
            if tried >= limit || Task.isCancelled { break }
            tried += 1
            backfillTried[g.id] = Date()
            let r: Outcome
            if g.coverFileName.isEmpty { r = await refresh(g) } else { r = await fetchOutcome(for: g, fileName: g.coverFileName) }
            if Task.isCancelled { backfillTried[g.id] = nil; break }   // the list changed under us: not a verdict on this game
            if case .fetched = r { added += 1; ArtworkRevision.shared.value += 1; backfillTried[g.id] = nil }
            else if case .offline = r { backfillTried[g.id] = nil; break }
        }
        return added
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
