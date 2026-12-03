// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import SwiftData

/// The same ROM imported on two devices before they synced yields two `Game` rows. Keep the earliest, fold the rest
/// into it. Saves are moved over only if the survivor has none; otherwise the extra copy goes to Backups (never deleted).
@MainActor
enum LibraryDedupe {
    static func run(_ context: ModelContext) {
        guard let all = try? context.fetch(FetchDescriptor<Game>()) else { return }
        let groups = Dictionary(grouping: all.filter { !$0.crc32.isEmpty && $0.systemID != "parlor" }, by: { "\($0.crc32)|\($0.systemID)" })
        var changed = false
        for (_, rows) in groups where rows.count > 1 {
            let sorted = rows.sorted { ($0.addedAt, $0.id.uuidString) < ($1.addedAt, $1.id.uuidString) }
            let keep = sorted[0]
            for dup in sorted.dropFirst() {
                fold(dup, into: keep)
                if dup.fileName != keep.fileName, let u = dup.romStorageURL { try? FileManager.default.removeItem(at: u) }
                keep.playSeconds = max(keep.playSeconds, dup.playSeconds)
                if let d = dup.lastPlayedAt, d > (keep.lastPlayedAt ?? .distantPast) { keep.lastPlayedAt = d }
                keep.isFavorite = keep.isFavorite || dup.isFavorite
                context.delete(dup); changed = true
            }
        }
        if changed { try? context.save() }
    }

    private static func fold(_ dup: Game, into keep: Game) {
        let store = FileLocalStore.shared
        let ids = ((try? store.ids()) ?? []).filter { $0.gameID == dup.id.uuidString }
        for id in ids {
            guard let d = try? store.read(id) else { continue }
            let target = ItemID(raw: id.raw.replacingOccurrences(of: dup.id.uuidString, with: keep.id.uuidString))
            if (try? store.read(target)) == nil, var e = d.meta ?? Optional(SyncEntry(id: target, hash: "", size: d.data.count, modifiedAt: d.modifiedAt, deviceID: SyncConfig.deviceID, deviceName: SyncConfig.deviceName)) {
                e.id = target; e.modifiedAt = d.modifiedAt
                try? store.write(target, data: d.data, entry: e)
                Task { @MainActor in SyncService.shared.localChanged(target) }
            } else {
                try? store.backup(target, data: d.data, entry: nil, reason: "duplicate-game-merge")
            }
            try? store.remove(id)
        }
    }
}
