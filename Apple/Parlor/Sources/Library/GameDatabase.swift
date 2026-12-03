// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Identifies games against the libretro-database DATs (No-Intro for cartridges, Redump for discs; CC-BY-SA-4.0,
/// https://github.com/libretro/libretro-database). DATs are downloaded on demand, cached on the device and never bundled.
/// Every lookup says why it failed, so Settings can show "offline" or "no database for this system" instead of a bare zero.
actor GameDatabase {
    enum Failure: Error, Sendable, Equatable, CustomStringConvertible {
        case noDatabase                 // the system has no libretro database name
        case notDownloaded              // offline-safe lookup, nothing cached yet
        case offline(String)            // transport error (no connection, timeout, ...)
        case notPublished(Int)          // server answered but has no DAT under any known folder
        case unreadable                 // downloaded or cached file did not parse as a DAT
        var description: String {
            switch self {
            case .noDatabase: "No game database covers this system"
            case .notDownloaded: "The game database is not downloaded yet (needs an internet connection once)"
            case .offline(let m): "Could not reach the game database: \(m)"
            case .notPublished(let c): "The game database has no list for this system (server answered \(c))"
            case .unreadable: "The downloaded game database could not be read"
            }
        }
    }

    typealias Transport = @Sendable (URL) async throws -> (Data, Int)
    /// Network access, replaceable in tests. Returns the body and the HTTP status.
    nonisolated(unsafe) static var transport: Transport = { url in
        var req = URLRequest(url: url, timeoutInterval: 30)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, resp) = try await URLSession.shared.data(for: req)
        return (data, (resp as? HTTPURLResponse)?.statusCode ?? 0)
    }
    /// Where the cached DATs live, replaceable in tests.
    nonisolated(unsafe) static var directory: () -> URL = { LibraryPaths.databases }

    /// libretro-database folders that hold DATs: cartridge systems are in no-intro, disc systems in redump.
    static let folders = ["no-intro", "redump"]

    static let shared = GameDatabase()
    private var cache: [String: DatIndex] = [:]
    private var lastFailure: [String: (Failure, Date)] = [:]

    static func url(folder: String, database: String) -> URL? {
        let enc = database.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? database
        return URL(string: "https://raw.githubusercontent.com/libretro/libretro-database/master/metadat/\(folder)/\(enc).dat")
    }

    /// Kept for callers and tests that only want the CRC table: CRC-32 -> entry.
    static func parse(_ text: String) -> [String: Entry] {
        var out: [String: Entry] = [:]
        for e in DatParser.parse(text) where !e.crc.isEmpty && out[e.crc] == nil { out[e.crc] = Entry(name: e.name, region: e.region, crc: e.crc) }
        return out
    }
    struct Entry: Sendable { var name: String; var region: String; var crc: String }

    private func fileURL(_ database: String) -> URL { Self.directory().appendingPathComponent("\(database).dat") }

    private func readCached(_ database: String) -> DatIndex? {
        guard let data = try? Data(contentsOf: fileURL(database)), !data.isEmpty else { return nil }
        // DATs are UTF-8; a few carry a BOM or Latin-1 characters.
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return nil }
        let idx = DatIndex(entries: DatParser.parse(text))
        return idx.count > 0 ? idx : nil
    }

    /// The DAT index for a system. With `download` false only the on-device cache is used (safe offline, used during imports of many files).
    func index(for system: GameSystem, download: Bool) async -> Result<DatIndex, Failure> {
        let name = system.libretroName
        guard !name.isEmpty else { return .failure(.noDatabase) }
        if let c = cache[system.id] { return .success(c) }
        if let c = readCached(name) { cache[system.id] = c; return .success(c) }
        guard download else { return .failure(.notDownloaded) }
        // Do not hammer a server that just failed: one retry per system per minute.
        if let (f, at) = lastFailure[system.id], Date().timeIntervalSince(at) < 60 { return .failure(f) }
        var failure: Failure = .notPublished(404)
        for folder in Self.folders {
            guard let remote = Self.url(folder: folder, database: name) else { continue }
            do {
                let (data, status) = try await Self.transport(remote)
                if status == 200 {
                    try? FileManager.default.createDirectory(at: Self.directory(), withIntermediateDirectories: true)
                    try? data.write(to: fileURL(name), options: .atomic)
                    if let idx = readCached(name) { cache[system.id] = idx; lastFailure[system.id] = nil; return .success(idx) }
                    try? FileManager.default.removeItem(at: fileURL(name))
                    failure = .unreadable
                } else if status == 404 { continue }
                else { failure = .notPublished(status) }
            } catch {
                lastFailure[system.id] = (.offline(error.localizedDescription), Date())
                return .failure(.offline(error.localizedDescription))
            }
        }
        lastFailure[system.id] = (failure, Date())
        return .failure(failure)
    }

    struct Query: Sendable {
        var digests: [ROMHasher.Digest] = []
        var crcs: [String] = []
        var serial: String?
        var fileName: String?
    }

    /// Looks a game up. `download` lets the user-initiated "Identify" fetch the DAT; imports stay offline-safe.
    func lookup(_ q: Query, system: GameSystem, download: Bool) async -> Result<DatIndex.Match?, Failure> {
        switch await index(for: system, download: download) {
        case .success(let idx): return .success(idx.match(digests: q.digests, crcs: q.crcs, serial: q.serial, fileName: q.fileName))
        case .failure(let f): return .failure(f)
        }
    }

    /// Single-CRC lookup (kept for existing callers).
    func lookup(crc: String, system: GameSystem, download: Bool) async -> Entry? {
        guard case .success(.some(let m)) = await lookup(Query(crcs: [crc]), system: system, download: download) else { return nil }
        return Entry(name: m.entry.name, region: m.entry.region, crc: m.entry.crc)
    }

    /// Other regions of the same title, for artwork fall-backs.
    func siblings(of name: String, system: GameSystem) async -> [String] {
        guard case .success(let idx) = await index(for: system, download: false) else { return [] }
        return idx.siblings(of: name).map(\.name)
    }

    // MARK: Search (the per-game Identify sheet)

    enum SearchScope: Sendable, Equatable { case system(GameSystem), allSystems }

    struct SearchResult: Sendable {
        var candidates: [GameCandidate] = []
        /// Systems whose list was searched.
        var searched: [GameSystem] = []
        /// Systems that have no list on the device yet (and were not downloaded).
        var needsDownload: [GameSystem] = []
        /// Lists that could not be fetched or read, with the reason.
        var failures: [(system: GameSystem, failure: Failure)] = []
    }

    /// Systems that have a database name (one per distinct list), playable or not.
    static var searchableSystems: [GameSystem] {
        var seen = Set<String>()
        return GameSystem.all.filter { !$0.libretroName.isEmpty && !NativeRuntime.isNative($0.id) && seen.insert($0.libretroName).inserted }
    }

    /// Whether this system's list is on the device (loaded or cached on disk).
    func hasList(_ system: GameSystem) -> Bool {
        let name = system.libretroName
        return !name.isEmpty && (cache[system.id] != nil || FileManager.default.fileExists(atPath: fileURL(name).path))
    }

    /// A user-initiated retry may skip the one-minute back-off.
    func forgetFailure(_ system: GameSystem) { lastFailure[system.id] = nil }

    /// Searches the lists by title. Works offline against the cached lists; `download` fetches the missing list of a single
    /// system (never all of them at once: an all-systems search only looks through what is already on the device).
    func search(_ query: String, scope: SearchScope, download: Bool, preferredRegions: [String] = [], limit: Int = 80) async -> SearchResult {
        var out = SearchResult()
        let systems: [GameSystem]
        switch scope {
        case .system(let s): systems = [s]
        case .allSystems: systems = Self.searchableSystems
        }
        var lists: [[GameCandidate]] = []
        for s in systems {
            let fetch: Bool
            if case .system = scope { fetch = download } else { fetch = false }
            switch await index(for: s, download: fetch) {
            case .success(let idx):
                out.searched.append(s)
                lists.append(GameSearch.rank(query: query, index: idx, systemID: s.id, preferredRegions: preferredRegions, limit: limit))
            case .failure(.notDownloaded):
                out.needsDownload.append(s)
            case .failure(.noDatabase):
                break
            case .failure(let f):
                out.failures.append((s, f))
            }
        }
        out.candidates = scope == .allSystems ? GameSearch.merge(lists, limit: limit) : (lists.first ?? [])
        return out
    }

    /// Number of entries in the cached DAT (for the settings screen).
    func cachedCount(_ system: GameSystem) -> Int { cache[system.id]?.count ?? 0 }
}
