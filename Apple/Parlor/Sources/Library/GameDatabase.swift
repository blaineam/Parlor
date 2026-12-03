// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Identifies games by CRC32 against the libretro-database No-Intro DATs (CC-BY-SA-4.0,
/// https://github.com/libretro/libretro-database). DATs are downloaded on demand, cached, and never bundled.
actor GameDatabase {
    struct Entry: Sendable { var name: String; var region: String; var crc: String }

    static let shared = GameDatabase()
    private var cache: [String: [String: Entry]] = [:]

    static func parse(_ text: String) -> [String: Entry] {
        var out: [String: Entry] = [:]
        var name = "", region = ""
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("name \"") && !line.contains("rom (") { name = unquote(line, after: "name ") }
            else if line.hasPrefix("region \"") { region = unquote(line, after: "region ") }
            else if line.hasPrefix("rom (") {
                if let r = line.range(of: " crc ") {
                    let crc = line[r.upperBound...].prefix(8).uppercased()
                    if crc.count == 8 { out[String(crc)] = Entry(name: name, region: region, crc: String(crc)) }
                }
            } else if line == ")" { region = "" }
        }
        return out
    }

    private static func unquote(_ line: String, after prefix: String) -> String {
        let rest = line.dropFirst(prefix.count)
        guard let a = rest.firstIndex(of: "\""), let b = rest.lastIndex(of: "\""), a < b else { return "" }
        return String(rest[rest.index(after: a)..<b])
    }

    private func fileURL(_ system: GameSystem) -> URL {
        LibraryPaths.databases.appendingPathComponent("\(system.libretroName).dat")
    }

    private func load(_ system: GameSystem, download: Bool) async -> [String: Entry]? {
        if let c = cache[system.id] { return c }
        let url = fileURL(system)
        if !FileManager.default.fileExists(atPath: url.path), download {
            let enc = system.libretroName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
            guard let remote = URL(string: "https://raw.githubusercontent.com/libretro/libretro-database/master/metadat/no-intro/\(enc).dat"),
                  let (data, resp) = try? await URLSession.shared.data(from: remote),
                  (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            try? data.write(to: url, options: .atomic)
        }
        guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else { return nil }
        let parsed = Self.parse(text)
        cache[system.id] = parsed
        return parsed
    }

    /// Looks up a CRC. `download` lets the user-initiated "Identify" fetch the DAT; imports stay offline-safe.
    func lookup(crc: String, system: GameSystem, download: Bool) async -> Entry? {
        guard !system.libretroName.isEmpty else { return nil }
        return await load(system, download: download)?[crc.uppercased()]
    }

    /// Number of entries in the cached DAT (for the settings screen).
    func cachedCount(_ system: GameSystem) -> Int { cache[system.id]?.count ?? 0 }
}

/// Turns a database name like "Tetris (World) (Rev 1)" into display parts.
enum TitleCleaner {
    static func displayTitle(_ name: String) -> String {
        var s = name
        while let r = s.range(of: #"\s*\([^)]*\)\s*$"#, options: .regularExpression) { s.removeSubrange(r) }
        s = s.replacingOccurrences(of: " - ", with: ": ")
        // "Legend of Zelda, The: Link's Awakening" -> "The Legend of Zelda: Link's Awakening"
        s = s.replacingOccurrences(of: #"^(.+?), (The|A|An)(:|$)"#, with: "$2 $1$3", options: .regularExpression)
        return s.isEmpty ? name : s
    }

    /// File name -> readable title for unidentified games.
    static func fromFileName(_ file: String) -> String {
        var s = (file as NSString).deletingPathExtension
        s = s.replacingOccurrences(of: "_", with: " ")
        return displayTitle(s)
    }
}
