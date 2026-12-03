// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Fetches box art on demand (user-initiated) from the community libretro-thumbnails host and caches it on device.
/// Nothing is bundled or re-hosted; art belongs to its publishers.
enum ArtworkService {
    /// libretro-thumbnails file names replace these characters with "_".
    static func thumbnailName(_ name: String) -> String {
        var s = name
        for ch in "&*/:`<>?\\|\"" { s = s.replacingOccurrences(of: String(ch), with: "_") }
        return s
    }

    static func url(system: GameSystem, databaseName: String, kind: String = "Named_Boxarts") -> URL? {
        guard !system.libretroName.isEmpty else { return nil }
        let folder = system.libretroName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
        let file = (thumbnailName(databaseName) + ".png").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
        return URL(string: "https://thumbnails.libretro.com/\(folder)/\(kind)/\(file)")
    }

    /// Downloads and stores the cover; returns the stored file name.
    static func fetchCover(for game: Game) async -> String? {
        guard let system = game.system, !game.databaseTitle.isEmpty, let remote = url(system: system, databaseName: game.databaseTitle) else { return nil }
        guard let (data, resp) = try? await URLSession.shared.data(from: remote), (resp as? HTTPURLResponse)?.statusCode == 200, data.count > 100 else { return nil }
        let name = "\(game.id.uuidString).png"
        do { try data.write(to: LibraryPaths.covers.appendingPathComponent(name), options: .atomic) } catch { return nil }
        return name
    }

    static func setCover(imageData: Data, for game: Game) -> String? {
        let name = "\(game.id.uuidString)-custom.png"
        do { try imageData.write(to: LibraryPaths.covers.appendingPathComponent(name), options: .atomic) } catch { return nil }
        return name
    }
}
