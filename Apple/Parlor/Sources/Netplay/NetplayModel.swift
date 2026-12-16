// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Observation
import TetherKit
#if os(iOS)
import UIKit
#endif

/// Everything about one "play with friends" session: relay lobby, host-owned roster, ready/start,
/// and the Rust netcode driver. No accounts: identity is a random per-session token plus a display name.
@MainActor @Observable
final class NetplayModel {
    enum Phase: Equatable { case menu, connecting, lobby, playing, ended(String) }

    static let relayURL = URL(string: UserDefaults.standard.string(forKey: "netplay.relayURL") ?? "https://tether-relay.wemiller.workers.dev")!

    private(set) var phase: Phase = .menu
    private(set) var roster = Roster()
    private(set) var errorText: String?
    private(set) var isHost = false
    private(set) var game: Game?
    private(set) var driver: NetplayDriver?
    var notice: String?
    var waiting = false
    var rttMS = 0
    var couch = 1 { didSet { if oldValue != couch { couchChanged() } } }
    var spectate = false
    var ready = false
    /// Games every seated player has (host computes it, guests receive it). Only meaningful while the room is picking.
    private(set) var common: [NetGame] = []
    /// This host opened the room with no game (so it can go back to picking until the match starts).
    private(set) var lobbyMode = false
    /// This player's own netplay-capable games; set by the view that owns the library.
    var library: () -> [NetGame] = { [] }

    let lobby: Lobby
    private let token = UUID().uuidString
    private var channel: GameChannel<WireMessage>?
    private var tasks: [Task<Void, Never>] = []
    private var lastMyID: Int?
    private var lastHello = Date.distantPast
    private var joinedAfterStart = false
    var findGame: (String, String, String) -> Game?
    private var lastStall = 0
    private var hostLibrary: [NetGame] = []
    private var libs: [String: [NetGame]] = [:]
    private var guestLibrary: [NetGame] = []

    init(findGame: @escaping (String, String, String) -> Game?) {
        self.findGame = findGame
        let name = UserDefaults.standard.string(forKey: "netplay.playerName") ?? "Player"
        lobby = Lobby(baseURL: Self.relayURL, displayName: name, invitePath: "/parlor/")
    }

    var myMember: Member? { roster.members.first { $0.token == token } }
    var playerName: String { lobby.displayName }
    func name(of m: Member) -> String { lobby.peers.first { $0.id == m.peerID }?.name ?? (m.peerID < 0 ? "Away" : "Player") }

    /// Players can rename themselves at any time; the relay forwards the new name to everyone.
    func rename(_ n: String) {
        let t = String(n.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20))
        guard !t.isEmpty else { return }
        UserDefaults.standard.set(t, forKey: "netplay.playerName")
        Task { await lobby.rename(t) }
    }

    // MARK: entry points

    func host(game: Game) async {
        var buf = [CChar](repeating: 0, count: 512)
        if pn_check_content(game.coreID, game.systemID, 0, &buf, buf.count) != 0 { phase = .ended(String(cString: buf)); return }
        phase = .connecting
        self.game = game
        isHost = true
        guard await lobby.createLobby() != nil else { phase = .ended(lobby.lastError ?? "Couldn't reach the lobby"); return }
        roster = Roster(core: game.coreID, title: game.title, crc: game.crc32, maxPlayers: Int(pn_core_max_players(game.coreID)))
        roster.hello(token: token, peerID: lobby.myId ?? 0, couch: couch, spectate: false, platform: NetplayPlatform.current)
        begin()
        phase = .lobby
    }

    /// Opens a room with no game chosen; everyone picks together (docs/NETPLAY.md, "Pre-game lobby").
    func hostLobby() async {
        phase = .connecting
        game = nil
        isHost = true
        lobbyMode = true
        guard await lobby.createLobby() != nil else { phase = .ended(lobby.lastError ?? "Couldn't reach the lobby"); return }
        roster = Roster(maxPlayers: 4, pre: true)
        roster.hello(token: token, peerID: lobby.myId ?? 0, couch: couch, spectate: false, platform: NetplayPlatform.current)
        hostLibrary = library()
        begin()
        phase = .lobby
        recomputeCommon()
    }

    func join(code: String) async {
        phase = .connecting
        isHost = false
        guestLibrary = library()
        guard await lobby.join(code: code) else { phase = .menu; errorText = lobby.lastError ?? "Couldn't reach the lobby"; return }
        begin()
        phase = .lobby
        sendHello()
    }

    /// A match needs the screen on: a locked iPhone suspends the app and stalls the other players.
    private func keepScreenAwake(_ on: Bool) {
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = on
        #endif
    }

    func leave() {
        keepScreenAwake(false)
        tasks.forEach { $0.cancel() }; tasks = []
        driver = nil
        Task { await lobby.leave() }
        phase = .menu
        roster = Roster()
        common = []; libs = [:]; hostLibrary = []; guestLibrary = []; lobbyMode = false
    }

    // MARK: lobby control

    private func begin() {
        let ch = lobby.channel(WireMessage.self)
        channel = ch
        tasks.append(Task { [weak self] in
            for await m in ch.incoming { self?.receive(from: m.from, m.message.json) }
        })
        tasks.append(Task { [weak self] in
            while !Task.isCancelled { self?.housekeeping(); try? await Task.sleep(nanoseconds: 250_000_000) }
        })
    }

    private func receive(from: Int, _ j: JSONValue) {
        switch j["k"]?.string {
        case "np": if let d = driver, let t = j.text() { d.handle(from: from, text: t) }
        case "pl": control(from: from, j)
        default: break
        }
    }

    private func control(from: Int, _ j: JSONValue) {
        switch j["t"]?.string {
        case "hello" where isHost:
            guard let tok = j["tok"]?.string, tok.count <= 64 else { return }
            let plat = String((j["plat"]?.string ?? "").prefix(24))
            // A different kind of device is only seated when the core is proven identical there; otherwise say why instead of desyncing later.
            if !roster.pre, !roster.members.contains(where: { $0.token == tok }), let why = platformProblem(core: roster.core, system: game?.systemID ?? "", adding: plat) {
                let r = Control.refuse(token: tok, why: why)
                Task { try? await channel?.send(WireMessage(r), to: from) }
                return
            }
            roster.hello(token: tok, peerID: from, couch: j["couch"]?.intValue ?? 1, spectate: j["spec"]?.boolValue ?? false, platform: plat)
            republish()
        case "lib" where isHost:
            // Only a seated player of this room, from the connection that owns the token, counts toward the common set.
            guard let tok = j["tok"]?.string, roster.members.contains(where: { $0.token == tok && $0.peerID == from && !$0.spectator }) else { return }
            libs[tok] = NetGame.decodeList(j["games"])
            if roster.pre { recomputeCommon() }
        case "suggest" where isHost:
            guard let tok = j["tok"]?.string, roster.members.contains(where: { $0.token == tok && $0.peerID == from }) else { return }
            if roster.suggest(token: tok, core: j["core"]?.string ?? "", crc: j["crc"]?.string ?? "", common: common) { publish() }
        case "unsuggest" where isHost:
            guard let tok = j["tok"]?.string, roster.members.contains(where: { $0.token == tok && $0.peerID == from }) else { return }
            if roster.unsuggest(token: tok) { publish() }
        case "common" where !isHost:
            common = NetGame.decodeList(j["games"])
        case "refuse" where !isHost:
            if j["tok"]?.string == token { phase = .ended(String((j["why"]?.string ?? "The host couldn't seat you.").prefix(300))) }
        case "ready" where isHost:
            if let tok = j["tok"]?.string { roster.setReady(token: tok, j["on"]?.boolValue ?? false); publish() }
        case "couch" where isHost:
            if let tok = j["tok"]?.string { roster.setCouch(token: tok, n: j["n"]?.intValue ?? 1); publish() }
        case "roster" where !isHost:
            guard let r = Roster.decode(j) else { return }
            if roster.members.isEmpty && r.started { joinedAfterStart = true }
            let changedGame = roster.pre != r.pre || roster.core != r.core
            roster = r
            if changedGame { ready = false }
            if r.pre { game = nil; errorText = nil }
            guestResolveGame()
            if r.started, phase == .lobby, driver == nil, myMember != nil { launch() }
        default: break
        }
    }

    private func publish() {
        guard isHost, let ch = channel else { return }
        let j = Control.roster(roster)
        Task { try? await ch.send(WireMessage(j)) }
    }

    /// After a roster change: recompute the common set while picking (it also publishes), else just publish.
    private func republish() { if roster.pre { recomputeCommon() } else { publish() } }

    private func sendHello() {
        guard let ch = channel, lobby.myId != nil else { return }
        lastHello = Date()
        let j = Control.hello(token: token, couch: couch, spectate: spectate, core: roster.core, crc: roster.crc)
        // The game list goes only to the host of the room this player chose to join, and only while a game is still to be picked.
        let lib: JSONValue? = !spectate && (roster.pre || roster.members.isEmpty) ? Control.lib(token: token, games: guestLibrary) : nil
        Task { _ = try? await ch.send(WireMessage(j)); if let lib { _ = try? await ch.send(WireMessage(lib)) } }
    }

    // MARK: pick a game together

    private func peersAllow(_ g: NetGame) -> Bool {
        var buf = [CChar](repeating: 0, count: 512)
        let csv = roster.platforms.joined(separator: ",")
        return pn_check_peers(g.core, g.sys, csv, &buf, buf.count) == 0
    }

    /// Host: the games every seated player has, then tell everyone (the roster follows, so suggestions and the list stay in step).
    private func recomputeCommon() {
        guard isHost else { return }
        libs = libs.filter { k, _ in roster.members.contains { $0.token == k } }
        let others = roster.members.filter { !$0.spectator && $0.token != token }
        let pending = others.contains { libs[$0.token] == nil }
        common = LobbyLogic.common(host: hostLibrary, guests: others.map { libs[$0.token] ?? [] }, allowed: { [self] in peersAllow($0) })
        roster.prunePicks(common: common, checkCommon: !pending)
        if let ch = channel { let j = Control.common(common); Task { try? await ch.send(WireMessage(j)) } }
        publish()
    }

    /// This player's current suggestion.
    var myPick: Pick? { roster.pick(of: token) }
    func name(ofToken t: String) -> String { roster.members.first { $0.token == t }.map { name(of: $0) } ?? "Someone" }

    func suggest(_ g: NetGame) {
        guard roster.pre else { return }
        if isHost { if roster.suggest(token: token, core: g.core, crc: g.crc, common: common) { publish() } }
        else if let ch = channel { let j = Control.suggest(token: token, core: g.core, crc: g.crc); Task { try? await ch.send(WireMessage(j)) } }
    }

    func unsuggest() {
        if isHost { if roster.unsuggest(token: token) { publish() } }
        else if let ch = channel { let j = Control.unsuggest(token: token); Task { try? await ch.send(WireMessage(j)) } }
    }

    /// Host: play this game (any entry of the common list, which includes every suggestion that is still valid).
    func choose(_ g: NetGame) {
        guard isHost, roster.pre else { return }
        let before = roster
        let seats = Int(pn_core_max_players(g.core))
        guard roster.choose(g, maxPlayers: seats, common: common) else { return }
        guard let chosen = findGame(roster.core, roster.crc, roster.title) else {
            roster = before; errorText = "That game isn't in your library any more."; return
        }
        errorText = nil
        game = chosen
        ready = false
        publish()
    }

    /// Host: undo the choice and pick again, until the match has started.
    func backToPicking() {
        guard isHost, lobbyMode, roster.backToPicking() else { return }
        game = nil; ready = false; errorText = nil
        recomputeCommon()
    }

    private func couchChanged() {
        if isHost { roster.setCouch(token: token, n: couch); publish() }
        else if let ch = channel { let j = Control.couch(token: token, n: couch); Task { try? await ch.send(WireMessage(j)) } }
    }

    func setReady(_ on: Bool) {
        ready = on
        if isHost { roster.setReady(token: token, on); publish() }
        else if let ch = channel { let j = Control.ready(token: token, on: on); Task { try? await ch.send(WireMessage(j)) } }
    }

    /// A plain-language reason when the people at this table are on device kinds the core is not proven identical on, else nil.
    func platformProblem(core: String, system: String, adding platform: String) -> String? {
        var buf = [CChar](repeating: 0, count: 512)
        let csv = (roster.platforms + [platform]).joined(separator: ",")
        return pn_check_peers(core, system, csv, &buf, buf.count) == 0 ? nil : String(cString: buf)
    }

    private func guestResolveGame() {
        guard !isHost, !roster.pre else { return }
        if game == nil || game?.coreID != roster.core {
            game = findGame(roster.core, roster.crc, roster.title)
            errorText = nil
            if game == nil { errorText = "You need \(roster.title) in your library to join. Add the same game file and rejoin." }
            else {
                var buf = [CChar](repeating: 0, count: 512)
                if let g = game, pn_check_content(roster.core, g.systemID, 0, &buf, buf.count) != 0 { errorText = String(cString: buf); game = nil }
                else if let g = game, pn_check_peers(roster.core, g.systemID, (roster.platforms + [NetplayPlatform.current]).joined(separator: ","), &buf, buf.count) != 0 { errorText = String(cString: buf); game = nil }
            }
        }
    }

    /// Runs a few times a second: keeps the roster honest as people drop, rename, and reconnect.
    private func housekeeping() {
        if lobby.myId != lastMyID, let id = lobby.myId {
            lastMyID = id
            if isHost { if let i = roster.members.firstIndex(where: { $0.token == token }) { roster.members[i].peerID = id }; publish() }
            else { sendHello() }
        }
        if !isHost, myMember == nil, lobby.isConnected, Date().timeIntervalSince(lastHello) > 1.5 { sendHello() }
        if isHost {
            let alive = Set(lobby.peers.map(\.id))
            let gone = roster.members.filter { $0.peerID >= 0 && !alive.contains($0.peerID) && $0.token != token }
            for g in gone { roster.disconnected(peerID: g.peerID) }
            if !gone.isEmpty { republish() }
        } else if lobby.isConnected, !lobby.peers.isEmpty, let hm = roster.members.first, hm.peerID >= 0,
                  !lobby.peers.contains(where: { $0.id == hm.peerID }), phase == .lobby || phase == .playing {
            phase = .ended("The host left the game.")
        }
        if let d = driver {
            let st = d.status()
            rttMS = Int(st.rttMS)
            waiting = st.stallTicks > lastStall + 20
            lastStall = st.stallTicks
            for e in st.events {
                switch e["type"] as? String {
                case "desync": notice = "Out of sync. Fixing…"
                case "resynced": notice = "Back in sync"
                case "error": phase = .ended(e["message"] as? String ?? "Remote play stopped.")
                default: break
                }
            }
        }
    }

    // MARK: start

    var canStart: Bool { isHost && !roster.pre && roster.allReady && roster.players.count >= 1 && roster.players.contains { !$0.slots.isEmpty } }

    func start() {
        guard isHost, canStart else { return }
        // Compact seats so slot numbers are contiguous from 0 (an unowned slot would never confirm).
        var next = 0
        for i in roster.members.indices where !roster.members[i].spectator {
            let n = roster.members[i].slots.count
            roster.members[i].slots = Array(next..<next + n); next += n
        }
        roster.started = true
        publish()
        launch()
    }

    private func launch() {
        guard let me = myMember, driver == nil else { return }
        let numSlots = max(1, roster.members.reduce(0) { $0 + $1.slots.count })
        guard let d = NetplayDriver(slots: numSlots, localSlots: me.slots, hostSlot: 0, spectator: me.spectator,
                                    delay: roster.delay, maxPrediction: roster.maxPrediction, join: joinedAfterStart && !me.spectator) else {
            phase = .ended("Couldn't start remote play."); return
        }
        d.send = { [weak self] to, text in
            guard let self else { return }
            Task { @MainActor in self.sendEngine(to: to, text: text) }
        }
        driver = d
        phase = .playing
        keepScreenAwake(true)
    }

    private func sendEngine(to: Int?, text: String) {
        guard let ch = channel, let j = JSONValue.parse(text) else { return }
        Task { try? await ch.send(WireMessage(j), to: to) }
    }
}
