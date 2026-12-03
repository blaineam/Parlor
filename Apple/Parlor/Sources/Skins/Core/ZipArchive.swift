// SPDX-License-Identifier: AGPL-3.0-or-later
import Compression
import Foundation

/// Minimal read-only ZIP reader (stored and deflate entries). Untrusted input: sizes are bounded and
/// names with traversal components are ignored.
struct ZipArchive {
    struct Entry { let name: String; let method: UInt16; let compressedSize: Int; let uncompressedSize: Int; let localOffset: Int }
    enum ZipError: Error { case malformed, unsupported, tooLarge }

    static let maxEntries = 512
    static let maxTotalUncompressed = 64_000_000

    let data: Data
    private(set) var entries: [Entry] = []

    init(data: Data) throws {
        self.data = data
        let n = data.count
        guard n >= 22 else { throw ZipError.malformed }
        // Find the end-of-central-directory record (scan back over a possible comment).
        var eocd = -1
        var i = n - 22
        while i >= max(0, n - 22 - 65_535) {
            if data.u32(i) == 0x0605_4b50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw ZipError.malformed }
        let count = Int(data.u16(eocd + 10)), cdSize = Int(data.u32(eocd + 12)), cdOffset = Int(data.u32(eocd + 16))
        guard count <= Self.maxEntries, cdOffset >= 0, cdOffset + cdSize <= n else { throw ZipError.malformed }
        var p = cdOffset
        var total = 0
        for _ in 0..<count {
            guard p + 46 <= n, data.u32(p) == 0x0201_4b50 else { throw ZipError.malformed }
            let method = data.u16(p + 10)
            let csize = Int(data.u32(p + 20)), usize = Int(data.u32(p + 24))
            let nameLen = Int(data.u16(p + 28)), extraLen = Int(data.u16(p + 30)), commentLen = Int(data.u16(p + 32))
            let off = Int(data.u32(p + 42))
            guard p + 46 + nameLen <= n else { throw ZipError.malformed }
            let name = String(decoding: data[(data.startIndex + p + 46)..<(data.startIndex + p + 46 + nameLen)], as: UTF8.self)
            p += 46 + nameLen + extraLen + commentLen
            total += usize
            guard total <= Self.maxTotalUncompressed else { throw ZipError.tooLarge }
            if name.hasSuffix("/") || name.contains("..") || name.hasPrefix("/") || name.hasPrefix("__MACOSX") { continue }
            entries.append(Entry(name: name, method: method, compressedSize: csize, uncompressedSize: usize, localOffset: off))
        }
    }

    func entry(named name: String) -> Entry? { entries.first { $0.name == name } }

    func data(for e: Entry) throws -> Data {
        let p = e.localOffset
        guard p + 30 <= data.count, data.u32(p) == 0x0403_4b50 else { throw ZipError.malformed }
        let start = p + 30 + Int(data.u16(p + 26)) + Int(data.u16(p + 28))
        guard start >= 0, start + e.compressedSize <= data.count else { throw ZipError.malformed }
        let raw = data.subdata(in: (data.startIndex + start)..<(data.startIndex + start + e.compressedSize))
        switch e.method {
        case 0: return raw
        case 8:
            guard e.uncompressedSize > 0 else { return Data() }
            var out = Data(count: e.uncompressedSize)
            let written = out.withUnsafeMutableBytes { dst in
                raw.withUnsafeBytes { src in
                    compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, e.uncompressedSize,
                                              src.bindMemory(to: UInt8.self).baseAddress!, e.compressedSize, nil, COMPRESSION_ZLIB)
                }
            }
            guard written == e.uncompressedSize else { throw ZipError.malformed }
            return out
        default: throw ZipError.unsupported
        }
    }
}

private extension Data {
    func u16(_ o: Int) -> UInt16 { UInt16(self[startIndex + o]) | UInt16(self[startIndex + o + 1]) << 8 }
    func u32(_ o: Int) -> UInt32 { UInt32(u16(o)) | UInt32(u16(o + 2)) << 16 }
}
