// SPDX-License-Identifier: AGPL-3.0-or-later
import CryptoKit
import Foundation

/// ROM files travel as CKAssets in the user's private database, split into parts because a single CKAsset is
/// capped (~250 MB documented) while PS1/PSP images are larger. Parts are resumable in both directions.
/// A disc folder (cue + bins, m3u + discs, an extracted PSP/PS1 folder) is packed into one deterministic archive first
/// (`FolderArchive`) and travels the same way; the receiver unpacks it into the same folder layout.
struct RomManifest: Codable, Equatable, Sendable {
    var gameID: String
    var fileName: String
    var totalSize: Int
    var sha256: String
    var partSize: Int
    var partNames: [String]
    /// nil / "file" = one file; "folder" = `FolderArchive` of the game's disc folder.
    var kind: String?
    var isFolder: Bool { kind == "folder" }
}

/// What the cloud says about a game's file, carried in the `.rom` entry's metadata (no schema change): a finished
/// upload has an empty `coreTag`; an upload in flight or failed says so, so the other device can tell
/// "not uploaded yet", "uploading n%" and "failed" apart without downloading anything.
enum RomRemote: Equatable, Sendable {
    case ready
    case uploading(Double)
    case failed(String)

    static func parse(_ e: SyncEntry) -> RomRemote {
        if e.coreTag.hasPrefix("rom:uploading:") { return .uploading(Double(e.coreTag.dropFirst("rom:uploading:".count)) ?? 0) }
        if e.coreTag == "rom:failed" { return .failed(e.gameTitle) }
        return .ready
    }
    func apply(to e: inout SyncEntry) {
        switch self {
        case .ready: e.coreTag = ""; e.gameTitle = ""
        case .uploading(let p): e.coreTag = "rom:uploading:\(String(format: "%.3f", p))"; e.gameTitle = ""
        case .failed(let m): e.coreTag = "rom:failed"; e.gameTitle = String(m.prefix(200))
        }
    }
}

enum RomSyncError: Error, Equatable {
    case checksumMismatch, missingManifest, localFileMissing
    /// The cloud entry exists but the upload has not finished (or failed on the source device).
    case notUploaded(String)
    /// Not enough free space on this device for the download.
    case insufficientSpace(needed: Int64, free: Int64)
}

extension RomSyncError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .checksumMismatch: "The downloaded file did not match what was uploaded. It will download again."
        case .missingManifest: "This game is not in iCloud. Open Parlor on the device that has it."
        case .localFileMissing: "The game file is missing on this device."
        case .notUploaded(let m): m
        case .insufficientSpace(let n, let f):
            "Not enough free space: this game needs \(ByteCountFormatter.string(fromByteCount: n, countStyle: .file)) and \(ByteCountFormatter.string(fromByteCount: max(0, f), countStyle: .file)) is free. Remove downloaded games or other apps and try again."
        }
    }
}

struct RomSync: Sendable {
    let cloud: SyncBackend
    var partSize = 64 * 1024 * 1024
    let deviceID: String
    let deviceName: String
    /// Backoff for rate limits and transient errors on each part (offline and conflicts are not retried here).
    var retry = RetryPolicy(base: 2, cap: 60, maxAttempts: 6)
    var sleep: @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    /// Free bytes on the volume holding the URL; nil = unknown (no check). Injected by the app.
    var freeBytes: @Sendable (URL) -> Int64? = { _ in nil }

    static func partName(_ gameID: String, _ n: Int) -> String { "\(gameID).rom.part\(n)" }
    static func partName(_ gameID: String, tag: String, _ n: Int) -> String { "\(gameID).rom.\(tag).part\(n)" }
    static func manifestID(_ gameID: String) -> ItemID { .init(raw: "\(gameID).rom") }

    static func plan(size: Int, partSize: Int) -> [Range<Int>] {
        guard size > 0 else { return [] }
        return stride(from: 0, to: size, by: partSize).map { $0..<min($0 + partSize, size) }
    }

    static func sha256(of url: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: url); defer { try? h.close() }
        var hasher = SHA256()
        while let d = try h.read(upToCount: 1 << 20), !d.isEmpty { hasher.update(data: d) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func attempt<T>(_ op: () async throws -> T) async throws -> T {
        var n = 0
        while true {
            do { return try await op() }
            catch let e as SyncError {
                switch e { case .rateLimited, .transient: break; default: throw e }
                guard let d = retry.delay(attempt: n, error: e) else { throw e }
                n += 1
                await sleep(d)
                try Task.checkCancellation()
            }
        }
    }

    /// Streams `range` of `file` into `dst` in 1 MB blocks (never the whole part in memory).
    private static func copyRange(_ h: FileHandle, _ range: Range<Int>, to dst: URL) throws {
        let fm = FileManager.default
        try? fm.removeItem(at: dst)
        fm.createFile(atPath: dst.path, contents: nil)
        let o = try FileHandle(forWritingTo: dst); defer { try? o.close() }
        try h.seek(toOffset: UInt64(range.lowerBound))
        var left = range.count
        while left > 0 {
            guard let d = try h.read(upToCount: min(1 << 20, left)), !d.isEmpty else { throw RomSyncError.localFileMissing }
            try o.write(contentsOf: d); left -= d.count
        }
    }

    /// Publishes the in-flight state on the game's `.rom` entry so the other device can show it. Best effort.
    private func publish(_ gameID: String, _ state: RomRemote, size: Int, kind: String) async {
        let stub = RomManifest(gameID: gameID, fileName: "", totalSize: size, sha256: "", partSize: partSize, partNames: [], kind: kind)
        guard let data = try? JSONEncoder().encode(stub) else { return }
        var e = SyncEntry(id: Self.manifestID(gameID), hash: Hashing.sha256Hex(data), size: size, modifiedAt: Date(), deviceID: deviceID, deviceName: deviceName)
        state.apply(to: &e)
        try? await cloud.delete(e.id)
        _ = try? await cloud.upload(e, data: data, expectedTag: nil)
    }

    /// Upload a ROM: a single file, or a disc folder (packed into one archive first). Parts already present in the cloud are
    /// skipped, so an interrupted upload resumes. Failures are published on the entry (`RomRemote.failed`) and rethrown.
    func upload(gameID: String, file: URL, fileName: String, staging: URL, progress: @Sendable (Double) -> Void = { _ in }) async throws {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: file.path, isDirectory: &isDir) else { throw RomSyncError.localFileMissing }
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        let kind = isDir.boolValue ? "folder" : "file"
        let packURL = staging.appendingPathComponent("\(gameID).pack")
        defer { try? fm.removeItem(at: packURL) }
        var known = 0
        do {
            var source = file
            if isDir.boolValue {
                known = FolderArchive.size(of: file)
                if let free = freeBytes(staging), free < Int64(known) + 64 << 20 { throw RomSyncError.insufficientSpace(needed: Int64(known), free: free) }
                await publish(gameID, .uploading(0), size: known, kind: kind)
                try FolderArchive.pack(folder: file, to: packURL)
                source = packURL
            }
            let size = (try fm.attributesOfItem(atPath: source.path)[.size] as? Int) ?? 0
            guard size > 0 else { throw RomSyncError.localFileMissing }
            known = size
            let sha = try Self.sha256(of: source)
            let ranges = Self.plan(size: size, partSize: partSize)
            let tag = String(sha.prefix(8))
            let names = ranges.indices.map { Self.partName(gameID, tag: tag, $0) }
            await publish(gameID, .uploading(0), size: size, kind: kind)
            let h = try FileHandle(forReadingFrom: source); defer { try? h.close() }
            for (i, r) in ranges.enumerated() {
                try Task.checkCancellation()
                let have = try await attempt { try await cloud.partExists(names[i]) }
                if !have {
                    let tmp = staging.appendingPathComponent(names[i])
                    try Self.copyRange(h, r, to: tmp)
                    defer { try? fm.removeItem(at: tmp) }
                    try await attempt { try await cloud.uploadPart(names[i], from: tmp) }
                }
                let p = Double(i + 1) / Double(ranges.count)
                progress(p)
                if i + 1 < ranges.count { await publish(gameID, .uploading(p), size: size, kind: kind) }
            }
            let m = RomManifest(gameID: gameID, fileName: fileName, totalSize: size, sha256: sha, partSize: partSize, partNames: names, kind: kind)
            let data = try JSONEncoder().encode(m)
            var e = SyncEntry(id: Self.manifestID(gameID), hash: Hashing.sha256Hex(data), size: size, modifiedAt: Date(), deviceID: deviceID, deviceName: deviceName)
            RomRemote.ready.apply(to: &e)
            try? await cloud.delete(e.id)   // replaces the in-flight marker
            _ = try await attempt { try await cloud.upload(e, data: data, expectedTag: nil) }
        } catch {
            if !(error is CancellationError), (error as? SyncError) != .offline {
                await publish(gameID, .failed(Self.describe(error)), size: known, kind: kind)
            }
            throw error
        }
    }

    static func describe(_ error: Error) -> String {
        if let e = error as? RomSyncError { return e.errorDescription ?? "\(e)" }
        if let e = error as? SyncError {
            switch e {
            case .quotaExceeded: return "iCloud storage is full"
            case .notSignedIn: return "Not signed in to iCloud"
            case .offline: return "No connection"
            case .rateLimited: return "iCloud asked to slow down"
            case .transient(let m): return m
            case .conflict: return "iCloud changed this item at the same time"
            case .notFound: return "Not found in iCloud"
            }
        }
        return error.localizedDescription
    }

    /// Download on demand into `destination` (a file, or for a disc folder the folder itself; atomic swap after the checksum).
    /// Parts are appended to one staged file as they arrive and then dropped, so peak extra space is the file plus one part,
    /// and a dropped connection resumes at the first missing part instead of restarting.
    func download(gameID: String, destination: URL, staging: URL, progress: @Sendable (Double) -> Void = { _ in }) async throws {
        let manifest: RomManifest
        do {
            let data = try await attempt { try await cloud.download(Self.manifestID(gameID)) }
            manifest = try JSONDecoder().decode(RomManifest.self, from: data)
        } catch SyncError.notFound { throw RomSyncError.missingManifest }
        guard !manifest.partNames.isEmpty else { throw RomSyncError.notUploaded("The other device has not finished uploading this game yet.") }
        let fm = FileManager.default
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        let assembled = staging.appendingPathComponent("\(gameID).assembled")
        let unpacked = staging.appendingPathComponent("\(gameID).unpacked")
        let oldCopy = staging.appendingPathComponent("\(gameID).old")

        // Resume: whole parts already in the staged file stay; a torn tail is cut back to a part boundary.
        var have = ((try? fm.attributesOfItem(atPath: assembled.path)[.size] as? Int) ?? nil) ?? 0
        var resumeAt = min(manifest.partNames.count, have / max(1, manifest.partSize))
        if have > manifest.totalSize { resumeAt = 0 }
        have = resumeAt * manifest.partSize
        let needed = Int64(max(0, manifest.totalSize - have)) + Int64(manifest.partSize) + (manifest.isFolder ? Int64(manifest.totalSize) : 0)
        if let free = freeBytes(staging), free < needed { throw RomSyncError.insufficientSpace(needed: needed, free: free) }

        if resumeAt == 0 { try? fm.removeItem(at: assembled); fm.createFile(atPath: assembled.path, contents: nil) }
        let out = try FileHandle(forWritingTo: assembled)
        do {
            try out.truncate(atOffset: UInt64(have)); try out.seekToEnd()
            for i in resumeAt..<manifest.partNames.count {
                try Task.checkCancellation()
                let tmp = try await attempt { try await cloud.downloadPart(manifest.partNames[i]) }
                defer { try? fm.removeItem(at: tmp) }
                let r = try FileHandle(forReadingFrom: tmp); defer { try? r.close() }
                while let d = try r.read(upToCount: 1 << 20), !d.isEmpty { try out.write(contentsOf: d) }
                progress(Double(i + 1) / Double(manifest.partNames.count) * (manifest.isFolder ? 0.95 : 1))
            }
            try out.close()
        } catch { try? out.close(); throw error }

        guard try Self.sha256(of: assembled) == manifest.sha256 else {
            try? fm.removeItem(at: assembled)   // corrupt part somewhere: start clean next time
            throw RomSyncError.checksumMismatch
        }
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if manifest.isFolder {
            try? fm.removeItem(at: unpacked)
            do { try FolderArchive.unpack(archive: assembled, into: unpacked) } catch { try? fm.removeItem(at: unpacked); try? fm.removeItem(at: assembled); throw error }
            try? fm.removeItem(at: oldCopy)
            let had = fm.fileExists(atPath: destination.path)
            if had { try fm.moveItem(at: destination, to: oldCopy) }
            do { try fm.moveItem(at: unpacked, to: destination) }
            catch { if had { try? fm.moveItem(at: oldCopy, to: destination) }; throw error }
            try? fm.removeItem(at: oldCopy)
        } else {
            // Replace in one step so a crash never leaves the game without a file (the old one stays until the new one is complete).
            if fm.fileExists(atPath: destination.path) { _ = try fm.replaceItemAt(destination, withItemAt: assembled) }
            else { try fm.moveItem(at: assembled, to: destination) }
        }
        try? fm.removeItem(at: assembled)
        progress(1)
    }
}
