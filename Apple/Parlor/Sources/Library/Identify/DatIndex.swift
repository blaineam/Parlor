// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// One game in a libretro-database DAT (No-Intro for cartridges, Redump for discs).
struct DatEntry: Sendable, Equatable {
    var name: String
    var region: String = ""
    var crc: String = ""
    var sha1: String = ""
    var serial: String = ""
    var size: Int = 0
    /// Not in No-Intro / Redump lists; filled when a richer source supplies them.
    var publisher: String = ""
    var genre: String = ""
    var yearOverride: Int?

    /// Release year when the name says so ("(1994)", "(1994-05-01)"), else any supplied value.
    var year: Int? {
        if let y = yearOverride { return y }
        guard let r = name.range(of: #"\((19|20)\d{2}(-\d{2}(-\d{2})?)?\)"#, options: .regularExpression) else { return nil }
        return Int(name[name.index(after: r.lowerBound)...].prefix(4))
    }

    /// "USA, Europe" from the DAT's region field, or from the region tags in the name, in the order the name wrote them.
    var regionLabel: String {
        if !region.isEmpty { return region }
        let known: Set<String> = ["usa", "europe", "japan", "world", "asia", "australia", "brazil", "canada", "china", "france", "germany", "italy", "korea", "netherlands", "russia", "spain", "sweden", "taiwan", "uk"]
        var out: [String] = []
        let ns = name as NSString
        for m in (try? NSRegularExpression(pattern: #"\(([^)]*)\)"#))?.matches(in: name, range: NSRange(location: 0, length: ns.length)) ?? [] {
            for part in ns.substring(with: m.range(at: 1)).split(separator: ",") {
                let k = part.trimmingCharacters(in: .whitespaces)
                if known.contains(k.lowercased()), !out.contains(k) { out.append(k) }
            }
        }
        return out.joined(separator: ", ")
    }
}

/// Parser for the clrmamepro-style DATs in libretro-database (CC-BY-SA-4.0).
/// A `rom ( ... )` entry may be wrapped over several lines (the SHA-1 often sits on the next line), and file names
/// contain parentheses, so entries are collected until the brackets outside quotes balance.
enum DatParser {
    static func parse(_ text: String) -> [DatEntry] {
        var out: [DatEntry] = []
        var game = "", region = "", gameSerial = ""
        var buf: String?
        func finish(_ b: String) {
            let stripped = b.replacingOccurrences(of: #"name "[^"]*""#, with: "", options: .regularExpression)
            func field(_ pattern: String) -> String? {
                guard let r = stripped.range(of: pattern, options: .regularExpression) else { return nil }
                return String(stripped[r]).split(separator: " ").last.map(String.init)
            }
            var e = DatEntry(name: game, region: region)
            if let c = field(#"\bcrc [0-9A-Fa-f]{1,8}\b"#) { e.crc = String(repeating: "0", count: max(0, 8 - c.count)) + c.uppercased() }
            if let s = field(#"\bsha1 [0-9A-Fa-f]{40}\b"#) { e.sha1 = s.lowercased() }
            if let z = field(#"\bsize [0-9]+\b"#) { e.size = Int(z) ?? 0 }
            if let r = stripped.range(of: #"serial "[^"]*""#, options: .regularExpression) { e.serial = unquote(String(stripped[r]), after: "serial ") }
            if e.serial.isEmpty { e.serial = gameSerial }
            if !e.name.isEmpty, !(e.crc.isEmpty && e.sha1.isEmpty) { out.append(e) }
        }
        func balanced(_ s: String) -> Bool {
            let t = s.replacingOccurrences(of: #""[^"]*""#, with: "", options: .regularExpression)
            return t.filter { $0 == "(" }.count <= t.filter { $0 == ")" }.count
        }
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if let b = buf { let n = b + " " + line; if balanced(n) { finish(n); buf = nil } else { buf = n }; continue }
            if line.hasPrefix("game (") || line.hasPrefix("machine (") || line.hasPrefix("resource (") { game = ""; region = ""; gameSerial = "" }
            else if line.hasPrefix("name \"") { game = unquote(line, after: "name ") }
            else if line.hasPrefix("region \"") { region = unquote(line, after: "region ") }
            else if line.hasPrefix("serial \"") { gameSerial = unquote(line, after: "serial ") }
            else if line.hasPrefix("rom (") { if balanced(line) { finish(line) } else { buf = line } }
        }
        return out
    }

    static func unquote(_ line: String, after prefix: String) -> String {
        let rest = line.dropFirst(prefix.count)
        guard let a = rest.firstIndex(of: "\""), let b = rest[rest.index(after: a)...].firstIndex(of: "\"") else { return "" }
        return String(rest[rest.index(after: a)..<b])
    }
}

/// Names the way the databases and the thumbnail repositories spell them, so a file called
/// "Sonic_The_Hedgehog_(USA,_Europe).md" and the entry "Sonic The Hedgehog (USA, Europe)" compare equal.
enum TitleKey {
    private static let separators = CharacterSet(charactersIn: "&*/:`<>?\\|\"~_")

    /// Lower-case, tags like [!] and [b1] dropped, separators and runs of spaces collapsed.
    static func exact(_ s: String) -> String {
        var t = s.replacingOccurrences(of: #"\[[^\]]*\]"#, with: " ", options: .regularExpression)
        t = String(t.unicodeScalars.map { separators.contains($0) ? Character(" ") : Character($0) })
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// `exact` with every (parenthesised tag) removed: the bare title.
    static func base(_ s: String) -> String {
        exact(s.replacingOccurrences(of: #"\([^)]*\)"#, with: " ", options: .regularExpression))
    }

    /// The parenthesised tags of a name, lower-cased ("(USA, Europe) (Rev 1)" -> ["usa", "europe", "rev 1"]).
    static func tags(_ s: String) -> Set<String> {
        var out = Set<String>()
        let ns = s.replacingOccurrences(of: "_", with: " ") as NSString
        for m in (try? NSRegularExpression(pattern: #"\(([^)]*)\)"#))?.matches(in: ns as String, range: NSRange(location: 0, length: ns.length)) ?? [] {
            for part in ns.substring(with: m.range(at: 1)).split(separator: ",") { out.insert(part.trimmingCharacters(in: .whitespaces).lowercased()) }
        }
        return out
    }

    /// Serial in a comparable form: "SLUS_006.64" and "SLUS-00664" both become "SLUS00664".
    static func serial(_ s: String) -> String { String(s.uppercased().filter { $0.isLetter || $0.isNumber }) }
}

/// A parsed DAT with lookups by SHA-1, CRC-32, serial and name.
struct DatIndex: Sendable {
    enum Method: String, Sendable { case sha1 = "SHA-1", crc = "CRC-32", serial = "serial number", name = "file name", approximateName = "similar file name" }
    struct Match: Sendable { var entry: DatEntry; var method: Method }

    let entries: [DatEntry]
    /// `TitleKey.base` of every entry, aligned with `entries`: what search compares against.
    let baseKeys: [String]
    private let bySHA1: [String: Int]
    private let byCRC: [String: Int]
    private let bySerial: [String: Int]
    private let byName: [String: [Int]]
    private let byBase: [String: [Int]]

    var count: Int { entries.count }

    init(entries: [DatEntry]) {
        self.entries = entries
        var baseCache: [String: String] = [:]
        baseKeys = entries.map { e in
            if let b = baseCache[e.name] { return b }
            let b = TitleKey.base(e.name); baseCache[e.name] = b; return b
        }
        var sha: [String: Int] = [:], crc: [String: Int] = [:], ser: [String: Int] = [:], nm: [String: [Int]] = [:], bs: [String: [Int]] = [:]
        var seenName = Set<String>()
        for (i, e) in entries.enumerated() {
            if !e.sha1.isEmpty, sha[e.sha1] == nil { sha[e.sha1] = i }
            if !e.crc.isEmpty, crc[e.crc] == nil { crc[e.crc] = i }
            if !e.serial.isEmpty { let k = TitleKey.serial(e.serial); if ser[k] == nil { ser[k] = i } }
            if seenName.insert(e.name).inserted {
                nm[TitleKey.exact(e.name), default: []].append(i)
                bs[baseKeys[i], default: []].append(i)
            }
        }
        bySHA1 = sha; byCRC = crc; bySerial = ser; byName = nm; byBase = bs
    }

    static let regionRank = ["usa", "world", "europe", "japan"]
    private static func regionOrder(_ name: String) -> Int {
        let t = TitleKey.tags(name)
        return regionRank.firstIndex { t.contains($0) } ?? regionRank.count
    }

    /// Best match: content hashes first (exact), then the disc serial, then the file name.
    func match(digests: [ROMHasher.Digest] = [], crcs: [String] = [], serial: String? = nil, fileName: String? = nil) -> Match? {
        for d in digests where !d.sha1.isEmpty { if let i = bySHA1[d.sha1.lowercased()] { return Match(entry: entries[i], method: .sha1) } }
        for c in digests.map(\.crc32) + crcs where !c.isEmpty { if let i = byCRC[c.uppercased()] { return Match(entry: entries[i], method: .crc) } }
        if let s = serial, !s.isEmpty, let i = bySerial[TitleKey.serial(s)] { return Match(entry: entries[i], method: .serial) }
        if let f = fileName, !f.isEmpty {
            let stem = (f as NSString).deletingPathExtension
            if let i = byName[TitleKey.exact(stem)]?.first { return Match(entry: entries[i], method: .name) }
            // Same title, other region/revision: prefer the one sharing the most tags with the file, then the usual region order.
            let base = TitleKey.base(stem)
            if !base.isEmpty, let ids = byBase[base] {
                let want = TitleKey.tags(stem)
                func rank(_ i: Int) -> (Int, Int) { (-want.intersection(TitleKey.tags(entries[i].name)).count, Self.regionOrder(entries[i].name)) }
                if let best = ids.min(by: { rank($0) < rank($1) }) { return Match(entry: entries[best], method: .approximateName) }
            }
        }
        return nil
    }

    /// Other entries with the same bare title as `name` (other regions), best region first. For artwork fall-backs.
    func siblings(of name: String) -> [DatEntry] {
        (byBase[TitleKey.base(name)] ?? []).map { entries[$0] }.filter { $0.name != name }.sorted { Self.regionOrder($0.name) < Self.regionOrder($1.name) }
    }
}
