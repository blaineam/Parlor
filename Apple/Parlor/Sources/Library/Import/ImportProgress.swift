// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Observation

/// Thread-safe cancel flag readable from background import work.
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.lock(); value = true; lock.unlock() }
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
}

/// Observable state of one import run: counts, a status per entry, and cancel. UI can bind to it freely.
@MainActor @Observable
final class ImportProgress {
    enum Status: Equatable, Sendable {
        case waiting, working, added, duplicate
        case unsupported(String), failed(String)
    }
    struct Item: Identifiable, Equatable, Sendable {
        let id = UUID()
        var name: String
        var status: Status
    }

    private(set) var phase = "Looking for games"
    private(set) var items: [Item] = []
    private(set) var total = 0
    private(set) var current = ""
    private(set) var isFinished = false
    private(set) var wasCancelled = false
    @ObservationIgnored let cancelFlag = CancelFlag()

    var completed: Int { items.filter { $0.status != .waiting && $0.status != .working }.count }
    var added: Int { items.filter { $0.status == .added }.count }
    var duplicates: Int { items.filter { $0.status == .duplicate }.count }
    var problems: [Item] { items.filter { if case .unsupported = $0.status { return true }; if case .failed = $0.status { return true }; return false } }
    var fraction: Double { total == 0 ? 0 : Double(completed) / Double(total) }

    func cancel() { cancelFlag.set(); wasCancelled = true }

    func setPhase(_ s: String) { phase = s }
    func setCurrent(_ s: String) { current = s }
    func plan(_ names: [String]) { items = names.map { Item(name: $0, status: .waiting) }; total = names.count }
    func addSkipped(name: String, reason: String) { items.append(Item(name: name, status: .unsupported(reason))); total = items.count }
    func set(_ index: Int, _ status: Status) { if items.indices.contains(index) { items[index].status = status } }
    func finish() { isFinished = true; current = ""; phase = wasCancelled ? "Stopped" : "Done" }
}
