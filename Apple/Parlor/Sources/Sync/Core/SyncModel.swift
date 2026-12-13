// SPDX-License-Identifier: AGPL-3.0-or-later
import CryptoKit
import Foundation

/// What a synced item is. Drives the conflict policy.
enum ItemKind: Equatable, Hashable, Sendable {
    case sram
    case state(slot: Int)
    case autoState
    case setting

    var isState: Bool { if case .state = self { return true }; if case .autoState = self { return true }; return false }
}

/// Stable record name for a synced item. Format: `<gameUUID>.sram`, `<gameUUID>.slot.3`, `<gameUUID>.auto`, `settings.<key>`.
/// A diverged-SRAM copy is `<gameUUID>.sram.alt`.
struct ItemID: Hashable, Codable, Sendable, CustomStringConvertible {
    let raw: String
    init(raw: String) { self.raw = raw }
    static func sram(_ g: String) -> ItemID { .init(raw: "\(g).sram") }
    static func sramAlt(_ g: String) -> ItemID { .init(raw: "\(g).sram.alt") }
    static func slot(_ g: String, _ n: Int) -> ItemID { .init(raw: "\(g).slot.\(n)") }
    static func auto(_ g: String) -> ItemID { .init(raw: "\(g).auto") }
    static func setting(_ key: String) -> ItemID { .init(raw: "settings.\(key)") }
    var description: String { raw }

    var kind: ItemKind {
        if raw.hasPrefix("settings.") { return .setting }
        if raw.hasSuffix(".sram") || raw.hasSuffix(".sram.alt") { return .sram }
        if raw.hasSuffix(".auto") { return .autoState }
        if let r = raw.range(of: ".slot."), let n = Int(raw[r.upperBound...]) { return .state(slot: n) }
        return .setting
    }
    /// `<gameUUID>.rom`: the game file's manifest / upload status (handled by RomSync).
    var isROM: Bool { raw.hasSuffix(".rom") }
    var isAlt: Bool { raw.hasSuffix(".sram.alt") }
    /// Game UUID string for game-scoped items.
    var gameID: String? { raw.hasPrefix("settings.") ? nil : String(raw.prefix { $0 != "." }) }
}

/// Metadata for one version of an item. The bytes travel separately (CKAsset).
struct SyncEntry: Codable, Equatable, Sendable {
    var id: ItemID
    var hash: String
    var size: Int
    var modifiedAt: Date
    var deviceID: String
    var deviceName: String
    /// Core id (+ version when known). A state is only loadable by the same tag.
    var coreTag: String = ""
    var gameTitle: String = ""
    var systemID: String = ""
    var playSeconds: Double = 0
    var thumbnail: Data?
    /// When the writing device started the session this state belongs to (auto states only; nil from older builds).
    /// A device that is playing a game yields it to a device whose session started later (see `HandoverPolicy`).
    var sessionStartedAt: Date?
    /// Opaque server version, used for optimistic concurrency on upload.
    var remoteTag: String?
}

enum Hashing {
    static func sha256Hex(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }
    /// Battery RAM that never held progress (all 0x00 or all 0xFF) must never beat a real save.
    static func isBlank(_ d: Data) -> Bool { d.isEmpty || d.allSatisfy { $0 == 0 } || d.allSatisfy { $0 == 0xFF } }
}

enum SyncError: Error, Equatable {
    case offline
    case notSignedIn
    case quotaExceeded
    case rateLimited(retryAfter: TimeInterval)
    /// Server copy changed since we last looked; carries the fresher metadata.
    case conflict
    case notFound
    case transient(String)

    var isRetryable: Bool {
        switch self { case .offline, .rateLimited, .transient, .conflict: true; default: false }
    }
}
