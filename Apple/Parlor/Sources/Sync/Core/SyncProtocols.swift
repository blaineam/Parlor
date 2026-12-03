// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

struct RemoteChanges: Sendable {
    var entries: [SyncEntry] = []
    var deleted: [ItemID] = []
    var newToken: Data?
    var reset = false   // server said our token expired: entries is the full set
}

/// The remote side of sync, independent of any vendor. Implementations: `CKCloudStore` (CloudKit private DB, custom zone),
/// `FolderCloudStore` (plain folder: dev lane, and the base for the Enter Space mirror), `FakeCloud` (tests).
/// Contract: items are opaque blobs keyed by `ItemID.raw` with a `SyncEntry` (hash, modifiedAt, device, tag, coreTag);
/// `fetchChanges` is incremental via an opaque `Data` token (nil = full listing); `upload` is compare-and-swap on the
/// backend's per-item `tag`; ROM parts are named blobs. The merge/conflict engine knows nothing else.
protocol SyncBackend: Sendable {
    func fetchChanges(since token: Data?) async throws -> RemoteChanges
    func download(_ id: ItemID) async throws -> Data
    /// Optimistic upload: throws `.conflict` if the server's tag is not `expectedTag`. Returns the new entry (with tag).
    func upload(_ entry: SyncEntry, data: Data, expectedTag: String?) async throws -> SyncEntry
    func delete(_ id: ItemID) async throws
    func partExists(_ name: String) async throws -> Bool
    func downloadPart(_ name: String) async throws -> URL
    func uploadPart(_ name: String, from file: URL) async throws
}

/// Where items live on this device.
protocol LocalStore: Sendable {
    func ids() throws -> [ItemID]
    func read(_ id: ItemID) throws -> (data: Data, modifiedAt: Date, meta: SyncEntry?)?
    func write(_ id: ItemID, data: Data, entry: SyncEntry) throws
    func remove(_ id: ItemID) throws
    /// Kept so a losing/overwritten version can always be recovered.
    func backup(_ id: ItemID, data: Data, entry: SyncEntry?, reason: String) throws
    func isActive(_ id: ItemID) -> Bool   // game currently running: never swap its files underneath it
}

/// Backoff for retryable errors: 2s, 4s, 8s ... capped at 5 min, plus honoring server retry-after.
struct RetryPolicy: Sendable {
    var base: TimeInterval = 2
    var cap: TimeInterval = 300
    var maxAttempts = 8
    func delay(attempt: Int, error: SyncError) -> TimeInterval? {
        guard error.isRetryable, attempt < maxAttempts else { return nil }
        if case .rateLimited(let r) = error { return min(max(r, base), cap) }
        return min(base * pow(2, Double(attempt)), cap)
    }
}

/// Source-compatibility alias for the pre-seam name.
typealias CloudStore = SyncBackend
