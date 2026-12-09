// SPDX-License-Identifier: AGPL-3.0-or-later
import Compression
import Foundation

/// What a `.swf` file is, read from its header alone. Foundation-only so the importer and the unit tests share it.
///
/// A movie starts with a three letter signature ("FWS" plain, "CWS" zlib after the first 8 bytes, "ZWS" LZMA after
/// them), a version byte and the file length. Extensions lie (and zips hold renamed files), the signature does not.
enum FlashFormat {
    enum Packing: String, Sendable { case none = "FWS", zlib = "CWS", lzma = "ZWS" }

    struct Header: Equatable, Sendable {
        var packing: Packing
        /// SWF version, 1...50 (Flash Player 10 wrote 10; the format's own number goes higher than the player's).
        var version: Int
        /// Length of the file once unpacked, as the header states it.
        var declaredLength: Int
    }

    /// The header, or nil when these bytes are not a Flash movie.
    static func sniff(_ head: Data) -> Header? {
        let b = [UInt8](head.prefix(8))
        guard b.count >= 8 else { return nil }
        let packing: Packing
        switch (b[0], b[1], b[2]) {
        case (0x46, 0x57, 0x53): packing = .none   // FWS
        case (0x43, 0x57, 0x53): packing = .zlib   // CWS
        case (0x5A, 0x57, 0x53): packing = .lzma   // ZWS
        default: return nil
        }
        let version = Int(b[3])
        guard (1...50).contains(version) else { return nil }
        let length = Int(b[4]) | Int(b[5]) << 8 | Int(b[6]) << 16 | Int(b[7]) << 24
        // The unpacked length covers the 8 header bytes, a RECT (at least 1 byte), a frame rate and a frame count.
        guard length >= 12 else { return nil }
        return Header(packing: packing, version: version, declaredLength: length)
    }

    /// The movie's stage size in pixels, when it can be read without an LZMA decoder (plain and zlib movies).
    static func stageSize(_ data: Data) -> (width: Int, height: Int)? {
        guard let h = sniff(data) else { return nil }
        var body: [UInt8]
        switch h.packing {
        case .none:
            body = [UInt8](data.dropFirst(8).prefix(32))
        case .zlib:
            // A zlib stream is a 2-byte header, raw deflate, then a checksum: the system decoder wants the deflate part.
            let packed = [UInt8](data.dropFirst(8 + 2).prefix(4096))
            guard !packed.isEmpty else { return nil }
            var out = [UInt8](repeating: 0, count: 32)
            let n = packed.withUnsafeBufferPointer { src in
                out.withUnsafeMutableBufferPointer { dst in
                    compression_decode_buffer(dst.baseAddress!, dst.count, src.baseAddress!, src.count, nil, COMPRESSION_ZLIB)
                }
            }
            guard n > 0 else { return nil }
            body = Array(out.prefix(n))
        case .lzma:
            return nil
        }
        return rect(body)
    }

    /// The width and height of a leading SWF RECT (twips, 20 to the pixel).
    static func rect(_ b: [UInt8]) -> (width: Int, height: Int)? {
        guard let first = b.first else { return nil }
        let bits = Int(first >> 3)
        guard bits >= 1, bits <= 31 else { return nil }
        let needed = (5 + 4 * bits + 7) / 8
        guard b.count >= needed else { return nil }
        var pos = 5
        func read() -> Int {
            var v = 0
            for _ in 0..<bits {
                let byte = b[pos >> 3], bit = Int(byte >> (7 - UInt8(pos & 7))) & 1
                v = (v << 1) | bit; pos += 1
            }
            if bits < 32, v & (1 << (bits - 1)) != 0 { v -= 1 << bits }   // sign-extend
            return v
        }
        let xmin = read(), xmax = read(), ymin = read(), ymax = read()
        let w = (xmax - xmin) / 20, h = (ymax - ymin) / 20
        guard w > 0, h > 0, w <= 8192, h <= 8192 else { return nil }
        return (w, h)
    }

    /// True for a file the importer should take as Flash: the signature must be right, whatever the extension says.
    static func isMovie(head: Data) -> Bool { sniff(head) != nil }
}
