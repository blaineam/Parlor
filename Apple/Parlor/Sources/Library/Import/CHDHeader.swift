// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// MAME CHD container header (v3 to v5), read without decompressing anything.
/// `sha1` is the hash of the decoded content (v5: the data SHA-1, which is what disc databases list).
struct CHDHeader: Equatable, Sendable {
    var version: Int
    var logicalBytes: UInt64
    var hunkBytes: UInt32
    var sha1: String
    var rawSHA1: String
    var hasParent: Bool

    static let tag = Data("MComprHD".utf8)

    static func parse(_ d: Data) -> CHDHeader? {
        let b = [UInt8](d.prefix(128))
        guard b.count >= 16, Data(b[0..<8]) == tag else { return nil }
        func u32(_ o: Int) -> UInt32 { b.count >= o + 4 ? (UInt32(b[o]) << 24 | UInt32(b[o + 1]) << 16 | UInt32(b[o + 2]) << 8 | UInt32(b[o + 3])) : 0 }
        func u64(_ o: Int) -> UInt64 { UInt64(u32(o)) << 32 | UInt64(u32(o + 4)) }
        func hex(_ o: Int, _ n: Int) -> String { b.count >= o + n ? b[o..<o + n].map { String(format: "%02x", $0) }.joined() : "" }
        func zero(_ s: String) -> Bool { s.isEmpty || s.allSatisfy { $0 == "0" } }
        let len = Int(u32(8)), version = Int(u32(12))
        switch version {
        case 5 where len == 124:
            let parent = hex(104, 20)
            return CHDHeader(version: 5, logicalBytes: u64(32), hunkBytes: u32(56), sha1: hex(84, 20), rawSHA1: hex(64, 20), hasParent: !zero(parent))
        case 4 where len == 108:
            let parent = hex(68, 20)
            return CHDHeader(version: 4, logicalBytes: u64(28), hunkBytes: u32(44), sha1: hex(48, 20), rawSHA1: hex(88, 20), hasParent: !zero(parent))
        case 3 where len == 120:
            let parent = hex(100, 20)
            return CHDHeader(version: 3, logicalBytes: u64(28), hunkBytes: u32(76), sha1: hex(80, 20), rawSHA1: "", hasParent: !zero(parent))
        default: return nil
        }
    }
}
