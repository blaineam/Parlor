// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Apple TV Top Shelf, shared part (compiled into the app and into the Top Shelf extension; Foundation only).
// The app writes a small snapshot of the player's OWN library (recent games, favorites, their covers) into the App Group container;
// the extension reads it and shows it. Nothing here touches the network and nothing outside the player's library can appear.
//
import Foundation

/// One game on the Top Shelf. `image` is a file name inside `TopShelfShared.imagesDirectory`.
struct TopShelfItem: Codable, Equatable, Sendable {
    var id: String
    var title: String
    var subtitle: String
    var image: String?
}

struct TopShelfSnapshot: Codable, Equatable, Sendable {
    var version = 1
    var continuePlaying: [TopShelfItem] = []
    var favorites: [TopShelfItem] = []
    var isEmpty: Bool { continuePlaying.isEmpty && favorites.isEmpty }
}

/// A library row, reduced to what the shelf may show.
struct TopShelfCandidate: Equatable, Sendable {
    var id: UUID
    var title: String
    var systemName: String
    var lastPlayedAt: Date?
    var isFavorite: Bool
}

enum TopShelfShared {
    /// The App Group the app and the extension share. The owner must register it in the Apple developer portal (docs/TVOS-TOP-SHELF.md).
    static let appGroup = "group.com.blainemiller.parlor"
    static let snapshotName = "snapshot.json"
    static let maxContinue = 8
    static let maxFavorites = 10

    /// `<group container>/TopShelf`, or nil when the group is not available (unsigned build, group not registered).
    static var directory: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?.appendingPathComponent("TopShelf", isDirectory: true)
    }
    static func imagesDirectory(in dir: URL) -> URL { dir.appendingPathComponent("Images", isDirectory: true) }

    static func read(from dir: URL) -> TopShelfSnapshot? {
        guard let d = try? Data(contentsOf: dir.appendingPathComponent(snapshotName)),
              let s = try? JSONDecoder().decode(TopShelfSnapshot.self, from: d), s.version == 1 else { return nil }
        return s
    }
    static func write(_ s: TopShelfSnapshot, to dir: URL) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONEncoder().encode(s).write(to: dir.appendingPathComponent(snapshotName), options: .atomic)
    }
}

enum TopShelfBuilder {
    /// Continue playing = the most recently played games; Favorites = starred games, by title. A game may be in both.
    /// `image` names the file the app saved for the game (nil = none), so an item without a picture still appears with the shelf's own art.
    static func snapshot(from games: [TopShelfCandidate], image: (TopShelfCandidate) -> String?) -> TopShelfSnapshot {
        func item(_ g: TopShelfCandidate) -> TopShelfItem { TopShelfItem(id: g.id.uuidString, title: g.title, subtitle: g.systemName, image: image(g)) }
        let recent = games.filter { $0.lastPlayedAt != nil }.sorted { ($0.lastPlayedAt ?? .distantPast) > ($1.lastPlayedAt ?? .distantPast) }
        let faves = games.filter(\.isFavorite).sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        return TopShelfSnapshot(continuePlaying: recent.prefix(TopShelfShared.maxContinue).map(item), favorites: faves.prefix(TopShelfShared.maxFavorites).map(item))
    }
}

/// `neonparlor://play?id=<game UUID>`: opens Parlor and starts that game, if it is in the library.
enum TopShelfLink {
    static let scheme = "neonparlor"
    static func url(forGame id: String) -> URL? {
        guard UUID(uuidString: id) != nil else { return nil }
        var c = URLComponents(); c.scheme = scheme; c.host = "play"; c.queryItems = [URLQueryItem(name: "id", value: id)]
        return c.url
    }
    static func gameID(from url: URL) -> UUID? {
        guard url.scheme == scheme, url.host == "play",
              let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "id" })?.value else { return nil }
        return UUID(uuidString: id)
    }
}

/// The extension's view of the snapshot, without TVServices types so it can be tested anywhere.
struct TopShelfSectionSpec: Equatable {
    struct Entry: Equatable { var title: String; var subtitle: String; var imageFile: URL?; var action: URL }
    var title: String
    var entries: [Entry]
}

enum TopShelfContentModel {
    /// Sections in display order (Continue playing, then Favorites); empty sections and items with a bad id are dropped.
    /// `imageURL` resolves an image file name to a file that exists.
    static func sections(from s: TopShelfSnapshot, imageURL: (String) -> URL?) -> [TopShelfSectionSpec] {
        func entries(_ items: [TopShelfItem]) -> [TopShelfSectionSpec.Entry] {
            items.compactMap { i in
                guard let action = TopShelfLink.url(forGame: i.id) else { return nil }
                return .init(title: i.title, subtitle: i.subtitle, imageFile: i.image.flatMap(imageURL), action: action)
            }
        }
        return [("Continue playing", s.continuePlaying), ("Favorites", s.favorites)]
            .map { TopShelfSectionSpec(title: $0.0, entries: entries($0.1)) }
            .filter { !$0.entries.isEmpty }
    }
}
