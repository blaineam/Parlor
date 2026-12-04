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

/// Lobby control messages (`k = "pl"`). Hosts own the roster; guests send hello/ready/couch.
enum Control {
    static func hello(token: String, couch: Int, spectate: Bool, core: String, crc: String) -> JSONValue {
        .object(["k": .string("pl"), "t": .string("hello"), "tok": .string(token), "couch": .int(Int64(couch)), "spec": .bool(spectate), "core": .string(core), "crc": .string(crc), "plat": .string(NetplayPlatform.current)])
    }
    /// The host will not seat this player (for example a device kind the core is not proven identical on).
    static func refuse(token: String, why: String) -> JSONValue { .object(["k": .string("pl"), "t": .string("refuse"), "tok": .string(token), "why": .string(why)]) }
    static func ready(token: String, on: Bool) -> JSONValue { .object(["k": .string("pl"), "t": .string("ready"), "tok": .string(token), "on": .bool(on)]) }
    static func couch(token: String, n: Int) -> JSONValue { .object(["k": .string("pl"), "t": .string("couch"), "tok": .string(token), "n": .int(Int64(n))]) }
    static func roster(_ r: Roster) -> JSONValue {
        .object(["k": .string("pl"), "t": .string("roster"),
                 "game": .object(["core": .string(r.core), "title": .string(r.title), "crc": .string(r.crc), "max": .int(Int64(r.maxPlayers))]),
                 "started": .bool(r.started), "delay": .int(Int64(r.delay)), "pred": .int(Int64(r.maxPrediction)),
                 "members": .array(r.members.map { m in .object(["tok": .string(m.token), "peer": .int(Int64(m.peerID)), "ready": .bool(m.ready), "spec": .bool(m.spectator), "plat": .string(m.platform), "slots": .array(m.slots.map { .int(Int64($0)) })]) })])
    }
}

struct Member: Equatable, Identifiable {
    var token: String
    /// Current relay peer id; -1 while disconnected (the seat is kept for rejoin).
    var peerID: Int
    var ready: Bool = false
    var spectator: Bool = false
    var slots: [Int] = []
    /// `NetplayPlatform.current` of this member's device; "" for an older build that did not say.
    var platform: String = ""
    var id: String { token }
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

    var usedSlots: Int { members.reduce(0) { $0 + $1.slots.count } }
    var players: [Member] { members.filter { !$0.spectator } }
    /// Every member's device kind (spectators run the core too, so they count).
    var platforms: [String] { members.map(\.platform).filter { !$0.isEmpty } }

    static func decode(_ j: JSONValue) -> Roster? {
        guard let g = j["game"], let ms = j["members"]?.array else { return nil }
        var r = Roster(core: g["core"]?.string ?? "", title: g["title"]?.string ?? "", crc: g["crc"]?.string ?? "", maxPlayers: min(4, max(1, g["max"]?.intValue ?? 4)))
        r.started = j["started"]?.boolValue ?? false
        r.delay = min(8, max(0, j["delay"]?.intValue ?? 2))
        r.maxPrediction = min(24, max(0, j["pred"]?.intValue ?? 12))
        for m in ms.prefix(16) {
            guard let tok = m["tok"]?.string, tok.count <= 64 else { continue }
            var mem = Member(token: tok, peerID: m["peer"]?.intValue ?? -1)
            mem.ready = m["ready"]?.boolValue ?? false
            mem.spectator = m["spec"]?.boolValue ?? false
            mem.platform = String((m["plat"]?.string ?? "").prefix(24))
            mem.slots = (m["slots"]?.array ?? []).compactMap { $0.intValue }.filter { (0..<4).contains($0) }
            r.members.append(mem)
        }
        return r
    }
}
