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
        var reason: String {
            switch self {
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

    /// Downloads and stores the cover.
    static func fetchOutcome(for game: Game) async -> Outcome {
        guard let system = game.system, !game.databaseTitle.isEmpty else { return .notIdentified }
        var names = [game.databaseTitle]
        names += await GameDatabase.shared.siblings(of: game.databaseTitle, system: system).prefix(4)
        let r = await fetch(system: system, names: names)
        guard let data = r.data else { return r.outcome }
        let name = "\(game.id.uuidString).png"
        do {
            try FileManager.default.createDirectory(at: coversDirectory(), withIntermediateDirectories: true)
            try data.write(to: coversDirectory().appendingPathComponent(name), options: .atomic)
        } catch { return .failed("Could not save the picture: \(error.localizedDescription)") }
        return .fetched(name)
    }

    /// Downloads and stores the cover; returns the stored file name.
    static func fetchCover(for game: Game) async -> String? {
        if case .fetched(let n) = await fetchOutcome(for: game) { return n }
        return nil
    }

    static func setCover(imageData: Data, for game: Game) -> String? {
        let name = "\(game.id.uuidString)-custom.png"
        do { try imageData.write(to: coversDirectory().appendingPathComponent(name), options: .atomic) } catch { return nil }
        return name
    }
}
