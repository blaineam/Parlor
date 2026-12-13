// SPDX-License-Identifier: AGPL-3.0-or-later
#if os(tvOS)
import UIKit
import ImageIO
import TVServices

/// Writes the Top Shelf snapshot (and small pictures of the player's own covers or last frames) into the App Group container.
/// Only games already in the library appear, only their title, system and picture, and nothing leaves the device.
@MainActor enum TopShelfPublisher {
    /// Changes whenever something the shelf shows changes, so the library view republishes then and only then.
    static func signature(_ games: [Game]) -> Int {
        var h = Hasher()
        let resumed = resumeTimes()
        for g in games { h.combine(g.id); h.combine(g.title); h.combine(g.lastPlayedAt); h.combine(g.isFavorite); h.combine(g.coverFileName); h.combine(resumed[g.id.uuidString]) }
        return h.finalize()
    }

    /// When each game's newest state was written on ANY of the player's devices (the Continue playing shelf's resume points), so a game just
    /// played on the iPhone moves to the front of the Top Shelf as soon as its state arrives, before the library row's own date does.
    private static func resumeTimes() -> [String: Date] {
        Dictionary(SyncService.shared.resumePoints.map { ($0.gameID, $0.modifiedAt) }, uniquingKeysWith: max)
    }

    static func publish(_ games: [Game]) {
        guard let dir = TopShelfShared.directory else { return }   // no App Group (unsigned build): the static Top Shelf image stays
        let images = TopShelfShared.imagesDirectory(in: dir)
        try? FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        let mode = UserDefaults.standard.string(forKey: LastFrame.coverModeKey) ?? LastFrame.Mode.artwork.rawValue
        let byID = Dictionary(games.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var used = Set<String>()
        let resumed = resumeTimes()
        let candidates = games.map { TopShelfCandidate(id: $0.id, title: $0.title, systemName: $0.systemName, lastPlayedAt: [$0.lastPlayedAt, resumed[$0.id.uuidString]].compactMap { $0 }.max(), isFavorite: $0.isFavorite) }
        let snap = TopShelfBuilder.snapshot(from: candidates) { c in
            guard let g = byID[c.id] else { return nil }
            let src = LastFrame.shows(g, mode: mode) ? LastFrame.url(for: g) : (g.coverFileExists ? g.coverURL : nil)
            guard let src else { return nil }
            let name = "\(c.id.uuidString).jpg"
            used.insert(name)
            let dest = images.appendingPathComponent(name)
            if !isFresh(dest, than: src) { guard let d = thumbnail(of: src) else { used.remove(name); return nil }; try? d.write(to: dest, options: .atomic) }
            return name
        }
        try? TopShelfShared.write(snap, to: dir)
        for f in (try? FileManager.default.contentsOfDirectory(atPath: images.path)) ?? [] where !used.contains(f) {
            try? FileManager.default.removeItem(at: images.appendingPathComponent(f))
        }
        TVTopShelfContentProvider.topShelfContentDidChange()
    }

    private static func isFresh(_ dest: URL, than src: URL) -> Bool {
        let d = (try? dest.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        let s = (try? src.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        guard let d, let s else { return false }
        return d >= s
    }

    /// A JPEG no larger than 600 px on its long side.
    private static func thumbnail(of url: URL) -> Data? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                     kCGImageSourceThumbnailMaxPixelSize: 600] as CFDictionary) else { return nil }
        return UIImage(cgImage: img).jpegData(compressionQuality: 0.85)
    }
}
#endif
