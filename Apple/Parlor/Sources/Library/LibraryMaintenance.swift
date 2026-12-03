// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Observation
import SwiftData

/// Settings > Library: identifies games against the databases and fetches artwork, with live progress and the reason
/// for every game that could not be handled. Runs on the main actor; the heavy work (hashing, network) is awaited off it.
@MainActor
@Observable
final class LibraryMaintenance {
    enum Phase: Equatable { case idle, identifying, artwork }
    struct Row: Identifiable, Equatable {
        let id = UUID()
        var title: String
        var system: String
        var reason: String
    }

    private(set) var phase: Phase = .idle
    private(set) var done = 0
    private(set) var total = 0
    private(set) var current = ""
    /// One-line result of the last run.
    private(set) var summary: String?
    /// Games the last run could not identify or find artwork for, each with the reason.
    private(set) var problems: [Row] = []
    private var cancelRequested = false
    private var lastStopped = false

    var isRunning: Bool { phase != .idle }
    var progress: Double { total == 0 ? 0 : Double(done) / Double(total) }
    var phaseTitle: String { phase == .identifying ? "Identifying games" : phase == .artwork ? "Fetching artwork" : "" }

    func cancel() { cancelRequested = true }

    /// Games the databases can know about: not Parlor's own, not bundled homebrew with its own details.
    static func candidates(_ games: [Game]) -> [Game] { games.filter { !$0.isNative && $0.starterID.isEmpty } }

    func identify(_ games: [Game], context: ModelContext) async {
        guard !isRunning else { return }
        let all = Self.candidates(games)
        let pinned = all.filter { !$0.identified && $0.identityPinned }.count
        let todo = all.filter { !$0.identified && !$0.identityPinned }
        begin(.identifying, total: todo.count)
        var matched = 0
        var reasons: [String: Int] = [:]
        for g in todo {
            if cancelRequested { break }
            current = g.title
            let r = await Importer.identify(g, download: true)
            if r.isMatch { matched += 1 } else {
                problems.append(Row(title: g.title, system: g.systemShort, reason: r.reason))
                reasons[r.reason, default: 0] += 1
            }
            done += 1
            if done % 10 == 0 { try? context.save() }
        }
        try? context.save()
        let already = all.count - todo.count - pinned
        var s = todo.isEmpty ? (pinned == 0 ? "All \(all.count) games are already identified." : "Nothing left to identify automatically.") : "Identified \(matched) of \(todo.count)."
        if already > 0 && !todo.isEmpty { s += " \(already) were already identified." }
        if let top = reasons.max(by: { $0.value < $1.value }), matched < todo.count { s += " Most common reason: \(top.key.lowercasedFirst)." }
        if pinned > 0 { s += " \(pinned) you set by hand \(pinned == 1 ? "was" : "were") left alone." }
        if matched < todo.count && !cancelRequested { s += " For the rest, open the game's menu and choose Identify to pick it from the list." }
        if cancelRequested { s = "Stopped. " + s }
        finish(s)
    }

    func fetchArtwork(_ games: [Game], context: ModelContext) async {
        guard !isRunning else { return }
        let todo = Self.candidates(games).filter { $0.coverFileName.isEmpty }
        begin(.artwork, total: todo.count)
        var added = 0
        var offline = false
        for g in todo {
            if cancelRequested { break }
            current = g.title
            if !g.identified && !g.identityPinned { await Importer.identify(g, download: true) }
            let r = await ArtworkService.refresh(g)
            if case .fetched = r { added += 1 } else {
                problems.append(Row(title: g.title, system: g.systemShort, reason: r.reason))
                if case .offline = r { offline = true }
            }
            done += 1
            if offline && done >= 2 && added == 0 { break }   // no connection: report it once instead of timing out per game
        }
        try? context.save()
        var s = todo.isEmpty ? "Every game already has artwork." : "Added artwork for \(added) of \(todo.count)."
        if offline && added == 0 { s = "Could not reach the artwork server. Check the internet connection and try again." }
        else if cancelRequested { s = "Stopped. " + s }
        finish(s)
    }

    /// Both steps in order, for the single button.
    func identifyAndFetch(_ games: [Game], context: ModelContext) async {
        await identify(games, context: context)
        guard !lastStopped else { return }
        let first = summary ?? "", firstProblems = problems
        await fetchArtwork(games, context: context)
        summary = first + " " + (summary ?? "")
        problems = firstProblems + problems
    }

    private func begin(_ p: Phase, total: Int) {
        phase = p; done = 0; self.total = total; current = ""; summary = nil; problems = []; cancelRequested = false
    }
    private func finish(_ s: String) { lastStopped = cancelRequested; phase = .idle; summary = s; current = ""; cancelRequested = false }
}

private extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}
