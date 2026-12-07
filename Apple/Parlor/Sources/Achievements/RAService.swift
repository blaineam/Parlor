// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Observation
import os

/// RetroAchievements for the running game. rcheevos (via the parlor-host shim) does the rules and
/// hashing; this class supplies HTTP, the Keychain token, notifications and the offline behavior.
///
/// Threading: `frame()/idle()/reset()` run on the emulation thread under the player's core lock;
/// everything that touches observable state runs on the main thread (events are polled).
@Observable
final class RAService: @unchecked Sendable {
    static let shared = RAService()

    // MARK: preferences
    var enabled: Bool { didSet { defaults.set(enabled, forKey: "ra.enabled") } }
    /// Hardcore: no save-state loading, cheats, rewind or slow motion while a game is loaded with RA.
    var hardcoreWanted: Bool { didSet { defaults.set(hardcoreWanted, forKey: "ra.hardcore"); if let ra { phra_set_hardcore(ra, hardcoreWanted ? 1 : 0) } } }
    var showNotifications: Bool { didSet { defaults.set(showNotifications, forKey: "ra.toasts") } }

    // MARK: observable state
    private(set) var login: RALoginState = .signedOut
    private(set) var gameState: RAGameState = .none
    private(set) var summary: RAGameSummary?
    private(set) var toasts: [RAToast] = []
    private(set) var challengeBadges: [UInt32: URL?] = [:]
    private(set) var progressToast: RAToast?
    private(set) var trackers: [UInt32: String] = [:]
    private(set) var pendingSubmissions = 0
    private(set) var displayScore = 0
    private(set) var leaderboardEntries: [RALeaderboardEntry] = []
    private(set) var currentGameID: UUID?
    /// Set by the player so a hardcore switch (which requires a reset) can reset the emulated system.
    @ObservationIgnored var onResetRequested: (() -> Void)?

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var ra: OpaquePointer?
    @ObservationIgnored private let network = RANetwork()
    @ObservationIgnored private var deferredProgress: Data?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var username: String? { didSet { defaults.set(username, forKey: "ra.user") } }

    private init() {
        defaults.register(defaults: ["ra.enabled": true, "ra.hardcore": false, "ra.toasts": true])
        enabled = defaults.bool(forKey: "ra.enabled")
        hardcoreWanted = defaults.bool(forKey: "ra.hardcore")
        showNotifications = defaults.bool(forKey: "ra.toasts")
        username = defaults.string(forKey: "ra.user")
        network.currentUser = { [weak self] in self?.username }
        network.onOutboxChanged = { [weak self] n in DispatchQueue.main.async { self?.pendingSubmissions = n } }
        pendingSubmissions = network.outbox().count
    }

    // MARK: client

    private func client() -> OpaquePointer? {
        if let ra { return ra }
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        guard let c = phra_create({ ud, id, url, post in
            guard let ud, let url else { return }
            let me = Unmanaged<RAService>.fromOpaque(ud).takeUnretainedValue()
            me.handleHTTP(id: id, url: String(cString: url), post: post.map { String(cString: $0) })
        }, ctx) else { return nil }
        ra = c
        var clause = [CChar](repeating: 0, count: 64)
        _ = phra_user_agent_clause(c, &clause, clause.count)
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        // RetroAchievements asks every client to identify itself uniquely: "<App>/<version> rcheevos/<version>".
        network.userAgent = "Parlor/\(v) \(String(cString: clause))"
        phra_set_hardcore(c, hardcoreWanted ? 1 : 0)
        DispatchQueue.main.async { [self] in
            timer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in self?.pump() }
        }
        return c
    }

    private func handleHTTP(id: UInt64, url: String, post: String?) {
        network.perform(url: url, post: post) { [weak self] status, data in
            guard let ra = self?.ra else { return }
            if let data { data.withUnsafeBytes { phra_http_complete(ra, id, Int32(status), $0.bindMemory(to: UInt8.self).baseAddress, data.count) } } else { phra_http_complete(ra, id, Int32(status), nil, 0) }
        }
    }

    // MARK: account

    func signIn(user: String, password: String) {
        guard let c = client() else { return }
        login = .signingIn
        username = user
        phra_login_password(c, user, password)
    }

    /// Resumes the saved session (token from the Keychain). No-op when signed out. Works offline if the
    /// account was seen online before.
    func resumeSession() {
        guard enabled, case .signedOut = login, let user = username, let token = RAKeychain.token(user: user), let c = client() else { return }
        login = .signingIn
        phra_login_token(c, user, token)
    }

    func signOut() {
        if let c = ra { phra_unload_game(c); phra_logout(c) }
        if let u = username { RAKeychain.delete(user: u) }
        username = nil
        login = .signedOut
        gameState = .none
        summary = nil
    }

    /// Hardcore will probably apply to the game about to start (the load itself is asynchronous): used to skip
    /// state-resume and cheats up front rather than undo them later.
    var hardcoreLikely: Bool { enabled && hardcoreWanted && hasSavedAccount }

    var isSignedIn: Bool { if case .signedIn = login { true } else { false } }
    var hasSavedAccount: Bool { username != nil }

    // MARK: game lifecycle

    /// Hash + identify the game and start the achievement session. Never blocks: results arrive as events.
    func begin(game: Game, coreName: String, runner: CoreRunner, data: Data?, path: String) {
        gameState = .none
        summary = nil
        guard enabled else { return }
        guard let system = game.system, let console = system.raConsoleID else { gameState = .unavailable("RetroAchievements has no set for this system"); return }
        resumeSession()
        guard let c = client(), hasSavedAccount else { return }
        guard phra_is_system_allowed(coreName, console) == 1 else { gameState = .unavailable("RetroAchievements doesn't allow this emulator core for \(system.short)"); return }
        guard let handle = runner.handle else { return }
        gameState = .loading
        currentGameID = game.id
        phra_set_hardcore(c, hardcoreWanted ? 1 : 0)
        if let data {
            data.withUnsafeBytes { phra_load_game(c, handle, console, path, $0.bindMemory(to: UInt8.self).baseAddress, data.count) }
        } else {
            phra_load_game(c, handle, console, path, nil, 0)
        }
    }

    func end() {
        guard let c = ra else { return }
        if gameState == .ready { saveSnapshot() }
        phra_unload_game(c)
        gameState = .none
        summary = nil
        currentGameID = nil
        challengeBadges = [:]
        trackers = [:]
        progressToast = nil
        onResetRequested = nil
    }

    /// Emulation thread, after `retro_run`.
    func frame() { if let c = ra { phra_do_frame(c) } }
    /// Emulation thread, while paused (keeps rcheevos' timers honest).
    func idle() { if let c = ra { phra_idle(c) } }
    func reset() { if let c = ra { phra_reset(c) } }

    // MARK: rules

    /// True while a game is loaded with RetroAchievements and hardcore is on.
    var hardcoreActive: Bool {
        guard let c = ra, gameState == .ready || gameState == .loading else { return false }
        return phra_hardcore(c) == 1
    }

    /// Hardcore blocks pausing too often; returns frames to wait (0 = fine).
    func framesUntilPauseAllowed() -> UInt32 {
        guard hardcoreActive, let c = ra else { return 0 }
        var n: UInt32 = 0
        return phra_can_pause(c, &n) == 1 ? 0 : n
    }

    func isSettingAllowed(core: String, key: String, value: String) -> Bool {
        !hardcoreActive || phra_is_setting_allowed(core, key, value) == 1
    }

    // MARK: progress in save states (softcore)

    func progressData() -> Data? {
        guard let c = ra, gameState == .ready else { return nil }
        let n = phra_progress_size(c)
        guard n > 0 else { return nil }
        var d = Data(count: n)
        let ok = d.withUnsafeMutableBytes { phra_progress_serialize(c, $0.bindMemory(to: UInt8.self).baseAddress, n) } == 1
        return ok ? d : nil
    }

    /// Pass nil when the state has no sidecar (e.g. saved before RA was on): achievements re-arm from scratch.
    func restoreProgress(_ d: Data?) {
        guard let c = ra else { return }
        guard gameState == .ready else { deferredProgress = d; return }   // the game is still loading; apply when ready
        if let d { d.withUnsafeBytes { _ = phra_progress_deserialize(c, $0.bindMemory(to: UInt8.self).baseAddress, d.count) } } else { _ = phra_progress_deserialize(c, nil, 0) }
    }

    // MARK: lists

    func achievements() -> [RAAchievement] {
        guard let c = ra, gameState == .ready else { return [] }
        let n = phra_snapshot_achievements(c)
        var out: [RAAchievement] = []
        for i in 0..<n {
            var a = PHRAAchievement()
            guard phra_achievement_at(c, i, &a) == 1 else { continue }
            out.append(RAAchievement(
                id: a.id, title: Self.str(a.title), detail: Self.str(a.description), points: Int(a.points),
                kind: RAAchievement.Kind(rawValue: Int(a.type)) ?? .standard,
                unlockedSoftcore: a.unlocked & 1 != 0, unlockedHardcore: a.unlocked & 2 != 0,
                unlockTime: a.unlock_time > 0 ? Date(timeIntervalSince1970: TimeInterval(a.unlock_time)) : nil,
                progress: Self.str(a.progress), percent: Double(a.measured_percent), rarity: Double(a.rarity),
                badgeURL: URL(string: Self.str(a.badge_url))))
        }
        return out
    }

    func leaderboards() -> [RALeaderboard] {
        guard let c = ra, gameState == .ready else { return [] }
        let n = phra_snapshot_leaderboards(c)
        return (0..<n).compactMap { i in
            var l = PHRALeaderboard()
            guard phra_leaderboard_at(c, i, &l) == 1 else { return nil }
            return RALeaderboard(id: l.id, title: Self.str(l.title), detail: Self.str(l.description), lowerIsBetter: l.lower_is_better != 0)
        }
    }

    func fetchLeaderboard(_ id: UInt32) {
        leaderboardEntries = []
        if let c = ra { phra_fetch_leaderboard(c, id, 10) }
    }

    func richPresence() -> String {
        guard let c = ra, gameState == .ready else { return "" }
        var buf = [CChar](repeating: 0, count: 256)
        _ = phra_rich_presence(c, &buf, buf.count)
        return String(cString: buf)
    }

    private var snapshotURL: URL? { currentGameID.map { LibraryPaths.dir("RetroAchievements").appendingPathComponent("\($0.uuidString).json") } }

    func snapshot(for gameID: UUID) -> RAGameSnapshot? {
        let url = LibraryPaths.dir("RetroAchievements").appendingPathComponent("\(gameID.uuidString).json")
        return (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(RAGameSnapshot.self, from: $0) }
    }

    private func saveSnapshot() {
        guard let s = summary, let url = snapshotURL else { return }
        let snap = RAGameSnapshot(summary: refreshedSummary() ?? s, achievements: achievements(), savedAt: Date())
        if let d = try? JSONEncoder().encode(snap) { try? d.write(to: url, options: .atomic) }
    }

    private func refreshedSummary() -> RAGameSummary? {
        guard let c = ra else { return nil }
        var g = PHRAGame()
        guard phra_game(c, &g) == 1 else { return nil }
        return RAGameSummary(gameID: g.id, title: Self.str(g.title), badgeURL: URL(string: Self.str(g.badge_url)), achievementCount: Int(g.num_core), unlockedCount: Int(g.num_unlocked),
                             pointsTotal: Int(g.points_core), pointsUnlocked: Int(g.points_unlocked), hasRichPresence: g.has_rich_presence != 0, hasLeaderboards: g.has_leaderboards != 0)
    }

    // MARK: events

    private func pump() {
        guard let c = ra else { return }
        var e = PHRAEvent()
        while phra_poll_event(c, &e) == 1 { handle(e) }
    }

    private static func str<T>(_ v: T) -> String {
        withUnsafeBytes(of: v) { raw in raw.bindMemory(to: CChar.self).baseAddress.map { String(cString: $0) } ?? "" }
    }

    private func push(_ t: RAToast) {
        guard showNotifications else { return }
        toasts.append(t)
        if toasts.count > 4 { toasts.removeFirst() }
        let id = t.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [weak self] in self?.toasts.removeAll { $0.id == id } }
    }

    private func handle(_ e: PHRAEvent) {
        switch Int(e.type) {
        case Int(PHRA_EV_LOGIN):
            if e.result == 0 {
                let name = Self.str(e.title)
                if let u = username { RAKeychain.save(token: Self.str(e.text), user: u) }   // token only; the password is gone
                displayScore = Int(e.points)
                login = .signedIn(name: name)
                if let u = username, let t = RAKeychain.token(user: u) { network.flushOutbox(user: u, token: t) }
            } else {
                login = .failed(Self.str(e.text))
                gameState = gameState == .loading ? .unavailable("Not signed in to RetroAchievements") : gameState
            }
        case Int(PHRA_EV_LOAD_GAME):
            if e.result == 0 {
                summary = refreshedSummary()
                gameState = .ready
                if let d = deferredProgress { restoreProgress(d); deferredProgress = nil }
                let hc = hardcoreActive
                if let s = summary {
                    push(RAToast(kind: .info, title: s.title, subtitle: "\(s.unlockedCount) of \(s.achievementCount) achievements · \(hc ? "Hardcore" : "Softcore")", badgeURL: s.badgeURL))
                }
            } else {
                gameState = .unavailable(Self.str(e.text))
            }
        case Int(PHRA_EV_ACHIEVEMENT):
            push(RAToast(kind: .achievement, title: Self.str(e.title), subtitle: Self.str(e.text), points: Int(e.points), badgeURL: URL(string: Self.str(e.url))))
            summary = refreshedSummary() ?? summary
            challengeBadges[e.id] = nil
        case Int(PHRA_EV_LEADERBOARD_STARTED):
            push(RAToast(kind: .leaderboard, title: "Leaderboard started", subtitle: Self.str(e.title)))
        case Int(PHRA_EV_LEADERBOARD_FAILED):
            push(RAToast(kind: .warning, title: "Leaderboard attempt failed", subtitle: Self.str(e.title)))
            trackers[e.id] = nil
        case Int(PHRA_EV_LEADERBOARD_SUBMITTED):
            push(RAToast(kind: .leaderboard, title: "Score submitted", subtitle: Self.str(e.title)))
            trackers[e.id] = nil
        case Int(PHRA_EV_SCOREBOARD):
            push(RAToast(kind: .leaderboard, title: "Rank #\(e.a) of \(e.b)", subtitle: "Score \(Self.str(e.title)) · best \(Self.str(e.text))"))
        case Int(PHRA_EV_TRACKER_SHOW), Int(PHRA_EV_TRACKER_UPDATE): trackers[e.id] = Self.str(e.text)
        case Int(PHRA_EV_TRACKER_HIDE): trackers[e.id] = nil
        case Int(PHRA_EV_CHALLENGE_SHOW): challengeBadges[e.id] = URL(string: Self.str(e.url))
        case Int(PHRA_EV_CHALLENGE_HIDE): challengeBadges[e.id] = nil
        case Int(PHRA_EV_PROGRESS_SHOW), Int(PHRA_EV_PROGRESS_UPDATE):
            let t = RAToast(kind: .info, title: Self.str(e.title), subtitle: Self.str(e.text), badgeURL: URL(string: Self.str(e.url)))
            progressToast = t
            let id = t.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in if self?.progressToast?.id == id { self?.progressToast = nil } }
        case Int(PHRA_EV_PROGRESS_HIDE): progressToast = nil
        case Int(PHRA_EV_RESET):
            push(RAToast(kind: .info, title: "Hardcore on", subtitle: "The game was reset."))
            onResetRequested?()
        case Int(PHRA_EV_GAME_COMPLETED):
            push(RAToast(kind: .completed, title: "Game completed", subtitle: Self.str(e.title)))
        case Int(PHRA_EV_SERVER_ERROR):
            push(RAToast(kind: .warning, title: "RetroAchievements error", subtitle: Self.str(e.text)))
        case Int(PHRA_EV_DISCONNECTED):
            push(RAToast(kind: .warning, title: "Offline", subtitle: "Unlocks are saved and will be sent when you're back online."))
        case Int(PHRA_EV_RECONNECTED):
            push(RAToast(kind: .info, title: "Back online", subtitle: "Pending unlocks were sent."))
        case Int(PHRA_EV_LEADERBOARD_ENTRIES):
            guard let c = ra else { return }
            var rows: [RALeaderboardEntry] = []
            for i in 0..<phra_leaderboard_entry_count(c) {
                var en = PHRALeaderboardEntry()
                if phra_leaderboard_entry(c, i, &en) == 1 { rows.append(RALeaderboardEntry(rank: en.rank, user: Self.str(en.user), score: Self.str(en.display))) }
            }
            leaderboardEntries = rows
        default: break
        }
    }

    func dismiss(_ toast: RAToast) { toasts.removeAll { $0.id == toast.id } }
}
