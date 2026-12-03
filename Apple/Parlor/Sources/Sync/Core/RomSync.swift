// SPDX-License-Identifier: AGPL-3.0-or-later
import CryptoKit
import Foundation

/// ROM files travel as CKAssets in the user's private database, split into parts because a single CKAsset is
/// capped (~250 MB documented) while PS1/PSP images are larger. Parts are resumable in both directions.
struct RomManifest: Codable, Equatable, Sendable {
    var gameID: String
    var fileName: String
    var totalSize: Int
    var sha256: String
    var partSize: Int
    var partNames: [String]
}

enum RomSyncError: Error, Equatable { case checksumMismatch, missingManifest, localFileMissing }

struct RomSync: Sendable {
    let cloud: SyncBackend
    var partSize = 64 * 1024 * 1024
    let deviceID: String
    let deviceName: String

    static func partName(_ gameID: String, _ n: Int) -> String { "\(gameID).rom.part\(n)" }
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

    /// Upload a ROM. Parts already present in the cloud are skipped, so an interrupted upload resumes.
    func upload(gameID: String, file: URL, fileName: String, staging: URL, progress: @Sendable (Double) -> Void = { _ in }) async throws {
        let size = (try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
        guard size > 0 else { throw RomSyncError.localFileMissing }
        let ranges = Self.plan(size: size, partSize: partSize)
        let names = ranges.indices.map { Self.partName(gameID, $0) }
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let h = try FileHandle(forReadingFrom: file); defer { try? h.close() }
        for (i, r) in ranges.enumerated() {
            if try await cloud.partExists(names[i]) { progress(Double(i + 1) / Double(ranges.count)); continue }
            try h.seek(toOffset: UInt64(r.lowerBound))
            let chunk = try h.read(upToCount: r.count) ?? Data()
            let tmp = staging.appendingPathComponent(names[i])
            try chunk.write(to: tmp, options: .atomic)
            try await cloud.uploadPart(names[i], from: tmp)
            try? FileManager.default.removeItem(at: tmp)
            progress(Double(i + 1) / Double(ranges.count))
        }
        let m = RomManifest(gameID: gameID, fileName: fileName, totalSize: size, sha256: try Self.sha256(of: file), partSize: partSize, partNames: names)
        let data = try JSONEncoder().encode(m)
        let e = SyncEntry(id: Self.manifestID(gameID), hash: Hashing.sha256Hex(data), size: size, modifiedAt: Date(), deviceID: deviceID, deviceName: deviceName)
        _ = try await cloud.upload(e, data: data, expectedTag: nil)
    }

    /// Download on demand into `destination` (atomic move after checksum). Parts stay staged across failures so
    /// a dropped connection resumes instead of restarting.
    func download(gameID: String, destination: URL, staging: URL, progress: @Sendable (Double) -> Void = { _ in }) async throws {
        let manifest: RomManifest
        do { manifest = try JSONDecoder().decode(RomManifest.self, from: try await cloud.download(Self.manifestID(gameID))) }
        catch SyncError.notFound { throw RomSyncError.missingManifest }
        let fm = FileManager.default
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        var staged: [URL] = []
        for (i, name) in manifest.partNames.enumerated() {
            let dst = staging.appendingPathComponent(name)
            if !fm.fileExists(atPath: dst.path) {
                let tmp = try await cloud.downloadPart(name)
                try? fm.removeItem(at: dst)
                try fm.moveItem(at: tmp, to: dst)
            }
            staged.append(dst)
            progress(Double(i + 1) / Double(manifest.partNames.count))
        }
        let assembled = staging.appendingPathComponent("\(gameID).assembled")
        fm.createFile(atPath: assembled.path, contents: nil)
        let out = try FileHandle(forWritingTo: assembled)
        try out.truncate(atOffset: 0)
        for p in staged { try out.write(contentsOf: try Data(contentsOf: p, options: .mappedIfSafe)) }
        try out.close()
        guard try Self.sha256(of: assembled) == manifest.sha256 else {
            try? fm.removeItem(at: assembled)
            for p in staged { try? fm.removeItem(at: p) }   // corrupt part somewhere: start clean next time
            throw RomSyncError.checksumMismatch
        }
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Replace in one step so a crash never leaves the game without a file (the old one stays until the new one is complete).
        if fm.fileExists(atPath: destination.path) { _ = try fm.replaceItemAt(destination, withItemAt: assembled) }
        else { try fm.moveItem(at: assembled, to: destination) }
        for p in staged { try? fm.removeItem(at: p) }
    }
}
