// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Reads a PlayStation disc's product code (SYSTEM.CNF "BOOT = cdrom:\SLUS_006.64;1") from a raw ISO 9660 image so the
/// disc can be matched to Redump by serial number. Works on 2048-byte (.iso) and 2352-byte (.bin) sectors.
enum DiscSerial {
    /// `read(offset, length)` returns bytes of the image (nil past the end).
    static func playStationSerial(read: (UInt64, Int) -> Data?) -> String? {
        // (sector size, offset of user data inside a sector): cooked, raw mode 1, raw mode 2.
        for (sector, skip) in [(2048, 0), (2352, 16), (2352, 24)] {
            guard let pvd = readUser(read, 16, sector, skip, 1), pvd.count >= 2048 else { continue }
            let p = [UInt8](pvd)
            guard Array(p[1...5]) == Array("CD001".utf8) else { continue }
            let rootLBA = Int(le32(p, 156 + 2)), rootLen = Int(le32(p, 156 + 10))
            guard rootLen > 0, rootLen < 1 << 20, let dir = readUser(read, rootLBA, sector, skip, (rootLen + 2047) / 2048) else { continue }
            let d = [UInt8](dir)
            var o = 0
            while o < d.count {
                let len = Int(d[o])
                if len == 0 { o = (o / 2048 + 1) * 2048; continue }
                guard o + 33 <= d.count else { break }
                let nameLen = Int(d[o + 32])
                if o + 33 + nameLen <= d.count, String(decoding: d[o + 33..<o + 33 + nameLen], as: UTF8.self).uppercased().hasPrefix("SYSTEM.CNF") {
                    let lba = Int(le32(d, o + 2)), size = Int(le32(d, o + 10))
                    guard size > 0, size < 2048, let f = readUser(read, lba, sector, skip, 1) else { return nil }
                    return parseBoot(String(decoding: f.prefix(size), as: UTF8.self))
                }
                o += len
            }
        }
        return nil
    }

    /// `BOOT = cdrom:\SLUS_006.64;1` (also `BOOT2` for PS2) -> "SLUS00664".
    static func parseBoot(_ cnf: String) -> String? {
        for line in cnf.split(whereSeparator: \.isNewline) {
            let l = line.trimmingCharacters(in: .whitespaces)
            guard l.uppercased().hasPrefix("BOOT"), let eq = l.firstIndex(of: "=") else { continue }
            var v = String(l[l.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            if let c = v.range(of: ":") { v = String(v[c.upperBound...]) }
            v = v.replacingOccurrences(of: "\\", with: "/")
            v = (v as NSString).lastPathComponent
            if let semi = v.firstIndex(of: ";") { v = String(v[..<semi]) }
            let s = TitleKey.serial(v)
            if s.count >= 6 { return s }
        }
        return nil
    }

    private static func readUser(_ read: (UInt64, Int) -> Data?, _ lba: Int, _ sector: Int, _ skip: Int, _ count: Int) -> Data? {
        var out = Data()
        for i in 0..<max(1, count) {
            guard let d = read(UInt64((lba + i) * sector + skip), 2048), d.count == 2048 else { return out.isEmpty ? nil : out }
            out.append(d)
        }
        return out
    }
    private static func le32(_ b: [UInt8], _ o: Int) -> UInt32 {
        guard o + 4 <= b.count else { return 0 }
        return UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24
    }

    static func playStationSerial(url: URL) -> String? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        return playStationSerial { off, n in try? fh.seek(toOffset: off); return try? fh.read(upToCount: n) }
    }
}

/// libretro-thumbnails naming: which file a game's artwork has, and where it is served from.
enum ThumbnailNaming {
    /// libretro-thumbnails replace these characters with "_" in file and repository names.
    static func fileName(_ name: String) -> String {
        var s = name
        for ch in "&*/:`<>?\\|\"" { s = s.replacingOccurrences(of: String(ch), with: "_") }
        return s
    }
    private static func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? s }

    static let kinds = ["Named_Boxarts", "Named_Titles", "Named_Snaps"]
    static let hosts = ["thumbnails.libretro.com", "raw.githubusercontent.com"]

    /// Candidate URLs in the order to try: the thumbnail server, then the per-system repository it mirrors.
    static func urls(system: String, game: String, kind: String) -> [URL] {
        guard !system.isEmpty, !game.isEmpty else { return [] }
        let file = enc(fileName(game) + ".png")
        let repo = enc(fileName(system).replacingOccurrences(of: " ", with: "_"))
        return [
            "https://\(hosts[0])/\(enc(fileName(system)))/\(kind)/\(file)",
            "https://\(hosts[1])/libretro-thumbnails/\(repo)/master/\(kind)/\(file)",
        ].compactMap { URL(string: $0) }
    }
}
