// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// A `SyncBackend` backed by a plain folder. Used for development (two simulators / a Mac sharing a folder, or a
/// network drive) and for tests that need persistence across engine instances. Never used in release builds' defaults.
final class FolderCloudStore: SyncBackend, @unchecked Sendable {
    private let root: URL
    private let lock = NSLock()
    init(root: URL) {
        self.root = root
        for d in ["items", "parts"] { try? FileManager.default.createDirectory(at: root.appendingPathComponent(d), withIntermediateDirectories: true) }
    }
    private func safe(_ s: String) -> String { s.replacingOccurrences(of: "/", with: "_") }
    private func meta(_ id: String) -> URL { root.appendingPathComponent("items/\(safe(id)).json") }
    private func blob(_ id: String) -> URL { root.appendingPathComponent("items/\(safe(id)).bin") }
    private var counterURL: URL { root.appendingPathComponent("counter") }
    private func bump() -> Int { let n = (Int((try? String(contentsOf: counterURL, encoding: .utf8)) ?? "0") ?? 0) + 1; try? String(n).write(to: counterURL, atomically: true, encoding: .utf8); return n }

    private func locked<T>(_ f: () throws -> T) rethrows -> T { lock.lock(); defer { lock.unlock() }; return try f() }

    private struct Stored: Codable { var entry: SyncEntry; var seq: Int }

    func fetchChanges(since token: Data?) async throws -> RemoteChanges {
        return locked {
            let since = token.flatMap { Int(String(decoding: $0, as: UTF8.self)) } ?? 0
            var out = RemoteChanges()
            let files = (try? FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("items"), includingPropertiesForKeys: nil)) ?? []
            for f in files where f.pathExtension == "json" {
                if let d = try? Data(contentsOf: f), let s = try? JSONDecoder().decode(Stored.self, from: d), s.seq > since { out.entries.append(s.entry) }
            }
            out.newToken = Data(String(Int((try? String(contentsOf: counterURL, encoding: .utf8)) ?? "0") ?? 0).utf8)
            return out
        }
    }
    func download(_ id: ItemID) async throws -> Data {
        return try locked {
            guard let d = try? Data(contentsOf: blob(id.raw)) else { throw SyncError.notFound }
            return d
        }
    }
    func upload(_ entry: SyncEntry, data: Data, expectedTag: String?) async throws -> SyncEntry {
        return try locked {
            let cur = (try? Data(contentsOf: meta(entry.id.raw))).flatMap { try? JSONDecoder().decode(Stored.self, from: $0) }
            if cur?.entry.remoteTag != expectedTag { throw SyncError.conflict }
            let n = bump()
            var e = entry; e.remoteTag = "f\(n)"
            try data.write(to: blob(e.id.raw), options: .atomic)
            try JSONEncoder().encode(Stored(entry: e, seq: n)).write(to: meta(e.id.raw), options: .atomic)
            return e
        }
    }
    func delete(_ id: ItemID) async throws {
        return locked {
            try? FileManager.default.removeItem(at: meta(id.raw)); try? FileManager.default.removeItem(at: blob(id.raw)); _ = bump()
        }
    }
    func partExists(_ name: String) async throws -> Bool { FileManager.default.fileExists(atPath: root.appendingPathComponent("parts/\(safe(name))").path) }
    func downloadPart(_ name: String) async throws -> URL {
        let src = root.appendingPathComponent("parts/\(safe(name))")
        guard FileManager.default.fileExists(atPath: src.path) else { throw SyncError.notFound }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.copyItem(at: src, to: tmp); return tmp
    }
    func uploadPart(_ name: String, from file: URL) async throws {
        let dst = root.appendingPathComponent("parts/\(safe(name))")
        try? FileManager.default.removeItem(at: dst); try FileManager.default.copyItem(at: file, to: dst)
    }
}
