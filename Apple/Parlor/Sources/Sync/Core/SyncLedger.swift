// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

struct ConflictRecord: Codable, Equatable, Sendable, Identifiable {
    var id: ItemID            // the primary item
    var altID: ItemID?        // the preserved other copy (SRAM keep-both)
    var detectedAt: Date
    var summary: String
}

/// Persisted sync memory: the agreed base per item, the server change token, and the offline queue.
struct SyncLedger: Codable, Equatable, Sendable {
    var token: Data?
    var base: [String: String] = [:]          // ItemID.raw -> hash both sides agreed on
    var remote: [String: SyncEntry] = [:]     // latest known remote metadata (powers the Continue shelf offline)
    var pending: Set<String> = []             // locally changed, not yet uploaded
    var conflicts: [ConflictRecord] = []
    var lastSuccess: Date?

    static func load(from url: URL) -> SyncLedger {
        guard let d = try? Data(contentsOf: url), let l = try? JSONDecoder().decode(SyncLedger.self, from: d) else { return SyncLedger() }
        return l
    }
    func save(to url: URL) {
        if let d = try? JSONEncoder().encode(self) { try? d.write(to: url, options: .atomic) }
    }
}
