// SPDX-License-Identifier: AGPL-3.0-or-later
import CryptoKit
import Foundation

/// Incremental CRC-32 (IEEE), so large files are hashed in chunks and never loaded whole.
struct CRC32Stream: Sendable {
    private static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1) }
        return c
    }
    private var state: UInt32 = 0xFFFF_FFFF
    init() {}
    mutating func update(_ bytes: UnsafeRawBufferPointer) {
        var c = state
        let t = Self.table
        for b in bytes.bindMemory(to: UInt8.self) { c = t[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        state = c
    }
    mutating func update(_ data: Data) { data.withUnsafeBytes { update($0) } }
    var value: UInt32 { state ^ 0xFFFF_FFFF }
    var hex: String { String(format: "%08X", value) }
}

enum StreamHash {
    static let chunk = 1 << 20

    struct Result: Sendable {
        var crc32: String
        /// CRC-32 of the file with `skip` leading bytes removed (copier / iNES / Lynx / A78 headers), when asked for.
        var crc32Skipped: String?
        var sha1: String
        var size: Int64
    }

    /// Hashes a file in 1 MiB chunks. `skip` also computes a CRC with that many leading bytes dropped.
    /// `isCancelled` is polled between chunks; returns nil if it fires or the file cannot be read.
    static func hash(url: URL, skip: Int = 0, wantSHA1: Bool = false, isCancelled: () -> Bool = { false }) -> Result? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        var full = CRC32Stream(), trimmed = CRC32Stream()
        var sha = Insecure.SHA1()
        var offset = 0
        var total: Int64 = 0
        while true {
            if isCancelled() { return nil }
            guard let d = try? fh.read(upToCount: chunk), !d.isEmpty else { break }
            full.update(d)
            if wantSHA1 { sha.update(data: d) }
            if skip > 0 {
                if offset + d.count > skip { trimmed.update(d.dropFirst(max(0, skip - offset))) }
                offset += d.count
            }
            total += Int64(d.count)
        }
        let digest = wantSHA1 ? sha.finalize().map { String(format: "%02x", $0) }.joined() : ""
        return Result(crc32: full.hex, crc32Skipped: skip > 0 && total > Int64(skip) ? trimmed.hex : nil, sha1: digest, size: total)
    }

    /// Reads at most `count` bytes from the start of a file (header sniffing).
    static func head(url: URL, count: Int, at offset: UInt64 = 0) -> Data {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return Data() }
        defer { try? fh.close() }
        try? fh.seek(toOffset: offset)
        return (try? fh.read(upToCount: count)) ?? Data()
    }
}
