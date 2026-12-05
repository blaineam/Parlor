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
    /// Disc games live in their own folder under ROMs/ (`<folder>/<main file>`); the whole folder is what syncs.
    var folderName: String? {
        if !romFolder.isEmpty { return romFolder }
        return fileName.contains("/") ? fileName.split(separator: "/").first.map(String.init) : nil
    }
    /// What gets uploaded and downloaded: the disc folder, or the single file.
    var romPayloadURL: URL { folderName.map { LibraryPaths.roms.appendingPathComponent($0, isDirectory: true) } ?? LibraryPaths.roms.appendingPathComponent(fileName) }
}

/// What this device knows about a game's file. `uploading`/`uploadFailed` are this device sending it; `waitingForUpload`/
/// `remoteUploadFailed` are another device sending it (read from the cloud entry); `failed` is a download error.
enum RomState: Equatable {
    case local, cloudOnly, downloading(Double), uploading(Double), failed(String)
    case uploadFailed(String)
    case waitingForUpload(Double, device: String)
    case remoteUploadFailed(String, device: String)
}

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
    private(set) var cloudROMs: Set<String> = []   // the game file is fully in iCloud
    /// Game files another device is still uploading, or failed to upload (not downloadable yet).
    private(set) var cloudPending: [String: (state: RomRemote, device: String)] = [:]
    /// Size in bytes of each game file the cloud holds (from the ROM manifest entry), for download size accounting.
    /// Save states each game has in iCloud (every slot, not only the newest), for the pause menu.
    private(set) var cloudSlots: [String: [CloudSlot]] = [:]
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
        let roms = remote.filter { $0.id.isROM }
        cloudROMs = Set(roms.filter { RomRemote.parse($0) == .ready }.compactMap { $0.id.gameID })
        cloudPending = Dictionary(roms.compactMap { e in RomRemote.parse(e) == .ready ? nil : e.id.gameID.map { ($0, (RomRemote.parse(e), e.deviceName)) } }, uniquingKeysWith: { a, _ in a })
        cloudROMSizes = Dictionary(roms.filter { RomRemote.parse($0) == .ready }.compactMap { e in e.id.gameID.map { ($0, Int64(e.size)) } }, uniquingKeysWith: { a, _ in a })
        var slots: [String: [CloudSlot]] = [:]
        for e in remote { if let g = e.id.gameID, !e.id.isROM, !e.id.isAlt, case .state(let n) = e.id.kind, !e.id.raw.hasSuffix(".auto"), n >= 0 { slots[g, default: []].append(CloudSlot(slot: n, deviceName: e.deviceName, modifiedAt: e.modifiedAt, size: e.size, coreTag: e.coreTag)) } }
        cloudSlots = slots.mapValues { $0.sorted { $0.slot < $1.slot } }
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
            for g in games where g.hasContent {
                if let s = romStates[g.id], Self.isBusy(s) { continue }
                if case .uploadFailed? = romStates[g.id], g.romPresent { continue }   // stays until a retry succeeds
                if g.romPresent { romStates[g.id] = .local }
                else if cloudROMs.contains(g.id) { romStates[g.id] = .cloudOnly }
                else if let p = cloudPending[g.id] {
                    switch p.state {
                    case .uploading(let f): romStates[g.id] = .waitingForUpload(f, device: p.device)
                    case .failed(let m): romStates[g.id] = .remoteUploadFailed(m, device: p.device)
                    case .ready: romStates[g.id] = .cloudOnly
                    }
                } else { romStates[g.id] = .failed("Not in iCloud") }
            }
        }
    }
    private static func isBusy(_ s: RomState) -> Bool { switch s { case .downloading, .uploading: true; default: false } }

    // MARK: ROMs
    private var romSync: RomSync? { cloud.map { RomSync(cloud: $0, deviceID: SyncConfig.deviceID, deviceName: SyncConfig.deviceName) } }
    private func staging(_ id: String) -> URL { LibraryPaths.dir("SyncStaging").appendingPathComponent(id, isDirectory: true) }

    private var uploading = false
    private var uploadRetryAfter: [String: Date] = [:]
    nonisolated static func freeBytes(at url: URL) -> Int64? {
        var u = url
        while !FileManager.default.fileExists(atPath: u.path), u.pathComponents.count > 1 { u = u.deletingLastPathComponent() }
        #if os(tvOS)
        let v = try? u.resourceValues(forKeys: [.volumeAvailableCapacityKey])   // the "important usage" key does not exist on tvOS
        return v?.volumeAvailableCapacity.map(Int64.init)
        #else
        let v = try? u.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        if let n = v?.volumeAvailableCapacityForImportantUsage, n > 0 { return n }
        return v?.volumeAvailableCapacity.map(Int64.init)
        #endif
    }
    private func makeRomSync() -> RomSync? {
        guard var rs = romSync else { return nil }
        rs.freeBytes = { Self.freeBytes(at: $0) }
        return rs
    }

    /// Uploads game files the cloud doesn't have yet: single files and whole disc folders (cue + bins, m3u sets, PSP/PS1
    /// images in their folder), one at a time; skipped on cellular/Low Data unless allowed. A failure is recorded per game
    /// (shown on the tile and detail page with Retry, and published to the other devices); it never stops the other games.
    private func transferROMs(force: Set<String> = []) async {
        guard SyncConfig.syncROMs, let rs = makeRomSync(), online, !expensive || SyncConfig.allowCellular, !uploading else { return }
        uploading = true; defer { uploading = false }
        for g in library?() ?? [] where g.hasContent && g.romPresent && !cloudROMs.contains(g.id) {
            if !force.contains(g.id), let t = uploadRetryAfter[g.id], t > Date() { continue }
            let id = g.id, url = g.romPayloadURL
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            romStates[id] = .uploading(0)
            do {
                try await rs.upload(gameID: id, file: url, fileName: g.fileName, staging: staging(id), progress: { p in Task { @MainActor in if case .uploading = self.romStates[id] { self.romStates[id] = .uploading(p) } } })
                cloudROMs.insert(id); cloudPending[id] = nil; romStates[id] = .local; uploadRetryAfter[id] = nil
            } catch is CancellationError { romStates[id] = .local; return }
            catch {
                if let e = error as? SyncError, e == .offline { romStates[id] = .local; return }
                romStates[id] = .uploadFailed(RomSync.describe(error))
                // Quota does not fix itself: wait longer. Others retry on a later pass.
                uploadRetryAfter[id] = Date().addingTimeInterval((error as? SyncError) == .quotaExceeded ? 3600 : 600)
                if (error as? SyncError) == .quotaExceeded { return }
            }
        }
    }

    /// "Retry" on a game whose upload failed.
    func retryUpload(_ id: String) {
        uploadRetryAfter[id] = nil
        Task { if case .uploadFailed? = romStates[id] { romStates[id] = .local }; await transferROMs(force: [id]); refreshDerived() }
    }

    /// Make sure the game file (single file or whole disc folder) is on this device, downloading it on demand. Safe to call
    /// when it is already there, and when the same game is already downloading (the opener and "keep games downloaded" share one transfer).
    /// Throws a readable error: not uploaded yet / upload failed on the other device / not in iCloud / no free space.
    func ensureROM(_ g: GameInfo) async throws {
        guard g.hasContent, !g.romPresent else { return }
        if let t = romTasks[g.id] { try await t.value; return }
        guard let rs = makeRomSync() else { throw SyncError.notSignedIn }
        romStates[g.id] = .downloading(0)
        let id = g.id, dest = g.romPayloadURL, stage = staging(g.id)
        let t = Task { @MainActor in
            try await rs.download(gameID: id, destination: dest, staging: stage,
                                  progress: { p in Task { @MainActor in if case .downloading = self.romStates[id] { self.romStates[id] = .downloading(p) } } })
        }
        romTasks[id] = t
        defer { romTasks[id] = nil }
        do { try await t.value; romStates[id] = .local; cloudROMs.insert(id) }
        catch {
            romStates[id] = .cloudOnly
            if case RomSyncError.missingManifest = error { romStates[id] = .failed("Not in iCloud"); throw error }
            if case RomSyncError.notUploaded = error {
                let who = cloudPending[id]?.device ?? ""
                let dev = who.isEmpty ? "the other device" : who
                if case .failed(let m)? = cloudPending[id]?.state { romStates[id] = .remoteUploadFailed(m, device: who); throw RomSyncError.notUploaded("The upload failed on \(dev): \(m). Open Parlor there and tap Retry.") }
                romStates[id] = .waitingForUpload(0, device: who)
                throw RomSyncError.notUploaded("Waiting for \(dev) to finish uploading this game.")
            }
            throw error
        }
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

    /// Bring a game's cloud saves (battery save + auto-resume state) onto this device and WAIT for them before the core starts,
    /// then leave a one-line notice for the player when a cloud save exists but cannot be applied. Bounded: a poor connection
    /// delays play by a few seconds at most. Slots are not fetched here; they download when picked in the pause menu.
    func prepareSaves(_ g: GameInfo) async {
        guard let engine, online, g.hasContent else { SyncHooks.setLaunchNotice(nil, for: g.id); return }
        _ = await Race<Bool>().first(of: { _ = await engine.fetchAll([]); return true }, timeout: 6)   // learn what the cloud holds (a fresh device's ledger is empty)
        let remote = await engine.remoteEntries().filter { $0.id.gameID == g.id }
        let r = await SavePrep.run(gameID: g.id, remote: remote, coreTag: g.coreTag, timeout: 12) { await engine.fetchAll($0) }
        SyncHooks.setLaunchNotice(r.notice, for: g.id)
        if let u = UUID(uuidString: g.id), let e = remote.first(where: { $0.id == .auto(g.id) }), let t = e.thumbnail {
            let url = LibraryPaths.stateDir(u).appendingPathComponent("lastframe.jpg")
            if !FileManager.default.fileExists(atPath: url.path) { try? t.write(to: url, options: .atomic) }
        }
        await refreshAfterPass()
    }

    /// Download one save-state slot on demand (pause menu). Returns nil on success, else why it could not be fetched.
    func fetchSlot(gameID: String, slot: Int, coreTag: String) async -> String? {
        guard let engine else { return "Sync is off." }
        guard online else { return "You're offline. Connect to download this slot." }
        let id = ItemID.slot(gameID, slot)
        _ = await engine.fetchNow(id)
        guard (try? local.read(id)) != nil else { return "Couldn't download slot \(slot) from iCloud. Try again." }
        if let e = await engine.remoteEntry(id), let why = SavePrep.incompatibility(stored: e.coreTag, current: coreTag, device: e.deviceName) { return why }
        return nil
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
