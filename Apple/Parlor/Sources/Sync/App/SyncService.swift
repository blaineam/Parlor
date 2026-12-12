// SPDX-License-Identifier: AGPL-3.0-or-later
import CloudKit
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

/// Shown while this device is picking a game up from another one (Handoff, the Continue shelf, the "Continue on this device" card).
struct HandoffProgress: Equatable {
    var gameID: String
    var title: String
    var device: String
    var stage: HandoffStage
}

/// Shown over the player when another device took this game over: this one paused and stopped saving.
struct HandoverNotice: Equatable {
    var gameID: String
    var title: String
    var deviceName: String
    var at: Date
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
    /// Another device has a newer state of a game and the app is open here: a card offers to continue it on this device.
    private(set) var offer: ContinueOffer?
    private var dismissedOffers: [String: Date] = [:]
    /// This device is picking a game up (progress card). nil when nothing is being picked up.
    private(set) var handoff: HandoffProgress?
    /// This device gave its running game to another one (shown over the player).
    private(set) var handover: HandoverNotice?
    /// Push registration state, for Settings and the log.
    private(set) var pushStatus: PushStatus = .unknown
    enum PushStatus: Equatable { case unknown, registered, failed(String), unavailable }

    private var engine: SyncEngine?
    private var cloud: SyncBackend?
    private var library: (@MainActor () -> [GameInfo])?
    private var dedupe: (@MainActor () -> Void)?
    private var running = false
    private var debounce: Task<Void, Never>?
    private let monitor = NWPathMonitor()
    private(set) var online = true
    private(set) var expensive = false
    private let advertiser = HandoffAdvertiser()
    private var gate = PushGate()
    private var lastRunningUpload: Date?
    private var runTicker: Task<Void, Never>?
    private var handoffTask: Task<Void, Never>?
    private var lastSeenAuto: [String: String] = [:]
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
        // Push is the fast path; where it is unconfirmed (Apple TV, a refused registration) the app polls while it is open and idle.
        Task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(30)); self.pollIfPushUnconfirmed() } }
        NotificationCenter.default.addObserver(forName: .CKAccountChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { UserDefaults.standard.removeObject(forKey: Self.pushVerifiedKey); self?.rebuild(); self?.syncSoon(delay: 1) }
        }
    }

    // MARK: push (silent CloudKit notifications)
    static let pushVerifiedKey = "sync.pushVerifiedAt"
    private var pushSeen = false

    /// Ask the system for silent pushes and make sure our zone subscription exists. Safe to call often (verified at most daily).
    private func registerPush() {
        guard let ck = cloud as? CKCloudStore else { pushStatus = .unavailable; return }
        PushRegistration.register()
        let last = UserDefaults.standard.object(forKey: Self.pushVerifiedKey) as? Date
        guard SubscriptionPolicy.shouldVerify(lastVerified: last, now: Date()) else { if pushStatus == .unknown { pushStatus = .registered }; return }
        Task {
            if let why = await ck.ensureSubscription() { pushStatus = .failed(why) }
            else { pushStatus = .registered; UserDefaults.standard.set(Date(), forKey: Self.pushVerifiedKey) }
        }
    }

    /// Whether the app should poll: push has not been seen on this device and nothing is playing.
    private func pollIfPushUnconfirmed() {
        guard engine != nil, online, SyncHooks.runningGameID == nil else { return }
        #if os(tvOS)
        let confirmed = pushSeen
        #else
        let confirmed = pushSeen && pushStatus == .registered
        #endif
        if !confirmed { syncSoon(delay: 0) }
    }

    /// A silent push from our subscription arrived (any platform). Coalesces bursts into one pass and returns when it is done,
    /// so the system's background-fetch completion handler is not called early. Never throws; at most ~25 s.
    func receivedPush() async {
        pushSeen = true
        guard engine != nil else { return }
        switch gate.received(at: Date(), passRunning: running) {
        case .runIn(let d):
            try? await Task.sleep(for: .seconds(d)); gate.started(); await syncNow()
        case .coalesced, .afterCurrent:
            try? await Task.sleep(for: .seconds(1))
            for _ in 0..<25 where running { try? await Task.sleep(for: .seconds(1)) }
        }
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
        registerPush()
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
        await afterPass()
        if gate.finished(at: Date()) { await receivedPush() }
    }

    /// After every pass: fetch what a newer remote state needs ahead of time, and let go of a game another device took over.
    private func afterPass() async {
        guard let engine, status == .idle else { return }
        let remote = await engine.remoteEntries()
        let autos = remote.filter { $0.id.kind == .autoState && !$0.id.isAlt }
        let changed = autos.filter { lastSeenAuto[$0.id.raw] != $0.hash }
        for e in autos { lastSeenAuto[e.id.raw] = e.hash }
        if !changed.isEmpty {
            let games = libraryGames
            let kept = KeepService.shared
            let locals = await Task.detached { FileLocalStore.shared.autoSummaries() }.value
            let plan = PrefetchPlanner.plan(
                changed: changed, thisDevice: SyncConfig.deviceID,
                games: games.map { .init(id: $0.id, coreTag: $0.coreTag, romPresent: $0.romPresent, romInCloud: cloudROMs.contains($0.id), kept: kept.isKept($0.id), hasContent: $0.hasContent) },
                localAutoAt: Dictionary(locals.map { ($0.gameID, $0.modifiedAt) }, uniquingKeysWith: max),
                runningGameID: SyncHooks.runningGameID, net: netState, allowCellular: SyncConfig.allowCellular)
            if !plan.isEmpty {
                _ = await engine.fetchAll(plan.states)
                for id in Set(plan.states.compactMap(\.gameID)) { await seedLastFrame(id) }   // the shelf and the Top Shelf show the other device's last picture
                for id in plan.roms { if let g = games.first(where: { $0.id == id }) { Task { try? await self.ensureROM(g) } } }
                refreshDerived()
            }
        }
        await checkHandover()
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
            offer = ContinueOfferPolicy.evaluate(points: resumePoints, runningGameID: SyncHooks.runningGameID, dismissed: dismissedOffers, now: Date())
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

    /// Put the auto state's synced thumbnail where the "last frame" cover lives, when this device has none yet.
    private func seedLastFrame(_ gameID: String) async {
        guard let engine, let u = UUID(uuidString: gameID), let t = await engine.remoteEntry(.auto(gameID))?.thumbnail else { return }
        let url = LibraryPaths.stateDir(u).appendingPathComponent("lastframe.jpg")
        if !FileManager.default.fileExists(atPath: url.path) { try? t.write(to: url, options: .atomic) }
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
    /// `waitForNewerThan`: the version the sending device announced (Handoff); we wait for it a few seconds. Progress is published in `handoff`
    /// for the "Picking up ..." card, and throws CancellationError when the player taps Cancel.
    func prepareResume(gameID: String, waitForNewerThan: Date? = nil, device: String = "") async throws {
        guard let g = library?().first(where: { $0.id == gameID }) else { return }
        handoff = HandoffProgress(gameID: gameID, title: g.title, device: device, stage: .checking)
        defer { handoff = nil }
        func stage(_ s: HandoffStage) { if handoff?.gameID == gameID { handoff?.stage = s } }
        // The game file and the sender's last autosave arrive in parallel; the first is bounded by the network, the second by the sender.
        if !g.romPresent { stage(.gameFile) }
        async let rom: Void = ensureROM(g)
        var arrived = true
        if let engine {
            let out = await HandoffWait.run(want: waitForNewerThan,
                remoteModifiedAt: { await engine.remoteEntry(.auto(gameID))?.modifiedAt },
                refresh: { await self.syncNow() },
                report: { s in if case .checking = s, !g.romPresent { return }; stage(s) },
                sleep: { try? await Task.sleep(for: .seconds($0)) })
            arrived = out.arrived
        }
        try await rom
        try Task.checkCancellation()
        guard let engine else { return }
        stage(.state)
        if let e = await engine.remoteEntry(.auto(gameID)) {
            let have = try? local.read(.auto(gameID))
            if have == nil || have!.modifiedAt < e.modifiedAt { _ = await engine.fetchNow(.auto(gameID)) }
        }
        if !arrived {
            let who = device.isEmpty ? "the other device" : device
            SyncHooks.setLaunchNotice("The newest save from \(who) hadn't arrived yet, so the game starts from what is on this device.", for: gameID)
            stage(.usedOlder(who))
        } else { stage(.ready) }
        try Task.checkCancellation()
        refreshDerived()
    }

    /// Cancel on the "Picking up ..." card.
    func cancelHandoff() { handoffTask?.cancel(); if let id = handoff?.gameID { cancelROM(id) }; handoff = nil }

    /// Start picking a game up (Continue shelf, the offer card): shows progress, then asks the library to open it.
    func pickUp(gameID: String, device: String, then open: @escaping @MainActor () -> Void) {
        handoffTask?.cancel()
        handoffTask = Task {
            do { try await prepareResume(gameID: gameID, device: device); if !Task.isCancelled { open() } }
            catch is CancellationError { }
            catch { SyncHooks.setLaunchNotice("Couldn't fetch the latest save. Starting from what's on this device.", for: gameID); open() }
        }
    }

    func dismissOffer() { if let o = offer { dismissedOffers[o.gameID] = o.modifiedAt; offer = nil } }

    func resolve(_ c: ConflictRecord, keepAlt: Bool) {
        guard let engine else { return }
        Task { try? await engine.resolve(c.id, keepAlt ? .keepAlt : .keepPrimary); await syncNow() }
    }

    func sessionStarted(_ m: SyncHooks.Meta) {
        advertiser.advertise(m)
        offer = nil; handover = nil; lastRunningUpload = nil
        runTicker?.cancel()
        // While a game runs: every 5 s ask the cadence whether the autosave is due in the cloud, and whether another device took the game over.
        runTicker = Task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(5)); await self.runningTick() } }
    }
    func sessionEnded(_ m: SyncHooks.Meta) {
        advertiser.stop(); runTicker?.cancel(); runTicker = nil
        handover = nil
        Task { await uploadRunning(.stopped, gameID: m.gameID); syncSoon(delay: 1) }
    }

    func handleHandoff(_ activity: NSUserActivity) {
        guard let g = activity.userInfo?["gameID"] as? String, let id = UUID(uuidString: g) else { return }
        let t = (activity.userInfo?["modifiedAt"] as? Double).map { Date(timeIntervalSince1970: $0) }
        let from = activity.userInfo?["deviceName"] as? String ?? ""
        handoffTask?.cancel()
        handoffTask = Task {
            do { try await prepareResume(gameID: g, waitForNewerThan: t, device: from); if !Task.isCancelled { pendingLaunch = id } }
            catch is CancellationError { }
            catch { pendingLaunch = id }
        }
    }

    // MARK: the running game: prompt upload and handover

    private func runningTick() async {
        guard let gid = SyncHooks.runningGameID, !SyncHooks.isYielded, !SyncHooks.isPaused else { return }
        await uploadRunning(.tick, gameID: gid)
        await checkHandover()
    }

    private func autoStateBytes(_ gameID: String) -> Int {
        guard let u = UUID(uuidString: gameID) else { return 0 }
        let url = LibraryPaths.stateDir(u).appendingPathComponent("auto.state")
        return ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.intValue ?? 0
    }

    /// Flush (for the timer) and send the running game's autosave when the cadence says it is time. Called on the timer, on pause,
    /// when the app leaves the foreground, when the game stops, right before a Handoff and right after this device took a game over.
    func uploadRunning(_ trigger: UploadCadence.Trigger, gameID: String? = nil) async {
        guard let engine, let gid = gameID ?? SyncHooks.runningGameID else { return }
        let wrote = SyncHooks.lastWriteAt ?? .distantPast
        let dirty = trigger == .tick ? true : wrote > (lastRunningUpload ?? .distantPast)
        let input = UploadCadence.Input(trigger: trigger, now: Date(), lastUploadAt: lastRunningUpload, dirty: dirty, stateBytes: autoStateBytes(gid),
                                        net: netState, allowCellular: SyncConfig.allowCellular, syncEnabled: true, yielded: SyncHooks.isYielded)
        guard UploadCadence().decide(input) == .upload else { return }
        if trigger == .tick { SyncHooks.flushRunningSession() }
        lastRunningUpload = Date()
        let epoch = SyncHooks.sessionStart ?? Date()
        let claimed = SyncHooks.claimedAt
        let me = SyncConfig.deviceID
        let lastWrite = SyncHooks.lastWriteAt
        let outcome = await engine.pushRunning(.auto(gid)) { remote in
            HandoverPolicy.evaluate(HandoverContext(thisDevice: me, sessionStartedAt: epoch, lastLocalWriteAt: lastWrite, claimedAt: claimed), remoteAuto: remote) == .continueHere
        }
        if outcome == .pushed || outcome == .unchanged { _ = await engine.pushRunning(.sram(gid)) { _ in false } }   // a diverged battery save is left to the normal keep-both pass
        if outcome == .offline { lastRunningUpload = nil }
        refreshDerived()
    }

    /// If another device's session is newer than this one's, give the game up: stop writing, pause, make the cloud's state the local one
    /// (this device's own is saved to Backups first) and say so over the player.
    func checkHandover() async {
        guard let engine, let gid = SyncHooks.runningGameID, !SyncHooks.isYielded, let start = SyncHooks.sessionStart else { return }
        let entry = await engine.remoteEntry(.auto(gid))
        let ctx = HandoverContext(thisDevice: SyncConfig.deviceID, sessionStartedAt: start, lastLocalWriteAt: SyncHooks.lastWriteAt, claimedAt: SyncHooks.claimedAt)
        guard case .yield(_, let name, let at) = HandoverPolicy.evaluate(ctx, remoteAuto: entry) else { return }
        SyncHooks.setYielded(true)          // first: from here this device writes no autosave
        SyncHooks.pauseRunningSession()
        _ = await engine.adoptRemote(.auto(gid))
        let title = library?().first(where: { $0.id == gid })?.title ?? ""
        handover = HandoverNotice(gameID: gid, title: title, deviceName: name, at: at)
    }

    /// "Play here instead": this device takes the game back. The cloud's version is saved to Backups first, then this device's session
    /// becomes the newest one and the other device lets go in turn.
    func playHereInstead() {
        guard let h = handover, let engine else { return }
        if let cur = try? local.read(.auto(h.gameID)) { try? local.backup(.auto(h.gameID), data: cur.data, entry: cur.meta, reason: "replaced-by-claim") }
        SyncHooks.claim()
        handover = nil
        Task { await engine.markDirty(.auto(h.gameID)); SyncHooks.flushRunningSession(); lastRunningUpload = nil; await uploadRunning(.claimed, gameID: h.gameID) }
    }
    /// "Close this game" on the handover card.
    func acknowledgeHandover() { handover = nil }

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
        #if os(iOS) || os(tvOS)
        let bg = BGBox()
        bg.id = UIApplication.shared.beginBackgroundTask(withName: "parlor.sync") { UIApplication.shared.endBackgroundTask(bg.id) }
        Task { await finishForBackground(); UIApplication.shared.endBackgroundTask(bg.id) }
        #else
        Task { await finishForBackground() }
        #endif
    }
    /// Leaving the foreground: send the autosave, check nobody took the game over, then let the pass include the running game's files.
    private func finishForBackground() async {
        await uploadRunning(.backgrounded)
        await checkHandover()
        if !SyncHooks.isYielded { SyncHooks.setBackgrounded(true) }
        await syncNow()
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
        a.userInfo = ["gameID": m.gameID, "modifiedAt": Date().timeIntervalSince1970, "deviceName": SyncConfig.deviceName]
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
            if let id = SyncHooks.runningGameID { await SyncService.shared.engineMark(id) }
            await SyncService.shared.uploadRunning(.handoffRequested)
            await SyncService.shared.syncNow()
        }
    }
}

extension SyncService {
    func engineMark(_ gameID: String) async { guard !SyncHooks.isYielded else { return }; await engine?.markDirty(.auto(gameID)); await engine?.markDirty(.sram(gameID)) }
}

#if os(iOS) || os(tvOS)
/// Holds the background-task id so the expiration handler and the task can share it without a captured `var`.
private final class BGBox: @unchecked Sendable { var id: UIBackgroundTaskIdentifier = .invalid }
#endif
