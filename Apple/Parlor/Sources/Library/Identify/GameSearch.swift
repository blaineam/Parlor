// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// One possible identity for a game: an entry of a No-Intro / Redump list, with the system whose list it came from.
struct GameCandidate: Identifiable, Sendable, Equatable {
    var entry: DatEntry
    var systemID: String
    var score: Double = 0

    var id: String { systemID + "|" + entry.name }
    var title: String { TitleCleaner.displayTitle(entry.name) }
    var region: String { entry.regionLabel }
    var year: Int? { entry.year }
}

/// The details a chosen candidate puts on a game. Pure, so it is tested without a database or a library.
struct IdentityFields: Equatable, Sendable {
    var title: String
    var databaseTitle: String
    var region: String
    var year: Int?
    var publisher: String
    var genre: String

    init(_ e: DatEntry) {
        title = TitleCleaner.displayTitle(e.name)
        databaseTitle = e.name
        region = e.regionLabel
        year = e.year
        publisher = e.publisher
        genre = e.genre
    }
}

/// Ranks database entries against what the user typed. Words, not characters: "mario 3" finds "Super Mario Bros. 3",
/// articles and punctuation are ignored ("Legend of Zelda, The" = "the legend of zelda"), a region word in the query
/// ("sonic usa") prefers that region, and a title that equals the query beats one that merely contains it.
enum GameSearch {
    static let stopWords: Set<String> = ["the", "a", "an"]

    /// Lower-case words of a title: letters and digits only, accents folded, articles dropped.
    static func words(_ s: String) -> [String] {
        let folded = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        var out: [String] = [], cur = ""
        for ch in folded {
            if ch.isLetter || ch.isNumber { cur.append(ch) } else if !cur.isEmpty { out.append(cur); cur = "" }
        }
        if !cur.isEmpty { out.append(cur) }
        let kept = out.filter { !stopWords.contains($0) }
        return kept.isEmpty ? out : kept
    }

    private static let regionWords: Set<String> = ["usa", "europe", "japan", "world", "asia", "australia", "brazil", "korea", "germany", "france", "spain", "italy"]
    private static let regionOrder = ["usa", "world", "europe", "japan"]
    private static func regionRank(_ name: String, preferred: [String]) -> Int {
        let tags = TitleKey.tags(name)
        for (i, r) in (preferred.map { $0.lowercased() } + regionOrder).enumerated() where tags.contains(r) { return i }
        return 99
    }

    /// Score of one title against the query words, nil when it does not match. Higher is better.
    static func score(query q: [String], title: [String], strict: Bool = true) -> Double? {
        guard !q.isEmpty, !title.isEmpty else { return nil }
        if q == title { return 1000 }
        let joinedQ = q.joined(separator: " "), joinedT = title.joined(separator: " ")
        var total = 0.0, misses = 0
        if joinedT.hasPrefix(joinedQ + " ") { total += 400 - Double(title.count - q.count) * 6 }
        else if joinedT.contains(joinedQ) { total += 150 - Double(title.count - q.count) * 4 }
        for t in q {
            if title.contains(t) { total += 12 }
            else if title.contains(where: { $0.hasPrefix(t) }) { total += 7 }
            else if t.count >= 3, joinedT.contains(t) { total += 3 }
            else { misses += 1 }
        }
        if misses > 0 {
            if strict { return nil }
            guard q.count >= 3, Double(misses) / Double(q.count) <= 0.4 else { return nil }
            total -= Double(misses) * 25
        }
        // Prefer the title that has fewer words the user did not type.
        total -= Double(max(0, title.count - q.count)) * 1.5
        return total
    }

    /// Entries of one list that match `query`, best first, one per distinct game name.
    /// `preferredRegions` (for example the region the game already has) break ties and add a small bonus.
    static func rank(query: String, index: DatIndex, systemID: String, preferredRegions: [String] = [], limit: Int = 80) -> [GameCandidate] {
        let raw = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return [] }
        var qWords = words(TitleKey.base(raw))
        if qWords.isEmpty { qWords = words(raw) }
        // A region mentioned in the query, "(USA)" or the bare word, is a preference, not a title word.
        var wantRegions = Array(TitleKey.tags(raw)).filter { regionWords.contains($0) }
        if qWords.count > 1 { for w in qWords where regionWords.contains(w) { wantRegions.append(w) } ; qWords.removeAll { regionWords.contains($0) } }
        if qWords.isEmpty { qWords = words(raw) }
        let prefer = wantRegions + preferredRegions

        func run(strict: Bool) -> [GameCandidate] {
            var seen = Set<String>(), out: [GameCandidate] = []
            for (i, e) in index.entries.enumerated() where seen.insert(e.name).inserted {
                guard var s = score(query: qWords, title: words(index.baseKeys[i]), strict: strict) else { continue }
                let tags = TitleKey.tags(e.name)
                for r in wantRegions where tags.contains(r) { s += 30 }
                let rank = regionRank(e.name, preferred: prefer)
                s += Double(max(0, 4 - rank)) * 2
                out.append(GameCandidate(entry: e, systemID: systemID, score: s))
            }
            return out
        }
        var found = run(strict: true)
        if found.isEmpty { found = run(strict: false) }
        found.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            let ra = regionRank($0.entry.name, preferred: prefer), rb = regionRank($1.entry.name, preferred: prefer)
            if ra != rb { return ra < rb }
            if $0.entry.name.count != $1.entry.name.count { return $0.entry.name.count < $1.entry.name.count }
            return $0.entry.name < $1.entry.name
        }
        return Array(found.prefix(limit))
    }

    /// Merges per-system results into one list, best first.
    static func merge(_ lists: [[GameCandidate]], limit: Int = 100) -> [GameCandidate] {
        let all = lists.flatMap { $0 }.sorted { $0.score != $1.score ? $0.score > $1.score : $0.id < $1.id }
        return Array(all.prefix(limit))
    }
}
