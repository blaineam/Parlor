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

    let lobby: Lobby
    private let token = UUID().uuidString
    private var channel: GameChannel<WireMessage>?
    private var tasks: [Task<Void, Never>] = []
    private var lastMyID: Int?
    private var lastHello = Date.distantPast
    private var joinedAfterStart = false
    var findGame: (String, String, String) -> Game?
    private var lastStall = 0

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

    func join(code: String) async {
        phase = .connecting
        isHost = false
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
            if !roster.members.contains(where: { $0.token == tok }), let why = platformProblem(core: roster.core, system: game?.systemID ?? "", adding: plat) {
                let r = Control.refuse(token: tok, why: why)
                Task { try? await channel?.send(WireMessage(r), to: from) }
                return
            }
            roster.hello(token: tok, peerID: from, couch: j["couch"]?.intValue ?? 1, spectate: j["spec"]?.boolValue ?? false, platform: plat)
            publish()
        case "refuse" where !isHost:
            if j["tok"]?.string == token { phase = .ended(String((j["why"]?.string ?? "The host couldn't seat you.").prefix(300))) }
        case "ready" where isHost:
            if let tok = j["tok"]?.string { roster.setReady(token: tok, j["on"]?.boolValue ?? false); publish() }
        case "couch" where isHost:
            if let tok = j["tok"]?.string { roster.setCouch(token: tok, n: j["n"]?.intValue ?? 1); publish() }
        case "roster" where !isHost:
            guard let r = Roster.decode(j) else { return }
            if roster.members.isEmpty && r.started { joinedAfterStart = true }
            roster = r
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

    private func sendHello() {
        guard let ch = channel, lobby.myId != nil else { return }
        lastHello = Date()
        let j = Control.hello(token: token, couch: couch, spectate: spectate, core: roster.core, crc: roster.crc)
        Task { try? await ch.send(WireMessage(j)) }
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
        guard !isHost else { return }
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
            if !gone.isEmpty { publish() }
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

    var canStart: Bool { isHost && roster.allReady && roster.players.count >= 1 && roster.players.contains { !$0.slots.isEmpty } }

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
