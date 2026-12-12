// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

// Seamless hand-off between the user's own Apple devices. Everything here is pure Foundation logic (no CloudKit, no UI),
// so the rules are covered by `swift test`: when the running game uploads its autosave, how a pushed change is coalesced,
// what a device fetches ahead of time, who owns a game when two devices have it open, and how long a receiver waits.

// MARK: - Upload cadence

/// When the running game's autosave is written and sent to iCloud so another device can pick it up.
/// The local autosave has its own 30 s rhythm (`AutosavePolicy`); this decides when that file also goes to the cloud.
struct UploadCadence: Equatable, Sendable {
    enum Trigger: Equatable, Sendable {
        case tick                // the periodic check while the game runs
        case claimed             // the first frame after this device took a game over (tells the other device to let go)
        case paused, backgrounded, stopped
        case handoffRequested    // the system is about to hand the activity to another device
    }
    enum Decision: Equatable, Sendable {
        case upload
        case skip(Reason)
    }
    enum Reason: Equatable, Sendable { case syncOff, yielded, offline, expensiveNetwork, nothingNew, tooSoon }

    /// Seconds between periodic uploads on a good connection, by state size. A larger state takes longer to send, so it is sent less often.
    var smallInterval: TimeInterval = 20
    var mediumInterval: TimeInterval = 60
    var largeInterval: TimeInterval = 180
    var smallLimit = 8 * 1024 * 1024
    var mediumLimit = 64 * 1024 * 1024
    /// On cellular / Low Data Mode (only when the user allowed cellular for game files) the periodic interval is stretched by this factor.
    var cellularStretch: Double = 3
    /// Even an event-driven upload waits this long after the previous one (a pause menu that opens and closes quickly).
    var minGap: TimeInterval = 4
    /// Largest state sent over a metered connection without permission (an event-driven upload only).
    var meteredLimit = 8 * 1024 * 1024

    struct Input: Sendable {
        var trigger: Trigger
        var now: Date
        var lastUploadAt: Date?
        /// A newer autosave exists on disk than the one last uploaded.
        var dirty: Bool
        var stateBytes: Int
        var net: NetState
        var allowCellular: Bool
        var syncEnabled: Bool
        /// This device gave the game up to another device (`HandoverPolicy`): it must not write the cloud's autosave.
        var yielded: Bool
    }

    func interval(forBytes n: Int) -> TimeInterval {
        n <= smallLimit ? smallInterval : (n <= mediumLimit ? mediumInterval : largeInterval)
    }

    func decide(_ i: Input) -> Decision {
        guard i.syncEnabled else { return .skip(.syncOff) }
        if i.yielded { return .skip(.yielded) }
        guard i.net.online else { return .skip(.offline) }
        let immediate = i.trigger != .tick
        if !i.dirty && i.trigger != .handoffRequested && i.trigger != .claimed { return .skip(.nothingNew) }
        if i.net.expensive && !i.allowCellular {
            // Metered: send only on an event, and only a small state. Never on the timer.
            if !immediate || i.stateBytes > meteredLimit { return .skip(.expensiveNetwork) }
        }
        let gap = i.lastUploadAt.map { i.now.timeIntervalSince($0) } ?? .infinity
        if immediate {
            // A claim and a hand-off request are the moments another device is waiting: never held back by the gap.
            if i.trigger == .claimed || i.trigger == .handoffRequested { return .upload }
            return gap >= minGap ? .upload : .skip(.tooSoon)
        }
        let want = interval(forBytes: i.stateBytes) * (i.net.expensive ? cellularStretch : 1)
        return gap >= want ? .upload : .skip(.tooSoon)
    }
}

// MARK: - Push handling

/// Silent pushes from the CloudKit subscription arrive in bursts (one per record written, and the sender writes the autosave,
/// the battery save and the thumbnail together). This turns a burst into one sync pass, and never overlaps a running one.
struct PushGate: Equatable, Sendable {
    enum Action: Equatable, Sendable {
        case runIn(TimeInterval)   // start a pass after this delay
        case coalesced             // a pass is already scheduled: this push is covered by it
        case afterCurrent          // a pass is running: run again right after it
    }
    var debounce: TimeInterval = 0.4
    var minGap: TimeInterval = 2
    private(set) var scheduled = false
    private(set) var rerun = false
    private(set) var lastPassEnd: Date?

    mutating func received(at now: Date, passRunning: Bool) -> Action {
        if passRunning { rerun = true; return .afterCurrent }
        if scheduled { return .coalesced }
        scheduled = true
        let sinceLast = lastPassEnd.map { now.timeIntervalSince($0) } ?? .infinity
        return .runIn(max(debounce, minGap - sinceLast))
    }
    /// The scheduled pass has started.
    mutating func started() { scheduled = false }
    /// A pass ended; returns true when a push arrived meanwhile and another pass is due.
    mutating func finished(at now: Date) -> Bool {
        lastPassEnd = now
        defer { rerun = false }
        return rerun
    }
}

/// When to (re)check that the CloudKit subscription exists. A subscription can be removed by the system (account change,
/// reset), so it is verified now and then rather than trusted forever; saving it is idempotent.
enum SubscriptionPolicy {
    static let verifyEvery: TimeInterval = 24 * 3600
    static func shouldVerify(lastVerified: Date?, now: Date, accountChanged: Bool = false) -> Bool {
        if accountChanged { return true }
        guard let t = lastVerified else { return true }
        return now.timeIntervalSince(t) >= verifyEvery || t > now
    }
}

// MARK: - Pre-fetch when a newer state arrives

/// What a device fetches in the background when another device's newer autosave shows up, so the pick-up is instant.
enum PrefetchPlanner {
    struct Game: Equatable, Sendable {
        var id: String
        var coreTag: String
        var romPresent: Bool
        var romInCloud: Bool
        var kept: Bool           // Keep games downloaded is on for this game (everything, or pinned)
        var hasContent = true
    }
    struct Plan: Equatable, Sendable {
        var states: [ItemID] = []   // small: autosave + battery save
        var roms: [String] = []     // game ids whose file should be downloaded now
        var isEmpty: Bool { states.isEmpty && roms.isEmpty }
    }

    /// - `changed`: remote auto-state entries that just arrived.
    /// - `localAutoAt`: modifiedAt of this device's own autosave per game (nil = none).
    static func plan(changed: [SyncEntry], thisDevice: String, games: [Game], localAutoAt: [String: Date], runningGameID: String?,
                     net: NetState, allowCellular: Bool, maxGames: Int = 3) -> Plan {
        guard net.online else { return Plan() }
        let byID = Dictionary(games.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var plan = Plan()
        let newest = changed
            .filter { $0.id.kind == .autoState && !$0.id.isAlt && $0.deviceID != thisDevice }
            .sorted { $0.modifiedAt > $1.modifiedAt }
        var seen = Set<String>()
        for e in newest {
            guard let g = e.id.gameID, !seen.contains(g), let game = byID[g], game.hasContent, g != runningGameID else { continue }
            seen.insert(g)
            if let mine = localAutoAt[g], mine >= e.modifiedAt { continue }                       // already have it or newer
            if !e.coreTag.isEmpty, e.coreTag != game.coreTag { continue }                         // could not be loaded here anyway
            guard plan.states.count / 2 < maxGames else { break }
            plan.states.append(.auto(g)); plan.states.append(.sram(g))
            let wifi = !net.expensive || allowCellular
            if game.kept, !game.romPresent, game.romInCloud, wifi { plan.roms.append(g) }
        }
        return plan
    }
}

// MARK: - "Continue on this device" offer

/// A card shown while the app is open when another device has a newer state of a game.
struct ContinueOffer: Equatable, Sendable {
    var gameID: String
    var title: String
    var deviceName: String
    var modifiedAt: Date
    var thumbnail: Data?
    var needsDownload: Bool
}

enum ContinueOfferPolicy {
    /// The newest resume point that came from another device, is recent, loadable here, not the game running right now, and not
    /// already dismissed. A newer state of a dismissed game offers itself again.
    static func evaluate(points: [ResumePoint], runningGameID: String?, dismissed: [String: Date], now: Date, window: TimeInterval = 2 * 3600) -> ContinueOffer? {
        for p in points.sorted(by: { $0.modifiedAt > $1.modifiedAt }) {
            guard !p.fromThisDevice, p.availability != .incompatible, p.gameID != runningGameID else { continue }
            guard now.timeIntervalSince(p.modifiedAt) <= window else { continue }
            if let d = dismissed[p.gameID], d >= p.modifiedAt { continue }
            return ContinueOffer(gameID: p.gameID, title: p.title, deviceName: p.deviceName, modifiedAt: p.modifiedAt, thumbnail: p.thumbnail, needsDownload: p.availability == .needsDownload)
        }
        return nil
    }
}

// MARK: - Who owns a game that two devices have open

/// Two devices must never both keep writing the same game's autosave. Ownership follows the SESSION, not the clock of the
/// last write: the device whose session started later is the one the player picked up, so the other one lets go.
///
/// - The receiver of a hand-off starts a newer session than the sender, so the sender yields (pauses, stops uploading, its
///   own autosave is saved to Backups and replaced by the receiver's) and the receiver never yields back.
/// - If the player returns to the first device and chooses "Play here instead", that device claims the game: its session epoch
///   becomes "now" and the other device yields in turn.
/// - Offline play on both devices: when they meet, the later session wins the main line and the earlier one's progress is kept
///   in Backups (`pushRunning(allowOverwrite:)` saves the cloud version first). Nothing is deleted either way.
/// - A peer from an older build does not say when its session started: its autosave counts only if it is newer than everything
///   this device wrote and than this session's own start.
struct HandoverContext: Equatable, Sendable {
    var thisDevice: String
    var sessionStartedAt: Date
    var lastLocalWriteAt: Date?
    var claimedAt: Date?
    /// The moment this device's session became the owner: its start, or a later claim.
    var epoch: Date { max(sessionStartedAt, claimedAt ?? .distantPast) }
}

enum HandoverDecision: Equatable, Sendable {
    case continueHere
    case yield(deviceID: String, deviceName: String, at: Date)
}

enum HandoverPolicy {
    static func evaluate(_ c: HandoverContext, remoteAuto r: SyncEntry?) -> HandoverDecision {
        guard let r, r.deviceID != c.thisDevice else { return .continueHere }
        if let rs = r.sessionStartedAt {
            let theirsIsLater = rs > c.epoch || (rs == c.epoch && r.deviceID > c.thisDevice)
            return theirsIsLater ? .yield(deviceID: r.deviceID, deviceName: r.deviceName, at: r.modifiedAt) : .continueHere
        }
        let ours = max(c.epoch, c.lastLocalWriteAt ?? .distantPast)
        return r.modifiedAt > ours ? .yield(deviceID: r.deviceID, deviceName: r.deviceName, at: r.modifiedAt) : .continueHere
    }
}

// MARK: - The receiving side: waiting for the sender's last autosave

enum HandoffStage: Equatable, Sendable {
    case checking                              // asking iCloud what the other device has
    case waiting(seconds: Int, of: Int)        // the other device is still uploading its latest state
    case gameFile                              // the game file is being downloaded (progress is shown by the caller)
    case state                                 // the state is being downloaded
    case ready
    case usedOlder(String)                     // the newest state could not be fetched in time; starts from what is here
}

enum HandoffWait {
    struct Outcome: Equatable, Sendable { var arrived: Bool; var waited: TimeInterval }

    /// Wait until the cloud's autosave for the game is at least as new as `want` (the version the sender announced), or `maxWait` passes.
    /// `remoteModifiedAt` reads cached metadata; `refresh` runs a sync pass (called at the start and then every `refreshEvery` polls).
    /// With silent pushes the pass is usually unnecessary after the first one, but the poll covers a push that never came.
    static func run(want: Date?, maxWait: TimeInterval = 15, poll: TimeInterval = 1, refreshEvery: Int = 3,
                    remoteModifiedAt: () async -> Date?, refresh: () async -> Void,
                    report: (HandoffStage) -> Void, sleep: (TimeInterval) async -> Void) async -> Outcome {
        report(.checking)
        guard let want else { await refresh(); return Outcome(arrived: true, waited: 0) }
        var waited: TimeInterval = 0
        var n = 0
        while true {
            if n % refreshEvery == 0 { await refresh() }
            if let t = await remoteModifiedAt(), t >= want.addingTimeInterval(-1) { return Outcome(arrived: true, waited: waited) }
            if waited >= maxWait { return Outcome(arrived: false, waited: waited) }
            report(.waiting(seconds: Int(waited), of: Int(maxWait)))
            await sleep(poll); waited += poll; n += 1
        }
    }
}
