// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Observation

/// "Keep games downloaded": owns the keep mode and the pins, fetches kept games (and their newest saves) in the background,
/// re-fetches anything that went missing, and reports progress and storage to Settings. Local-only state; never touches
/// the CloudKit schema. Playing a downloaded game never waits on any of this.
@MainActor @Observable
final class KeepService {
    static let shared = KeepService()
    static let modeKey = "sync.keepMode"

    enum Phase: Equatable {
        case off                       // Automatic and nothing pinned
        case idle                      // everything kept is here
        case running
        case paused
        case waiting(String)           // offline / needs Wi-Fi: resumes by itself
        case problem(String)           // low storage, failures
    }

    private(set) var phase: Phase = .off
    private(set) var progress = KeepProgress()
    private(set) var pins: PinStore
    private(set) var downloadedBytes: Int64 = 0
    private(set) var lastRemoval: String?
    private(set) var keptCount = 0
    private var userPaused = false
    private var task: Task<Void, Never>?
    private var currentID: String?
    private let pinsURL: URL

    var mode: KeepMode {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: Self.modeKey); userPaused = false; reconcile() }
    }

    private init() {
        pinsURL = LibraryPaths.dir("Offline").appendingPathComponent("pins.json")
        pins = PinStore.load(from: pinsURL)
        mode = KeepMode(rawValue: UserDefaults.standard.string(forKey: Self.modeKey) ?? "") ?? .automatic
    }

    // MARK: pins

    func isPinned(_ id: String) -> Bool { pins.contains(id) }
    func isKept(_ id: String) -> Bool { mode == .all || pins.contains(id) }
    /// Anything is being kept: tiles then say "Downloaded" for what is here.
    var keepsAnything: Bool { mode == .all || !pins.ids.isEmpty }

    func setPinned(_ id: String, _ on: Bool) {
        if on { pins.pin(id) } else { pins.unpin(id) }
        pins.save(to: pinsURL)
        userPaused = false
        reconcile()
    }

    // MARK: snapshot of the library for the keep logic

    func snapshot() -> [KeepGame] {
        let sync = SyncService.shared
        return sync.libraryGames.map { g in
            KeepGame(id: g.id, title: g.title,
                     romEntry: KeepPolicy.romEntry(fileName: g.fileName, romFolder: g.romFolder),
                     cover: g.coverFileName,
                     size: sync.cloudROMSizes[g.id] ?? 0,
                     local: g.romPresent,
                     inCloud: sync.cloudROMs.contains(g.id) && !g.fileName.contains("/"),
                     pinned: pins.contains(g.id), lastPlayed: g.lastPlayedAt, hasContent: g.hasContent)
        }
    }

    /// Entries clean-up must not remove (kept games' files and artwork).
    func protectedForCleanup() -> [String: Set<String>] {
        let kept = KeepPolicy.kept(snapshot(), mode: mode)
        let p = KeepPolicy.protectedEntries(kept)
        return ["ROMs": p.roms, "Covers": p.covers]
    }

    // MARK: running

    func networkChanged() { reconcile() }

    /// Look at what is kept and fetch whatever is missing. Cheap to call often (sync passes, launch, foreground, network changes).
    func reconcile() {
        let all = snapshot()
        pins.prune(keeping: Set(all.map(\.id)))
        let kept = KeepPolicy.kept(all, mode: mode)
        keptCount = kept.count
        refreshStorage()
        guard !kept.isEmpty else { phase = .off; return }
        if userPaused { phase = .paused; return }
        guard task == nil else { return }
        let missing = kept.filter(\.needsROM)
        // Saves are refreshed on every pass for kept games; ROMs only when something is missing. Skip the whole run when
        // there is nothing to do and saves were refreshed recently.
        if missing.isEmpty && !Self.savesDue() { phase = .idle; return }
        start(kept)
    }

    private static let savesKey = "sync.keepSavesAt"
    private static func savesDue() -> Bool {
        guard let t = UserDefaults.standard.object(forKey: savesKey) as? Date else { return true }
        return Date().timeIntervalSince(t) > 600
    }

    private func start(_ kept: [KeepGame]) {
        let sync = SyncService.shared
        guard sync.isEnabled else { phase = kept.contains(where: \.needsROM) ? .waiting("Turn on iCloud sync to download your games.") : .idle; return }
        phase = .running
        let env = KeepEnv(
            network: { NetMirror.state },
            freeBytes: { Self.freeBytes() },
            allowCellular: { SyncConfig.allowCellular },
            fetchROM: { g in
                await MainActor.run { KeepService.shared.currentID = g.id }
                guard let info = await MainActor.run(body: { SyncService.shared.libraryGames.first { $0.id == g.id } }) else { return }
                try await SyncService.shared.ensureROM(info)
            },
            fetchSaves: { g in await SyncService.shared.fetchSaves(gameID: g.id) },
            onProgress: { p in Task { @MainActor in KeepService.shared.progress = p } })
        task = Task {
            let report = await KeepRunner.run(kept, env: env)
            await MainActor.run { KeepService.shared.finished(report) }
        }
    }

    private func finished(_ r: KeepReport) {
        task = nil; currentID = nil
        progress = r.progress
        refreshStorage()
        switch r.outcome {
        case .complete:
            UserDefaults.standard.set(Date(), forKey: Self.savesKey)
            phase = r.notInCloud.isEmpty ? .idle : .problem("\(r.notInCloud.count) kept game\(r.notInCloud.count == 1 ? " is" : "s are") not in iCloud yet, so there is nothing to download. Open Parlor on the device that has \(r.notInCloud.count == 1 ? "it" : "them") with Sync game files on.")
        case .paused: phase = .paused
        case .offline: phase = .waiting("You're offline. Downloads continue when you're back online.")
        case .needsWiFi: phase = .waiting("Waiting for Wi-Fi. Turn on “Use cellular data for game files” to download now.")
        case .lowStorage(let need, let free):
            phase = .problem("Not enough free space for every kept game: the next one needs \(Self.bytes(need)) and \(Self.bytes(free)) is free. Free up some space, or keep fewer games.")
        case .failed: phase = .problem("Some games could not be downloaded. Parlor will try again.")
        }
    }

    func pause() {
        userPaused = true
        if let id = currentID { SyncService.shared.cancelROM(id) }
        task?.cancel()
        phase = .paused
    }
    func resume() { userPaused = false; reconcile() }

    // MARK: storage

    func refreshStorage() {
        Task.detached {
            let n = ProfileLayout.size(of: LibraryPaths.roms)
            await MainActor.run { KeepService.shared.downloadedBytes = n }
        }
    }

    /// Free the downloaded game files the cloud also holds. Library entries, saves, states and covers stay.
    /// Turns keeping off first (otherwise they would download again straight away).
    func removeDownloads() {
        if let id = currentID { SyncService.shared.cancelROM(id) }
        task?.cancel(); task = nil; currentID = nil
        pins = PinStore(); pins.save(to: pinsURL)
        mode = .automatic
        let r = DownloadCleaner.removeDownloads(roms: LibraryPaths.roms, games: snapshot())
        lastRemoval = "Freed \(Self.bytes(r.freed))." + (r.keptLocalOnly > 0 ? " \(r.keptLocalOnly) game\(r.keptLocalOnly == 1 ? " is" : "s are") not in iCloud, so \(r.keptLocalOnly == 1 ? "it was" : "they were") left on this device." : "")
        SyncService.shared.refreshDerived()
        refreshStorage()
        phase = .off
    }

    // MARK: helpers

    nonisolated static func freeBytes() -> Int64 {
        let u = LibraryPaths.roms
        #if os(tvOS)
        let v = try? u.resourceValues(forKeys: [.volumeAvailableCapacityKey])   // the "important usage" key does not exist on tvOS
        return Int64(v?.volumeAvailableCapacity ?? .max)
        #else
        let v = try? u.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        if let n = v?.volumeAvailableCapacityForImportantUsage, n > 0 { return n }
        return Int64(v?.volumeAvailableCapacity ?? .max)
        #endif
    }
    nonisolated static func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
}

/// Thread-safe copy of the network state for the runner (the service itself lives on the main actor).
enum NetMirror {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var _s = NetState(online: true, expensive: false)
    static var state: NetState { lock.lock(); defer { lock.unlock() }; return _s }
    static func set(_ s: NetState) { lock.lock(); _s = s; lock.unlock() }
}
