// SPDX-License-Identifier: AGPL-3.0-or-later
// Neon Club cloud-library tools: choosing which downloaded games to free from THIS device. Pure logic, no I/O.
// The games stay in the user's own iCloud library (their account, their quota) and download again when opened. Nothing here
// uploads, hosts or indexes anything; it only decides which local copies of files the cloud already holds may be removed.
import Foundation

/// One downloaded game as the planner sees it (mapped from the library by the app).
public struct OffloadCandidate: Equatable, Sendable {
    public var id: String
    public var title: String
    /// Bytes the local copy occupies.
    public var localBytes: Int64
    /// iCloud holds a copy, so removing the local one is safe. Games that are only on this device are never offered.
    public var inCloud: Bool
    /// Pinned by the user with "Keep downloaded": never removed automatically.
    public var pinned: Bool
    public var lastPlayed: Date?
    public init(id: String, title: String, localBytes: Int64, inCloud: Bool, pinned: Bool, lastPlayed: Date?) {
        self.id = id; self.title = title; self.localBytes = localBytes; self.inCloud = inCloud; self.pinned = pinned; self.lastPlayed = lastPlayed
    }
    /// May be removed from this device at all.
    public var removable: Bool { inCloud && localBytes > 0 }
}

/// "Free games I have not played for N days, but only when space is short."
public struct AutoOffloadRule: Codable, Equatable, Sendable {
    public var enabled = false
    /// Games untouched for this many days qualify.
    public var unplayedDays = 60
    /// The rule acts only when free space is below this many bytes (0 = act regardless of free space).
    public var belowFreeBytes: Int64 = 4 * 1024 * 1024 * 1024
    public init(enabled: Bool = false, unplayedDays: Int = 60, belowFreeBytes: Int64 = 4 * 1024 * 1024 * 1024) {
        self.enabled = enabled; self.unplayedDays = unplayedDays; self.belowFreeBytes = belowFreeBytes
    }
}

public enum OffloadPlanner {
    /// Largest first: the quickest way to get space back.
    public static func bySize(_ games: [OffloadCandidate]) -> [OffloadCandidate] {
        games.filter(\.removable).sorted { ($0.localBytes, $1.title) > ($1.localBytes, $0.title) }
    }

    /// Ids the user's explicit selection may free: anything chosen that is safe to remove (in iCloud, has a local copy).
    /// Pinned games are included when the user chose them by hand; the rule below never picks them.
    public static func manual(selected: Set<String>, games: [OffloadCandidate]) -> [String] {
        games.filter { selected.contains($0.id) && $0.removable }.map(\.id)
    }

    /// What the auto rule would free now: unpinned, in iCloud, not played within `unplayedDays`, oldest first, and only
    /// as many as it takes to get back above `belowFreeBytes` (all qualifying games when the threshold is 0).
    public static func auto(rule: AutoOffloadRule, games: [OffloadCandidate], freeBytes: Int64, now: Date = Date()) -> [String] {
        guard rule.enabled else { return [] }
        if rule.belowFreeBytes > 0 && freeBytes >= rule.belowFreeBytes { return [] }
        let cutoff = now.addingTimeInterval(-Double(max(1, rule.unplayedDays)) * 86_400)
        let old = games.filter { $0.removable && !$0.pinned && ($0.lastPlayed ?? .distantPast) < cutoff }
            .sorted { ($0.lastPlayed ?? .distantPast, $0.title) < ($1.lastPlayed ?? .distantPast, $1.title) }
        guard rule.belowFreeBytes > 0 else { return old.map(\.id) }
        var free = freeBytes, out: [String] = []
        for g in old where free < rule.belowFreeBytes { out.append(g.id); free += g.localBytes }
        return out
    }

    /// Bytes a set of ids would free.
    public static func bytes(of ids: [String], games: [OffloadCandidate]) -> Int64 {
        let s = Set(ids); return games.filter { s.contains($0.id) }.reduce(0) { $0 + $1.localBytes }
    }
}
