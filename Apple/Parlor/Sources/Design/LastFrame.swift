// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// "Show the last frame instead of the artwork." Display side of the feature: a small JPEG per game that the player writes next to the
/// auto-resume state (`LastFrame.save`). Off by default; offered with auto-resume; per-game override; never synced.
/// The capture side (a clean game-only frame from the renderer) is the `parlor-capture` seam: call `LastFrame.save(jpeg:for:)` on every autosave.
enum LastFrame {
    enum Mode: String, CaseIterable, Identifiable { case artwork = "Artwork", lastFrame = "Last frame"; var id: String { rawValue } }

    static let coverModeKey = "library.coverShows"
    static func overrideKey(_ game: Game) -> String { "lastframe.override.\(game.id.uuidString)" }

    /// Lives beside the game's auto-resume state, so deleting the state deletes the frame.
    static func url(for game: Game) -> URL { LibraryPaths.stateDir(game.id).appendingPathComponent("lastframe.jpg") }

    /// Whether this game's card shows its last frame: the per-game override ("", "Artwork", "Last frame") wins over the global mode, and a frame must exist.
    static func shows(_ game: Game, mode global: String) -> Bool {
        let o = UserDefaults.standard.string(forKey: overrideKey(game)) ?? ""
        let mode = o.isEmpty ? global : o
        return mode == Mode.lastFrame.rawValue && FileManager.default.fileExists(atPath: url(for: game).path)
    }

    static func image(for game: Game) -> Image? {
        let p = url(for: game).path
        #if os(macOS)
        return NSImage(contentsOfFile: p).map(Image.init(nsImage:))
        #else
        return UIImage(contentsOfFile: p).map(Image.init(uiImage:))
        #endif
    }

    static func save(jpeg: Data, for game: Game) { try? jpeg.write(to: url(for: game), options: .atomic) }
    static func delete(for game: Game) { try? FileManager.default.removeItem(at: url(for: game)) }
    static func clearAll(_ games: [Game]) { games.forEach(delete(for:)) }
}
