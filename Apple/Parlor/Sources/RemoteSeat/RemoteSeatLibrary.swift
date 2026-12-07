// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// One game as a browser guest sees it: a name and a system, nothing about files or paths.
struct RemoteLibraryEntry: Equatable, Sendable {
    var title: String
    var system: String
}

/// The library listing sent to guests so the table can pick the next game together.
enum RemoteLibrary {
    /// Games per data-channel message, small enough that a long library never stalls the video behind one huge send.
    static let pageSize = 60
    /// The most games ever listed.
    static let limit = 3000

    static func messages(_ list: [RemoteLibraryEntry]) -> [[String: Any]] {
        let all = Array(list.prefix(limit))
        guard !all.isEmpty else { return [["t": "lib", "o": 0, "total": 0, "g": [[String]]()]] }
        return stride(from: 0, to: all.count, by: pageSize).map { o in
            ["t": "lib", "o": o, "total": all.count, "g": all[o..<min(o + pageSize, all.count)].map { [String($0.title.prefix(80)), String($0.system.prefix(32))] }]
        }
    }
}
