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
    private(set) var common: [NetGame] = [] { didSet { shelfGames = LobbyLogic.shelfRows(roster, shelves: shelves, common: common) } }
    /// Every seated player's streamable games by token, while the room's shelves are open (docs/NETPLAY.md, "Anyone's library"). Ours is there too.
    private(set) var shelves: [String: [NetGame]] = [:] { didSet { shelfGames = LobbyLogic.shelfRows(roster, shelves: shelves, common: common) } }
    /// The open shelves as one list, sorted by title, each game marked with its owner.
    private(set) var shelfGames: [NetGame] = []
    /// The seat page of the streamed game this player is in: a friend's device runs it.
    private(set) var seatURL: URL?
    #if !os(tvOS)
    /// This device runs the streamed game: the host side of everyone's seat.
    private(set) var streamHost: RemoteSeatModel?
    #endif
    /// This host opened the room with no game (so it can go back to picking until the match starts).
    private(set) var lobbyMode = false

    let lobby: Lobby
    private let token = UUID().uuidString
    private var channel: GameChannel<WireMessage>?
    private var tasks: [Task<Void, Never>] = []
    private var lastMyID: Int?
    private var lastHello = Date.distantPast
    private var joinedAfterStart = false
    var findGame: (String, String, String) -> Game?
    private var lastStall = 0
    /// This player's own netplay-capable games (built off the main thread, see `setLibrary`).
    private var ownLibrary: [NetGame] = []
    private var libraryReady = false
    private var libraryGen = 0
    /// Guest: the library has not been sent to the host on this connection yet (or changed since).
    private var libSentForID: Int?
    private var libDirty = true
    /// Host: each seated player's list, by token.
    private var libs: [String: [NetGame]] = [:]
    /// Host: seated players whose list has not arrived, and since when (the common list waits up to `LobbyLogic.libGrace` for them).
    private var libWaiting: [String: Date] = [:]
    private var holdUntil: Date?
    private var commonGen = 0
    /// Everything of this player's a stream can carry, and the keys of the free games that come with Parlor (everyone has those, so they do not
    /// count as something in common).
    private var ownShelf: [NetGame] = []
    private var freeGames: Set<String> = []
    /// Who already has our shelf, by relay peer id.
    private var shelfSent: Set<Int> = []
    /// Lists going out in pages, spaced so the relay's limit of 40 messages a second never drops one.
    private var pageQueue: [(to: Int?, json: JSONValue)] = []
    private var pagePump: Task<Void, Never>?
    /// Pages coming in, by kind and sender.
    private var pagesIn: [String: GamePages] = [:]
    /// Owner of a streamed game: each member's own secret, and which member (on which connection) already has it.
    private var seatSecrets: [String: String] = [:]
    private var seatSent: Set<String> = []
    /// We told the host our streamed game is over and its answer is still on the way: an older roster must not start it again.
    private var streamDone = false
    /// Host: since when the streamed game's owner has been away, and the seats everyone had before it.
    private var ownerAway: Date?
    private var couches: [String: Int] = [:]
    /// How long a streamed game waits for its owner to come back (a phone switching apps, a short network drop) before the room picks again.
    static let ownerGrace: TimeInterval = 45
    /// Host: players turned into watchers because the chosen core seats fewer people (token -> seats they had).
    private var demoted: [String: Int] = [:]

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

    /// The chosen game runs on one player's device and streams to the rest.
    var streaming: Bool { roster.isStream }
    var ownsStream: Bool { streaming && roster.owner == token }
    func isMe(_ t: String) -> Bool { t == token }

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
        roster.setCaps(token: token, RoomCap.mine)
        begin()
        phase = .lobby
        recomputeCommon()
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
        // The owner of a running streamed game tells the host, so the room does not wait for them to come back.
        let bye = ownsStream && !isHost && phase == .playing ? Control.over(token: token) : nil
        let line = channel, hostID = lobby.hostId
        tasks.forEach { $0.cancel() }; tasks = []
        pagePump?.cancel(); pagePump = nil; pageQueue = []; pagesIn = [:]
        closeStream()
        ownerAway = nil; couches = [:]; streamDone = false; shelves = [:]; shelfSent = []
        driver = nil
        Task {
            if let bye, let line, let hostID { _ = try? await line.send(WireMessage(bye), to: hostID) }
            await lobby.leave()
        }
        phase = .menu
        roster = Roster()
        common = []; libs = [:]; libWaiting = [:]; holdUntil = nil; demoted = [:]; lobbyMode = false
        libSentForID = nil; libDirty = true; commonGen += 1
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
            if !roster.pre, !streaming, !roster.members.contains(where: { $0.token == tok }), let why = platformProblem(core: roster.core, system: game?.systemID ?? "", adding: plat) {
                let r = Control.refuse(token: tok, why: why)
                Task { try? await channel?.send(WireMessage(r), to: from) }
                return
            }
            // Came to play while a streamed game runs: they watch it, and get a seat when the room picks again.
            if streaming, roster.started, j["spec"]?.boolValue != true, !roster.members.contains(where: { $0.token == tok }) { couches[tok] = min(4, max(1, j["couch"]?.intValue ?? 1)) }
            roster.hello(token: tok, peerID: from, couch: j["couch"]?.intValue ?? 1, spectate: j["spec"]?.boolValue ?? false, platform: plat)
            roster.setCaps(token: tok, Roster.decodeCaps(j["cap"]))
            republish()
        case "lib" where isHost:
            // Only a seated player of this room, from the connection that owns the token, counts toward the common set.
            guard let tok = j["tok"]?.string, LobbyLogic.ownsToken(roster, token: tok, sender: from),
                  roster.members.contains(where: { $0.token == tok && !$0.spectator }) else { return }
            guard let games = pagesIn["lib\(from)", default: GamePages()].add(j) else { return }
            libs[tok] = games
            if roster.pre { recomputeCommon() }
        case "shelf":
            // A player's library, from the connection that owns the seat, only while the table is open to it.
            guard roster.pre, roster.shelf == .open, let tok = j["tok"]?.string, LobbyLogic.ownsToken(roster, token: tok, sender: from), roster.canStream(tok),
                  let games = pagesIn["shelf\(from)", default: GamePages()].add(j, max: NetGame.maxShelf) else { return }
            shelves[tok] = games
        case "seat":
            // Our way into the streamed game, only from the player the host's roster names as its owner. The page is always the relay's.
            guard streaming, !ownsStream, LobbyLogic.ownsToken(roster, token: roster.owner, sender: from) else { return }
            openSeat(code: j["c"]?.string ?? "", secret: j["s"]?.string ?? "")
        case "over" where isHost:
            guard streaming, j["tok"]?.string == roster.owner, LobbyLogic.ownsToken(roster, token: roster.owner, sender: from) else { return }
            endStream()
        case "suggest" where isHost:
            guard let tok = j["tok"]?.string, LobbyLogic.ownsToken(roster, token: tok, sender: from) else { return }
            if let want = NetGame.decode(j), !want.owner.isEmpty {
                if roster.suggest(token: tok, from: want, shelf: shelves[want.owner] ?? []) { publish() }
            } else if roster.suggest(token: tok, core: j["core"]?.string ?? "", crc: j["crc"]?.string ?? "", common: common) { publish() }
        case "unsuggest" where isHost:
            guard let tok = j["tok"]?.string, LobbyLogic.ownsToken(roster, token: tok, sender: from) else { return }
            if roster.unsuggest(token: tok) { publish() }
        case "common" where !isHost:
            guard LobbyLogic.fromHost(from, hostID: lobby.hostId) else { return }
            if let games = pagesIn["common\(from)", default: GamePages()].add(j) { common = games }
        case "refuse" where !isHost:
            guard LobbyLogic.fromHost(from, hostID: lobby.hostId) else { return }
            if j["tok"]?.string == token { phase = .ended(String((j["why"]?.string ?? "The host couldn't seat you.").prefix(300))) }
        case "ready" where isHost:
            if let tok = j["tok"]?.string { roster.setReady(token: tok, j["on"]?.boolValue ?? false); publish() }
        case "couch" where isHost:
            if let tok = j["tok"]?.string { roster.setCouch(token: tok, n: j["n"]?.intValue ?? 1); publish() }
        case "roster" where !isHost:
            guard LobbyLogic.fromHost(from, hostID: lobby.hostId), let r = Roster.decode(j) else { return }
            if roster.members.isEmpty && r.started { joinedAfterStart = true }
            let changedGame = roster.pre != r.pre || roster.core != r.core
            // The streamed game we were in is over: back to the room.
            let ended = streaming && !r.isStream && phase == .playing ? ownerName : nil
            if ended != nil { leaveStream() }
            if !r.isStream { streamDone = false }
            roster = r
            if let ended { notice = "\(ended)'s game ended. Pick another." }
            if changedGame { ready = false }
            if r.pre { game = nil; errorText = nil }
            guestResolveGame()
            sendLibIfNeeded()
            shareShelf()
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
    private func republish() {
        pruneLibs()
        if roster.pre { recomputeCommon() } else { publish() }
    }

    private func pruneLibs() {
        libs = libs.filter { k, _ in roster.members.contains { $0.token == k } }
        demoted = demoted.filter { k, _ in roster.members.contains { $0.token == k } }
    }

    private func sendHello() {
        guard let ch = channel, lobby.myId != nil else { return }
        lastHello = Date()
        let j = Control.hello(token: token, couch: couch, spectate: spectate, core: roster.core, crc: roster.crc)
        Task { _ = try? await ch.send(WireMessage(j)) }
    }

    /// Guest: the game list goes only to the host of the room this player joined, only while that room is still picking, only once the host
    /// has seated this player as a player, and once per connection (again after a reconnect or when the library changes).
    private func sendLibIfNeeded() {
        guard !isHost, libraryReady, roster.pre, let me = myMember, !me.spectator, channel != nil,
              let myID = lobby.myId, let hostID = lobby.hostId, hostID != myID else { return }
        guard libDirty || libSentForID != myID else { return }
        libDirty = false; libSentForID = myID
        sendPages("lib", token: token, games: ownLibrary, max: NetGame.maxList, to: hostID)
    }

    /// Queues a list for the relay, replacing an older version of the same list that is still waiting to go to the same place.
    private func sendPages(_ t: String, token: String?, games: [NetGame], max: Int, to: Int?) {
        pageQueue.removeAll { $0.to == to && $0.json["t"]?.string == t }
        pageQueue += Control.pages(t, token: token, games: games, max: max).map { (to: to, json: $0) }
        guard pagePump == nil else { return }
        pagePump = Task { [weak self] in
            while !Task.isCancelled, await self?.sendNextPage() == true { try? await Task.sleep(nanoseconds: 40_000_000) }
            if !Task.isCancelled { self?.pagePump = nil }
        }
    }

    private func sendNextPage() async -> Bool {
        guard !pageQueue.isEmpty, let ch = channel else { return false }
        let p = pageQueue.removeFirst()
        _ = try? await ch.send(WireMessage(p.json), to: p.to)
        return !pageQueue.isEmpty
    }

    /// While the shelves are open each seated player tells everyone what is on theirs: once, and again to whoever comes in later.
    private func shareShelf() {
        guard roster.pre, roster.shelf == .open else {
            if !shelves.isEmpty || !shelfSent.isEmpty {
                shelves = [:]; shelfSent = []
                pageQueue.removeAll { $0.json["t"]?.string == "shelf" }
            }
            return
        }
        for k in shelves.keys where !roster.members.contains(where: { $0.token == k }) { shelves[k] = nil }
        guard libraryReady, roster.canStream(token) else { return }
        if shelves[token] != ownShelf { shelves[token] = ownShelf }
        let others = roster.members.filter { $0.token != token && $0.peerID >= 0 }.map(\.peerID)
        let missing = others.filter { !shelfSent.contains($0) }
        guard !missing.isEmpty else { return }
        shelfSent.formUnion(missing)
        if missing.count > 1, missing.count == others.count { sendPages("shelf", token: token, games: ownShelf, max: NetGame.maxShelf, to: nil) }
        else { for p in missing { sendPages("shelf", token: token, games: ownShelf, max: NetGame.maxShelf, to: p) } }
    }

    // MARK: library

    /// What the view hands over for each game; copied on the main thread (cheap), checked off it.
    struct LibraryEntry: Sendable {
        var core: String; var sys: String; var crc: String; var title: String; var path: String?
        /// One of the free games that come with Parlor.
        var free = false
        /// Its core is in this build and gives us pictures and sound to stream (Flash runs in a web view and does not).
        var streams = false
    }
    struct OwnGames: Sendable { var library: [NetGame] = []; var shelf: [NetGame] = []; var free: Set<String> = [] }

    /// This player's offer: games whose core is allowed for remote play and whose file is on this device (cloud-only games are left out).
    /// The shelf is wider: a streamed game runs on this device alone, so any core will do.
    nonisolated static func buildLibrary(_ entries: [LibraryEntry]) -> OwnGames {
        var verdict: [String: Bool] = [:]
        var out = OwnGames()
        for e in entries where !e.core.isEmpty {
            let k = e.core + "|" + e.sys
            let ok: Bool
            if let v = verdict[k] { ok = v } else {
                var buf = [CChar](repeating: 0, count: 512)
                ok = pn_check_content(e.core, e.sys, 0, &buf, buf.count) == 0
                verdict[k] = ok
            }
            guard ok || e.streams else { continue }
            if let p = e.path, !FileManager.default.fileExists(atPath: p) { continue }
            let g = NetGame(core: e.core, crc: e.crc, title: e.title, sys: e.sys)
            if ok { out.library.append(g) }
            if e.streams { out.shelf.append(g) }
            if e.free { out.free.insert(g.key) }
        }
        return out
    }

    /// Builds the list in the background and applies it when done; later calls supersede earlier ones.
    func setLibrary(_ entries: [LibraryEntry]) {
        libraryGen += 1
        let gen = libraryGen
        Task { [weak self] in
            let list = await Task.detached(priority: .utility) { Self.buildLibrary(entries) }.value
            guard let self, gen == self.libraryGen else { return }
            if list.shelf != self.ownShelf || !self.libraryReady { self.ownShelf = list.shelf; self.shelfSent = [] }
            guard list.library != self.ownLibrary || list.free != self.freeGames || !self.libraryReady else { return }
            self.ownLibrary = list.library
            self.freeGames = list.free
            self.libraryReady = true
            self.libDirty = true
            if self.isHost { if self.roster.pre { self.recomputeCommon() } } else { self.sendLibIfNeeded() }
        }
    }

    // MARK: pick a game together

    nonisolated private static func peersAllow(_ g: NetGame, csv: String) -> Bool {
        var buf = [CChar](repeating: 0, count: 512)
        return pn_check_peers(g.core, g.sys, csv, &buf, buf.count) == 0
    }

    /// Host: the games every seated player has, then tell everyone (the roster follows, so suggestions and the list stay in step).
    /// While a seated player's list is still on its way the previous list stays (no empty flash on every join); after
    /// `LobbyLogic.libGrace` seconds it is computed without them and again when their list arrives. The work runs off the main thread.
    private func recomputeCommon() {
        guard isHost else { return }
        pruneLibs()
        let now = Date()
        let others = roster.members.filter { !$0.spectator && $0.token != token }
        libWaiting = libWaiting.filter { k, _ in others.contains { $0.token == k } && libs[k] == nil }
        for o in others where libs[o.token] == nil && libWaiting[o.token] == nil { libWaiting[o.token] = now }
        roster.prunePicks(common: common, checkCommon: false)
        publish()
        if LobbyLogic.holdCommon(waiting: libWaiting, now: now) {
            holdUntil = (libWaiting.values.max() ?? now).addingTimeInterval(LobbyLogic.libGrace)
            return
        }
        holdUntil = nil
        commonGen += 1
        let gen = commonGen
        let mine = ownLibrary, theirs = others.map { libs[$0.token] ?? [] }
        let csv = roster.platforms.joined(separator: ",")
        let missing = !libWaiting.isEmpty
        Task { [weak self] in
            let c = await Task.detached(priority: .utility) {
                var memo: [String: Bool] = [:]
                return LobbyLogic.common(host: mine, guests: theirs, allowed: { g in
                    let k = g.core + "|" + g.sys
                    if let v = memo[k] { return v }
                    let v = Self.peersAllow(g, csv: csv); memo[k] = v; return v
                })
            }.value
            self?.applyCommon(c, gen: gen, missing: missing)
        }
    }

    private func applyCommon(_ c: [NetGame], gen: Int, missing: Bool) {
        guard isHost, gen == commonGen, roster.pre else { return }
        common = c
        // Nothing in common but the free games everyone has: open every player's library to the table.
        roster.shelf = LobbyLogic.shelf(roster.members, shared: c.filter { !freeGames.contains($0.key) }.count)
        roster.prunePicks(common: c, checkCommon: !missing)
        sendPages("common", token: nil, games: c, max: NetGame.maxList, to: nil)
        publish()
        shareShelf()
    }

    /// This player's current suggestion.
    var myPick: Pick? { roster.pick(of: token) }
    func name(ofToken t: String) -> String { roster.members.first { $0.token == t }.map { name(of: $0) } ?? "Someone" }

    func suggest(_ g: NetGame) {
        guard roster.pre else { return }
        if !g.owner.isEmpty {
            if isHost { if roster.suggest(token: token, from: g, shelf: shelves[g.owner] ?? []) { publish() } }
            else if let ch = channel { let j = Control.suggest(token: token, from: g); Task { try? await ch.send(WireMessage(j)) } }
            return
        }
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
        if !g.owner.isEmpty { chooseStream(g); return }
        let before = roster
        let seats = Int(pn_core_max_players(g.core))
        var out = demoted
        guard roster.choose(g, maxPlayers: seats, common: common, demoted: &out) else { return }
        guard let chosen = findGame(roster.core, roster.crc, roster.title) else {
            roster = before; errorText = "That game isn't in your library any more."; return
        }
        errorText = nil
        demoted = out
        game = chosen
        ready = false
        publish()
    }

    /// Host: undo the choice and pick again, until the match has started.
    func backToPicking() {
        guard isHost, lobbyMode, roster.backToPicking(couches: couches) else { return }
        couches = [:]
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
        if streaming {   // one player's copy is enough: only the owner looks theirs up
            errorText = nil
            game = ownsStream ? findGame(roster.core, roster.crc, roster.title) : nil
            return
        }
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
            libSentForID = nil
            if isHost { if let i = roster.members.firstIndex(where: { $0.token == token }) { roster.members[i].peerID = id }; publish() }
            else { sendHello() }
        }
        sendLibIfNeeded()
        if isHost, roster.pre, let h = holdUntil, Date() >= h { recomputeCommon() }
        shareShelf()
        streamHousekeeping()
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
        roster.compactSeats()
        roster.started = true
        publish()
        launch()
    }

    private func launch() {
        if streaming { launchStream(); return }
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

    // MARK: one player's game for the whole table

    /// Host: the table plays a game from someone's library, on their device, streamed to everyone else.
    private func chooseStream(_ g: NetGame) {
        #if !os(tvOS)
        var out = demoted
        guard roster.chooseStream(g, maxPlayers: RemoteSeatPolicy.ports(forSystem: g.sys), shelf: shelves[g.owner] ?? [], demoted: &out, couches: &couches) else { return }
        demoted = out
        errorText = nil
        ready = false
        game = ownsStream ? findGame(roster.core, roster.crc, roster.title) : nil
        publish()
        #endif
    }

    private func launchStream() {
        guard phase != .playing, !streamDone, let me = myMember else { return }
        phase = .playing
        #if !os(tvOS)
        guard ownsStream else { keepScreenAwake(true); return }   // the owner's `seat` message brings the way in
        guard let g = game else { streamOver(); return }
        let host = RemoteSeatModel(forRoom: true)
        host.passes = passes()
        streamHost = host
        let couch = max(1, me.slots.count)
        Task { [weak self] in
            await host.start(game: g, corePorts: RemoteSeatPorts.count(for: g), hostPlayers: couch)
            guard let self, self.streamHost === host else { host.stop(); return }
            if case .failed(let why) = host.phase { self.streamOver(); self.notice = why; return }
            self.handOutSeats()
        }
        #else
        _ = me
        #endif
    }

    #if !os(tvOS)
    /// The ways in for everyone else at the table.
    private func passes() -> [RemotePass] {
        roster.members.filter { $0.token != token }.map { m in
            let secret = seatSecrets[m.token] ?? RemoteSeatPolicy.makeSecret()
            seatSecrets[m.token] = secret
            return RemotePass(member: m.token, secret: secret, seat: m.slots.first)
        }
    }

    /// Owner: keeps the stream's guest list in step with the room, and tells each member how to get in (again after they reconnect).
    private func handOutSeats() {
        guard ownsStream, let host = streamHost, host.phase == .ready, let code = host.code, let ch = channel else { return }
        let list = passes()
        if host.passes != list { host.passes = list }
        for p in list {
            guard let peer = roster.members.first(where: { $0.token == p.member })?.peerID, peer >= 0, seatSent.insert("\(p.member)|\(peer)").inserted else { continue }
            let j = Control.seat(code: code, secret: p.secret)
            Task { _ = try? await ch.send(WireMessage(j), to: peer) }
        }
    }
    #endif

    private func openSeat(code: String, secret: String) {
        #if !os(tvOS)
        var link = URLComponents()
        link.scheme = RemoteSeatPolicy.appScheme; link.host = "seat"
        link.queryItems = [URLQueryItem(name: "c", value: code), URLQueryItem(name: "s", value: secret)]
        if let l = link.url, let page = RemoteSeatPolicy.seatURL(fromAppLink: l, relay: Self.relayURL) { seatURL = page }
        #endif
    }

    /// The game this device was running for the room has stopped (its player quit it, or it could not start): the room picks again.
    func streamOver() {
        guard ownsStream, phase == .playing else { return }
        if isHost { endStream(); return }
        if let ch = channel, let hostID = lobby.hostId { let j = Control.over(token: token); Task { _ = try? await ch.send(WireMessage(j), to: hostID) } }
        streamDone = true
        leaveStream()
    }

    /// Host: the streamed game is over; everyone is back at "Pick a game". The host may also call it while someone else's game runs.
    func endStream() {
        guard isHost, streaming else { return }
        let who = ownsStream ? nil : ownerName
        guard roster.endStream(couches: couches) else { return }
        couches = [:]; ownerAway = nil
        game = nil; ready = false
        if phase == .playing { leaveStream() }
        if let who { notice = "\(who)'s game ended. Pick another." }
        recomputeCommon()
    }

    var ownerName: String { name(ofToken: roster.owner) }

    /// This device is out of the streamed game and back in the room.
    private func leaveStream() {
        keepScreenAwake(false)
        closeStream()
        phase = .lobby
        shelfSent = []; libDirty = true
    }

    private func closeStream() {
        #if !os(tvOS)
        streamHost?.stop(); streamHost = nil
        #endif
        seatURL = nil; seatSecrets = [:]; seatSent = []
    }

    private func streamHousekeeping() {
        guard streaming else { return }
        #if !os(tvOS)
        handOutSeats()
        #endif
        guard isHost, !ownsStream else { return }
        guard let o = roster.members.first(where: { $0.token == roster.owner }) else { endStream(); return }   // left before the start: their game went with them
        if o.peerID >= 0 { ownerAway = nil; return }
        if let t = ownerAway { if Date().timeIntervalSince(t) > Self.ownerGrace { endStream() } } else { ownerAway = Date() }
    }
}
