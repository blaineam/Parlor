// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Host-side roster rules. Pure value logic so it is easy to reason about: seats are slots 0...3 handed
/// out in join order; a member keeps its seat across reconnects (matched by token, not relay peer id).
extension Roster {
    var freeSlots: [Int] { (0..<maxPlayers).filter { s in !members.contains { $0.slots.contains(s) } } }

    mutating func hello(token: String, peerID: Int, couch: Int, spectate: Bool, platform: String = "") {
        if let i = members.firstIndex(where: { $0.token == token }) {
            members[i].peerID = peerID          // rejoin: same seat, new connection
            if !platform.isEmpty { members[i].platform = platform }
            return
        }
        guard !started else {                    // mid-match newcomers can only watch
            members.append(Member(token: token, peerID: peerID, ready: true, spectator: true, platform: platform))
            return
        }
        var m = Member(token: token, peerID: peerID)
        m.platform = platform
        if spectate { m.spectator = true; m.ready = true }
        else {
            let want = min(max(1, couch), maxPlayers)
            let free = freeSlots
            if free.isEmpty { m.spectator = true; m.ready = true }   // table is full: spectate
            else { m.slots = Array(free.prefix(want)) }
        }
        members.append(m)
    }

    mutating func setCouch(token: String, n: Int) {
        guard !started, let i = members.firstIndex(where: { $0.token == token }), !members[i].spectator else { return }
        members[i].slots = []
        let free = freeSlots
        members[i].slots = Array(free.prefix(min(max(1, n), maxPlayers)))
        if members[i].slots.isEmpty { members[i].spectator = true; members[i].ready = true }
    }

    mutating func setReady(token: String, _ on: Bool) {
        if let i = members.firstIndex(where: { $0.token == token }), !members[i].spectator { members[i].ready = on }
    }

    /// A connection dropped. Before the match the member is removed (seat freed); during it the seat is kept.
    mutating func disconnected(peerID: Int) {
        guard let i = members.firstIndex(where: { $0.peerID == peerID }) else { return }
        if started { members[i].peerID = -1 } else { members.remove(at: i) }
    }

    var allReady: Bool { let p = members.filter { !$0.spectator }; return !p.isEmpty && p.allSatisfy(\.ready) }
}

/// Pre-game lobby rules (docs/NETPLAY.md, "Pre-game lobby"). Pure value logic, host side.
enum LobbyLogic {
    /// The games every seated player has: same core and, when both sides know a crc, the same crc. `host` is the host's own
    /// library, `guests` one library per other seated player (a player who has sent nothing counts as an empty library).
    /// `allowed` is the allow-list check for the table's device kinds. At most 300, sorted by title.
    static func common(host: [NetGame], guests: [[NetGame]], allowed: (NetGame) -> Bool) -> [NetGame] {
        var seen = Set<String>()
        var out: [NetGame] = []
        for g in host {
            guard !g.core.isEmpty, seen.insert(g.key).inserted else { continue }
            guard guests.allSatisfy({ lib in lib.contains { $0.matches(g) } }), allowed(g) else { continue }
            out.append(g)
        }
        out.sort {
            let c = $0.title.localizedCaseInsensitiveCompare($1.title)
            return c == .orderedSame ? $0.key < $1.key : c == .orderedAscending
        }
        return Array(out.prefix(NetGame.maxList))
    }
}

extension Roster {
    /// The suggestion from this member, if any.
    func pick(of token: String) -> Pick? { picks.first { $0.token == token } }

    /// A member says "let's play this". Accepted only while picking, from a member of the room, for an entry present in `common`;
    /// it replaces that member's previous suggestion (which moves to the end). Returns whether the roster changed.
    @discardableResult
    mutating func suggest(token: String, core: String, crc: String, common: [NetGame]) -> Bool {
        guard pre, !started, members.contains(where: { $0.token == token }) else { return false }
        let want = NetGame(core: core, crc: crc, title: "", sys: "")
        guard !core.isEmpty, let entry = common.first(where: { $0.matches(want) }) else { return false }
        picks.removeAll { $0.token == token }
        picks.append(Pick(token: token, game: entry))
        if picks.count > Roster.maxPicks { picks.removeFirst(picks.count - Roster.maxPicks) }
        return true
    }

    @discardableResult
    mutating func unsuggest(token: String) -> Bool {
        let n = picks.count
        picks.removeAll { $0.token == token }
        return picks.count != n
    }

    /// Drops suggestions from people who left and, when `checkCommon`, suggestions no longer in `common`.
    mutating func prunePicks(common: [NetGame], checkCommon: Bool) {
        picks.removeAll { p in
            !members.contains { $0.token == p.token } || (checkCommon && !common.contains { $0.matches(p.game) })
        }
    }

    /// The host chooses a game from `common`. Sets the game, clears `pre`, the suggestions and everyone's ready, and re-seats
    /// people for the core's seat count. Returns false (nothing changed) if the room is not picking or the game is not common.
    @discardableResult
    mutating func choose(_ g: NetGame, maxPlayers max: Int, common: [NetGame]) -> Bool {
        guard pre, !started, let entry = common.first(where: { $0.matches(g) }) else { return false }
        core = entry.core; title = entry.title; crc = entry.crc
        maxPlayers = Swift.min(4, Swift.max(1, max))
        pre = false
        picks = []
        reseat()
        for i in members.indices where !members[i].spectator { members[i].ready = false }
        return true
    }

    /// The host goes back to picking, until the match has started.
    @discardableResult
    mutating func backToPicking() -> Bool {
        guard !pre, !started else { return false }
        core = ""; title = ""; crc = ""; maxPlayers = 4
        pre = true
        picks = []
        for i in members.indices where !members[i].spectator { members[i].ready = false }
        return true
    }

    /// Seats everyone again for the current `maxPlayers`, keeping join order and each player's couch size.
    /// Someone left without a seat becomes a watcher.
    mutating func reseat() {
        let seated = members.indices.filter { !members[$0].spectator }
        let wants = seated.map { Swift.max(1, members[$0].slots.count) }
        for i in seated { members[i].slots = [] }
        for (n, i) in seated.enumerated() {
            let take = Array(freeSlots.prefix(Swift.min(wants[n], maxPlayers)))
            if take.isEmpty { members[i].spectator = true; members[i].ready = true } else { members[i].slots = take }
        }
    }
}
