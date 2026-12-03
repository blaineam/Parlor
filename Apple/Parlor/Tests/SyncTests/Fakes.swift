// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
@testable import ParlorSyncCore

/// In-memory stand-in for the CloudKit private database zone, shared by several simulated devices.
final class FakeCloud: @unchecked Sendable {
    private let lock = NSLock()
    var items: [String: (entry: SyncEntry, data: Data)] = [:]
    var parts: [String: Data] = [:]
    var changeLog: [(seq: Int, id: String, deleted: Bool)] = []
    var seq = 0
    var tagCounter = 0
    /// Failure injection
    var online = true
    var failAfterOps: Int?          // goes offline after N successful calls
    var quotaFull = false
    var rateLimitFirst = 0
    var corruptDownloads = false
    var onBeforeUpload: (@Sendable () -> Void)?
    var calls = 0

    func guardOnline() throws {
        calls += 1
        if let n = failAfterOps { if n <= 0 { online = false } else { failAfterOps = n - 1 } }
        if !online { throw SyncError.offline }
        if rateLimitFirst > 0 { rateLimitFirst -= 1; throw SyncError.rateLimited(retryAfter: 1) }
    }
    func locked<T>(_ f: () throws -> T) rethrows -> T { lock.lock(); defer { lock.unlock() }; return try f() }
    func device() -> FakeDeviceCloud { FakeDeviceCloud(cloud: self) }
}

struct FakeDeviceCloud: SyncBackend {
    let cloud: FakeCloud
    func fetchChanges(since token: Data?) async throws -> RemoteChanges {
        try cloud.locked {
            try cloud.guardOnline()
            let since = token.flatMap { Int(String(decoding: $0, as: UTF8.self)) } ?? 0
            var out = RemoteChanges()
            var seen = Set<String>()
            for c in cloud.changeLog.reversed() where c.seq > since && !seen.contains(c.id) {
                seen.insert(c.id)
                if c.deleted { out.deleted.append(ItemID(raw: c.id)) } else if let i = cloud.items[c.id] { out.entries.append(i.entry) }
            }
            out.newToken = Data(String(cloud.seq).utf8)
            return out
        }
    }
    func download(_ id: ItemID) async throws -> Data {
        try cloud.locked {
            try cloud.guardOnline()
            guard let i = cloud.items[id.raw] else { throw SyncError.notFound }
            if cloud.corruptDownloads { return Data(i.data.reversed()) }
            return i.data
        }
    }
    func upload(_ entry: SyncEntry, data: Data, expectedTag: String?) async throws -> SyncEntry {
        cloud.onBeforeUpload?()
        return try cloud.locked {
            try cloud.guardOnline()
            if cloud.quotaFull { throw SyncError.quotaExceeded }
            if let cur = cloud.items[entry.id.raw], cur.entry.remoteTag != expectedTag { throw SyncError.conflict }
            if cloud.items[entry.id.raw] == nil, expectedTag != nil { throw SyncError.conflict }
            cloud.tagCounter += 1; cloud.seq += 1
            var e = entry; e.remoteTag = "t\(cloud.tagCounter)"
            cloud.items[e.id.raw] = (e, data)
            cloud.changeLog.append((cloud.seq, e.id.raw, false))
            return e
        }
    }
    func delete(_ id: ItemID) async throws {
        try cloud.locked {
            try cloud.guardOnline()
            cloud.items[id.raw] = nil; cloud.seq += 1; cloud.changeLog.append((cloud.seq, id.raw, true))
        }
    }
    func partExists(_ name: String) async throws -> Bool { try cloud.locked { try cloud.guardOnline(); return cloud.parts[name] != nil } }
    func downloadPart(_ name: String) async throws -> URL {
        let d: Data = try cloud.locked { try cloud.guardOnline(); guard let d = cloud.parts[name] else { throw SyncError.notFound }; return cloud.corruptDownloads ? Data(d.reversed()) : d }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try d.write(to: u); return u
    }
    func uploadPart(_ name: String, from file: URL) async throws {
        let d = try Data(contentsOf: file)
        try cloud.locked { try cloud.guardOnline(); cloud.parts[name] = d }
    }
}

final class MemLocal: LocalStore, @unchecked Sendable {
    private let lock = NSLock()
    var files: [String: (data: Data, at: Date, meta: SyncEntry?)] = [:]
    var backups: [(id: String, data: Data, reason: String)] = []
    var active: Set<String> = []
    var clock = Date(timeIntervalSince1970: 1_000_000)

    func ids() throws -> [ItemID] { lock.lock(); defer { lock.unlock() }; return files.keys.map { ItemID(raw: $0) } }
    func read(_ id: ItemID) throws -> (data: Data, modifiedAt: Date, meta: SyncEntry?)? {
        lock.lock(); defer { lock.unlock() }
        return files[id.raw].map { ($0.data, $0.at, $0.meta) }
    }
    func write(_ id: ItemID, data: Data, entry: SyncEntry) throws { lock.lock(); files[id.raw] = (data, entry.modifiedAt, entry); lock.unlock() }
    func remove(_ id: ItemID) throws { lock.lock(); files[id.raw] = nil; lock.unlock() }
    func backup(_ id: ItemID, data: Data, entry: SyncEntry?, reason: String) throws { lock.lock(); backups.append((id.raw, data, reason)); lock.unlock() }
    func isActive(_ id: ItemID) -> Bool { active.contains(id.gameID ?? "") }

    /// Simulates the player writing a file at time `t`.
    func play(_ id: ItemID, _ bytes: [UInt8], at t: TimeInterval) {
        lock.lock(); files[id.raw] = (Data(bytes), Date(timeIntervalSince1970: t), nil); lock.unlock()
    }
    func data(_ id: ItemID) -> [UInt8]? { lock.lock(); defer { lock.unlock() }; return files[id.raw].map { Array($0.data) } }
}

func makeDevice(_ name: String, cloud: FakeCloud, ledger: URL? = nil, policy: SRAMConflictPolicy = .keepBoth) -> (SyncEngine, MemLocal) {
    let l = MemLocal()
    return (SyncEngine(cloud: cloud.device(), local: l, deviceID: name, deviceName: name, ledgerURL: ledger, sramPolicy: policy), l)
}
