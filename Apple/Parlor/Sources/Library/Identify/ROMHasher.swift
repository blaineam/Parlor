// SPDX-License-Identifier: AGPL-3.0-or-later
import CryptoKit
import Foundation

/// Hashes a game the way the No-Intro / Redump databases do: the database holds the CRC-32 / SHA-1 of the clean dump,
/// so copier headers (iNES, SNES, PC Engine, Lynx, A7800), interleaved Mega Drive dumps (.smd) and byte-swapped N64 dumps
/// (.v64, .n64) are normalised first. Streams in 1 MiB chunks and never holds a whole file in memory.
enum ROMHasher {
    struct Digest: Sendable, Equatable { var crc32: String; var sha1: String }

    enum N64Order: Sendable, Equatable { case byteSwapped /* v64: 16-bit pairs swapped */, littleEndian /* n64: 32-bit words reversed */ }
    enum Transform: Sendable, Equatable {
        case none
        case skip(Int)
        case n64(N64Order)
        case smd   // 512-byte header, then 16 KiB blocks (odd bytes first half, even bytes second half)
    }

    static let smdBlock = 16384

    /// The ways this file may be hashed, the raw file first. `head` is at least the first 0x200 bytes (or the whole file if smaller).
    static func transforms(system: String, head: Data, size: Int64) -> [Transform] {
        var out: [Transform] = [.none]
        let h = [UInt8](head.prefix(16))
        func starts(_ s: String) -> Bool { h.count >= s.utf8.count && Array(h.prefix(s.utf8.count)) == Array(s.utf8) }
        switch system {
        case "nes":
            if starts("NES\u{1A}") && size > 16 { out.append(.skip(16)) }
            else if starts("FDS\u{1A}") && size > 16 { out.append(.skip(16)) }
        case "snes" where size % 1024 == 512 && size > 512: out.append(.skip(512))
        case "pce" where size % 8192 == 512 && size > 512: out.append(.skip(512))
        case "lynx" where starts("LYNX") && size > 64: out.append(.skip(64))
        case "atari7800" where h.count > 1 && h[1] == 0x41 && size > 128: out.append(.skip(128))
        case "genesis":
            if isSMD(head: head, size: size) { out.append(.smd) }
        case "n64":
            if h.count >= 4 {
                if h[0] == 0x37, h[1] == 0x80, h[2] == 0x40, h[3] == 0x12 { out.append(.n64(.byteSwapped)) }
                else if h[0] == 0x40, h[1] == 0x12, h[2] == 0x37, h[3] == 0x80 { out.append(.n64(.littleEndian)) }
            }
        default: break
        }
        return out
    }

    /// Super Magic Drive dump: 512-byte header with 0xAA 0xBB at offsets 8 and 9, then whole 16 KiB blocks.
    static func isSMD(head: Data, size: Int64) -> Bool {
        let h = [UInt8](head.prefix(10))
        guard h.count >= 10, h[8] == 0xAA, h[9] == 0xBB else { return false }
        return size > 512 && (size - 512) % Int64(smdBlock) == 0
    }

    /// One 16 KiB block, de-interleaved (odd bytes come first in the file, even bytes second).
    static func deinterleaveBlock(_ block: [UInt8], into out: inout [UInt8]) {
        let half = block.count / 2
        var o = [UInt8](repeating: 0, count: half * 2)
        for i in 0..<half { o[2 * i + 1] = block[i]; o[2 * i] = block[half + i] }
        out.append(contentsOf: o)
    }

    /// The playable Mega Drive image from an interleaved .smd file (what cores that only read plain dumps need).
    static func deinterleaveSMD(_ data: Data) -> Data? {
        guard isSMD(head: data.prefix(0x200), size: Int64(data.count)) else { return nil }
        var out = [UInt8](); out.reserveCapacity(data.count - 512)
        let bytes = [UInt8](data)
        var off = 512
        while off + smdBlock <= bytes.count { deinterleaveBlock(Array(bytes[off..<off + smdBlock]), into: &out); off += smdBlock }
        return Data(out)
    }

    // MARK: streaming

    private struct Accumulator {
        var crc = CRC32Stream()
        var sha = Insecure.SHA1()
        var wantSHA1: Bool
        mutating func feed(_ d: Data) { crc.update(d); if wantSHA1 { sha.update(data: d) } }
        func result() -> Digest {
            Digest(crc32: crc.hex, sha1: wantSHA1 ? sha.finalize().map { String(format: "%02x", $0) }.joined() : "")
        }
    }

    /// Digest of the data produced by `transform`, read in chunks from `read(n)` (nil/empty = end).
    static func digest(transform: Transform, wantSHA1: Bool = true, isCancelled: () -> Bool = { false }, read: (Int) -> Data?) -> Digest? {
        var acc = Accumulator(wantSHA1: wantSHA1)
        var offset = 0
        var pending = Data()
        let chunk = 1 << 20
        while true {
            if isCancelled() { return nil }
            guard let d = read(chunk), !d.isEmpty else { break }
            switch transform {
            case .none: acc.feed(d)
            case .skip(let n):
                if offset + d.count > n { acc.feed(d.dropFirst(max(0, n - offset))) }
                offset += d.count
            case .n64(let order):
                pending.append(d)
                let usable = pending.count - pending.count % 4
                if usable > 0 { acc.feed(swapN64(pending.prefix(usable), order)); pending = Data(pending.dropFirst(usable)) }
            case .smd:
                var data = d
                if offset < 512 { let drop = min(512 - offset, data.count); data = data.dropFirst(drop); offset += drop }
                pending.append(data)
                var blocks = [UInt8]()
                while pending.count >= smdBlock {
                    deinterleaveBlock([UInt8](pending.prefix(smdBlock)), into: &blocks)
                    pending = Data(pending.dropFirst(smdBlock))
                }
                if !blocks.isEmpty { acc.feed(Data(blocks)) }
            }
        }
        if !pending.isEmpty { acc.feed(pending) }
        return acc.result()
    }

    private static func swapN64(_ d: Data, _ order: N64Order) -> Data {
        var b = [UInt8](d)
        var i = 0
        while i + 3 < b.count {
            switch order {
            case .byteSwapped: b.swapAt(i, i + 1); b.swapAt(i + 2, i + 3)
            case .littleEndian: b.swapAt(i, i + 3); b.swapAt(i + 1, i + 2)
            }
            i += 4
        }
        return Data(b)
    }

    static func digest(of data: Data, transform: Transform = .none, wantSHA1: Bool = true) -> Digest {
        var pos = 0
        return digest(transform: transform, wantSHA1: wantSHA1) { n in
            guard pos < data.count else { return nil }
            let end = min(data.count, pos + n); defer { pos = end }
            return Data(data[data.startIndex + pos..<data.startIndex + end])
        } ?? Digest(crc32: "", sha1: "")
    }

    /// Every digest worth looking up for an in-memory ROM (tests, small files).
    static func digests(system: String, data: Data) -> [Digest] {
        transforms(system: system, head: data.prefix(0x200), size: Int64(data.count)).map { digest(of: data, transform: $0) }
    }

    /// Every digest worth looking up for a file on disk; nil if unreadable or cancelled.
    static func digests(system: String, url: URL, wantSHA1: Bool = true, isCancelled: () -> Bool = { false }) -> [Digest]? {
        let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        guard size > 0 else { return nil }
        let head = StreamHash.head(url: url, count: 0x200)
        var out: [Digest] = []
        for t in transforms(system: system, head: head, size: size) {
            guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? fh.close() }
            guard let d = digest(transform: t, wantSHA1: wantSHA1, isCancelled: isCancelled, read: { try? fh.read(upToCount: $0) }) else { return nil }
            if !out.contains(d) { out.append(d) }
        }
        return out
    }
}
