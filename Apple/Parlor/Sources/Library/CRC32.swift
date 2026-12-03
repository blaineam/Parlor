// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1) }
        return c
    }
    static func checksum(_ data: some DataProtocol) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for chunk in data.regions {
            chunk.withUnsafeBytes { raw in
                for b in raw.bindMemory(to: UInt8.self) { c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
            }
        }
        return c ^ 0xFFFF_FFFF
    }
    static func hex(_ data: some DataProtocol) -> String {
        String(format: "%08X", checksum(data))
    }
}
