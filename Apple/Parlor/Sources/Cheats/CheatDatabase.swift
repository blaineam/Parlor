// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Community cheat codes from libretro-database (https://github.com/libretro/libretro-database, CC BY-SA 4.0).
/// Downloaded only when the user asks, per game, and cached on the device; never bundled. Codes are
/// community-scraped; the user is responsible for what they apply.
enum CheatDatabase {
    static let license = "libretro-database cheats, CC BY-SA 4.0"
    private static let raw = "https://raw.githubusercontent.com/libretro/libretro-database/master/cht"
    private static let api = "https://api.github.com/repos/libretro/libretro-database/git/trees/master:cht%2F"

    struct File: Identifiable, Hashable, Sendable {
        var id: String { name }
        var name: String       // e.g. "Super Mario Land (World).cht"
        var folder: String
        var title: String { String(name.dropLast(4)) }
    }

    enum Failure: Error, LocalizedError {
        case offline, notFound, unsupported
        var errorDescription: String? {
            switch self {
            case .offline: "Couldn't reach the cheat database. Check your connection."
            case .notFound: "No community codes found for this game."
            case .unsupported: "Cheats aren't available for this system."
            }
        }
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15
        return URLSession(configuration: c)
    }()

    private static func encode(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)?.replacingOccurrences(of: "&", with: "%26") ?? s }

    private static func get(_ url: String) async throws -> (Data, Int) {
        guard let u = URL(string: url) else { throw Failure.notFound }
        var req = URLRequest(url: u)
        req.setValue("Parlor (cheat download, user-initiated)", forHTTPHeaderField: "User-Agent")
        do {
            let (d, r) = try await session.data(for: req)
            return (d, (r as? HTTPURLResponse)?.statusCode ?? 0)
        } catch { throw Failure.offline }
    }

    /// Candidate files for a game: the exact database-name match first, then close matches.
    static func find(for game: Game) async throws -> [File] {
        guard let system = game.system, system.cheatSystemID != nil else { throw Failure.unsupported }
        let folder = system.chtFolder
        let names = [game.identified && !game.databaseTitle.isEmpty ? game.databaseTitle : nil, game.title].compactMap { $0 }
        for n in names {
            let (_, status) = try await get("\(raw)/\(encode(folder))/\(encode(n)).cht")
            if status == 200 { return [File(name: "\(n).cht", folder: folder)] }
        }
        let (d, status) = try await get("\(api)\(encode(folder))")
        guard status == 200, let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let tree = obj["tree"] as? [[String: Any]] else { throw Failure.notFound }
        let all = tree.compactMap { $0["path"] as? String }.filter { $0.hasSuffix(".cht") }
        let want = Set(tokens(names.first ?? ""))
        let scored = all.map { f -> (String, Double) in
            let have = Set(tokens(String(f.dropLast(4))))
            let inter = Double(want.intersection(have).count)
            return (f, want.isEmpty ? 0 : inter / Double(want.union(have).count))
        }.filter { $0.1 >= 0.5 }.sorted { $0.1 > $1.1 }.prefix(8)
        if scored.isEmpty { throw Failure.notFound }
        return scored.map { File(name: $0.0, folder: folder) }
    }

    /// "Super Mario Land (World) (Rev 1)" -> ["super", "mario", "land"]
    private static func tokens(_ s: String) -> [String] {
        let base = s.split(separator: "(").first.map(String.init) ?? s
        return base.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    static func download(_ f: File) async throws -> [ParsedCheat] {
        let (d, status) = try await get("\(raw)/\(encode(f.folder))/\(encode(f.name))")
        guard status == 200, let text = String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1) else { throw Failure.notFound }
        let parsed = CheatCodec.parseCHT(text)
        if parsed.isEmpty { throw Failure.notFound }
        return parsed
    }
}
