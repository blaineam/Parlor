// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Host-side roster rules. Pure value logic so it is easy to reason about: seats are slots 0...3 handed
/// out in join order; a member keeps its seat across reconnects (matched by token, not relay peer id).
extension Roster {
    var freeSlots: [Int] { (0..<maxPlayers).filter { s in !members.contains { $0.slots.contains(s) } } }

    mutating func setCaps(token: String, _ caps: [String]?) {
        if let i = members.firstIndex(where: { $0.token == token }) { members[i].caps = caps }
    }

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
        let want = isStream && owner != token ? 1 : n   // a streamed seat is one controller per device
        members[i].slots = Array(free.prefix(min(max(1, want), maxPlayers)))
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

    /// Start of the match: seat numbers run from 0 without gaps (an unowned slot would never confirm). A streamed game's owner sits first:
    /// a stream's own controllers come before its guests'.
    mutating func compactSeats() {
        var next = 0
        let order = members.indices.filter { !members[$0].spectator }
        for i in order.filter({ isStream && members[$0].token == owner }) + order.filter({ !isStream || members[$0].token != owner }) {
            let n = members[i].slots.count
            members[i].slots = Array(next..<next + n); next += n
        }
    }

    var allReady: Bool { let p = members.filter { !$0.spectator }; return !p.isEmpty && p.allSatisfy(\.ready) }
}

/// Pre-game lobby rules (docs/NETPLAY.md, "Pre-game lobby"). Pure value logic, host side.
enum LobbyLogic {
    /// The games every seated player has: same core and, when both sides know a crc, the same crc. `host` is the host's own
    /// library, `guests` one library per other seated player (a player who has sent nothing counts as an empty library).
    /// `allowed` is the allow-list check for the table's device kinds. At most 300, sorted by title.
    /// Host: how long to wait for a player's `lib` before computing without it.
    static let libGrace: TimeInterval = 3

    /// Whether the host must keep the previous common list for now: some seated player has not sent a `lib` yet and has been waited on
    /// for less than `libGrace` seconds. `waiting` maps each such player to when the host first noticed the missing list.
    static func holdCommon(waiting: [String: Date], now: Date, grace: TimeInterval = libGrace) -> Bool {
        waiting.values.contains { now.timeIntervalSince($0) < grace }
    }

    /// Guests take `common` and `roster` only from the host's relay peer id (nil = not known yet = refuse).
    static func fromHost(_ sender: Int, hostID: Int?) -> Bool { hostID != nil && sender == hostID }

    /// Host: `lib`, `suggest` and `unsuggest` count only from the relay peer id that owns the token.
    static func ownsToken(_ roster: Roster, token: String, sender: Int) -> Bool {
        roster.members.contains { $0.token == token && $0.peerID == sender }
    }

    /// Whether the table may pick from anyone's library: only when two or more are seated and nothing is in common besides the free games that
    /// come with Parlor (`shared` = the common games that do not). Everyone seated must be able to play a streamed game and someone must be
    /// able to stream one; otherwise the answer says why not.
    static func shelf(_ members: [Member], shared: Int) -> ShelfState {
        let seated = members.filter { !$0.spectator }
        if seated.count < 2 || shared > 0 { return .closed }
        if seated.contains(where: { $0.caps == nil }) { return .old }
        if seated.contains(where: { !$0.can(RoomCap.seat) }) { return .tv }
        return seated.contains { $0.can(RoomCap.stream) } ? .open : .off
    }

    /// The open shelves as one list, sorted by title: every seated player's games, each marked with its owner. The free games everyone has
    /// are left out: `common` lists them already.
    static func shelfRows(_ roster: Roster, shelves: [String: [NetGame]], common: [NetGame] = []) -> [NetGame] {
        guard roster.pre, roster.shelf == .open else { return [] }
        let all = roster.players.filter { $0.can(RoomCap.stream) }.flatMap { m in (shelves[m.token] ?? []).filter { g in !common.contains { $0.isEntry(g) } }.map { $0.owned(by: m.token) } }
        return all.sorted { let c = $0.title.localizedCaseInsensitiveCompare($1.title); return c == .orderedSame ? $0.owner < $1.owner : c == .orderedAscending }
    }

    static func search(_ games: [NetGame], _ query: String) -> [NetGame] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return q.isEmpty ? games : games.filter { $0.title.localizedCaseInsensitiveContains(q) }
    }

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

    /// `suggest` for a game in someone's library; `shelf` is that player's.
    @discardableResult
    mutating func suggest(token: String, from want: NetGame, shelf games: [NetGame]) -> Bool {
        guard shelf == .open, canStream(want.owner), let entry = games.first(where: { $0.isEntry(want) }) else { return false }
        return suggest(token: token, core: entry.core, crc: entry.crc, common: [entry.owned(by: want.owner)])
    }

    /// A seated player whose device can run their games for the room.
    func canStream(_ token: String) -> Bool { members.contains { $0.token == token && !$0.spectator && $0.can(RoomCap.stream) } }

    @discardableResult
    mutating func unsuggest(token: String) -> Bool {
        let n = picks.count
        picks.removeAll { $0.token == token }
        return picks.count != n
    }

    /// Drops suggestions from people who left and, when `checkCommon`, suggestions no longer in `common`.
    mutating func prunePicks(common: [NetGame], checkCommon: Bool) {
        let room = self   // the closure asks about the whole room while `picks` is being changed
        picks.removeAll { p in
            guard room.members.contains(where: { $0.token == p.token }) else { return true }
            if !p.game.owner.isEmpty { return !room.canStream(p.game.owner) || (checkCommon && room.shelf != .open) }
            return checkCommon && !common.contains { $0.matches(p.game) }
        }
    }

    /// The host chooses a game from `common`. Sets the game, clears `pre`, the suggestions and everyone's ready, and re-seats
    /// people for the core's seat count. Returns false (nothing changed) if the room is not picking or the game is not common.
    @discardableResult
    mutating func choose(_ g: NetGame, maxPlayers max: Int, common: [NetGame]) -> Bool {
        var none: [String: Int] = [:]
        return choose(g, maxPlayers: max, common: common, demoted: &none)
    }

    /// As above. `demoted` is the host's record of players turned into watchers by a seat limit (token -> how many seats they had):
    /// they are re-seated first-come in join order when the new core has room, and anyone left out is added to it.
    /// A watcher who joined as one is never in `demoted`, so is never promoted.
    @discardableResult
    mutating func choose(_ g: NetGame, maxPlayers max: Int, common: [NetGame], demoted: inout [String: Int]) -> Bool {
        guard pre, !started, let entry = common.first(where: { $0.matches(g) }) else { return false }
        core = entry.core; title = entry.title; crc = entry.crc; owner = entry.owner
        maxPlayers = Swift.min(4, Swift.max(1, max))
        pre = false; shelf = .closed
        picks = []
        demoted = demoted.filter { k, _ in members.contains { $0.token == k } }
        let out = reseat(restoring: demoted)
        for k in demoted.keys where members.contains(where: { $0.token == k && !$0.spectator }) { demoted[k] = nil }
        for (k, v) in out { demoted[k] = v }
        for i in members.indices where !members[i].spectator { members[i].ready = false }
        return true
    }

    /// The host chooses a game that runs on its owner's device and streams to the others. The owner sits first, keeping their couch; everyone
    /// else plays with one controller per device. `couches` remembers how many seats each player had, for `backToPicking`.
    mutating func chooseStream(_ g: NetGame, maxPlayers max: Int, shelf games: [NetGame], demoted: inout [String: Int], couches: inout [String: Int]) -> Bool {
        guard shelf == .open, canStream(g.owner), let entry = games.first(where: { $0.isEntry(g) }) else { return false }
        let had = Dictionary(players.map { ($0.token, $0.slots.count) }, uniquingKeysWith: { a, _ in a }).merging(demoted) { a, _ in a }
        guard choose(entry, maxPlayers: max, common: [entry.owned(by: g.owner)], demoted: &demoted) else { return false }
        couches = had
        for k in demoted.keys { demoted[k] = had[k] ?? 1 }
        return true
    }

    /// The streamed game ended (its owner stopped it or is gone): the table picks again. People who dropped out meanwhile lose their seat.
    @discardableResult
    mutating func endStream(couches: [String: Int] = [:]) -> Bool {
        guard isStream else { return false }
        started = false
        members.removeAll { $0.peerID < 0 }
        return backToPicking(couches: couches)
    }

    /// The host goes back to picking, until the match has started.
    @discardableResult
    mutating func backToPicking(couches: [String: Int] = [:]) -> Bool {
        guard !pre, !started else { return false }
        if isStream {
            // Everyone but the owner had one seat, and a game for fewer players left some watching: hand everyone their seats back, so the
            // table is whole again for the next pick (a lone player left seated would close the shelves). `couches` names who had a seat.
            owner = ""; maxPlayers = 4
            let seated = members.indices.filter { !members[$0].spectator || couches[members[$0].token] != nil }
            let wants = seated.map { couches[members[$0].token] ?? members[$0].slots.count }
            for i in seated { members[i].slots = [] }
            for (n, i) in seated.enumerated() {
                let spare = Swift.max(1, freeSlots.count - (seated.count - n - 1))   // one stays free for each player still to come
                let take = Array(freeSlots.prefix(Swift.min(Swift.max(1, wants[n]), spare)))
                members[i].slots = take; members[i].spectator = take.isEmpty; members[i].ready = take.isEmpty
            }
        }
        core = ""; title = ""; crc = ""; maxPlayers = 4
        pre = true
        picks = []
        for i in members.indices where !members[i].spectator { members[i].ready = false }
        return true
    }

    /// Seats everyone again for the current `maxPlayers`, in join order, keeping each player's couch size. `restoring` lists watchers
    /// (token -> couch size) who were earlier turned into watchers by a seat limit and get a seat again if there is room.
    /// Someone left without a seat becomes a watcher. Returns who was newly turned into a watcher (token -> couch size).
    @discardableResult
    mutating func reseat(restoring: [String: Int] = [:]) -> [String: Int] {
        var seated = members.indices.filter { !members[$0].spectator || restoring[members[$0].token] != nil }
        if isStream { seated = seated.filter { members[$0].token == owner } + seated.filter { members[$0].token != owner } }
        let wants = seated.map { i in
            if isStream && members[i].token != owner { return 1 }
            return members[i].spectator ? Swift.max(1, restoring[members[i].token] ?? 1) : Swift.max(1, members[i].slots.count)
        }
        for i in seated { members[i].slots = [] }
        var out: [String: Int] = [:]
        for (n, i) in seated.enumerated() {
            let take = Array(freeSlots.prefix(Swift.min(wants[n], maxPlayers)))
            if take.isEmpty { members[i].spectator = true; members[i].ready = true; out[members[i].token] = wants[n] }
            else { members[i].slots = take; members[i].spectator = false; members[i].ready = false }
        }
        return out
    }
}
