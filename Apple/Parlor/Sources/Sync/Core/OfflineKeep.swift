// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

// "Keep games downloaded": the pure logic behind offline play. Everything here is local-only state (no CloudKit
// record types or fields): which games the user keeps on this device, what to fetch and in which order, which
// connections may carry game files, when free space is too low, and which files clean-up must never touch.
// The app side (KeepService) feeds this real storage and network; the tests feed it fakes.

enum KeepMode: String, CaseIterable, Sendable {
    /// Today's behaviour: a game file downloads when you open it. Games you pinned are still kept.
    case automatic
    /// Fetch every game file and its newest saves in the background.
    case all
}

/// What the keep logic knows about one library game.
struct KeepGame: Equatable, Sendable {
    var id: String
    var title = ""
    /// Top-level entry under ROMs/ that holds the game (file or disc folder). Protected from clean-up when kept.
    var romEntry = ""
    /// File name under Covers/ ("" when none). Protected too: artwork cannot be fetched offline.
    var cover = ""
    /// Size in bytes of the cloud copy (0 when unknown).
    var size: Int64 = 0
    /// The game file is on this device.
    var local = false
    /// The cloud holds a copy of the game file, so it can be fetched (and a local copy removed safely).
    var inCloud = false
    var pinned = false
    var lastPlayed: Date?
    /// A game that has a file at all (native Parlor games have none).
    var hasContent = true

    var needsROM: Bool { hasContent && !local && inCloud }
}

/// The games the user chose to keep, saved in the profile's own folder (so Apple TV profiles stay separate).
struct PinStore: Codable, Equatable, Sendable {
    var ids: Set<String> = []

    static func load(from url: URL) -> PinStore {
        guard let d = try? Data(contentsOf: url), let p = try? JSONDecoder().decode(PinStore.self, from: d) else { return PinStore() }
        return p
    }
    func save(to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(self) { try? d.write(to: url, options: .atomic) }
    }
    func contains(_ id: String) -> Bool { ids.contains(id) }
    mutating func pin(_ id: String) { ids.insert(id) }
    mutating func unpin(_ id: String) { ids.remove(id) }
    /// Drop pins for games no longer in the library.
    mutating func prune(keeping library: Set<String>) { ids.formIntersection(library) }
}

enum NetworkVerdict: Equatable, Sendable { case ok, offline, needsWiFi }
struct NetState: Equatable, Sendable {
    var online: Bool
    var expensive: Bool   // cellular or Low Data Mode
}

enum KeepPolicy {
    /// Leave this much free after a download; below it the game is skipped with a clear message.
    static let reserveBytes: Int64 = 512 * 1024 * 1024

    /// Which games are kept on this device under `mode` (pins always count).
    static func kept(_ games: [KeepGame], mode: KeepMode) -> [KeepGame] {
        games.filter { $0.hasContent && (mode == .all || $0.pinned) }
    }

    /// Pinned first, then most recently played, then by title: what you are likeliest to want offline arrives first.
    static func order(_ games: [KeepGame]) -> [KeepGame] {
        games.sorted {
            if $0.pinned != $1.pinned { return $0.pinned }
            let a = $0.lastPlayed ?? .distantPast, b = $1.lastPlayed ?? .distantPast
            if a != b { return a > b }
            return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }

    /// Game files ride Wi-Fi/Ethernet; cellular and Low Data Mode only when the user allowed it.
    static func gameFiles(_ n: NetState, allowCellular: Bool) -> NetworkVerdict {
        if !n.online { return .offline }
        if n.expensive && !allowCellular { return .needsWiFi }
        return .ok
    }

    static func fits(size: Int64, free: Int64, reserve: Int64 = reserveBytes) -> Bool { free - size >= reserve }

    /// Bytes still to fetch for these games.
    static func remainingBytes(_ games: [KeepGame]) -> Int64 { games.filter(\.needsROM).reduce(0) { $0 + $1.size } }

    /// Names clean-up must leave alone: the kept games' files and artwork.
    static func protectedEntries(_ kept: [KeepGame]) -> (roms: Set<String>, covers: Set<String>) {
        (Set(kept.map(\.romEntry).filter { !$0.isEmpty }), Set(kept.map(\.cover).filter { !$0.isEmpty }))
    }

    /// Top-level entry under ROMs/ for a game (its disc folder, else the first path component of its file name).
    static func romEntry(fileName: String, romFolder: String) -> String {
        if !romFolder.isEmpty { return romFolder }
        return fileName.split(separator: "/").first.map(String.init) ?? ""
    }
}

/// What a tile or detail page says about a game's file.
enum GameAvailability: Equatable, Sendable {
    case notApplicable        // native games carry no file
    case downloaded
    case inICloud
    case downloading(Double)
    case waitingForUpload(Double)   // another device is still uploading the file (0...1)
    case uploadFailed               // the other device's upload failed; it must retry
    case unavailable          // neither on this device nor in iCloud

    static func resolve(hasContent: Bool, local: Bool, inCloud: Bool, progress: Double? = nil, remote: RomRemote? = nil) -> GameAvailability {
        guard hasContent else { return .notApplicable }
        if local { return .downloaded }
        if let progress { return .downloading(progress) }
        if inCloud { return .inICloud }
        switch remote {
        case .uploading(let p)?: return .waitingForUpload(p)
        case .failed?: return .uploadFailed
        default: return .unavailable
        }
    }
    /// Playable with no network at all.
    var playableOffline: Bool { self == .downloaded || self == .notApplicable }

    var label: String {
        switch self {
        case .notApplicable: ""
        case .downloaded: "Downloaded"
        case .inICloud: "In iCloud"
        case .downloading(let p): "Downloading \(Int((p * 100).rounded()))%"
        case .waitingForUpload(let p): "Waiting for the other device to upload\(p > 0 ? " (\(Int((p * 100).rounded()))%)" : "")"
        case .uploadFailed: "Upload failed on the other device"
        case .unavailable: "Not in iCloud: open Parlor on the device that has this game"
        }
    }
}

// MARK: - Fetch-all runner

struct KeepProgress: Equatable, Sendable {
    var done = 0
    var total = 0
    var bytesDone: Int64 = 0
    var bytesTotal: Int64 = 0
    var current = ""
}

struct KeepReport: Equatable, Sendable {
    enum Outcome: Equatable, Sendable { case complete, paused, offline, needsWiFi, lowStorage(needed: Int64, free: Int64), failed(String) }
    var outcome: Outcome = .complete
    var fetched: [String] = []                // game files downloaded in this run
    var savesFetched: [String] = []           // games whose saves were refreshed
    var skippedLowStorage: [String] = []
    var waitingForWiFi: [String] = []
    var failed: [String: String] = [:]
    var notInCloud: [String] = []             // kept but missing here and never uploaded: cannot be fetched
    var bytesFetched: Int64 = 0
    var progress = KeepProgress()
}

struct KeepEnv: Sendable {
    var network: @Sendable () -> NetState
    var freeBytes: @Sendable () -> Int64
    var allowCellular: @Sendable () -> Bool
    var fetchROM: @Sendable (KeepGame) async throws -> Void
    /// Newest save/auto state and SRAM for the game; small, so it is allowed on any connection that is up.
    var fetchSaves: @Sendable (KeepGame) async -> Void
    var onProgress: @Sendable (KeepProgress) -> Void = { _ in }
}

enum KeepRunner {
    /// One pass over the kept games. Cancel the surrounding Task to pause: staged download parts survive, so resume continues.
    static func run(_ kept: [KeepGame], env: KeepEnv) async -> KeepReport {
        var r = KeepReport()
        let todo = KeepPolicy.order(kept)
        var p = KeepProgress(done: 0, total: todo.count, bytesDone: 0, bytesTotal: KeepPolicy.remainingBytes(todo), current: "")
        r.progress = p
        env.onProgress(p)
        var worstFree: (needed: Int64, free: Int64)?
        loop: for g in todo {
            if Task.isCancelled { r.outcome = .paused; break }
            let net = env.network()
            if !net.online { r.outcome = .offline; break }
            p.current = g.title; env.onProgress(p)
            if g.needsROM {
                switch KeepPolicy.gameFiles(net, allowCellular: env.allowCellular()) {
                case .needsWiFi: r.waitingForWiFi.append(g.id)
                case .offline: r.outcome = .offline; break loop
                case .ok:
                    let free = env.freeBytes()
                    if !KeepPolicy.fits(size: g.size, free: free) {
                        r.skippedLowStorage.append(g.id); worstFree = (g.size, free)
                    } else {
                        do { try await env.fetchROM(g); r.fetched.append(g.id); r.bytesFetched += g.size; p.bytesDone += g.size }
                        catch is CancellationError { r.outcome = .paused; break loop }
                        catch SyncError.offline { r.outcome = .offline; break loop }
                        catch { r.failed[g.id] = "\(error)" }
                    }
                }
            } else if g.hasContent && !g.local {
                r.notInCloud.append(g.id)
            }
            if Task.isCancelled { r.outcome = .paused; break }
            await env.fetchSaves(g); r.savesFetched.append(g.id)
            p.done += 1; env.onProgress(p)
        }
        r.progress = p
        if r.outcome == .complete {
            if let w = worstFree, !r.skippedLowStorage.isEmpty { r.outcome = .lowStorage(needed: w.needed, free: w.free) }
            else if !r.waitingForWiFi.isEmpty { r.outcome = .needsWiFi }
            else if let f = r.failed.values.first { r.outcome = .failed(f) }
        }
        return r
    }
}

// MARK: - Removing downloads

enum DownloadCleaner {
    /// Frees the game files that the cloud also holds; keeps the library entries, saves, states and anything not in the cloud.
    /// Returns bytes freed and how many local-only games were left alone (their only copy is on this device).
    static func removeDownloads(roms: URL, games: [KeepGame]) -> (freed: Int64, keptLocalOnly: Int, removed: [String]) {
        var freed: Int64 = 0, keptLocalOnly = 0
        var removed: [String] = []
        for g in games where g.hasContent && g.local && !g.romEntry.isEmpty {
            guard g.inCloud else { keptLocalOnly += 1; continue }
            let u = roms.appendingPathComponent(g.romEntry)
            freed += ProfileLayout.size(of: u)
            if (try? FileManager.default.removeItem(at: u)) != nil { removed.append(g.id) }
        }
        return (freed, keptLocalOnly, removed)
    }
}
