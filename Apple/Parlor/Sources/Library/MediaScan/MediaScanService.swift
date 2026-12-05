// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Real cartridge and disc scans for the games in the library: fetched in the background (like covers), kept as small bytes on the
/// game row so they sync to every device, and drawn by `MediaObject` in place of the generated label. Off unless the player opted in
/// and the build carries ScreenScraper credentials; a game with no scan simply keeps its generated label.
enum MediaScanService {
    /// A game worth looking up: identified or at least hashed, a real system, no scan yet, and no recent miss.
    @MainActor
    static func needsScan(_ g: Game, now: Date = Date()) -> Bool {
        guard g.mediaScanData == nil, !g.isNative, g.system != nil, ScreenScraperClient.systemIDs[g.systemID] != nil else { return false }
        guard !g.databaseTitle.isEmpty || !g.crc32.isEmpty || !g.sha1.isEmpty || !g.fileName.isEmpty else { return false }
        if let miss = g.mediaScanMissAt, now.timeIntervalSince(miss) < missMemory { return false }
        return true
    }

    /// A miss is remembered (and synced) for 30 days, so a library is not re-queried on every launch.
    static let missMemory: TimeInterval = 30 * 24 * 3600
    /// Within a session a transient failure is retried after this long.
    nonisolated(unsafe) static var retryAfter: TimeInterval = 300
    @MainActor private static var running = false
    @MainActor private static var tried: [UUID: Date] = [:]
    /// Credentials refused or limit reached: no more calls until this moment.
    @MainActor static var pausedUntil = Date.distantPast

    /// Fetches scans for games that lack one. Returns how many were added. Never blocks game files or covers.
    @MainActor @discardableResult
    static func backfill(_ games: [Game], limit: Int = 25, config: ScreenScraperConfig? = ScreenScraperConfig.current, enabled: Bool = ScreenScraperConfig.userEnabled) async -> Int {
        guard enabled, let config, !running, Date() >= pausedUntil else { return 0 }
        running = true; defer { running = false }
        var added = 0, attempts = 0
        for g in games where needsScan(g) && (tried[g.id].map { Date().timeIntervalSince($0) > retryAfter } ?? true) {
            if attempts >= limit || Task.isCancelled { break }
            attempts += 1
            tried[g.id] = Date()
            let r = await ScreenScraperClient.fetchScan(config: config, game: g)
            if Task.isCancelled { tried[g.id] = nil; break }   // the list changed under us: not a verdict on this game
            switch r {
            case .found(let png):
                g.mediaScanData = png; g.mediaScanMissAt = nil; tried[g.id] = nil
                ArtworkRevision.shared.value += 1
                added += 1
            case .notFound:
                g.mediaScanMissAt = Date()
            case .quota:
                pausedUntil = Date().addingTimeInterval(3600); tried[g.id] = nil
                return added
            case .rejected:
                pausedUntil = Date().addingTimeInterval(24 * 3600); tried[g.id] = nil
                return added
            case .offline:
                tried[g.id] = nil
                return added
            case .failed:
                break   // retried after `retryAfter`
            }
        }
        return added
    }

    /// Forgets every scan (Settings > turn off, or "Remove downloaded scans"). The generated labels come back.
    @MainActor
    static func clearAll(_ games: [Game]) {
        for g in games where g.mediaScanData != nil || g.mediaScanMissAt != nil { g.mediaScanData = nil; g.mediaScanMissAt = nil }
        cache.removeAllObjects()
        ArtworkRevision.shared.value += 1
    }

    // MARK: drawing

    private static let cache = NSCache<NSString, PlatformImage>()
    #if canImport(UIKit)
    typealias PlatformImage = UIImage
    #else
    typealias PlatformImage = NSImage
    #endif

    /// The scan as an image, decoded once per game and byte count.
    @MainActor
    static func image(for g: Game) -> Image? {
        guard let d = g.mediaScanData, !d.isEmpty else { return nil }
        let key = "\(g.id.uuidString)-\(d.count)" as NSString
        let img: PlatformImage
        if let c = cache.object(forKey: key) { img = c } else {
            guard let n = PlatformImage(data: d) else { return nil }
            cache.setObject(n, forKey: key); img = n
        }
        #if canImport(UIKit)
        return Image(uiImage: img)
        #else
        return Image(nsImage: img)
        #endif
    }
}
