// SPDX-License-Identifier: AGPL-3.0-or-later
#if !os(tvOS)
import CoreGraphics
import Foundation
import Observation
import TetherKit
#if canImport(UIKit)
import UIKit
#endif

/// Experimental switch (Settings > Experimental). Off by default: the feature is complete enough to try but not yet field-tested.
enum RemoteSeatFlag {
    static let key = "remoteSeat.experimental"
    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: key) }
}

/// Everything about one "invite a friend to a browser seat" session: the relay lobby the invite link points at, the WebRTC host,
/// the guest roster, and the quality choice. The relay only carries the join / answer messages; video and input never touch it.
@MainActor @Observable
final class RemoteSeatModel {
    enum Phase: Equatable { case idle, starting, ready, failed(String) }

    static let relayURL = URL(string: UserDefaults.standard.string(forKey: "netplay.relayURL") ?? "https://tether-relay.wemiller.workers.dev")!

    private(set) var phase: Phase = .idle
    private(set) var guests: [RemoteGuest] = []
    private(set) var inviteURL: URL?
    private(set) var qr: CGImage?
    private(set) var plan = RemotePlan(fps: 60, kbps: 2500, watchersFrom: nil, refuseNew: false, note: nil)
    var quality: RemoteQuality = RemoteQuality(rawValue: UserDefaults.standard.string(forKey: "remoteSeat.quality") ?? "") ?? .auto {
        didSet { UserDefaults.standard.set(quality.rawValue, forKey: "remoteSeat.quality"); replan() }
    }
    var autoApprove = false { didSet { host?.updateConfig { $0.autoApprove = autoApprove } } }
    var notice: String?

    @ObservationIgnored private(set) var host: RemoteSeatHost?
    @ObservationIgnored private let lobby: Lobby
    @ObservationIgnored private var channel: GameChannel<WireMessage>?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var secret = RemoteSeatPolicy.makeSecret()
    /// Called when the plan (fps / bitrate / watcher limit) changes so the capture pipeline can follow.
    @ObservationIgnored var onPlan: ((RemotePlan) -> Void)?
    @ObservationIgnored var onKeyframe: (() -> Void)?
    @ObservationIgnored private var lastEncoderDrop = 0.0
    private(set) var title = ""

    var pending: [RemoteGuest] { guests.filter { $0.state == .pending } }
    var seated: [RemoteGuest] { guests.filter { $0.state != .pending } }
    var liveCount: Int { guests.filter { $0.state == .live }.count }
    var device: RemoteDevice {
        #if os(macOS)
        .mac
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? .iPad : .iPhone
        #endif
    }

    init() {
        let name = UserDefaults.standard.string(forKey: "netplay.playerName") ?? "Host"
        lobby = Lobby(baseURL: Self.relayURL, displayName: name, invitePath: "/seat/")
    }

    // MARK: lifecycle

    /// `corePorts`: how many player seats the core exposes. `hostPlayers`: seats the host's own controllers use (usually 1).
    func start(game: Game, corePorts: Int, hostPlayers: Int = 1) async {
        guard phase == .idle else { return }
        phase = .starting
        title = game.title
        guard await lobby.createLobby() != nil, let code = lobby.code else { phase = .failed(lobby.lastError ?? "Couldn't reach the lobby. Check your connection."); return }
        let cfg = RemoteSeatHost.Config(secret: secret, title: game.title, layout: RemoteSeatPolicy.layout(forCore: game.coreID), corePorts: max(corePorts, hostPlayers),
                                        hostPlayers: hostPlayers, maxGuests: device.maxGuests)
        let h = RemoteSeatHost(config: cfg)
        h.onChange = { [weak self] in Task { @MainActor in self?.refresh() } }
        h.onKeyframeRequest = { [weak self] in Task { @MainActor in self?.onKeyframe?() } }
        h.onTargetBitrate = { [weak self] bwe in Task { @MainActor in self?.bandwidthHint(bwe) } }
        let ch = lobby.channel(WireMessage.self)
        channel = ch
        h.sendSignal = { [weak ch] to, obj in
            guard let ch, let j = JSONValue.from(obj) else { return }
            Task { try? await ch.send(WireMessage(j), to: to) }
        }
        guard h.start() else { phase = .failed("Couldn't start the video connection on this device."); return }
        host = h
        tasks.append(Task { [weak self] in
            for await m in ch.incoming { self?.receive(from: m.from, m.message.json) }
        })
        // Invite link: the secret rides in the #fragment, which browsers never send to any server.
        if let base = lobby.inviteURL, var c = URLComponents(url: base, resolvingAgainstBaseURL: false) {
            c.fragment = "s=\(secret)"
            inviteURL = c.url
            if let s = inviteURL?.absoluteString { qr = Lobby.qrImage(for: s, scale: 6) }
        }
        _ = code
        replan()
        phase = .ready
    }

    func stop() {
        tasks.forEach { $0.cancel() }; tasks = []
        host?.stop(); host = nil
        Task { await lobby.leave() }
        guests = []; phase = .idle; inviteURL = nil; qr = nil
    }

    /// A fresh invite (new secret): old links stop working, current guests stay.
    func newInvite() {
        secret = RemoteSeatPolicy.makeSecret()
        host?.updateConfig { $0.secret = secret }
        if let base = lobby.inviteURL, var c = URLComponents(url: base, resolvingAgainstBaseURL: false) {
            c.fragment = "s=\(secret)"; inviteURL = c.url
            if let s = inviteURL?.absoluteString { qr = Lobby.qrImage(for: s, scale: 6) }
        }
    }

    // MARK: relay

    private func receive(from: Int, _ j: JSONValue) {
        guard j["k"]?.string == "rs", let obj = j.toAny() as? [String: Any] else { return }
        host?.incoming(from: from, obj)
    }

    private func refresh() {
        guests = host?.allGuests ?? []
        replan()
    }

    // MARK: host actions

    func approve(_ g: RemoteGuest, watch: Bool = false) { host?.approve(g.id, watch: watch) }
    func deny(_ g: RemoteGuest) { host?.deny(g.id) }
    func kick(_ g: RemoteGuest) { host?.kick(g.id) }
    func assign(_ g: RemoteGuest, seat: Int?) { if host?.assign(g.id, seat: seat) == false { notice = "That seat is taken" } }

    /// Seats a guest could move to right now (free player seats plus "watch").
    func freeSeats(for g: RemoteGuest) -> [Int] {
        guard let cfg = host?.config else { return [] }
        let taken = Set(guests.filter { $0.id != g.id }.compactMap(\.seat))
        return (cfg.hostPlayers..<cfg.corePorts).filter { !taken.contains($0) }
    }

    // MARK: adaptation

    private var bweFloor: Int?
    private func bandwidthHint(_ bwe: Int) { bweFloor = bwe; replan() }

    /// Encoder fell behind (fraction of capture frames dropped); called from the capture monitor.
    func encoderDrop(_ f: Double) { lastEncoderDrop = f; replan() }

    private func replan() {
        let p = ProcessInfo.processInfo
        let n = max(1, liveCount)
        var next = RemoteSeatPolicy.plan(quality: quality, guests: liveCount, minBweKbps: bweFloor, encoderDrop: lastEncoderDrop, thermal: p.thermalState.rawValue, lowPower: p.isLowPowerModeEnabled, device: device)
        // One encode serves everyone, so a bigger table shares one upload budget.
        next.kbps = min(next.kbps, max(quality.minKbps, RemoteSeatPolicy.uplinkBudgetKbps / n))
        host?.updateConfig { $0.maxGuests = next.refuseNew ? max(self.liveCount, 1) : self.device.maxGuests }
        if next != plan { plan = next; onPlan?(next) }
    }
}

extension JSONValue {
    static func from(_ any: Any) -> JSONValue? {
        switch any {
        case let b as Bool where type(of: any) == Bool.self: return .bool(b)
        case let i as Int: return .int(Int64(i))
        case let i as Int64: return .int(i)
        case let d as Double: return .double(d)
        case let s as String: return .string(s)
        case let a as [Any]: return .array(a.compactMap(JSONValue.from))
        case let o as [String: Any]: return .object(o.compactMapValues(JSONValue.from))
        case is NSNull: return .null
        default: return nil
        }
    }
    func toAny() -> Any {
        switch self {
        case .null: return NSNull()
        case .bool(let b): return b
        case .int(let i): return Int(i)
        case .double(let d): return d
        case .string(let s): return s
        case .array(let a): return a.map { $0.toAny() }
        case .object(let o): return o.mapValues { $0.toAny() }
        }
    }
}
#endif
