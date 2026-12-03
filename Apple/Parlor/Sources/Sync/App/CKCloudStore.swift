// SPDX-License-Identifier: AGPL-3.0-or-later
import CloudKit
import Foundation

/// The real cloud: the user's own CloudKit **private** database, one custom zone. No server of ours is involved
/// and nothing is readable by anyone but the signed-in iCloud account.
///
/// Record types (created on first save in the Development environment, then promoted to Production in the CloudKit Console):
///  - `SyncItem`  recordName = ItemID.raw. Fields: hash, size, modifiedAt, deviceID, deviceName, coreTag, gameTitle,
///                systemID, playSeconds, thumbnail (Bytes, small JPEG), data (Asset)
///  - `RomPart`   recordName = part name. Field: data (Asset), size
final class CKCloudStore: SyncBackend, @unchecked Sendable {
    static let zoneName = "ParlorSync"
    private let db: CKDatabase
    private let zoneID: CKRecordZone.ID
    private let zoneReady = ZoneGate()

    init(containerID: String) {
        db = CKContainer(identifier: containerID).privateCloudDatabase
        zoneID = CKRecordZone.ID(zoneName: Self.zoneName, ownerName: CKCurrentUserDefaultName)
    }

    private actor ZoneGate { var done = false; func mark() { done = true } }

    private func ensureZone() async throws {
        if await zoneReady.done { return }
        do { _ = try await db.modifyRecordZones(saving: [CKRecordZone(zoneID: zoneID)], deleting: []) } catch { throw Self.map(error) }
        await zoneReady.mark()
    }

    static func map(_ error: Error) -> SyncError {
        if let e = error as? SyncError { return e }
        guard let ck = error as? CKError else { return .transient("\(error)") }
        switch ck.code {
        case .networkUnavailable, .networkFailure, .serverResponseLost: return .offline
        case .notAuthenticated, .accountTemporarilyUnavailable: return .notSignedIn
        case .quotaExceeded: return .quotaExceeded
        case .requestRateLimited, .zoneBusy, .serviceUnavailable: return .rateLimited(retryAfter: ck.retryAfterSeconds ?? 5)
        case .serverRecordChanged: return .conflict
        case .unknownItem: return .notFound
        case .partialFailure:
            if let first = ck.partialErrorsByItemID?.values.first { return map(first) }
            return .transient("\(ck)")
        default: return .transient(ck.localizedDescription)
        }
    }

    private func recordID(_ name: String) -> CKRecord.ID { CKRecord.ID(recordName: name, zoneID: zoneID) }

    static func entry(from r: CKRecord) -> SyncEntry {
        SyncEntry(id: ItemID(raw: r.recordID.recordName), hash: r["hash"] as? String ?? "", size: (r["size"] as? Int) ?? 0,
                  modifiedAt: r["modifiedAt"] as? Date ?? .distantPast, deviceID: r["deviceID"] as? String ?? "", deviceName: r["deviceName"] as? String ?? "",
                  coreTag: r["coreTag"] as? String ?? "", gameTitle: r["gameTitle"] as? String ?? "", systemID: r["systemID"] as? String ?? "",
                  playSeconds: r["playSeconds"] as? Double ?? 0, thumbnail: r["thumbnail"] as? Data, remoteTag: r.recordChangeTag)
    }

    func fetchChanges(since token: Data?) async throws -> RemoteChanges {
        try await ensureZone()
        var tok: CKServerChangeToken?
        if let token { tok = try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: token) }
        var out = RemoteChanges()
        var more = true
        while more {
            do {
                let r = try await db.recordZoneChanges(inZoneWith: zoneID, since: tok, desiredKeys: ["hash", "size", "modifiedAt", "deviceID", "deviceName", "coreTag", "gameTitle", "systemID", "playSeconds", "thumbnail"])
                for (_, res) in r.modificationResultsByID { if case .success(let m) = res, m.record.recordType == "SyncItem" { out.entries.append(Self.entry(from: m.record)) } }
                for d in r.deletions where d.recordType == "SyncItem" { out.deleted.append(ItemID(raw: d.recordID.recordName)) }
                tok = r.changeToken; more = r.moreComing
            } catch let ck as CKError where ck.code == .changeTokenExpired {
                tok = nil; out = RemoteChanges(); out.reset = true
            } catch { throw Self.map(error) }
        }
        out.newToken = tok.flatMap { try? NSKeyedArchiver.archivedData(withRootObject: $0, requiringSecureCoding: true) }
        return out
    }

    func download(_ id: ItemID) async throws -> Data {
        do {
            let r = try await db.record(for: recordID(id.raw))
            guard let a = r["data"] as? CKAsset, let u = a.fileURL else { throw SyncError.notFound }
            return try Data(contentsOf: u)
        } catch { throw Self.map(error) }
    }

    func upload(_ entry: SyncEntry, data: Data, expectedTag: String?) async throws -> SyncEntry {
        try await ensureZone()
        do {
            let rec: CKRecord
            if let expectedTag {
                let cur = try await db.record(for: recordID(entry.id.raw))
                if cur.recordChangeTag != expectedTag { throw SyncError.conflict }
                rec = cur
            } else {
                // No tag expected: record must not exist (savePolicy .ifServerRecordUnchanged on a new record enforces that).
                rec = CKRecord(recordType: "SyncItem", recordID: recordID(entry.id.raw))
            }
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try data.write(to: tmp); defer { try? FileManager.default.removeItem(at: tmp) }
            rec["hash"] = entry.hash; rec["size"] = entry.size; rec["modifiedAt"] = entry.modifiedAt
            rec["deviceID"] = entry.deviceID; rec["deviceName"] = entry.deviceName; rec["coreTag"] = entry.coreTag
            rec["gameTitle"] = entry.gameTitle; rec["systemID"] = entry.systemID; rec["playSeconds"] = entry.playSeconds
            rec["thumbnail"] = entry.thumbnail.map { $0.count <= 60_000 ? $0 : Data() }
            rec["data"] = CKAsset(fileURL: tmp)
            let res = try await db.modifyRecords(saving: [rec], deleting: [], savePolicy: .ifServerRecordUnchanged)
            guard let r = res.saveResults[rec.recordID] else { throw SyncError.transient("no save result") }
            switch r { case .success(let saved): var e = Self.entry(from: saved); e.thumbnail = entry.thumbnail; return e
            case .failure(let err): throw Self.map(err) }
        } catch { throw Self.map(error) }
    }

    func delete(_ id: ItemID) async throws {
        do { _ = try await db.modifyRecords(saving: [], deleting: [recordID(id.raw)]) } catch { throw Self.map(error) }
    }

    func partExists(_ name: String) async throws -> Bool {
        do { _ = try await db.record(for: recordID(name)); return true }
        catch let ck as CKError where ck.code == .unknownItem { return false }
        catch { throw Self.map(error) }
    }

    func downloadPart(_ name: String) async throws -> URL {
        do {
            let r = try await db.record(for: recordID(name))
            guard let a = r["data"] as? CKAsset, let u = a.fileURL else { throw SyncError.notFound }
            let dst = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.copyItem(at: u, to: dst); return dst
        } catch { throw Self.map(error) }
    }

    func uploadPart(_ name: String, from file: URL) async throws {
        try await ensureZone()
        do {
            let rec = CKRecord(recordType: "RomPart", recordID: recordID(name))
            rec["data"] = CKAsset(fileURL: file)
            rec["size"] = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
            let res = try await db.modifyRecords(saving: [rec], deleting: [], savePolicy: .allKeys)
            if case .failure(let e)? = res.saveResults[rec.recordID] { throw Self.map(e) }
        } catch { throw Self.map(error) }
    }
}
