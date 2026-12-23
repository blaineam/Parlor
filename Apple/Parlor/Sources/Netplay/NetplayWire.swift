// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import TetherKit

/// Any JSON value. The relay carries two kinds of traffic in one lobby: engine messages
/// (`{"k":"np",...}`, produced and consumed by the Rust `parlor-netplay` session as text) and lobby
/// control (`{"k":"pl",...}`, handled by `NetplayModel`). One typed channel carries both.
enum JSONValue: Codable, Sendable, Equatable {
    case null, bool(Bool), int(Int64), double(Double), string(String), array([JSONValue]), object([String: JSONValue])

    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Int64.self) { self = .int(v) }
        else if let v = try? c.decode(Double.self) { self = .double(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    func encode(to e: Encoder) throws {
        var c = e.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .int(let v): try c.encode(v)
        case .double(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }

    subscript(key: String) -> JSONValue? { if case .object(let o) = self { return o[key] }; return nil }
    var string: String? { if case .string(let s) = self { return s }; return nil }
    var intValue: Int? { switch self { case .int(let i): return Int(i); case .double(let d): return Int(d); default: return nil } }
    var boolValue: Bool? { if case .bool(let b) = self { return b }; return nil }
    var array: [JSONValue]? { if case .array(let a) = self { return a }; return nil }

    func text() -> String? {
        guard let d = try? JSONEncoder().encode(self) else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func parse(_ text: String) -> JSONValue? { try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) }
}

struct WireMessage: GameMessage { var json: JSONValue
    init(_ j: JSONValue) { json = j }
    init(from d: Decoder) throws { json = try JSONValue(from: d) }
    func encode(to e: Encoder) throws { try json.encode(to: e) }
    var kind: String? { json["k"]?.string }
}

/// Which kind of device this build runs on, in the allow-list's vocabulary (docs/NETPLAY.md, "Cross-platform parity").
enum NetplayPlatform {
    static var current: String {
        #if os(macOS)
        "macos-arm64"
        #elseif os(tvOS)
        "tvos-arm64"
        #else
        "ios-arm64"
        #endif
    }
}

/// What a device can do in a game that runs on one player's device and streams to the rest of the room (docs/NETPLAY.md, "Anyone's library").
enum RoomCap {
    /// It can play a game that streams from another player's device.
    static let seat = "seat"
    /// It can run its own games for the whole room.
    static let stream = "stream"
    /// This device. Apple TV has no web view for the seat page and is not a streaming host, so it says neither.
    static var mine: [String] {
        #if os(tvOS)
        return []
        #else
        let share = UserDefaults.standard.object(forKey: "remoteSeat.shareLibrary") as? Bool ?? true
        return RemoteSeatFlag.isEnabled && share ? [seat, stream] : [seat]
        #endif
    }
}

/// Whether the table may pick from anyone's library, or why not. `closed` while there are games in common.
enum ShelfState: String {
    case closed = "", open, old, tv, off
}

/// Lobby control messages (`k = "pl"`). Hosts own the roster; guests send hello/ready/couch.
enum Control {
    static func hello(token: String, couch: Int, spectate: Bool, core: String, crc: String) -> JSONValue {
        .object(["k": .string("pl"), "t": .string("hello"), "tok": .string(token), "couch": .int(Int64(couch)), "spec": .bool(spectate), "core": .string(core), "crc": .string(crc), "plat": .string(NetplayPlatform.current), "cap": .array(RoomCap.mine.map { .string($0) })])
    }
    /// The host will not seat this player (for example a device kind the core is not proven identical on).
    static func refuse(token: String, why: String) -> JSONValue { .object(["k": .string("pl"), "t": .string("refuse"), "tok": .string(token), "why": .string(why)]) }
    static func ready(token: String, on: Bool) -> JSONValue { .object(["k": .string("pl"), "t": .string("ready"), "tok": .string(token), "on": .bool(on)]) }
    static func couch(token: String, n: Int) -> JSONValue { .object(["k": .string("pl"), "t": .string("couch"), "tok": .string(token), "n": .int(Int64(n))]) }
    /// The relay drops a message over 16 KB without a word, so a longer list goes out in pages of at most this many bytes of games.
    static let pageBytes = 12_000
    /// A list of games: `lib` (a member's own netplay-capable games, to the host), `common` (the games everyone has, host to all) or `shelf`
    /// (a member's streamable games, to all). One page is the message older builds know; more pages carry `o` (index of the first game) and
    /// `n` (how many games in all).
    static func pages(_ t: String, token: String? = nil, games: [NetGame], max: Int = NetGame.maxList) -> [JSONValue] {
        let all = games.prefix(max).map(\.json)
        var cuts: [[JSONValue]] = [[]]
        var size = 0
        for g in all {
            let n = (g.text()?.utf8.count ?? 0) + 1
            if size + n > pageBytes { cuts.append([]); size = 0 }
            size += n
            cuts[cuts.count - 1].append(g)
        }
        var at = 0
        return cuts.map { c in
            var o: [String: JSONValue] = ["k": .string("pl"), "t": .string(t), "games": .array(c)]
            if let token { o["tok"] = .string(token) }
            if cuts.count > 1 { o["o"] = .int(Int64(at)); o["n"] = .int(Int64(all.count)) }
            at += c.count
            return .object(o)
        }
    }
    /// The owner of a streamed game to one member: their own way in (the stream's room code and a secret only they have).
    static func seat(code: String, secret: String) -> JSONValue { .object(["k": .string("pl"), "t": .string("seat"), "c": .string(code), "s": .string(secret)]) }
    /// The owner of a streamed game to the host: it is over, pick again.
    static func over(token: String) -> JSONValue { .object(["k": .string("pl"), "t": .string("over"), "tok": .string(token)]) }
    static func suggest(token: String, core: String, crc: String) -> JSONValue {
        .object(["k": .string("pl"), "t": .string("suggest"), "tok": .string(token), "core": .string(core), "crc": .string(crc)])
    }
    /// `suggest` for a game in someone's library. The title goes along because many games there have no crc.
    static func suggest(token: String, from g: NetGame) -> JSONValue {
        .object(["k": .string("pl"), "t": .string("suggest"), "tok": .string(token), "core": .string(g.core), "crc": .string(g.crc), "title": .string(g.title), "own": .string(g.owner)])
    }
    static func unsuggest(token: String) -> JSONValue { .object(["k": .string("pl"), "t": .string("unsuggest"), "tok": .string(token)]) }
    static func roster(_ r: Roster) -> JSONValue {
        var picks: [JSONValue] = []
        for p in r.picks.prefix(Roster.maxPicks) {
            guard case .object(var o) = p.game.json else { continue }
            o["tok"] = .string(p.token)
            picks.append(.object(o))
        }
        let members: [JSONValue] = r.members.map { m in
            var o: [String: JSONValue] = ["tok": .string(m.token), "peer": .int(Int64(m.peerID)), "ready": .bool(m.ready), "spec": .bool(m.spectator), "plat": .string(m.platform), "slots": .array(m.slots.map { .int(Int64($0)) })]
            if let c = m.caps { o["cap"] = .array(c.map { .string($0) }) }
            return .object(o)
        }
        var game: [String: JSONValue] = ["core": .string(r.core), "title": .string(r.title), "crc": .string(r.crc), "max": .int(Int64(r.maxPlayers))]
        if r.isStream { game["own"] = .string(r.owner) }
        var o: [String: JSONValue] = ["k": .string("pl"), "t": .string("roster"), "pre": .bool(r.pre), "picks": .array(picks), "game": .object(game),
                                      "started": .bool(r.started), "delay": .int(Int64(r.delay)), "pred": .int(Int64(r.maxPrediction)), "members": .array(members)]
        if r.shelf != .closed { o["shelf"] = .string(r.shelf.rawValue) }
        return .object(o)
    }
}

/// One game in the pre-game lobby: only the core id, the CRC, the title and the system id. Never a path, a file name or any other hash.
struct NetGame: Equatable, Hashable, Sendable {
    static let maxTitle = 60
    static let maxList = 300
    /// The most games one player offers the table from their own library.
    static let maxShelf = 1000
    var core: String
    var crc: String
    var title: String
    var sys: String
    /// Token of the player whose library the game is from; empty for a game in common.
    var owner = ""

    init(core: String, crc: String, title: String, sys: String) {
        self.core = String(core.prefix(64)); self.crc = String(crc.prefix(64)).lowercased()
        self.title = String(title.prefix(Self.maxTitle)); self.sys = String(sys.prefix(32))
    }

    /// Same core and, when both sides know a crc, the same crc. An empty crc means unknown and matches anything; crcs compare ignoring case.
    func matches(_ o: NetGame) -> Bool { core == o.core && Self.crcMatches(crc, o.crc) }
    static func crcMatches(_ a: String, _ b: String) -> Bool { a.isEmpty || b.isEmpty || a.lowercased() == b.lowercased() }
    var key: String { core + "|" + crc }
    /// The very entry of a player's library: many games there have no crc (discs, for one), so the title decides between them.
    func isEntry(_ o: NetGame) -> Bool { core == o.core && crc == o.crc && title == o.title }
    func owned(by token: String) -> NetGame { var g = self; g.owner = token; return g }

    var json: JSONValue {
        var o: [String: JSONValue] = ["core": .string(core), "crc": .string(crc), "title": .string(title), "sys": .string(sys)]
        if !owner.isEmpty { o["own"] = .string(owner) }
        return .object(o)
    }
    static func decode(_ j: JSONValue) -> NetGame? {
        guard let core = j["core"]?.string, !core.isEmpty, core.count <= 64 else { return nil }
        var g = NetGame(core: core, crc: j["crc"]?.string ?? "", title: j["title"]?.string ?? "", sys: j["sys"]?.string ?? "")
        if let own = j["own"]?.string, own.count <= 64 { g.owner = own }
        return g
    }
    static func decodeList(_ j: JSONValue?, max: Int = maxList) -> [NetGame] { (j?.array ?? []).prefix(max).compactMap { decode($0) } }
}

/// Puts the pages of one sender's list back together. The relay keeps a sender's order, so a page out of place means a new list began.
struct GamePages {
    private(set) var got: [NetGame] = []

    /// The whole list once the last page is in, else nil.
    mutating func add(_ j: JSONValue, max: Int = NetGame.maxList) -> [NetGame]? {
        let games = NetGame.decodeList(j["games"], max: max)
        guard let n = j["n"]?.intValue else { got = []; return games }
        let o = j["o"]?.intValue ?? 0
        if o <= 0 { got = [] }
        // `o` counts games as sent; an entry this side refused still counts, so the test is "not behind".
        if o < got.count || (o > 0 && got.isEmpty) { got = []; return nil }
        got = Array((got + games).prefix(max))
        guard o + (j["games"]?.array?.count ?? 0) >= n else { return nil }
        defer { got = [] }
        return got
    }
}

/// A suggestion: who proposed which game.
struct Pick: Equatable { var token: String; var game: NetGame }

struct Member: Equatable, Identifiable {
    var token: String
    /// Current relay peer id; -1 while disconnected (the seat is kept for rejoin).
    var peerID: Int
    var ready: Bool = false
    var spectator: Bool = false
    var slots: [Int] = []
    /// `NetplayPlatform.current` of this member's device; "" for an older build that did not say.
    var platform: String = ""
    /// What the device can do in a streamed game (`RoomCap`); nil for an older build that did not say.
    var caps: [String]?
    var id: String { token }
    func can(_ cap: String) -> Bool { caps?.contains(cap) ?? false }
}

struct Roster: Equatable {
    var core = ""
    var title = ""
    var crc = ""
    var maxPlayers = 4
    var started = false
    var delay = 2
    var maxPrediction = 12
    var members: [Member] = []
    /// No game chosen yet (the pre-game lobby). Then `core`/`title`/`crc` are empty and `maxPlayers` is 4.
    var pre = false
    /// Suggestions, newest last, at most `maxPicks`.
    var picks: [Pick] = []
    /// Token of the player whose device runs the chosen game and streams it to the others; empty when everyone runs their own copy.
    var owner = ""
    /// Whether the table may pick from anyone's library.
    var shelf = ShelfState.closed
    static let maxPicks = 8
    var isStream: Bool { !owner.isEmpty }

    var usedSlots: Int { members.reduce(0) { $0 + $1.slots.count } }
    var players: [Member] { members.filter { !$0.spectator } }
    /// Every member's device kind (spectators run the core too, so they count).
    var platforms: [String] { members.map(\.platform).filter { !$0.isEmpty } }

    static func decode(_ j: JSONValue) -> Roster? {
        guard let g = j["game"], let ms = j["members"]?.array else { return nil }
        var r = Roster(core: g["core"]?.string ?? "", title: g["title"]?.string ?? "", crc: g["crc"]?.string ?? "", maxPlayers: min(4, max(1, g["max"]?.intValue ?? 4)))
        r.pre = j["pre"]?.boolValue ?? false
        r.started = !r.pre && (j["started"]?.boolValue ?? false)
        if !r.pre, let own = g["own"]?.string, own.count <= 64 { r.owner = own }
        r.shelf = ShelfState(rawValue: j["shelf"]?.string ?? "") ?? .closed
        for p in (j["picks"]?.array ?? []).prefix(Roster.maxPicks) {
            guard let tok = p["tok"]?.string, tok.count <= 64, let g = NetGame.decode(p) else { continue }
            r.picks.append(Pick(token: tok, game: g))
        }
        r.delay = min(8, max(0, j["delay"]?.intValue ?? 2))
        r.maxPrediction = min(24, max(0, j["pred"]?.intValue ?? 12))
        for m in ms.prefix(16) {
            guard let tok = m["tok"]?.string, tok.count <= 64 else { continue }
            var mem = Member(token: tok, peerID: m["peer"]?.intValue ?? -1)
            mem.ready = m["ready"]?.boolValue ?? false
            mem.spectator = m["spec"]?.boolValue ?? false
            mem.platform = String((m["plat"]?.string ?? "").prefix(24))
            mem.caps = decodeCaps(m["cap"])
            mem.slots = (m["slots"]?.array ?? []).compactMap { $0.intValue }.filter { (0..<4).contains($0) }
            r.members.append(mem)
        }
        return r
    }

    /// A hello's or member's `cap` list; nil when the field is missing (an older build).
    static func decodeCaps(_ j: JSONValue?) -> [String]? {
        guard let a = j?.array else { return nil }
        return a.prefix(8).compactMap(\.string).map { String($0.prefix(16)) }
    }
}
