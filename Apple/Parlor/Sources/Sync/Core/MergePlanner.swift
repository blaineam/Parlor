// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

enum SRAMConflictPolicy: String, Codable, Sendable { case keepBoth, newestWins }

/// Snapshot of one side for the three-way merge. `nil` means absent.
struct Side: Equatable, Sendable {
    var hash: String
    var modifiedAt: Date
    var deviceID: String
    var blank: Bool = false
}

enum MergeAction: Equatable, Sendable {
    case none
    case upload
    case download
    /// Diverged states: keep the newer, archive the other (recoverable from backups).
    case takeNewer(upload: Bool, archiveLoser: Bool)
    /// Diverged SRAM: primary gets the newer, the other is preserved as `.sram.alt` on both sides and flagged.
    case keepBoth(newerIsLocal: Bool)
}

/// Pure three-way merge. `base` is the hash both sides last agreed on (nil = never synced).
enum MergePlanner {
    static func decide(kind: ItemKind, local: Side?, remote: Side?, base: String?, sramPolicy: SRAMConflictPolicy = .keepBoth) -> MergeAction {
        switch (local, remote) {
        case (nil, nil): return .none
        case (let l?, nil): _ = l; return .upload        // remote missing (or deleted elsewhere): never lose the local copy
        case (nil, _?): return .download
        case (let l?, let r?):
            if l.hash == r.hash { return .none }
            let localChanged = l.hash != base
            let remoteChanged = r.hash != base
            if !remoteChanged { return .upload }
            if !localChanged { return .download }
            // both changed since base (or never synced and different)
            switch kind {
            case .setting:
                return newer(l, r) ? .takeNewer(upload: true, archiveLoser: false) : .takeNewer(upload: false, archiveLoser: false)
            case .state, .autoState:
                let lNew = newer(l, r)
                return .takeNewer(upload: lNew, archiveLoser: true)
            case .sram:
                if l.blank { return .download }
                if r.blank { return .upload }
                if sramPolicy == .newestWins { return .takeNewer(upload: newer(l, r), archiveLoser: true) }
                return .keepBoth(newerIsLocal: newer(l, r))
            }
        }
    }

    /// Last writer wins; exact ties break on deviceID so every device picks the same winner.
    static func newer(_ l: Side, _ r: Side) -> Bool {
        if l.modifiedAt != r.modifiedAt { return l.modifiedAt > r.modifiedAt }
        return l.deviceID > r.deviceID
    }
}
