// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Minimal .cue parser: FILE and TRACK lines only (all a frontend needs to find and repair the files).
struct CueSheet: Equatable, Sendable {
    struct Entry: Equatable, Sendable { var file: String; var kind: String; var tracks: [String] }
    var entries: [Entry] = []
    var referencedFiles: [String] { entries.map(\.file) }

    static func parse(_ text: String) -> CueSheet {
        var sheet = CueSheet()
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let up = line.uppercased()
            if up.hasPrefix("FILE ") {
                let rest = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                var name = rest, kind = ""
                if rest.hasPrefix("\""), let close = rest.dropFirst().firstIndex(of: "\"") {
                    name = String(rest[rest.index(after: rest.startIndex)..<close])
                    kind = rest[rest.index(after: close)...].trimmingCharacters(in: .whitespaces)
                } else if let sp = rest.lastIndex(of: " ") {
                    name = String(rest[..<sp]); kind = String(rest[rest.index(after: sp)...])
                }
                sheet.entries.append(Entry(file: name, kind: kind.uppercased(), tracks: []))
            } else if up.hasPrefix("TRACK "), !sheet.entries.isEmpty {
                let parts = line.split(separator: " ")
                sheet.entries[sheet.entries.count - 1].tracks.append(parts.dropFirst().joined(separator: " "))
            }
        }
        return sheet
    }

    /// Maps each referenced file to a real file name in `available` (case-insensitive, then by path-stripped base name,
    /// then, if the counts agree and nothing matched by name, by sorted order). Returns nil for entries that cannot be resolved.
    func resolve(in available: [String]) -> [String?] {
        let lower = Dictionary(available.map { ($0.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        var out: [String?] = entries.map { e in
            let base = (e.file.replacingOccurrences(of: "\\", with: "/") as NSString).lastPathComponent
            return lower[e.file.lowercased()] ?? lower[base.lowercased()]
        }
        if out.allSatisfy({ $0 == nil }), !entries.isEmpty {
            let bins = available.filter { ["bin", "img", "iso", "wav", "ape", "flac"].contains(($0 as NSString).pathExtension.lowercased()) }.sorted()
            if bins.count == entries.count { out = bins.map { Optional($0) } }
        }
        return out
    }

    /// The cue text with FILE lines rewritten to the resolved names. Unresolved entries are left as written.
    func rewritten(_ text: String, using resolved: [String?]) -> String {
        var idx = 0
        var lines: [String] = []
        for raw in text.components(separatedBy: .newlines) {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.uppercased().hasPrefix("FILE "), idx < entries.count {
                defer { idx += 1 }
                if let name = resolved[idx] {
                    let indent = String(raw.prefix { $0 == " " || $0 == "\t" })
                    lines.append("\(indent)FILE \"\(name)\" \(entries[idx].kind.isEmpty ? "BINARY" : entries[idx].kind)")
                    continue
                }
            }
            lines.append(raw)
        }
        return lines.joined(separator: "\n")
    }
}

/// Disc-set naming and playlists.
enum DiscSet {
    struct Name: Equatable, Sendable { var base: String; var disc: Int; var of: Int? }

    private static let pattern = try! NSRegularExpression(pattern: #"\s*[\(\[]\s*(?:Disc|Disk|CD)\s*(\d{1,2})(?:\s*(?:of|/)\s*(\d{1,2}))?\s*[\)\]]"#, options: .caseInsensitive)

    /// "Game (USA) (Disc 2)" -> base "Game (USA)", disc 2. Also "(Disc 1 of 3)", "[CD2]".
    static func parse(_ fileName: String) -> Name? {
        let stem = (fileName as NSString).deletingPathExtension
        let ns = stem as NSString
        guard let m = pattern.firstMatch(in: stem, range: NSRange(location: 0, length: ns.length)),
              let disc = Int(ns.substring(with: m.range(at: 1))) else { return nil }
        let of = m.range(at: 2).location != NSNotFound ? Int(ns.substring(with: m.range(at: 2))) : nil
        let base = ns.replacingCharacters(in: m.range, with: "").trimmingCharacters(in: .whitespaces)
        return Name(base: base, disc: disc, of: of)
    }

    /// Groups names into sets of 2+ discs sharing a base. Singles come back in `singles`.
    static func group(_ names: [String]) -> (sets: [(base: String, files: [String])], singles: [String]) {
        var buckets: [String: [(Int, String)]] = [:]
        var order: [String] = []
        var singles: [String] = []
        for n in names {
            if let p = parse(n) {
                let key = p.base.lowercased()
                if buckets[key] == nil { order.append(key) }
                buckets[key, default: []].append((p.disc, n))
            } else { singles.append(n) }
        }
        var sets: [(String, [String])] = []
        for key in order {
            let items = buckets[key]!.sorted { $0.0 < $1.0 }
            if items.count >= 2, Set(items.map(\.0)).count == items.count { sets.append((parse(items[0].1)!.base, items.map(\.1))) }
            else { singles += items.map(\.1) }
        }
        return (sets, singles)
    }

    static func parseM3U(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
            .map { $0.replacingOccurrences(of: "\\", with: "/") }
    }

    static func makeM3U(_ discs: [String]) -> String { discs.joined(separator: "\n") + "\n" }
}
