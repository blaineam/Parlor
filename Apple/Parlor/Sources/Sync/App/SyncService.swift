// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Network
import Observation
import SwiftData
import SwiftUI
#if os(iOS) || os(tvOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// What the service needs to know about a library row (extracted on the main actor).
struct GameInfo: Sendable, Equatable {
    var id: String
    var title: String
    var systemID: String
    var fileName: String
    var coreTag: String
    var romPresent: Bool
    var romFolder = ""
    var coverFileName = ""
    var lastPlayedAt: Date?
    var hasContent: Bool { !fileName.isEmpty && systemID != "parlor" }
}

enum RomState: Equatable { case local, cloudOnly, downloading(Double), uploading(Double), failed(String) }

/// Owns the sync engine, schedules passes (launch, foreground, after saves, connectivity regained, every 5 min),
/// transfers ROMs on demand, and publishes status for the UI. All sync is opt-in and best-effort; play never waits on it.
@MainActor @Observable
final class SyncService {
    static let shared = SyncService()
    static let activityType = "com.blainemiller.parlor.play"

    enum Status: Equatable { case off, idle, syncing, offline, notSignedIn, problem(String) }
    private(set) var status: Status = .off
    private(set) var lastSync: Date?
    private(set) var pending = 0
    private(set) var conflicts: [ConflictRecord] = []
    private(set) var resumePoints: [ResumePoint] = []
    private(set) var romStates: [String: RomState] = [:]
    private(set) var cloudROMs: Set<String> = []
    /// Size in bytes of each game file the cloud holds (from the ROM manifest entry), for download size accounting.
    private(set) var cloudROMSizes: [String: Int64] = [:]
    /// Set by Handoff / the Continue shelf; the library presents the game then clears it.
    var pendingLaunch: UUID?

    private var engine: SyncEngine?
    private var cloud: SyncBackend?
    private var library: (@MainActor () -> [GameInfo])?
    private var dedupe: (@MainActor () -> Void)?
    private var running = false
    private var debounce: Task<Void, Never>?
    private let monitor = NWPathMonitor()
    private(set) var online = true
    private(set) var expensive = false
    private let handoff = HandoffAdvertiser()
    private let local = FileLocalStore.shared

    var isEnabled: Bool { engine != nil }
    /// No usable network right now. Playing a downloaded game never depends on this.
    var isOffline: Bool { !online }
    var netState: NetState { NetState(online: online, expensive: expensive) }
    var libraryGames: [GameInfo] { library?() ?? [] }

    func configure(library: @escaping @MainActor () -> [GameInfo], dedupe: @escaping @MainActor () -> Void) {
        self.library = library; self.dedupe = dedupe
    }

    /// Builds the cloud + engine from current settings. Toggling sync on takes full effect (library metadata) at next launch.
    func start() {
        monitor.pathUpdateHandler = { [weak self] p in
            Task { @MainActor in
                guard let self else { return }
                let was = self.online
                NetMirror.set(NetState(online: p.status == .satisfied, expensive: p.isExpensive || p.isConstrained))
                self.online = p.status == .satisfied; self.expensive = p.isExpensive || p.isConstrained
                if self.online, !was { self.syncSoon(delay: 1) }
                if self.online != was { KeepService.shared.networkChanged() }
                if !self.online, self.engine != nil { self.status = .offline }
            }
        }
        monitor.start(queue: .global(qos: .utility))
        observeLifecycle()
        rebuild()
        refreshDerived()
        syncSoon(delay: 0.5)
        Task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(300)); self.syncSoon(delay: 0) } }
    }

    func rebuild() {
        let store: SyncBackend?
        if let f = SyncConfig.folderOverride { store = FolderCloudStore(root: f) }
        else if SyncConfig.enabled && SyncConfig.cloudKitAvailable { store = CKCloudStore(containerID: SyncConfig.containerID) }
        else { store = nil }
        cloud = store
        guard let store else { engine = nil; status = SyncConfig.enabled ? .notSignedIn : .off; return }
        let url = LibraryPaths.dir("Sync").appendingPathComponent("ledger.json")
        engine = SyncEngine(cloud: store, local: local, deviceID: SyncConfig.deviceID, deviceName: SyncConfig.deviceName, ledgerURL: url, eagerStateLimit: 12)
        status = .idle
    }

    func setEnabled(_ on: Bool) { SyncConfig.enabled = on; rebuild(); syncSoon(delay: 0.2) }

    // MARK: scheduling
    func localChanged(_ id: ItemID) {
        MirrorService.shared.localChanged(id)
        guard let engine else { return }
        Task { await engine.markDirty(id) }
        // States of the running game upload when it stops/backgrounds; this just refreshes the shelf's local side.
        refreshDerived()
    }

    func syncSoon(delay: Double = 8) {
        guard engine != nil else { return }
        debounce?.cancel()
        debounce = Task { try? await Task.sleep(for: .seconds(delay)); if !Task.isCancelled { await syncNow() } }
    }

    func syncNow() async {
        guard let engine, !running else { return }
        guard online else { status = .offline; return }
        running = true; status = .syncing
        let report = await engine.syncWithRetry(policy: RetryPolicy(base: 2, cap: 30, maxAttempts: 3), sleep: { try? await Task.sleep(for: .seconds($0)) })
        running = false
        if report.offline { status = .offline }
        else if let e = report.failed.values.first(where: { $0 == .quotaExceeded }) { _ = e; status = .problem("iCloud storage is full. Your saves are safe on this device.") }
        else if let e = report.failed.values.first { status = .problem("\(e)") }
        else if let p = report.pullError { status = .problem("\(p)") }
        else { status = .idle; lastSync = Date() }
        await refreshAfterPass()
        MirrorService.shared.syncSoon(delay: 2)   // bridge: what CloudKit just delivered goes on to the mirror folder
        dedupe?()
        if status == .idle { await transferROMs() }
        KeepService.shared.reconcile()   // fetch kept games that are missing (new, or purged by the OS)
    }

    private func refreshAfterPass() async {
        guard let engine else { return }
        pending = await engine.pendingCount()
        conflicts = await engine.conflicts()
        let remote = await engine.remoteEntries()
        cloudROMs = Set(remote.filter { $0.id.raw.hasSuffix(".rom") }.compactMap { $0.id.gameID })
        cloudROMSizes = Dictionary(remote.filter { $0.id.raw.hasSuffix(".rom") }.compactMap { e in e.id.gameID.map { ($0, Int64(e.size)) } }, uniquingKeysWith: { a, _ in a })
        refreshDerived(remote: remote)
    }

    func refreshDerived(remote: [SyncEntry]? = nil) {
        Task {
            let r: [SyncEntry]
            if let remote { r = remote } else if let e = engine { r = await e.remoteEntries() } else { r = [] }
            let games = library?() ?? []
            let tags = Dictionary(games.map { ($0.id, $0.coreTag) }, uniquingKeysWith: { a, _ in a })
            let locals = await Task.detached { FileLocalStore.shared.autoSummaries() }.value
            let inLibrary = Set(games.map(\.id))
            resumePoints = ResumeResolver.points(local: locals.filter { inLibrary.contains($0.gameID) }, remote: r.filter { inLibrary.contains($0.id.gameID ?? "") },
                                                 thisDevice: SyncConfig.deviceID, coreTag: { tags[$0] })
            for g in games where g.hasContent { if romStates[g.id] == nil || !(romStates[g.id].map(Self.isBusy) ?? false) { romStates[g.id] = g.romPresent ? .local : (cloudROMs.contains(g.id) ? .cloudOnly : .failed("File not on this device")) } }
        }
    }
    private static func isBusy(_ s: RomState) -> Bool { switch s { case .downloading, .uploading: true; default: false } }

    // MARK: ROMs
    private var romSync: RomSync? { cloud.map { RomSync(cloud: $0, deviceID: SyncConfig.deviceID, deviceName: SyncConfig.deviceName) } }
    private func staging(_ id: String) -> URL { LibraryPaths.dir("SyncStaging").appendingPathComponent(id, isDirectory: true) }

    /// Uploads user-imported ROMs the cloud doesn't have yet (one at a time; skipped on cellular/Low Data unless allowed).
    private func transferROMs() async {
        guard SyncConfig.syncROMs, let rs = romSync, online, !expensive || SyncConfig.allowCellular else { return }
        for g in library?() ?? [] where g.hasContent && !g.fileName.contains("/") && g.romPresent && !cloudROMs.contains(g.id) {   // "/" = extracted disc folder: never uploaded
            guard let url = LibraryPaths.roms.appendingPathComponent(g.fileName) as URL? else { continue }
            romStates[g.id] = .uploading(0)
            do {
                try await rs.upload(gameID: g.id, file: url, fileName: g.fileName, staging: staging(g.id), progress: { p in Task { @MainActor in self.romStates[g.id] = .uploading(p) } })
                cloudROMs.insert(g.id); romStates[g.id] = .local
            } catch { romStates[g.id] = .local; if let e = error as? SyncError, e == .offline { return } }
        }
    }

    /// Make sure the ROM is on this device (download on demand). Safe to call when it is already there, and when the same
    /// game is already downloading (the opener and "keep games downloaded" share one transfer).
    func ensureROM(_ g: GameInfo) async throws {
        guard g.hasContent, !g.fileName.contains("/"), !g.romPresent else { return }
        if let t = romTasks[g.id] { try await t.value; return }
        guard let rs = romSync else { throw SyncError.notSignedIn }
        romStates[g.id] = .downloading(0)
        let id = g.id, dest = LibraryPaths.roms.appendingPathComponent(g.fileName), stage = staging(g.id)
        let t = Task { @MainActor in
            try await rs.download(gameID: id, destination: dest, staging: stage,
                                  progress: { p in Task { @MainActor in if case .downloading = self.romStates[id] { self.romStates[id] = .downloading(p) } } })
        }
        romTasks[id] = t
        defer { romTasks[id] = nil }
        do { try await t.value; romStates[id] = .local }
        catch { romStates[id] = .cloudOnly; throw error }
    }
    private var romTasks: [String: Task<Void, Error>] = [:]
    /// Stop a game-file download (pause). Downloaded parts stay staged, so the next attempt continues where it stopped.
    func cancelROM(_ id: String) { romTasks[id]?.cancel() }

    /// Make a game's saves local: SRAM, the auto-resume state and the newest save state. Cheap, and a no-op offline.
    /// Also seeds the "last frame" cover from the auto state's thumbnail when this device has none.
    func fetchSaves(gameID: String) async {
        guard let engine else { return }
        let remote = await engine.remoteEntries().filter { $0.id.gameID == gameID }
        var ids: [ItemID] = []
        if remote.contains(where: { $0.id == .sram(gameID) }) { ids.append(.sram(gameID)) }
        if remote.contains(where: { $0.id == .auto(gameID) }) { ids.append(.auto(gameID)) }
        if let slot = remote.filter({ if case .state = $0.id.kind { return !$0.id.raw.hasSuffix(".auto") }; return false }).max(by: { $0.modifiedAt < $1.modifiedAt }) { ids.append(slot.id) }
        guard !ids.isEmpty else { return }
        _ = await engine.fetchAll(ids)
        if let u = UUID(uuidString: gameID), let e = remote.first(where: { $0.id == .auto(gameID) }), let t = e.thumbnail {
            let url = LibraryPaths.stateDir(u).appendingPathComponent("lastframe.jpg")
            if !FileManager.default.fileExists(atPath: url.path) { try? t.write(to: url, options: .atomic) }
        }
        refreshDerived()
    }

    // MARK: continuity
    /// Prepare a game to resume on this device: ROM + the newest auto state, then the caller presents the player.
    func prepareResume(gameID: String, waitForNewerThan: Date? = nil) async throws {
        guard let g = library?().first(where: { $0.id == gameID }) else { return }
        try await ensureROM(g)
        guard let engine else { return }
        if let want = waitForNewerThan {   // Handoff: the other device is uploading right now; give it a few seconds
            for _ in 0..<6 {
                await syncNow()
                if let e = await engine.remoteEntry(.auto(gameID)), e.modifiedAt >= want.addingTimeInterval(-1) { break }
                try? await Task.sleep(for: .seconds(2))
            }
        }
        if let e = await engine.remoteEntry(.auto(gameID)) {
            let have = try? local.read(.auto(gameID))
            if have == nil || have!.modifiedAt < e.modifiedAt { _ = await engine.fetchNow(.auto(gameID)) }
        }
        refreshDerived()
    }

    func resolve(_ c: ConflictRecord, keepAlt: Bool) {
        guard let engine else { return }
        Task { try? await engine.resolve(c.id, keepAlt ? .keepAlt : .keepPrimary); await syncNow() }
    }

    func sessionStarted(_ m: SyncHooks.Meta) { handoff.advertise(m) }
    func sessionEnded(_ m: SyncHooks.Meta) { handoff.stop(); syncSoon(delay: 1) }

    func handleHandoff(_ activity: NSUserActivity) {
        guard let g = activity.userInfo?["gameID"] as? String, let id = UUID(uuidString: g) else { return }
        let t = (activity.userInfo?["modifiedAt"] as? Double).map { Date(timeIntervalSince1970: $0) }
        Task { try? await prepareResume(gameID: g, waitForNewerThan: t); pendingLaunch = id }
    }

    // MARK: lifecycle: autosave on background/quit, then push
    private func observeLifecycle() {
        let nc = NotificationCenter.default
        #if os(iOS) || os(tvOS)
        nc.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.willBackground() } }
        nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.didForeground() } }
        nc.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { _ in SyncHooks.flushRunningSession() }
        #elseif os(macOS)
        nc.addObserver(forName: NSApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.willBackground() } }
        nc.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.didForeground() } }
        nc.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in SyncHooks.flushRunningSession() }
        #endif
    }

    private func willBackground() {
        SyncHooks.flushRunningSession()          // autosave + SRAM to disk right now
        SyncHooks.setBackgrounded(true)          // lets this pass upload the running game's files
        #if os(iOS) || os(tvOS)
        let bg = BGBox()
        bg.id = UIApplication.shared.beginBackgroundTask(withName: "parlor.sync") { UIApplication.shared.endBackgroundTask(bg.id) }
        Task { if let e = engine { await e.markDirty(.auto(SyncHooks.runningGameID ?? "")) }; await syncNow(); UIApplication.shared.endBackgroundTask(bg.id) }
        #else
        Task { await syncNow() }
        #endif
    }
    private func didForeground() { SyncHooks.setBackgrounded(false); refreshDerived(); syncSoon(delay: 0.5) }
}

/// NSUserActivity for Handoff (iPhone/iPad/Mac). tvOS has no Handoff; it resumes from the Continue shelf instead.
@MainActor
final class HandoffAdvertiser: NSObject, NSUserActivityDelegate {
    private var activity: NSUserActivity?
    private var meta: SyncHooks.Meta?
    func advertise(_ m: SyncHooks.Meta) {
        meta = m
        let a = NSUserActivity(activityType: SyncService.activityType)
        a.title = "Play \(m.title)"
        a.userInfo = ["gameID": m.gameID, "modifiedAt": Date().timeIntervalSince1970]
        a.requiredUserInfoKeys = ["gameID", "modifiedAt"]
        a.isEligibleForHandoff = true
        a.delegate = self
        a.becomeCurrent(); activity = a
    }
    func stop() { activity?.invalidate(); activity = nil; meta = nil }

    /// iOS asks right before handing off: write a fresh autosave and tell the receiver which version to wait for.
    nonisolated func userActivityWillSave(_ userActivity: NSUserActivity) {
        SyncHooks.flushRunningSession()
        userActivity.addUserInfoEntries(from: ["modifiedAt": Date().timeIntervalSince1970])
        Task { @MainActor in
            if let id = SyncHooks.runningGameID { SyncHooks.setBackgrounded(true); await SyncService.shared.engineMark(id) }
            await SyncService.shared.syncNow()
        }
    }
}

extension SyncService {
    func engineMark(_ gameID: String) async { await engine?.markDirty(.auto(gameID)); await engine?.markDirty(.sram(gameID)) }
}

#if os(iOS) || os(tvOS)
/// Holds the background-task id so the expiration handler and the task can share it without a captured `var`.
private final class BGBox: @unchecked Sendable { var id: UIBackgroundTaskIdentifier = .invalid }
#endif
