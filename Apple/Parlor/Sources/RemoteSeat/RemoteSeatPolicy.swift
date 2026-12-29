// SPDX-License-Identifier: AGPL-3.0-or-later
import CoreGraphics
import Foundation

/// Pure rules for the remote seat: quality presets, how many guests a device may carry, and what to give up first when the
/// host is overloaded. No I/O, so every number here has a unit test (see RemoteSeatTests).
enum RemoteQuality: String, CaseIterable, Identifiable, Sendable, Codable {
    case auto, distance, smooth, balanced, sharp
    var id: String { rawValue }
    var title: String {
        switch self { case .auto: "Automatic"; case .distance: "Long distance"; case .smooth: "Smooth, low data"; case .balanced: "Balanced"; case .sharp: "Sharp" }
    }
    var detail: String {
        switch self {
        case .auto: "Adapts to the slowest connection at the table"
        case .distance: "For far-away or weak connections: a smaller picture at 30 frames, about 0.5 Mbps per guest"
        case .smooth: "30 frames per second, about 1 Mbps per guest"
        case .balanced: "60 frames per second, about 2.5 Mbps per guest"
        case .sharp: "60 frames per second, about 5 Mbps per guest"
        }
    }
    /// Starting point (fps, kbps) before the live adaptation.
    var start: (fps: Int, kbps: Int) {
        switch self { case .auto: (60, 2200); case .balanced: (60, 2500); case .distance: (30, 500); case .smooth: (30, 1000); case .sharp: (60, 5000) }
    }
    /// The lowest the encode ever goes. It must stay under what a weak link carries: a floor above the link's capacity
    /// queues frames in the sender, and the picture freezes as soon as the game starts moving.
    var minKbps: Int { RemoteSeatPolicy.floorKbps }
    var maxKbps: Int { switch self { case .distance: 900; case .smooth: 1500; case .auto, .sharp: 6000; default: 4000 } }
}

enum RemoteDevice: String, Sendable {
    case iPhone, iPad, mac, tv
    /// Guests a device may carry at once. Mac figure is measured (docs/REMOTE-SEAT.md "Capacity"); iPhone and iPad are
    /// the same per-guest cost times a thermal and uplink safety margin and are enforced by the runtime governor too.
    var maxGuests: Int { switch self { case .iPhone: 4; case .iPad: 6; case .mac: 7; case .tv: 0 } }
}

/// One browser guest at the table.
struct RemoteGuest: Identifiable, Equatable, Sendable {
    enum State: String, Sendable { case pending, connecting, live, gone }
    let id: UInt32
    var relayPeer: Int
    /// Random per page load; relay peer ids are reused, this is the guest's identity for de-duplication and kicks.
    var gid: String = ""
    var name: String
    var state: State = .pending
    /// Player index the guest controls (0 = first player); nil = watching only.
    var seat: Int?
    /// The host chose "just watch": a game change never hands this guest a controller.
    var watchOnly = false
    var rttMS = -1
    var lossPercent = 0.0
    var bweKbps = -1
    var txKbps = 0
    var joinedAt = Date()
    /// Its first keyframe request after joining is granted at once (see `RemoteKeyframeLimiter.requestFirst`).
    var firstKeyDone = false
    /// The room member this guest is (see `RemotePass`); empty for a guest who came with the invite link.
    var member = ""
}

/// A way in for one member of a netplay room whose game runs here: their own secret, let in without asking, into their own seat. The room
/// already knows them, so nobody has to approve them again; a page that is reloaded takes its old place back.
struct RemotePass: Equatable, Sendable {
    var member: String
    var secret: String
    /// Player index, nil = watching.
    var seat: Int?
}

/// How much the slowest connection takes, learned from what actually happens to the stream: it starts sharp and only
/// comes down when packets are lost or start queueing (the round trip grows), then climbs back while things stay clean.
struct RemoteLink: Equatable, Sendable {
    private(set) var kbps: Int
    private var bad = 0, good = 0
    /// The rate that last failed. A drop has happened once this is set: from then on a rate is only raised while the
    /// stream is really using it, and creeps as it nears this one instead of hitting it again.
    private var wall: Int?

    init(startKbps: Int) { kbps = startKbps }

    /// Loss above this, or this much extra delay, means the link is not keeping up.
    static let lossPercent = 8.0, severeLossPercent = 25.0, queueMS = 120

    /// Call about once a second with the worst guest's figures.
    mutating func step(lossPercent: Double, queueMS: Int, sentKbps: Int, ceiling: Int) -> Int {
        if lossPercent > Self.lossPercent || queueMS > Self.queueMS {
            good = 0; bad += 1
            // Heavy loss cannot wait: halve at once. Otherwise two seconds in a row, because a single burst (one big
            // keyframe) is not a slow link.
            let severe = lossPercent > Self.severeLossPercent
            if severe || bad >= 2 {
                bad = 0; wall = kbps
                kbps = max(RemoteSeatPolicy.floorKbps, severe ? kbps / 2 : kbps * 7 / 10)
            }
        } else {
            bad = 0; good += 1
            // A quiet picture proves nothing about a link that has already struggled: hold until it is busy again.
            if let w = wall {
                let near = kbps * 100 >= w * 80
                if good >= (near ? 10 : 3), sentKbps * 2 >= kbps {
                    kbps += near ? max(20, kbps / 40) : max(80, kbps / 10)
                    if near { good = 0 }   // one small step, then watch again
                }
            } else if good >= 3 {
                kbps += max(120, kbps / 10)
            }
        }
        kbps = min(kbps, ceiling)
        return kbps
    }
}

/// What kind of path the host's device is on. Upload is the scarce thing for a stream, and a phone's is metered.
enum RemoteNetwork: String, Sendable { case wifi, wired, cellular, offline }

/// What the network means for a session: whether new guests may join, a plain-language heads-up, and a bitrate ceiling.
struct RemoteNetworkAdvice: Equatable, Sendable {
    var acceptGuests: Bool
    var warning: String?
    var capKbps: Int?
}

/// Why guests are told the host stopped: the app left the screen, or the host opened the pause menu.
enum RemotePauseReason: String, Sendable { case background, menu, interrupted }

struct RemotePlan: Equatable, Sendable {
    var fps: Int
    var kbps: Int
    /// Guests at or beyond this index (join order) are watchers only (no input seat, video only). nil = no limit.
    var watchersFrom: Int?
    var refuseNew: Bool
    var note: String?
    /// Height the shared picture is encoded at. A thin link gets the game's own small picture instead of an upscaled one.
    var height: Int = 720
}

enum RemoteSeatPolicy {
    static let floorKbps = 250

    /// Where the host's guest chip rests (`corner`: 0 top left, 1 top right, 2 bottom left, 3 bottom right). An upright touch skin has
    /// Menu and Fast in the top corners, so there the chip sits just inside them.
    static func chipCentre(corner: Int, in size: CGSize, clearsTopButtons: Bool) -> CGPoint {
        let inset: CGFloat = clearsTopButtons && corner < 2 && size.height > size.width ? size.width * 0.38 : 40
        return CGPoint(x: corner % 2 == 1 ? size.width - inset : inset, y: corner >= 2 ? size.height - 28 : 28)
    }

    static let slowLinkNote = "A slow connection at the table lowered the picture quality"

    /// Encode height and frame rate a bitrate can carry. Stepping back up needs a quarter more than the step down did,
    /// so a wobbling estimate does not rebuild the encoder over and over.
    static func shape(kbps: Int, fps: Int, previous: RemotePlan?) -> (height: Int, fps: Int) {
        func below(_ limit: Int, was low: Bool) -> Bool { kbps < (low ? limit * 5 / 4 : limit) }
        let ph = previous?.height ?? 720
        let height = below(900, was: ph <= 240) ? 240 : below(1800, was: ph <= 480) ? 480 : 720
        let slow = below(700, was: (previous?.fps ?? 60) <= 30)
        return (height, slow ? min(fps, 30) : fps)
    }

    /// - Parameters:
    ///   - guests: connected guests (video flowing)
    ///   - linkKbps: what `RemoteLink` says the slowest connection takes, nil until there is a guest to measure
    ///   - encoderBusy: fraction of capture frames the encoder had to drop in the last window (0...1)
    ///   - thermal: ProcessInfo.ThermalState raw (0 nominal ... 3 critical)
    ///   - fpsCapped: the verdict of `RemoteFpsGovernor` (hysteresis, so the frame rate does not flap and rebuild the encoder over and
    ///     over). nil = the old instant rule (`encoderDrop` above 0.15), kept for callers that have no governor.
    static func plan(quality: RemoteQuality, guests: Int, linkKbps: Int?, encoderDrop: Double, thermal: Int, lowPower: Bool, device: RemoteDevice, network: RemoteNetwork = .wifi, previous: RemotePlan? = nil, fpsCapped: Bool? = nil) -> RemotePlan {
        var (fps, kbps) = quality.start
        var note: String?
        var watchersFrom: Int?
        var refuse = guests >= device.maxGuests

        // 1. The slowest guest sets the single shared encode: nobody can get more than their link carries.
        if let link = linkKbps, quality == .auto || link < kbps {
            kbps = min(quality.maxKbps, max(quality.minKbps, link))
            if link < 800 && quality != .distance { note = slowLinkNote }
        }
        // 2. Heat, battery and an encoder that cannot keep up: halve the frame rate first (cheapest for the player), then drop bitrate.
        if lowPower || thermal >= 2 || (fpsCapped ?? (encoderDrop > 0.15)) {
            fps = 30; kbps = min(kbps, 1500)
            note = lowPower ? "Low Power Mode: 30 fps" : (thermal >= 2 ? "Device is warm: 30 fps" : "Device is busy: 30 fps")
        }
        // 2b. Mobile data: a metered, slow uplink. Cap the shared bitrate whatever the quality choice was.
        if network == .cellular { kbps = min(kbps, cellularCapKbps); note = note ?? "On mobile data: picture quality is lowered to save data" }
        // 3. Still struggling, or hot: extra guests become watchers so the table keeps its real players smooth.
        if thermal >= 3 || encoderDrop > 0.4 { watchersFrom = 1; refuse = true; note = "Device is very hot: only the first guest can play" }
        else if guests > 4 && (thermal >= 2 || lowPower) { watchersFrom = 4; note = "Large table on a warm device: guests after the fourth watch only" }
        let s = shape(kbps: kbps, fps: fps, previous: previous)
        return RemotePlan(fps: s.fps, kbps: kbps, watchersFrom: watchersFrom, refuseNew: refuse, note: note, height: quality == .distance ? 240 : s.height)
    }

    /// One shared upload budget (kbps) the single encode is divided against: a bigger table gets a lower shared bitrate
    /// instead of saturating a home or cellular uplink. 12 Mbps leaves room for the household on a typical 20+ Mbps uplink.
    static let uplinkBudgetKbps = 12_000

    /// Shared bitrate ceiling on mobile data (about 0.8 GB per hour per guest at this rate).
    static let cellularCapKbps = 1500

    /// Megabytes one guest costs per hour of play at a video bitrate (audio and overhead included).
    static func megabytesPerHour(videoKbps: Int, audioKbps: Int = 96) -> Int {
        Int((Double(videoKbps + audioKbps) * 1.12 * 3600 / 8 / 1000).rounded())
    }

    /// `wifiOnly` is the host's choice (default on for phones): mobile data never carries guests unless they turn it off.
    static func networkAdvice(_ n: RemoteNetwork, wifiOnly: Bool, videoKbps: Int) -> RemoteNetworkAdvice {
        switch n {
        case .wifi, .wired: return RemoteNetworkAdvice(acceptGuests: true, warning: nil, capKbps: nil)
        case .offline: return RemoteNetworkAdvice(acceptGuests: false, warning: "No internet connection. Guests can't reach you until you're back online.", capKbps: nil)
        case .cellular:
            if wifiOnly { return RemoteNetworkAdvice(acceptGuests: false, warning: "You're on mobile data and Wi-Fi only is on, so nobody can join. Connect to Wi-Fi, or turn Wi-Fi only off.", capKbps: cellularCapKbps) }
            let mb = megabytesPerHour(videoKbps: min(videoKbps, cellularCapKbps))
            return RemoteNetworkAdvice(acceptGuests: true, warning: "You're on mobile data: each guest uses about \(mb) MB an hour from your plan.", capKbps: cellularCapKbps)
        }
    }

    /// Below this much free memory (iOS reports it per app) a new guest is refused so the game itself is never the thing that gets killed.
    static let minFreeMemoryForGuest = 120 * 1024 * 1024

    static func memoryAllowsGuest(availableBytes: Int) -> Bool { availableBytes <= 0 || availableBytes >= minFreeMemoryForGuest }

    /// The message guests see while the host is away (the page shows it over the frozen picture).
    static func pauseText(_ r: RemotePauseReason) -> String {
        switch r {
        case .background: return "Host paused: they switched to another app. The game resumes when they come back."
        case .menu: return "Host paused the game."
        case .interrupted: return "Host paused: a call or alarm interrupted the game."
        }
    }

    /// Player seats a system's libretro core exposes with ordinary content. A 2-player game has 2 seats; extra guests watch.
    static func ports(forSystem id: String, core: String = "") -> Int {
        switch id {
        case "gb", "gbc", "gba", "lynx", "gg", "atari7800", "nds", "psp", "ppsspp", "ngpc", "wswan", "vb", "pokemini": return 1
        case "nes", "snes", "genesis", "sms", "sg1000", "atari2600", "atari800", "atari5200", "psx", "pcsx_rearmed": return 2
        case "n64": return 4
        case "pce", "supergrafx": return 5
        case "bumperbash", "pizzapuck", "sliceshowdown", "toppingpanic", "parlor": return 4
        default: return 2
        }
    }

    /// Bits per second of upload one guest costs, with headroom for retransmits and audio.
    static func uplinkKbps(guests: Int, videoKbps: Int, audioKbps: Int = 96) -> Int { guests * Int(Double(videoKbps + audioKbps) * 1.12) }

    /// The pass a join request's secret belongs to, if any.
    static func pass(for secret: String, in passes: [RemotePass]) -> RemotePass? { passes.first { secretMatches(secret, $0.secret) } }

    /// Seats in use, plus the ones held for room members who are not in yet.
    static func taken(_ guests: [RemoteGuest], passes: [RemotePass]) -> Set<Int> { Set(guests.compactMap(\.seat)).union(passes.compactMap(\.seat)) }

    /// Whether a named seat can be given: a guest's seat in this game that nobody is in.
    static func seatOpen(_ seat: Int, guests: [RemoteGuest], hostPlayers: Int, corePorts: Int) -> Bool {
        (hostPlayers..<max(hostPlayers, corePorts)).contains(seat) && !guests.contains { $0.seat == seat }
    }

    /// Next free seat for a new guest among the ports the host does not use. Seats are player indexes (0 = first player).
    static func nextSeat(taken: Set<Int>, hostPlayers: Int, corePorts: Int) -> Int? {
        (hostPlayers..<max(hostPlayers, corePorts)).first { !taken.contains($0) }
    }

    /// Seats after a game change: seats the new game lacks are freed, then waiting players take the free ones in join order.
    /// Anyone the host set to "just watch" stays a watcher.
    static func reseat(_ guests: [UInt32: RemoteGuest], hostPlayers: Int, corePorts: Int) -> [UInt32: RemoteGuest] {
        var out = guests.mapValues { g in
            var g = g
            if let s = g.seat, s >= corePorts { g.seat = nil }
            return g
        }
        var taken = Set(out.values.compactMap(\.seat))
        for g in out.values.sorted(by: { $0.id < $1.id }) where g.seat == nil && g.state != .pending && !g.watchOnly {
            if let s = nextSeat(taken: taken, hostPlayers: hostPlayers, corePorts: corePorts) { out[g.id]?.seat = s; taken.insert(s) }
        }
        return out
    }

    /// Layout name sent to the browser so its touch pad shows only the buttons this system has.
    /// A tick in the guest page needs both switches: the app-wide Haptics setting and the touch controls' own.
    static func hapticsAllowed(global: Bool, touch: Bool) -> Bool { global && touch }

    /// The highest bitrate the automatic link loop may climb to. The old ceiling (6 Mbps) let a clean spell ramp the stream far above
    /// the 2.5 Mbps plan, and the next loss burst then dropped it again: guests saw 1 to 6 Mbps swings, each fall a lossy second.
    /// A fixed quality keeps its own start rate as the ceiling.
    static let autoCeilingKbps = 3500

    /// What `RemoteLink.step` may not exceed for a quality choice.
    static func linkCeiling(_ q: RemoteQuality) -> Int { q == .auto ? autoCeilingKbps : q.start.kbps }

    static func layout(forCore core: String) -> String {
        let c = core.lowercased()
        if c.contains("fceumm") || c.contains("nes") && !c.contains("snes") || c.contains("nestopia") { return "nes" }
        if c.contains("snes") { return "snes" }
        if c.contains("gambatte") || c.contains("sameboy") || c == "gb" || c.contains("mgba") && c.contains("gb") && !c.contains("gba") { return "gb" }
        if c.contains("mgba") || c.contains("gba") || c.contains("vba") { return "gba" }
        if c.contains("genesis") || c.contains("picodrive") { return "genesis" }
        if c.contains("smsplus") || c.contains("sms") { return "sms" }
        if c.contains("pce") || c.contains("mednafen_pce") { return "pce" }
        if c.contains("fbneo") || c.contains("mame") || c.contains("bumperbash") || c.contains("arcade") { return "arcade" }
        return "generic"
    }

    /// The app's own link for joining a seat (the seat page offers it as "Open in Parlor").
    static let appScheme = "neonparlor"

    /// The seat page to load for `neonparlor://seat?c=CODE&s=SECRET`. The page always comes from `relay`: nothing in the
    /// link can point the app anywhere else.
    static func seatURL(fromAppLink link: URL, relay: URL) -> URL? {
        guard link.scheme?.lowercased() == appScheme, link.host == "seat", let c = URLComponents(url: link, resolvingAgainstBaseURL: false) else { return nil }
        func value(_ n: String) -> String { c.queryItems?.first { $0.name == n }?.value ?? "" }
        let code = value("c").uppercased(), secret = value("s")
        func plain(_ s: String) -> Bool { s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } }
        guard (4...8).contains(code.count), plain(code), secret.count <= 32, plain(secret),
              var out = URLComponents(url: relay, resolvingAgainstBaseURL: false) else { return nil }
        out.path = "/seat/"
        out.queryItems = [URLQueryItem(name: "c", value: code)]
        out.fragment = secret.isEmpty ? nil : "s=\(secret)"
        return out.url
    }

    /// Constant-time compare for the invite secret.
    static func secretMatches(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        var d = x.count ^ y.count
        for i in 0..<min(x.count, y.count) { d |= Int(x[i] ^ y[i]) }
        return d == 0
    }

    /// 16 random base32 characters: 80 bits. It lives in the invite link's `#fragment`, which browsers never send to a server.
    static func makeSecret() -> String {
        let alphabet = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789")
        var g = SystemRandomNumberGenerator()
        return String((0..<16).map { _ in alphabet[Int(g.next() % UInt64(alphabet.count))] })
    }
}

/// Keyframe requests (a guest's PLI, a stalled page, a new guest) reach the encoder at most once a second, and less often while they keep
/// coming: a keyframe is 5 to 10 times a normal frame, so on a link that is already losing packets each one is a burst that loses more,
/// which stalls the page, which asks for another keyframe. After three grants in ten seconds the gap doubles, after five it is four seconds.
/// Requests inside the gap are delayed to its end and merged into one, never dropped (a frozen guest still gets its picture).
struct RemoteKeyframeLimiter: Equatable, Sendable {
    static let baseGap = 1.0, window = 10.0
    private(set) var last = -Double.infinity
    private(set) var pending = false
    private var grants: [Double] = []

    /// The gap in force at `now`.
    func gap(now: Double) -> Double {
        let n = grants.filter { now - $0 < Self.window }.count
        return n >= 5 ? 4 * Self.baseGap : (n >= 3 ? 2 * Self.baseGap : Self.baseGap)
    }

    /// nil = a keyframe is already waiting (merged). Otherwise seconds to wait before asking the encoder (0 = now); the caller calls
    /// `fired()` when a delayed one goes out.
    mutating func request(now: Double) -> Double? {
        if pending { return nil }
        grants.removeAll { now - $0 >= Self.window }
        let wait = max(0, last + gap(now: now) - now)
        last = now + wait
        grants.append(last)
        pending = wait > 0
        return wait
    }

    mutating func fired() { pending = false }

    /// A guest's first keyframe after joining goes out at once, whatever the backoff says: a joiner has no picture to freeze on, so a
    /// delay is a blank screen. It still counts as a grant, so everything after it is rate limited as usual.
    mutating func requestFirst(now: Double) {
        grants.removeAll { now - $0 >= Self.window }
        last = max(last, now)
        grants.append(now)
    }
}

/// Decides when the stream drops from 60 to 30 frames and when it may go back. 60 fps from a heavy core (split-screen N64) or over a lossy
/// link is worse than a steady 30: every frame-rate change rebuilds the encoder and cuts a keyframe, so a threshold that flapped (the old
/// "dropped more than 15 %" rule) caused the very stalls it was meant to cure. Call about once a second.
/// Caps after 3 bad seconds in a row; lifts after 15 clean seconds, and 30, then 60 if it relapses within a minute of lifting.
struct RemoteFpsGovernor: Equatable, Sendable {
    static let badDrop = 0.15, badLoss = 5.0, calmDrop = 0.05, calmLoss = 2.0
    static let capAfter = 3, liftAfter = 15, relapseWindow = 60
    private(set) var capped = false
    private var bad = 0, calm = 0, needed = RemoteFpsGovernor.liftAfter, sinceLift = Int.max / 2

    mutating func step(encoderDrop: Double, lossPercent: Double) -> Bool {
        if capped {
            if encoderDrop < Self.calmDrop && lossPercent < Self.calmLoss { calm += 1 } else { calm = 0 }
            if calm >= needed { capped = false; calm = 0; bad = 0; sinceLift = 0 }
        } else {
            sinceLift = min(sinceLift + 1, Int.max / 2)
            if encoderDrop > Self.badDrop || lossPercent > Self.badLoss { bad += 1 } else { bad = 0 }
            if bad >= Self.capAfter {
                // Straight back into trouble after a lift: stay down longer next time.
                needed = sinceLift < Self.relapseWindow ? min(60, needed * 2) : Self.liftAfter
                capped = true; bad = 0; calm = 0
            }
        }
        return capped
    }
}
