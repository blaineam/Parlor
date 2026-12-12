// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

struct SyncReport: Equatable, Sendable {
    var uploaded: [ItemID] = []
    var downloaded: [ItemID] = []
    var archived: [ItemID] = []      // a losing version was backed up
    var conflicts: [ConflictRecord] = []
    var deferred: [ItemID] = []      // game running; applied on next pass
    var cloudOnly: [ItemID] = []     // not downloaded yet (on demand)
    var failed: [ItemID: SyncError] = [:]
    var offline = false
    var pullError: SyncError?       // fetching remote changes failed (rate limit, transient)
}

/// One sync pass = fetch remote changes, three-way merge every known item, apply. Safe to run repeatedly;
/// interrupted passes resume because the ledger only advances after each item is fully applied.
actor SyncEngine {
    private let cloud: SyncBackend
    private let local: LocalStore
    private let deviceID: String
    private let deviceName: String
    private let ledgerURL: URL?
    private let sramPolicy: SRAMConflictPolicy
    private let now: @Sendable () -> Date
    /// Remote-only states beyond the newest N stay in the cloud until asked for (`fetchNow`); SRAM is always fetched.
    private let eagerStateLimit: Int
    private var forced: Set<String> = []
    private(set) var ledger: SyncLedger

    init(cloud: SyncBackend, local: LocalStore, deviceID: String, deviceName: String, ledgerURL: URL? = nil,
         sramPolicy: SRAMConflictPolicy = .keepBoth, eagerStateLimit: Int = .max, now: @escaping @Sendable () -> Date = { Date() }) {
        self.cloud = cloud; self.local = local; self.deviceID = deviceID; self.deviceName = deviceName
        self.ledgerURL = ledgerURL; self.sramPolicy = sramPolicy; self.now = now; self.eagerStateLimit = eagerStateLimit
        self.ledger = ledgerURL.map { SyncLedger.load(from: $0) } ?? SyncLedger()
    }

    /// Call after any local write so the change is queued (and survives relaunch) even with no connectivity.
    func markDirty(_ id: ItemID) { ledger.pending.insert(id.raw); persist() }

    /// Flagged conflicts, including ones detected on other devices (their alt copy arrived through sync).
    func conflicts() -> [ConflictRecord] {
        var out = ledger.conflicts
        for e in ledger.remote.values where e.id.isAlt {
            let g = e.id.gameID ?? ""
            if !out.contains(where: { $0.altID == e.id }) {
                out.append(ConflictRecord(id: .sram(g), altID: e.id, detectedAt: e.modifiedAt, summary: "Two devices changed this save. Both copies are kept."))
            }
        }
        return out
    }
    func remoteEntries() -> [SyncEntry] { Array(ledger.remote.values) }
    func pendingCount() -> Int { ledger.pending.count }

    private func persist() { if let u = ledgerURL { ledger.save(to: u) } }

    func sync() async -> SyncReport {
        var report = SyncReport()
        do { try await pullRemote() } catch let e as SyncError {
            if e == .offline || e == .notSignedIn { report.offline = true } else { report.pullError = e }
            // Still nothing is lost: pending stays queued for the next pass.
            return report
        } catch { report.offline = true; return report }

        var ids = Set(((try? local.ids()) ?? []).map(\.raw))
        ids.formUnion(ledger.remote.keys); ids.formUnion(ledger.pending)
        for raw in ids.sorted() {
            let id = ItemID(raw: raw)
            if id.isROM { continue }   // game-file manifests are RomSync's, not merged like saves
            if local.isActive(id) { report.deferred.append(id); continue }
            var attempts = 0
            while true {
                do { try await merge(id, into: &report); break }
                catch SyncError.conflict where attempts < 3 {
                    attempts += 1
                    do { try await pullRemote() } catch { report.failed[id] = (error as? SyncError) ?? .transient("\(error)"); break }
                } catch let e as SyncError {
                    report.failed[id] = e
                    if e == .offline { report.offline = true; persist(); return report }
                    break
                } catch { report.failed[id] = .transient("\(error)"); break }
            }
        }
        if report.failed.isEmpty { ledger.lastSuccess = now() }
        persist()
        return report
    }

    /// Retries the whole pass with backoff for retryable errors; `sleep` is injected so tests don't wait.
    func syncWithRetry(policy: RetryPolicy = RetryPolicy(), sleep: @Sendable (TimeInterval) async -> Void) async -> SyncReport {
        var attempt = 0
        while true {
            let r = await sync()
            let err: SyncError? = r.offline ? .offline : (r.pullError ?? r.failed.values.first(where: { $0.isRetryable }))
            guard let err, let d = policy.delay(attempt: attempt, error: err) else { return r }
            attempt += 1
            await sleep(d)
        }
    }

    private func wantsDownload(_ id: ItemID) -> Bool {
        guard id.kind.isState, !forced.contains(id.raw), eagerStateLimit != .max else { return true }
        let newest = ledger.remote.values.filter { $0.id.kind.isState }.sorted { $0.modifiedAt > $1.modifiedAt }.prefix(eagerStateLimit)
        return newest.contains { $0.id == id }
    }

    /// Download one item now regardless of the eager limit (resume on a new device, pause-menu slot). Returns false if offline/failed.
    func fetchNow(_ id: ItemID) async -> Bool {
        forced.insert(id.raw); defer { forced.remove(id.raw) }
        do { try await pullRemote() } catch { return false }
        var r = SyncReport()
        do { try await merge(id, into: &r) } catch { return false }
        return r.downloaded.contains(id) || (try? local.read(id)) != nil
    }

    /// Download several items now (one pull, then each merge), regardless of the eager limit. Used by "keep games downloaded"
    /// to make a game's newest saves local. Returns the ids that are now on this device. Offline: returns what is already there.
    func fetchAll(_ ids: [ItemID]) async -> [ItemID] {
        for i in ids { forced.insert(i.raw) }
        defer { for i in ids { forced.remove(i.raw) } }
        var got: [ItemID] = []
        let online: Bool = (try? await pullRemote()) != nil
        for id in ids {
            if online, !local.isActive(id) {
                var r = SyncReport()
                do { try await merge(id, into: &r) } catch { /* stays queued; next pass retries */ }
            }
            if (try? local.read(id)) != nil { got.append(id) }
        }
        return got
    }

    // MARK: running-game upload and handover (seamless hand-off)

    enum PushOutcome: Equatable, Sendable {
        case pushed, unchanged
        case remoteAhead            // another device wrote and this one has nothing newer: nothing to send
        case diverged               // both changed and the caller may not overwrite (the other device owns the game)
        case offline
        case failed(SyncError)
    }

    /// Upload one item of the game that is RUNNING on this device, without touching the local file (the normal pass defers
    /// the running game's items so nothing is swapped under the core). Upload only: a download is never applied here.
    /// - `allowOverwrite`: asked with the cloud's current entry once it is known; true when this device owns the game (its session is the
    ///   newest, see `HandoverPolicy`). If the cloud holds a
    ///   different version, that version is saved to Backups first, then replaced. Without it a different cloud version
    ///   stops the upload (`.diverged`) so two devices never keep overwriting each other.
    func pushRunning(_ id: ItemID, allowOverwrite: @Sendable (SyncEntry?) -> Bool) async -> PushOutcome {
        guard let l = try? local.read(id) else { return .unchanged }
        let h = Hashing.sha256Hex(l.data)
        var attempts = 0
        while true {
            do { try await pullRemote() } catch let e as SyncError { return (e == .offline || e == .notSignedIn) ? .offline : .failed(e) } catch { return .offline }
            let r = ledger.remote[id.raw]
            if r?.hash == h { ledger.base[id.raw] = h; ledger.pending.remove(id.raw); persist(); return .unchanged }
            if let r, r.hash != ledger.base[id.raw] {
                if h == ledger.base[id.raw] { return .remoteAhead }
                guard allowOverwrite(r) else { return .diverged }
                do {
                    let rd = try await cloud.download(id)
                    try local.backup(id, data: rd, entry: r, reason: "replaced-by-running-session")
                } catch let e as SyncError { return e == .offline ? .offline : .failed(e) } catch { return .failed(.transient("\(error)")) }
            }
            do { try await pushLocal(id, l, expectedTag: r?.remoteTag); persist(); return .pushed }
            catch SyncError.conflict where attempts < 3 { attempts += 1; continue }
            catch let e as SyncError { return e == .offline ? .offline : .failed(e) }
            catch { return .failed(.transient("\(error)")) }
        }
    }

    /// This device yielded the game to another one: make the cloud's version the local one, with the local version saved to
    /// Backups first (the loser is never lost). Used for the auto state; returns false when it could not be done (offline).
    func adoptRemote(_ id: ItemID) async -> Bool {
        do { try await pullRemote() } catch { return false }
        guard let r = ledger.remote[id.raw] else { return false }
        do {
            if let l = try local.read(id), Hashing.sha256Hex(l.data) != r.hash { try local.backup(id, data: l.data, entry: l.meta, reason: "yielded-to-other-device") }
            try await pull(id, r); persist(); return true
        } catch { return false }
    }

    /// True when the cloud holds an item for `id` (known from cached metadata, works offline).
    func remoteEntry(_ id: ItemID) -> SyncEntry? { ledger.remote[id.raw] }

    private func pullRemote() async throws {
        let ch = try await cloud.fetchChanges(since: ledger.token)
        if ch.reset { ledger.remote = [:] }
        for e in ch.entries { ledger.remote[e.id.raw] = e }
        // A remote deletion never deletes local data; the item just becomes "local only" and re-uploads.
        for d in ch.deleted {
            ledger.remote[d.raw] = nil
            if d.isAlt {   // conflict resolved on another device: retire our alt copy (backed up first)
                if let l = try? local.read(d) { try? local.backup(d, data: l.data, entry: nil, reason: "alt-resolved-elsewhere") }
                try? local.remove(d); ledger.base[d.raw] = nil; ledger.pending.remove(d.raw)
                ledger.conflicts.removeAll { $0.altID == d }
            }
        }
        ledger.token = ch.newToken ?? ledger.token
        persist()
    }

    private func merge(_ id: ItemID, into report: inout SyncReport) async throws {
        let l = try local.read(id)
        let localHash = l.map { Hashing.sha256Hex($0.data) }
        let remoteEntry = ledger.remote[id.raw]
        let base = ledger.base[id.raw]
        let kind: ItemKind = id.isAlt ? .state(slot: -1) : id.kind
        let lSide = l.map { Side(hash: localHash!, modifiedAt: $0.modifiedAt, deviceID: deviceID, blank: kind == .sram && Hashing.isBlank($0.data)) }
        let rSide = remoteEntry.map { Side(hash: $0.hash, modifiedAt: $0.modifiedAt, deviceID: $0.deviceID, blank: false) }
        let action = MergePlanner.decide(kind: kind, local: lSide, remote: rSide, base: base, sramPolicy: sramPolicy)

        switch action {
        case .none:
            if let h = localHash ?? remoteEntry?.hash { ledger.base[id.raw] = h }
            ledger.pending.remove(id.raw)
        case .upload:
            try await pushLocal(id, l!, expectedTag: remoteEntry?.remoteTag)
            report.uploaded.append(id)
        case .download:
            if l == nil, !wantsDownload(id) { report.cloudOnly.append(id); return }
            if let l, localHash != base { try local.backup(id, data: l.data, entry: nil, reason: "replaced-by-download") ; report.archived.append(id) }
            try await pull(id, remoteEntry!)
            report.downloaded.append(id)
        case .takeNewer(let up, let archive):
            if up {
                if archive, let r = remoteEntry {
                    let rd = try await cloud.download(id)
                    try local.backup(id, data: rd, entry: r, reason: "lost-last-writer-wins"); report.archived.append(id)
                }
                try await pushLocal(id, l!, expectedTag: remoteEntry?.remoteTag)
                report.uploaded.append(id)
            } else {
                if archive, let l { try local.backup(id, data: l.data, entry: nil, reason: "lost-last-writer-wins"); report.archived.append(id) }
                try await pull(id, remoteEntry!)
                report.downloaded.append(id)
            }
        case .keepBoth(let newerIsLocal):
            guard let l, let r = remoteEntry else { return }
            let alt = ItemID.sramAlt(id.gameID ?? "")
            let remoteData = try await cloud.download(id)
            let older = newerIsLocal ? remoteData : l.data
            let olderEntry = newerIsLocal ? r : Self.entry(id: alt, data: l.data, at: l.modifiedAt, device: (deviceID, deviceName), like: r)
            // Preserve the older copy as the alt item (local file + cloud) before touching the primary.
            var altEntry = olderEntry; altEntry.id = alt; altEntry.hash = Hashing.sha256Hex(older); altEntry.remoteTag = ledger.remote[alt.raw]?.remoteTag
            try local.write(alt, data: older, entry: altEntry)
            let altUp = try await cloud.upload(altEntry, data: older, expectedTag: altEntry.remoteTag)
            ledger.remote[alt.raw] = altUp; ledger.base[alt.raw] = altEntry.hash
            if newerIsLocal {
                try await pushLocal(id, l, expectedTag: r.remoteTag)
            } else {
                try local.write(id, data: remoteData, entry: r); ledger.base[id.raw] = r.hash; ledger.pending.remove(id.raw)
            }
            let c = ConflictRecord(id: id, altID: alt, detectedAt: now(), summary: "Two devices changed this save. Both copies are kept; choose which to continue with.")
            ledger.conflicts.removeAll { $0.id == id }; ledger.conflicts.append(c)
            report.conflicts.append(c); report.uploaded.append(alt); report.archived.append(alt)
        }
        persist()
    }

    private func pushLocal(_ id: ItemID, _ l: (data: Data, modifiedAt: Date, meta: SyncEntry?), expectedTag: String?) async throws {
        var e = l.meta ?? SyncEntry(id: id, hash: "", size: 0, modifiedAt: l.modifiedAt, deviceID: deviceID, deviceName: deviceName)
        e.id = id; e.hash = Hashing.sha256Hex(l.data); e.size = l.data.count; e.modifiedAt = l.modifiedAt
        e.deviceID = deviceID; e.deviceName = deviceName
        let up = try await cloud.upload(e, data: l.data, expectedTag: expectedTag)
        ledger.remote[id.raw] = up; ledger.base[id.raw] = e.hash; ledger.pending.remove(id.raw)
    }

    private func pull(_ id: ItemID, _ r: SyncEntry) async throws {
        let d = try await cloud.download(id)
        guard Hashing.sha256Hex(d) == r.hash else { throw SyncError.transient("hash mismatch for \(id)") }   // never write a torn download
        try local.write(id, data: d, entry: r)
        ledger.base[id.raw] = r.hash; ledger.pending.remove(id.raw)
    }

    private static func entry(id: ItemID, data: Data, at: Date, device: (String, String), like r: SyncEntry) -> SyncEntry {
        var e = r; e.id = id; e.hash = Hashing.sha256Hex(data); e.size = data.count; e.modifiedAt = at
        e.deviceID = device.0; e.deviceName = device.1; e.remoteTag = nil; return e
    }

    enum Resolution { case keepPrimary, keepAlt }

    /// User picked a side for a flagged SRAM conflict. The discarded side is still backed up locally.
    func resolve(_ id: ItemID, _ choice: Resolution) async throws {
        guard let c = conflicts().first(where: { $0.id == id }), let alt = c.altID else { return }
        if let p = try local.read(id), let a = try local.read(alt) {
            if choice == .keepAlt {
                try local.backup(id, data: p.data, entry: nil, reason: "conflict-discarded-primary")
                var e = a.meta ?? SyncEntry(id: id, hash: "", size: 0, modifiedAt: now(), deviceID: deviceID, deviceName: deviceName)
                e.id = id; e.modifiedAt = now()
                try local.write(id, data: a.data, entry: e)
                try await pushLocal(id, (a.data, now(), e), expectedTag: ledger.remote[id.raw]?.remoteTag)
            } else {
                try local.backup(alt, data: a.data, entry: nil, reason: "conflict-discarded-alt")
            }
        }
        try? local.remove(alt); try? await cloud.delete(alt)
        ledger.remote[alt.raw] = nil; ledger.base[alt.raw] = nil
        ledger.conflicts.removeAll { $0.id == id }
        persist()
    }
}
