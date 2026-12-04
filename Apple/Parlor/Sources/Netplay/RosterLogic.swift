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
