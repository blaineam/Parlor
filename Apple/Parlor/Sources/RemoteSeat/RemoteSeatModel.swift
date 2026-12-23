// SPDX-License-Identifier: AGPL-3.0-or-later
#if !os(tvOS)
import CoreGraphics
import Foundation
import ImageIO
import Network
import Observation
import os
import TetherKit
#if canImport(UIKit)
import UIKit
#endif

/// "Friends can play in a web browser" (Settings > Friends). On by default; the player can turn it off.
enum RemoteSeatFlag {
    static let key = "remoteSeat.enabled"
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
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
        didSet { UserDefaults.standard.set(quality.rawValue, forKey: "remoteSeat.quality"); link = nil; fpsGovernor = RemoteFpsGovernor(); replan() }
    }
    var autoApprove = false { didSet { host?.updateConfig { $0.autoApprove = autoApprove } } }
    var notice: String?
    /// Guests may browse the library and suggest the next game (titles, systems and covers only).
    var shareLibrary: Bool = (UserDefaults.standard.object(forKey: "remoteSeat.shareLibrary") as? Bool) ?? true {
        didSet { UserDefaults.standard.set(shareLibrary, forKey: "remoteSeat.shareLibrary"); publishLibrary() }
    }
    /// What guests have asked to play, newest first.
    private(set) var suggestions: [RemoteSuggestion] = []
    /// The host accepted a suggestion; the flow switches games without dropping anyone.
    @ObservationIgnored var onPlayRequest: ((Game) -> Void)?
    /// This game runs for a netplay room: its members come in with their own passes, and the room (not this table) picks the next game.
    @ObservationIgnored let forRoom: Bool
    @ObservationIgnored var passes: [RemotePass] = [] { didSet { host?.setPasses(passes) } }
    /// The relay room code guests join this game with.
    var code: String? { lobby.code }
    @ObservationIgnored private var library: [Game] = []
    @ObservationIgnored private var covers: [Int: Data] = [:]
    /// Quality notes already shown as a banner this session (each one at most once).
    @ObservationIgnored var shownNotes: Set<String> = []
    /// Mobile data never carries guests while this is on (default on for iPhone and iPad: uploads are metered and slow).
    var wifiOnly: Bool = (UserDefaults.standard.object(forKey: "remoteSeat.wifiOnly") as? Bool) ?? true {
        didSet { UserDefaults.standard.set(wifiOnly, forKey: "remoteSeat.wifiOnly"); replan() }
    }
    private(set) var network: RemoteNetwork = .wifi
    private(set) var networkAdvice = RemoteNetworkAdvice(acceptGuests: true, warning: nil, capKbps: nil)
    /// Why guests currently see "Host paused" (nil = playing).
    private(set) var pauseReason: RemotePauseReason?
    @ObservationIgnored private var inBackground = false
    @ObservationIgnored private var menuOpen = false
    @ObservationIgnored private var audioInterrupted = false
    /// The player view pauses and resumes the emulation itself (the model only knows the lifecycle).
    @ObservationIgnored var onHostPause: ((Bool) -> Void)?
    @ObservationIgnored private var pathMonitor: NWPathMonitor?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    #if os(iOS)
    @ObservationIgnored private var bgTask = UIBackgroundTaskIdentifier.invalid
    @ObservationIgnored private var idleWasDisabled = false
    #endif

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

    init(forRoom: Bool = false) {
        self.forRoom = forRoom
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
        var cfg = RemoteSeatHost.Config(secret: secret, title: game.title, layout: RemoteSeatPolicy.layout(forCore: game.coreID), sys: RemoteSeatPad.systemName(forSystem: game.systemID), pad: RemoteSeatPad.json(forSystem: game.systemID), library: sharedEntries, corePorts: max(corePorts, hostPlayers),
                                        hostPlayers: hostPlayers, maxGuests: device.maxGuests)
        // Latency probe for QA: the page's frameMs/inputMs need the per-frame clock this sends. It was never switched on, so they read n = 0.
        cfg.passes = passes
        cfg.debugTelemetry = ProcessInfo.processInfo.arguments.contains("--seat-telemetry")
        let h = RemoteSeatHost(config: cfg)
        h.onChange = { [weak self] in Task { @MainActor in self?.refresh() } }
        h.onKeyframeRequest = { [weak self] in Task { @MainActor in self?.onKeyframe?() } }
        h.onLinkHealth = { [weak self] loss, queue, sent in Task { @MainActor in self?.linkHealth(loss: loss, queue: queue, sent: sent) } }
        h.onCoverRequest = { [weak self] id, i in Task { @MainActor in self?.sendCover(to: id, index: i) } }
        h.onPick = { [weak self] name, i in Task { @MainActor in self?.picked(by: name, index: i) } }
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
        startMonitoring()
        replan()
        phase = .ready
    }

    func stop() {
        stopMonitoring()
        tasks.forEach { $0.cancel() }; tasks = []
        host?.stop(); host = nil
        Task { await lobby.leave() }
        guests = []; phase = .idle; inviteURL = nil; qr = nil; fpsGovernor = RemoteFpsGovernor(); link = nil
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

    // MARK: the shared library

    private var sharedEntries: [RemoteLibraryEntry] {
        shareLibrary ? library.map { RemoteLibraryEntry(title: $0.title, system: $0.systemName) } : []
    }

    func setLibrary(_ games: [Game]) {
        library = Array(games.prefix(RemoteLibrary.limit)); covers = [:]
        publishLibrary()
    }

    private func publishLibrary() {
        let entries = sharedEntries
        host?.changeGame { $0.library = entries }
    }

    private func sendCover(to id: UInt32, index: Int) {
        guard shareLibrary, library.indices.contains(index) else { return }
        if covers[index] == nil { covers[index] = library[index].coverURL.flatMap(Self.thumbnail) ?? Data() }
        host?.sendCover(id, index: index, jpeg: covers[index].flatMap { $0.isEmpty ? nil : $0 })
    }

    /// A few kilobytes per cover, so browsing never competes with the video.
    private static func thumbnail(_ url: URL) -> Data? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 120, kCGImageSourceCreateThumbnailWithTransform: true]
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let img = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, img, [kCGImageDestinationLossyCompressionQuality: 0.55] as CFDictionary)
        return CGImageDestinationFinalize(dst) ? out as Data : nil
    }

    private func picked(by name: String, index: Int) {
        guard shareLibrary, library.indices.contains(index) else { return }
        let g = library[index]
        suggestions.removeAll { $0.game.id == g.id }
        suggestions.insert(RemoteSuggestion(guest: name, game: g), at: 0)
        if suggestions.count > 5 { suggestions.removeLast() }
    }

    func dismiss(_ s: RemoteSuggestion) { suggestions.removeAll { $0.id == s.id } }

    func play(_ s: RemoteSuggestion) { dismiss(s); onPlayRequest?(s.game) }

    /// Another game, same table.
    func change(game: Game) {
        title = game.title
        let layout = RemoteSeatPolicy.layout(forCore: game.coreID), sys = RemoteSeatPad.systemName(forSystem: game.systemID), pad = RemoteSeatPad.json(forSystem: game.systemID), ports = RemoteSeatPorts.count(for: game), t = game.title
        host?.changeGame { $0.title = t; $0.layout = layout; $0.sys = sys; $0.pad = pad; $0.corePorts = max(ports, $0.hostPlayers) }
        menuOpen = false
        applyPause()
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

    private var link: RemoteLink?
    /// Holds the 30 fps cap with hysteresis (see `RemoteFpsGovernor`), so the frame rate does not flap and rebuild the encoder.
    private var fpsGovernor = RemoteFpsGovernor()
    private func linkHealth(loss: Double, queue: Int, sent: Int) {
        var l = link ?? RemoteLink(startKbps: quality.start.kbps)
        _ = l.step(lossPercent: loss, queueMS: queue, sentKbps: sent, ceiling: RemoteSeatPolicy.linkCeiling(quality))
        link = l
        _ = fpsGovernor.step(encoderDrop: lastEncoderDrop, lossPercent: loss)
        replan()
    }

    /// Encoder fell behind (fraction of capture frames dropped); called from the capture monitor.
    func encoderDrop(_ f: Double) { lastEncoderDrop = f; replan() }

    private func replan() {
        let p = ProcessInfo.processInfo
        let n = max(1, liveCount)
        var next = RemoteSeatPolicy.plan(quality: quality, guests: liveCount, linkKbps: link?.kbps, encoderDrop: lastEncoderDrop, thermal: p.thermalState.rawValue, lowPower: p.isLowPowerModeEnabled, device: device, network: network, previous: plan, fpsCapped: fpsGovernor.capped)
        // One encode serves everyone, so a bigger table shares one upload budget.
        next.kbps = min(next.kbps, max(quality.minKbps, RemoteSeatPolicy.uplinkBudgetKbps / n))
        let advice = RemoteSeatPolicy.networkAdvice(network, wifiOnly: wifiOnly, videoKbps: next.kbps)
        if advice != networkAdvice { networkAdvice = advice }
        let memoryOK = RemoteSeatPolicy.memoryAllowsGuest(availableBytes: Self.availableMemory)
        host?.updateConfig {
            $0.maxGuests = next.refuseNew ? max(self.liveCount, 1) : self.device.maxGuests
            $0.acceptJoins = advice.acceptGuests && memoryOK
            $0.joinBlockedReason = !advice.acceptGuests ? (self.network == .offline ? "The host is offline right now." : "The host is on mobile data and isn't taking guests right now. Ask them to connect to Wi-Fi.") : "The host's device is low on memory and can't take another guest."
        }
        if next != plan { plan = next; onPlan?(next) }
    }

    /// Bytes the app may still allocate before iOS ends it (0 where the OS doesn't say, e.g. macOS).
    static var availableMemory: Int {
        #if os(iOS)
        return Int(os_proc_available_memory())
        #else
        return 0
        #endif
    }

    // MARK: device conditions (path, heat, battery, app state, audio)

    private func startMonitoring() {
        guard pathMonitor == nil else { return }
        let m = NWPathMonitor()
        m.pathUpdateHandler = { [weak self] path in
            let kind: RemoteNetwork
            if path.status != .satisfied { kind = .offline }
            else if path.usesInterfaceType(.cellular) || path.isExpensive { kind = .cellular }   // a phone hotspot counts: it is metered too
            else if path.usesInterfaceType(.wiredEthernet) { kind = .wired }
            else { kind = .wifi }
            Task { @MainActor in self?.networkChanged(kind) }
        }
        m.start(queue: DispatchQueue(label: "parlor.remote.path"))
        pathMonitor = m
        let nc = NotificationCenter.default
        let refresh: @Sendable (Notification) -> Void = { [weak self] _ in Task { @MainActor in self?.replan() } }
        observers.append(nc.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main, using: refresh))
        observers.append(nc.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main, using: refresh))
        #if os(iOS)
        // The screen must stay on: a locked phone suspends the app and every guest freezes.
        idleWasDisabled = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        observers.append(nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.appBackgrounded() } })
        observers.append(nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.appActive() } })
        observers.append(nc.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.memoryWarning() } })
        observers.append(nc.addObserver(forName: AudioOut.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            let began = (n.userInfo?["began"] as? Bool) ?? false
            Task { @MainActor in self?.audioInterrupted = began; self?.applyPause() }
        })
        #endif
    }

    private func stopMonitoring() {
        let wasMonitoring = pathMonitor != nil
        pathMonitor?.cancel(); pathMonitor = nil
        observers.forEach { NotificationCenter.default.removeObserver($0) }; observers = []
        #if os(iOS)
        if wasMonitoring { UIApplication.shared.isIdleTimerDisabled = idleWasDisabled }
        endBackgroundTask()
        #endif
        inBackground = false; menuOpen = false; audioInterrupted = false; pauseReason = nil
    }

    private func networkChanged(_ k: RemoteNetwork) {
        let old = network
        network = k
        if old != k, old != .offline, k != .offline, phase == .ready { notice = k == .cellular ? "Switched to mobile data" : "Back on Wi-Fi" }
        replan()
    }

    private func memoryWarning() {
        // Refuse new guests until the warning passes; existing ones keep playing. The next replan re-evaluates.
        host?.updateConfig { $0.acceptJoins = false; $0.joinBlockedReason = "The host's device is low on memory and can't take another guest." }
    }

    /// The host opened or closed the pause menu: guests see it too.
    func setMenuOpen(_ on: Bool) { menuOpen = on; applyPause() }

    private func applyPause() {
        let r: RemotePauseReason? = inBackground ? .background : (audioInterrupted ? .interrupted : (menuOpen ? .menu : nil))
        guard r != pauseReason else { return }
        pauseReason = r
        host?.setPaused(r)
        // The emulation pauses for the background and for the menu; an audio interruption leaves it running (guests keep seeing it).
        let stopGame = r == .background || r == .menu
        onHostPause?(stopGame)
    }

    #if os(iOS)
    /// iOS suspends the app moments after it leaves the screen. Say so first, and ask for a little background time so the "paused" message
    /// actually leaves the device and the connection survives a quick app switch.
    private func appBackgrounded() {
        inBackground = true
        endBackgroundTask()
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "parlor.remote-seat") { [weak self] in Task { @MainActor in self?.endBackgroundTask() } }
        applyPause()
    }

    private func appActive() {
        guard inBackground else { return }
        inBackground = false
        endBackgroundTask()
        applyPause()
        notice = "Welcome back. Your guests were told you paused."
    }

    private func endBackgroundTask() {
        if bgTask != .invalid { UIApplication.shared.endBackgroundTask(bgTask); bgTask = .invalid }
    }
    #endif
}

/// "Sam wants to play Mario Kart 64".
struct RemoteSuggestion: Identifiable {
    let guest: String
    let game: Game
    var id: String { guest + game.id.uuidString }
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
