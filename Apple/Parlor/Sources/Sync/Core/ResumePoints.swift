// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// One "Continue playing" card: the freshest auto state for a game on any device.
struct ResumePoint: Equatable, Identifiable, Sendable {
    enum Availability: Equatable, Sendable {
        case local                // this device has the newest state
        case needsDownload        // newest state is in the cloud; fetch before launch
        case incompatible         // newest state is from a different core build; fall back to local if any
    }
    var id: String { gameID }
    var gameID: String
    var title: String
    var systemID: String
    var modifiedAt: Date
    var deviceName: String
    var fromThisDevice: Bool
    var thumbnail: Data?
    var availability: Availability
}

enum ResumeResolver {
    struct LocalAuto: Sendable { var gameID: String; var hash: String; var modifiedAt: Date; var title: String; var systemID: String; var coreTag: String }

    /// Newest resume point per game across this device and the cloud. Works fully offline from cached remote metadata.
    /// - `coreTag(for:)` is what this device would load the game with; remote states from another tag are not loadable.
    static func points(local: [LocalAuto], remote: [SyncEntry], thisDevice: String, now: Date = Date(), maxAge: TimeInterval = 60 * 60 * 24 * 90,
                       coreTag: (String) -> String?) -> [ResumePoint] {
        var best: [String: ResumePoint] = [:]
        func consider(_ p: ResumePoint) {
            guard now.timeIntervalSince(p.modifiedAt) < maxAge else { return }
            if let cur = best[p.gameID], cur.modifiedAt > p.modifiedAt { return }
            best[p.gameID] = p
        }
        let localByGame = Dictionary(local.map { ($0.gameID, $0) }, uniquingKeysWith: { a, b in a.modifiedAt > b.modifiedAt ? a : b })
        for l in local {
            consider(.init(gameID: l.gameID, title: l.title, systemID: l.systemID, modifiedAt: l.modifiedAt, deviceName: "", fromThisDevice: true, thumbnail: nil, availability: .local))
        }
        for r in remote where r.id.kind == .autoState && !r.id.isAlt {
            guard let g = r.id.gameID else { continue }
            let l = localByGame[g]
            if l?.hash == r.hash {
                // same bytes: report the cloud metadata (device name, thumbnail) but it is already local
                consider(.init(gameID: g, title: r.gameTitle, systemID: r.systemID, modifiedAt: r.modifiedAt, deviceName: r.deviceName, fromThisDevice: r.deviceID == thisDevice, thumbnail: r.thumbnail, availability: .local))
                continue
            }
            let compatible = coreTag(g).map { $0 == r.coreTag || r.coreTag.isEmpty } ?? false
            consider(.init(gameID: g, title: r.gameTitle, systemID: r.systemID, modifiedAt: r.modifiedAt, deviceName: r.deviceName,
                           fromThisDevice: r.deviceID == thisDevice, thumbnail: r.thumbnail, availability: compatible ? .needsDownload : .incompatible))
        }
        // Prefer a loadable point: if the newest is incompatible but a local one exists, show the local one.
        for (g, p) in best where p.availability == .incompatible {
            if let l = localByGame[g] {
                best[g] = .init(gameID: g, title: l.title, systemID: l.systemID, modifiedAt: l.modifiedAt, deviceName: "", fromThisDevice: true, thumbnail: nil, availability: .local)
            }
        }
        return best.values.sorted { $0.modifiedAt > $1.modifiedAt }
    }
}
