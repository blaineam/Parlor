// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// The mirror folder as a `CloudStore`: the same seam CloudKit uses, so one `SyncEngine` (three-way merge,
/// ledger, conflict policy) runs unchanged against it. `remoteTag` is the head record id, so `upload`'s
/// optimistic concurrency maps to the format's `expect_head`.
final class MirrorStore: SyncBackend, @unchecked Sendable {
    let folder: MirrorFolder
    private let root: URL
    private let onWaiting: @Sendable (Int) -> Void
    private let onInfo: @Sendable (MirrorRefresh) -> Void

    init(folder: MirrorFolder, root: URL, onWaiting: @escaping @Sendable (Int) -> Void = { _ in }, onInfo: @escaping @Sendable (MirrorRefresh) -> Void = { _ in }) {
        self.folder = folder; self.root = root; self.onWaiting = onWaiting; self.onInfo = onInfo
    }

    private func wrap<T>(_ f: () async throws -> T) async throws -> T {
        do { return try await f() }
        catch let e as MirrorFolderError {
            switch e {
            case .conflict: throw SyncError.conflict
            case .notDownloaded: throw SyncError.transient("waiting for the folder to finish downloading")
            default: throw SyncError.transient("\(e)")
            }
        }
    }

    static func entry(_ r: MirrorRecord) -> SyncEntry {
        SyncEntry(id: ItemID(raw: r.item), hash: r.hash, size: r.size, modifiedAt: Date(timeIntervalSince1970: Double(r.modifiedMs) / 1000),
                  deviceID: r.deviceId, deviceName: r.deviceName, coreTag: r.coreTag, gameTitle: r.gameTitle, systemID: r.systemId,
                  playSeconds: r.playSeconds, thumbnail: r.thumbB64.flatMap { Data(base64Encoded: $0) }, remoteTag: r.rid)
    }

    func fetchChanges(since token: Data?) async throws -> RemoteChanges {
        try await wrap {
            var info = try await folder.refresh()
            if !info.notMaterialized.isEmpty {
                // File Provider placeholders: ask for the bytes, give them a moment, look again. Never blocks play.
                MirrorMaterializer.request(info.notMaterialized.map { root.appendingPathComponent($0) })
                try? await Task.sleep(for: .seconds(3))
                info = try await folder.refresh()
            }
            onWaiting(info.notMaterialized.count + info.truncated.count)
            onInfo(info)
            var out = RemoteChanges()
            out.reset = true   // the head set is small metadata: always hand the engine the full picture
            for h in try await folder.heads() {
                if h.isTombstone { out.deleted.append(ItemID(raw: h.item)) } else { out.entries.append(Self.entry(h)) }
            }
            out.newToken = Data("\(info.segmentsRead)-\(Date().timeIntervalSince1970)".utf8)
            return out
        }
    }

    func download(_ id: ItemID) async throws -> Data {
        do { return try await folder.read(item: id.raw) }
        catch let e as MirrorFolderError {
            // A half-synced data file reads as "corrupt": retry later rather than treating it as a bad save.
            if case .failed(let m) = e, m.contains("no such item") { throw SyncError.notFound }
            throw SyncError.transient("\(e)")
        }
    }

    func upload(_ entry: SyncEntry, data: Data, expectedTag: String?) async throws -> SyncEntry {
        try await wrap {
            let r = try await folder.put(item: entry.id.raw, data: data, modifiedMs: Int64(entry.modifiedAt.timeIntervalSince1970 * 1000), coreTag: entry.coreTag,
                                         gameTitle: entry.gameTitle, systemID: entry.systemID, playSeconds: entry.playSeconds, thumb: entry.thumbnail.map { $0.count <= 60_000 ? $0 : Data() },
                                         expectHead: .some(expectedTag))
            var e = entry
            switch r {
            case .written(let rec), .unchanged(let rec): e.remoteTag = rec.rid
            case .skipped: e.remoteTag = nil   // user policy keeps this item off the shared folder; treat as done locally
            }
            return e
        }
    }

    func delete(_ id: ItemID) async throws { try await wrap { try await folder.delete(item: id.raw) } }
    func partExists(_ name: String) async throws -> Bool { try await wrap { try await folder.hasPart(name) } }
    func downloadPart(_ name: String) async throws -> URL {
        try await wrap {
            let d = try await folder.getPart(name)
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try d.write(to: tmp); return tmp
        }
    }
    func uploadPart(_ name: String, from file: URL) async throws { try await wrap { try await folder.putPart(name, data: try Data(contentsOf: file)) } }
}

/// Asks the File Provider / iCloud Drive to download placeholder files, off the main thread, without waiting.
enum MirrorMaterializer {
    static func request(_ urls: [URL]) {
        DispatchQueue.global(qos: .utility).async {
            for u in urls {
                if (try? u.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem) == true { try? FileManager.default.startDownloadingUbiquitousItem(at: u); continue }
                // Third-party File Provider (e.g. Enter Space): a coordinated read makes the provider materialize the item.
                var err: NSError?
                NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: u, options: [], error: &err) { url in _ = try? Data(contentsOf: url, options: .alwaysMapped) }
            }
        }
    }
}
