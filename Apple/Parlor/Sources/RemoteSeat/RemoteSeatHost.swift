// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Host side of "Remote seat in a browser": signalling over the Tether relay lobby, the WebRTC engine (`pr_*`), the guest roster
/// with approve / kick / seat assignment, input routing and the adaptive-bitrate hint. UI-free so the Mac spike and the app share it.
///
/// Threading: relay messages come in on any thread via `incoming`; engine events are pumped on `queue`. All mutable state is behind `lock`.
final class RemoteSeatHost: @unchecked Sendable, RemoteMediaSink {
    struct Config: Sendable {
        var secret: String
        var title: String
        var layout: String
        /// The running system's id ("nes", "genesis", ...): the page draws that system's own controller. Hosts that predate it send only
        /// `layout`, and the page copes either way. Empty for the app's own games (no console family).
        var sys: String = ""
        /// The running system's controls (JSON, see RemoteSeatPad) so the browser draws the same buttons; nil = by layout name.
        var pad: String?
        /// Games the guests may browse and suggest from; empty = the host keeps the library to themselves.
        var library: [RemoteLibraryEntry] = []
        /// How many player seats the running core exposes, and how many the host's own devices already use.
        var corePorts: Int
        var hostPlayers: Int
        var maxGuests: Int
        var autoApprove = false
        /// False while the host is on metered data with Wi-Fi only, offline, or short of memory: joins are refused with `joinBlockedReason`.
        var acceptJoins = true
        var joinBlockedReason = "The host isn't taking guests right now."
        /// Members of the netplay room this game runs for (empty outside a room).
        var passes: [RemotePass] = []
        var loopback = false
        var debugTelemetry = false
        var stun = ["stun.l.google.com:19302", "stun.cloudflare.com:3478"]
    }

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "parlor.remote.pump", qos: .userInteractive)
    private var timer: DispatchSourceTimer?
    private var remote: OpaquePointer?
    private var opus: OpusEncoder?
    private var guests: [UInt32: RemoteGuest] = [:]
    private var offers: [UInt32: String] = [:]
    private var kicked: Set<String> = []
    /// Room members removed from the game: their pass is not taken back into the list.
    private var revoked: Set<String> = []
    private var nextID: UInt32 = 1
    private var masks: [Int: (mask: UInt16, analog: [Int16], at: Double)] = [:]
    private var timeline = RemoteTimeline()
    /// Each guest's best round trip so far, the yardstick for "delay is growing".
    private var bestRTT: [UInt32: Int] = [:]
    private var lastHealth = 0.0
    private var lastListed: [UInt32: Double] = [:]
    private var lastPicked: [UInt32: Double] = [:]
    private var lastAck: [UInt32: Int] = [:]
    private var keyLimiter = RemoteKeyframeLimiter()
    /// Set while the host's game is not running (app in the background, pause menu, audio interruption); guests see "Host paused".
    private var pauseReason: RemotePauseReason?
    private(set) var config: Config
    /// Encoded access-unit sizes seen so far (evidence for the relay-transport maths in docs/REMOTE-SEAT.md).
    struct AUStats { var keyCount = 0, keyBytes = 0, maxKey = 0, deltaCount = 0, deltaBytes = 0, maxDelta = 0 }
    private var auStats = AUStats()
    var accessUnitStats: AUStats { lock.lock(); defer { lock.unlock() }; return auStats }

    /// Send a JSON object to a relay peer (`nil` = everyone). Set by the app / spike.
    var sendSignal: (@Sendable (Int?, [String: Any]) -> Void)?
    /// Roster changed (guest joined / left / state / seat). Called on arbitrary threads.
    var onChange: (@Sendable () -> Void)?
    /// The encoder should emit a keyframe now (new guest connected, or a guest lost a frame).
    var onKeyframeRequest: (@Sendable () -> Void)?
    /// About once a second: the worst guest's packet loss (%), extra delay over their own best round trip (ms) and the
    /// kbps being sent to them. Feeds `RemoteLink`.
    var onLinkHealth: (@Sendable (Double, Int, Int) -> Void)?
    var onEvent: (@Sendable ([String: Any]) -> Void)?
    /// A guest wants the cover of library entry `index`: answer with `sendCover`.
    var onCoverRequest: (@Sendable (UInt32, Int) -> Void)?
    /// A guest (by name) asked to play library entry `index`.
    var onPick: (@Sendable (String, Int) -> Void)?

    init(config: Config) { self.config = config }

    var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return remote != nil }
    var allGuests: [RemoteGuest] { lock.lock(); defer { lock.unlock() }; return guests.values.sorted { $0.joinedAt < $1.joinedAt } }

    // MARK: lifecycle

    @discardableResult
    func start() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard remote == nil else { return true }
        let cfg: [String: Any] = ["loopback": config.loopback, "start_kbps": 2500, "stun": config.stun]
        let json = String(data: (try? JSONSerialization.data(withJSONObject: cfg)) ?? Data(), encoding: .utf8) ?? "{}"
        guard let r = pr_new(json) else { return false }
        remote = r
        opus = OpusEncoder(kbps: 64) { [weak self] pkt, pts in
            guard let self, let r = self.remote else { return }
            self.lock.lock(); let t = self.timeline.audio(pts); self.lock.unlock()
            pkt.withUnsafeBufferPointer { pr_push_audio(r, $0.baseAddress, $0.count, UInt64(max(0, t) * 1_000_000)) }
        }
        let t = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        t.schedule(deadline: .now() + .milliseconds(5), repeating: .milliseconds(4), leeway: .milliseconds(1))
        t.setEventHandler { [weak self] in self?.pump() }
        t.resume(); timer = t
        return true
    }

    func stop() {
        lock.lock()
        let ids = Array(guests.keys)
        let r = remote
        timer?.cancel(); timer = nil; opus = nil
        guests.removeAll(); offers.removeAll(); masks.removeAll()
        lock.unlock()
        if !ids.isEmpty { sendSignal?(nil, ["k": "rs", "t": "bye", "why": "The host ended the session."]) }
        if let r, !ids.isEmpty {   // tell connected browsers, give the message a moment to leave, then close
            pr_send_text(r, UInt32.max, "ctl", "{\"t\":\"bye\",\"why\":\"The host ended the session.\"}")
            Thread.sleep(forTimeInterval: 0.15)
        }
        lock.lock(); remote = nil; lock.unlock()
        if let r { pr_free(r) }
        onChange?()
    }

    func updateConfig(_ f: (inout Config) -> Void) { lock.lock(); f(&config); lock.unlock() }

    /// The room's members and their seats. A member no longer listed loses their way in, not a game they are already in.
    func setPasses(_ list: [RemotePass]) { lock.lock(); config.passes = list.filter { !revoked.contains($0.member) }; lock.unlock() }

    // MARK: host paused / resumed

    var isPaused: Bool { lock.lock(); defer { lock.unlock() }; return pauseReason != nil }

    /// Tell every guest the game stopped (`reason`) or carries on (`nil`). Guests keep the connection; the page overlays the frozen picture
    /// with the message and clears it on resume. Idempotent. Held button masks are dropped so nothing is stuck when play restarts.
    func setPaused(_ reason: RemotePauseReason?) {
        lock.lock()
        let changed = pauseReason != reason
        pauseReason = reason
        let ids = guests.values.filter { $0.state == .live }.map(\.id)
        if reason != nil { masks.removeAll() }
        lock.unlock()
        guard changed else { return }
        for id in ids { sendPauseState(id) }
        if reason == nil { requestKeyframe() }   // the picture on the guests' side is stale: give it a clean frame right away
    }

    private func sendPauseState(_ id: UInt32) {
        lock.lock(); let r = pauseReason; lock.unlock()
        if let r { sendCtl(id, ["t": "paused", "why": r.rawValue, "text": RemoteSeatPolicy.pauseText(r)]) } else { sendCtl(id, ["t": "resumed"]) }
    }

    // MARK: media in (encoder / audio threads)

    func remoteVideo(_ sample: CaptureSample) {
        guard sample.isVideo, let r = remoteIfLive, let au = AnnexB.convert(sample.buffer, isKeyframe: sample.isKeyframe) else { return }
        lock.lock()
        let pts = timeline.video(sample.pts)
        let us = UInt64(max(0, pts) * 1_000_000)
        if sample.isKeyframe { auStats.keyCount += 1; auStats.keyBytes += au.count; auStats.maxKey = max(auStats.maxKey, au.count) } else { auStats.deltaCount += 1; auStats.deltaBytes += au.count; auStats.maxDelta = max(auStats.maxDelta, au.count) }
        lock.unlock()
        au.withUnsafeBufferPointer { pr_push_video(r, $0.baseAddress, $0.count, us) }
        if config.debugTelemetry { sendTelemetry(pts: pts) }
    }

    func remotePCM(_ f: UnsafeBufferPointer<Float>, pts: Double) { lock.lock(); let o = opus; lock.unlock(); o?.append(f, pts: pts) }

    private var remoteIfLive: OpaquePointer? {
        lock.lock(); defer { lock.unlock() }
        return guests.values.contains { $0.state == .live } ? remote : nil
    }

    /// Debug: per-frame host wall clock + last applied input number, so the page can measure glass-to-glass and input-to-photon latency.
    private func sendTelemetry(pts: Double) {
        lock.lock(); let r = remote; let acks = lastAck; let live = guests.values.filter { $0.state == .live }; lock.unlock()
        guard let r else { return }
        let rtp = UInt64(max(0, pts) * 1_000_000) * 9 / 100 & 0xffff_ffff
        let wall = Date().timeIntervalSince1970 * 1000
        for g in live {
            let text = String(format: "{\"t\":\"f\",\"r\":%llu,\"w\":%.2f,\"a\":%d}", rtp, wall, acks[g.id] ?? 0)
            pr_send_text(r, g.id, "in", text)
        }
    }

    // MARK: input out (game loop thread)

    /// True while a connected guest holds this player seat (the game loop then ignores local input for that port).
    func isSeated(_ seat: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return guests.values.contains { $0.seat == seat && $0.state == .live } }

    /// Current controller mask for a player index, or 0 when that guest went quiet (stuck-button safety after 600 ms).
    func mask(forSeat seat: Int) -> UInt16 {
        lock.lock(); defer { lock.unlock() }
        guard let m = masks[seat] else { return 0 }
        return (Date().timeIntervalSince1970 - m.at) < 0.6 ? m.mask : 0
    }

    /// The guest's sticks (left x, left y, right x, right y), centred once that guest goes quiet.
    func analog(forSeat seat: Int) -> [Int16] {
        lock.lock(); defer { lock.unlock() }
        guard let m = masks[seat], Date().timeIntervalSince1970 - m.at < 0.6 else { return [0, 0, 0, 0] }
        return m.analog
    }

    // MARK: game changes and the shared library

    /// The host picked another game: guests keep their connection and get the new title and controls. Seats the new game
    /// does not have become watchers.
    func changeGame(_ f: (inout Config) -> Void) {
        lock.lock()
        f(&config)
        masks.removeAll()
        guests = RemoteSeatPolicy.reseat(guests, hostPlayers: config.hostPlayers, corePorts: config.corePorts)
        let live = guests.values.filter { $0.state == .live }
        lock.unlock()
        for g in live { sendSeat(g) }
        onChange?()
    }

    /// A short "hold on" bar over the guests' picture (nil removes it).
    func setHold(_ text: String?) {
        lock.lock(); let ids = guests.values.filter { $0.state == .live }.map(\.id); lock.unlock()
        for id in ids { if let text { sendCtl(id, ["t": "paused", "text": text]) } else { sendPauseState(id) } }
    }

    func sendCover(_ id: UInt32, index: Int, jpeg: Data?) {
        sendCtl(id, ["t": "cover", "i": index, "d": jpeg?.base64EncodedString() ?? ""])
    }

    private func sendLibrary(_ id: UInt32) {
        lock.lock()
        let now = Date().timeIntervalSince1970
        guard now - (lastListed[id] ?? 0) > 2 else { lock.unlock(); return }
        lastListed[id] = now
        let list = config.library
        lock.unlock()
        for m in RemoteLibrary.messages(list) { sendCtl(id, m) }
    }


    // MARK: signalling (relay messages with k == "rs")

    /// `from` = relay peer id. Anything malformed is ignored.
    func incoming(from: Int, _ d: [String: Any]) {
        guard d["k"] as? String == "rs", let t = d["t"] as? String else { return }
        switch t {
        case "join": join(from: from, d)
        case "bye": lock.lock(); let id = guests.values.first { $0.relayPeer == from }?.id; lock.unlock(); if let id { drop(id, notify: false) }
        default: break
        }
    }

    /// The relay says a peer left its lobby. A guest still waiting for approval is dropped; one connecting or connected carries on
    /// (it closes the relay socket on purpose once the media path is up, so the relay is not a dependency of the game).
    func relayPeerLeft(_ peer: Int) {
        lock.lock(); let id = guests.values.first { $0.relayPeer == peer && $0.state == .pending }?.id; lock.unlock()
        if let id { drop(id, notify: true) }
    }

    private func join(from: Int, _ d: [String: Any]) {
        lock.lock()
        let cfg = config
        let gid = String(((d["gid"] as? String) ?? "").prefix(32))
        let dup = gid.isEmpty ? guests.values.first { $0.relayPeer == from } : guests.values.first { $0.gid == gid }
        let pendingCount = guests.values.filter { $0.state == .pending }.count
        let live = guests.values.filter { $0.state != .gone }.count
        let banned = !gid.isEmpty && kicked.contains(gid)
        lock.unlock()
        func reply(_ t: String, _ why: String?) { sendSignal?(from, ["k": "rs", "t": t, "why": why ?? ""]) }
        guard remote != nil else { return reply("deny", "The host isn't taking guests right now.") }
        if banned { return reply("deny", "You were removed from this game.") }
        guard cfg.acceptJoins else { return reply("deny", cfg.joinBlockedReason) }
        guard let sdp = d["sdp"] as? String, sdp.utf8.count <= 14_000, (d["v"] as? Int) == 1 else { return reply("deny", "That page is out of date. Reload and try again.") }
        let given = (d["s"] as? String) ?? ""
        let pass = RemoteSeatPolicy.pass(for: given, in: cfg.passes)
        guard pass != nil || RemoteSeatPolicy.secretMatches(given, cfg.secret) else { return reply("deny", "That invite link isn't valid any more. Ask for a new one.") }
        if dup != nil { return }                  // a second join while one is open is ignored, not queued
        var seatedNow = live
        if let pass {
            // The same member again (a reloaded page, a dropped connection): the new page replaces the old one.
            lock.lock(); let old = guests.values.first { $0.member == pass.member }?.id; lock.unlock()
            if let old { drop(old, notify: false); seatedNow -= 1 }
        } else if pendingCount >= 4 { return reply("deny", "Too many people are asking at once. Try again in a moment.") }
        if seatedNow >= cfg.maxGuests { return reply("full", nil) }
        let name = String(((d["n"] as? String) ?? "Guest").filter { !$0.isNewline }.prefix(20))
        lock.lock()
        let id = nextID; nextID += 1
        guests[id] = RemoteGuest(id: id, relayPeer: from, gid: gid, name: name.isEmpty ? "Guest" : name, member: pass?.member ?? "")
        offers[id] = sdp
        lock.unlock()
        onChange?()
        if let pass { approve(id, seat: pass.seat, watch: pass.seat == nil) } else if cfg.autoApprove { approve(id) }
    }

    // MARK: host actions

    /// Lets the guest in. `seat` nil = first free player seat, or watching if none; pass `watch: true` to force spectating.
    func approve(_ id: UInt32, seat: Int? = nil, watch: Bool = false) {
        lock.lock()
        guard var g = guests[id], g.state == .pending, let sdp = offers.removeValue(forKey: id), let r = remote else { lock.unlock(); return }
        let others = guests.values.filter { $0.id != id }
        // A named seat is given only if this game has it and nobody is in it.
        let watching = watch || (seat.map { !RemoteSeatPolicy.seatOpen($0, guests: others, hostPlayers: config.hostPlayers, corePorts: config.corePorts) } ?? false)
        let taken = RemoteSeatPolicy.taken(others, passes: config.passes)
        let want = watching ? nil : (seat ?? RemoteSeatPolicy.nextSeat(taken: taken, hostPlayers: config.hostPlayers, corePorts: config.corePorts))
        g.seat = want; g.state = .connecting; g.watchOnly = watching
        guests[id] = g
        lock.unlock()
        var err = [CChar](repeating: 0, count: 256)
        guard let ans = pr_accept(r, id, sdp, &err, err.count) else {
            sendSignal?(g.relayPeer, ["k": "rs", "t": "deny", "why": "Couldn't set up the connection (\(String(cString: err)))."])
            drop(id, notify: false); return
        }
        let answer = String(cString: ans); pr_string_free(ans)
        sendSignal?(g.relayPeer, ["k": "rs", "t": "answer", "sdp": answer])
        onChange?()
    }

    func deny(_ id: UInt32) {
        lock.lock(); let g = guests[id]; lock.unlock()
        if let g { sendSignal?(g.relayPeer, ["k": "rs", "t": "deny", "why": "Your friend said no this time."]) }
        drop(id, notify: false)
    }

    func kick(_ id: UInt32) {
        lock.lock()
        let g = guests[id]
        if let g, !g.gid.isEmpty { kicked.insert(g.gid) }
        if let g, !g.member.isEmpty { revoked.insert(g.member); config.passes.removeAll { $0.member == g.member } }   // a removed member's own link stops working too
        lock.unlock()
        if let g { sendCtl(id, ["t": "kick"]); sendSignal?(g.relayPeer, ["k": "rs", "t": "kick"]) }
        drop(id, notify: true, removeAfter: 0.4)   // let the "removed" message reach the browser before the connection is torn down
    }

    /// Move a guest to another seat (nil = make them a watcher). Refuses a seat someone already holds.
    @discardableResult
    func assign(_ id: UInt32, seat: Int?) -> Bool {
        lock.lock()
        guard var g = guests[id] else { lock.unlock(); return false }
        if let s = seat, guests.values.contains(where: { $0.id != id && $0.seat == s }) || s < config.hostPlayers || s >= config.corePorts { lock.unlock(); return false }
        if let old = g.seat { masks[old] = nil }
        g.seat = seat; g.watchOnly = seat == nil; guests[id] = g
        lock.unlock()
        sendSeat(g)
        onChange?()
        return true
    }

    private func drop(_ id: UInt32, notify: Bool, removeAfter: Double = 0) {
        lock.lock()
        let g = guests.removeValue(forKey: id); offers[id] = nil; lastAck[id] = nil
        if let s = g?.seat { masks[s] = nil }
        let r = remote
        lock.unlock()
        if let r {
            if removeAfter > 0 { queue.asyncAfter(deadline: .now() + removeAfter) { [weak self] in if let r = self?.lockedRemote { pr_remove(r, id) } } } else { pr_remove(r, id) }
        }
        if notify || g != nil { onChange?() }
    }

    func broadcastNote(_ text: String) {
        lock.lock(); let ids = guests.values.filter { $0.state == .live }.map(\.id); lock.unlock()
        for id in ids { sendCtl(id, ["t": "note", "text": text]) }
    }

    // MARK: engine events

    private func sendCtl(_ id: UInt32, _ obj: [String: Any]) {
        guard let r = remote, let d = try? JSONSerialization.data(withJSONObject: obj), let s = String(data: d, encoding: .utf8) else { return }
        pr_send_text(r, id, "ctl", s)
    }

    private func sendSeat(_ g: RemoteGuest) {
        lock.lock(); let c = config; lock.unlock()
        sendCtl(g.id, RemoteSeatPad.seatMessage(seat: g.seat, layout: c.layout, sys: c.sys, title: c.title, lib: !c.library.isEmpty, pad: c.pad))
    }

    private var lastSweep = 0.0
    /// Guests that never finish connecting (blocked network, closed tab) must not hold a seat.
    private func sweep() {
        let now = Date().timeIntervalSince1970
        guard now - lastSweep > 1 else { return }
        lastSweep = now
        lock.lock()
        let stale = guests.values.filter { ($0.state == .connecting && Date().timeIntervalSince($0.joinedAt) > 30) || ($0.state == .pending && Date().timeIntervalSince($0.joinedAt) > 120) }.map(\.id)
        lock.unlock()
        for id in stale { drop(id, notify: true) }
    }

    private func pump() {
        sweep()
        guard let r = lockedRemote else { return }
        var buf = [CChar](repeating: 0, count: 2048)
        var changed = false
        var budget = 400
        while budget > 0, pr_poll_event(r, &buf, buf.count) > 0 {
            budget -= 1
            guard let d = try? JSONSerialization.jsonObject(with: Data(String(cString: buf).utf8)) as? [String: Any], let e = d["e"] as? String, let g = (d["g"] as? NSNumber)?.uint32Value else { continue }
            switch e {
            case "state":
                let s = d["s"] as? String ?? ""
                lock.lock()
                if var gu = guests[g] { if s == "connected" { gu.state = .live } else if gu.state == .live && s == "disconnected" { gu.state = .gone }; guests[g] = gu }
                let gone = guests[g]?.state == .gone
                lock.unlock()
                if gone { drop(g, notify: true) } else { changed = true }
            case "channel":
                if d["label"] as? String == "ctl" { lock.lock(); let gu = guests[g]; lock.unlock(); if let gu { sendSeat(gu); if isPaused { sendPauseState(gu.id) } } }
            case "key": requestKeyframe(from: g)
            case "data": handleData(g, d)
            case "stats":
                lock.lock()
                if var gu = guests[g] {
                    gu.rttMS = (d["rtt_ms"] as? Int) ?? gu.rttMS; gu.lossPercent = ((d["loss"] as? Double) ?? 0) * 100
                    gu.bweKbps = (d["bwe_kbps"] as? Int) ?? gu.bweKbps; gu.txKbps = (d["tx_kbps"] as? Int) ?? 0
                    guests[g] = gu
                }
                lock.unlock()
                changed = true
                reportLink()
            case "gone": drop(g, notify: true)
            default: break
            }
            onEvent?(d)
        }
        if changed { onChange?() }
    }

    /// A guest lost a frame (PLI from the engine) or its page stalled. At most one keyframe a second reaches the encoder (more slowly
    /// while requests keep coming, see `RemoteKeyframeLimiter`). Requests inside the gap are not dropped but merged into one that goes
    /// out when the gap is over: a dropped request left a frozen guest waiting for the next scheduled keyframe.
    private func requestKeyframe(from guest: UInt32? = nil) {
        let now = Date().timeIntervalSince1970
        lock.lock()
        // A joiner's first request skips the backoff: it has no picture yet.
        if let guest, var gu = guests[guest], !gu.firstKeyDone {
            gu.firstKeyDone = true; guests[guest] = gu
            keyLimiter.requestFirst(now: now)
            lock.unlock()
            onKeyframeRequest?()
            return
        }
        let wait = keyLimiter.request(now: now); lock.unlock()
        guard let wait else { return }
        if wait <= 0 { onKeyframeRequest?(); return }
        queue.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self else { return }
            self.lock.lock(); self.keyLimiter.fired(); self.lock.unlock()
            self.onKeyframeRequest?()
        }
    }

    private var lockedRemote: OpaquePointer? { lock.lock(); defer { lock.unlock() }; return remote }

    private func handleData(_ g: UInt32, _ d: [String: Any]) {
        guard let text = d["d"] as? String, let m = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return }
        switch m["t"] as? String {
        case "in":
            lock.lock()
            guard let gu = guests[g], gu.state == .live, let seat = gu.seat else { lock.unlock(); return }
            let mask = UInt16(truncatingIfNeeded: (m["m"] as? Int) ?? 0)
            let raw = (m["a"] as? [Any])?.prefix(4).map { Int16(clamping: ($0 as? NSNumber)?.intValue ?? 0) } ?? []
            masks[seat] = (mask, raw.count == 4 ? raw : [0, 0, 0, 0], Date().timeIntervalSince1970)
            if let q = m["q"] as? Int { lastAck[g] = q }
            lock.unlock()
        case "ping":
            if let ts = m["ts"] { sendCtl(g, ["t": "pong", "ts": ts]) }
        case "key": requestKeyframe(from: g)   // the page's stall watchdog: it has shown nothing for a while and wants a fresh picture
        case "lib": sendLibrary(g)
        case "cover":
            lock.lock(); let n = config.library.count; lock.unlock()
            if let i = m["i"] as? Int, i >= 0, i < n { onCoverRequest?(g, i) }
        case "pick":
            lock.lock()
            let now = Date().timeIntervalSince1970
            let name = guests[g]?.name, list = config.library, fresh = now - (lastPicked[g] ?? 0) > 1
            if fresh { lastPicked[g] = now }
            lock.unlock()
            if fresh, let name, let i = m["i"] as? Int, list.indices.contains(i) { sendCtl(g, ["t": "picked", "title": list[i].title]); onPick?(name, i) }
        case "bye": drop(g, notify: true)   // the guest closed the tab or left: free the seat now instead of after the timeout
        default: break
        }
    }

    private func reportLink() {
        lock.lock()
        let now = Date().timeIntervalSince1970
        guard now - lastHealth >= 0.95 else { lock.unlock(); return }
        var loss = 0.0, queue = 0, sent = 0, any = false
        for g in guests.values where g.state == .live && g.rttMS >= 0 {
            // The yardstick creeps up so a route change is not read as congestion for ever.
            let best = min(g.rttMS, bestRTT[g.id].map { $0 + 1 } ?? g.rttMS)
            bestRTT[g.id] = best
            if !any || g.txKbps < sent { sent = g.txKbps }
            loss = max(loss, g.lossPercent); queue = max(queue, g.rttMS - best); any = true
        }
        if any { lastHealth = now }
        lock.unlock()
        if any { onLinkHealth?(loss, queue, sent) }
    }
}
