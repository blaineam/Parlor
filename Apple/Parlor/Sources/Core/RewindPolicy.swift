// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Rewind decisions, in the style of CoreDefaults and AutosavePolicy: Foundation-only so the logic tests compile it without the
// app. PlayerSession asks this file; it never decides anything itself.
//
// Two features share one history kept by the host (crates/parlor-host/src/rewind.rs):
//   * Hold to rewind: a fine tier (a state every frame on 8/16-bit systems) played backward while a button is held.
//   * Jump back 10/30/60 s: a coarse tier (a keyframe every ~2 s) that reaches minutes. On heavy cores it is the only tier.
// Both are off in Hardcore achievements, remote play and while a remote seat is hosted, and always inside a byte budget.
import Foundation

/// What the player picks per system (Settings > Systems and cores > a system > Rewind).
enum RewindLevel: String, CaseIterable, Codable, Sendable, Identifiable {
    case off, short, long
    var id: String { rawValue }
    var title: String { switch self { case .off: "Off"; case .short: "Short"; case .long: "Long" } }
}

/// How far "Back" goes with one press. Settings > Saving.
enum RewindJumpStep: Int, CaseIterable, Sendable, Identifiable {
    case ten = 10, thirty = 30, sixty = 60
    var id: Int { rawValue }
    var title: String { "\(rawValue) seconds" }
}

enum RewindPolicy {
    // MARK: stored settings

    static let levelKeyPrefix = "rewind.level."
    static let jumpKey = "rewind.jumpSeconds"

    static var jumpSeconds: Int {
        get { let v = UserDefaults.standard.integer(forKey: jumpKey); return RewindJumpStep(rawValue: v) != nil ? v : 30 }
        set { UserDefaults.standard.set(RewindJumpStep(rawValue: newValue) != nil ? newValue : 30, forKey: jumpKey) }
    }

    static func level(system: String?, defaults: UserDefaults = .standard) -> RewindLevel {
        if let s = system, let raw = defaults.string(forKey: levelKeyPrefix + s), let l = RewindLevel(rawValue: raw) { return l }
        return profile(system: system).defaultLevel
    }
    static func setLevel(_ l: RewindLevel, system: String, defaults: UserDefaults = .standard) { defaults.set(l.rawValue, forKey: levelKeyPrefix + system) }

    // MARK: per-system profile

    /// How a system's core copes with being serialized over and over. Measured with crates/parlor-host/examples/rewind_bench.rs
    /// on the bundled cores (docs/REWIND.md): the 8/16-bit cores cost under 0.15 ms per frame at one state per frame.
    struct Profile: Equatable, Sendable {
        /// A state every N frames for hold-to-rewind; 0 = this system has no hold-to-rewind (jump back only).
        var fineEvery: UInt32
        /// Seconds between jump-back keyframes.
        var coarseSeconds: Double
        var defaultLevel: RewindLevel
        /// Share of the memory budget for the fine tier.
        var finePercent: UInt32
    }

    static func profile(system: String?) -> Profile {
        switch system {
        // Heavy cores: opt in. A multi-megabyte state is copied for every capture, so the fine tier (when there is one) skips frames.
        case "psx": return Profile(fineEvery: 6, coarseSeconds: 4, defaultLevel: .short, finePercent: 50)
        case "nds": return Profile(fineEvery: 0, coarseSeconds: 4, defaultLevel: .off, finePercent: 0)
        case "n64": return Profile(fineEvery: 0, coarseSeconds: 5, defaultLevel: .off, finePercent: 0)
        case "psp": return Profile(fineEvery: 0, coarseSeconds: 6, defaultLevel: .off, finePercent: 0)
        // Flash movies are not emulated cores: a running movie cannot be captured, so there is nothing to rewind.
        case "flash": return Profile(fineEvery: 0, coarseSeconds: 0, defaultLevel: .off, finePercent: 0)
        // Jaguar: 2.6 MB per state and a software renderer that only just keeps up, so no per-frame captures.
        case "jaguar": return Profile(fineEvery: 0, coarseSeconds: 6, defaultLevel: .off, finePercent: 0)
        // Everything else (NES, SNES, Genesis, SMS, GG, 2600, 7800, Lynx, GB, GBC, GBA, PCE and Parlor's own arcade cores): a state per frame.
        default: return Profile(fineEvery: 1, coarseSeconds: 2, defaultLevel: .short, finePercent: 35)
        }
    }

    // MARK: the plan handed to the host

    struct Plan: Equatable, Sendable {
        var fineInterval: UInt32
        var coarseInterval: UInt32
        var budgetBytes: Int
        var finePercent: UInt32
        var fineMaxFrames: UInt64
        var coarseMaxFrames: UInt64
        var holdAvailable: Bool { fineInterval > 0 }
        var jumpAvailable: Bool { coarseInterval > 0 }
    }

    /// History windows per level: how far hold-to-rewind and jump back can reach (seconds). Memory can shorten them, never lengthen them.
    static func windows(_ level: RewindLevel) -> (hold: Double, jump: Double) {
        switch level { case .off: (0, 0); case .short: (30, 300); case .long: (60, 900) }
    }

    /// Memory ceilings. iPhone/iPad/Apple TV with under 8 GB use the baseline column.
    static func budget(_ level: RewindLevel, tier: CoreDefaults.Tier) -> Int {
        let mb: Int
        switch (level, tier) {
        case (.off, _): mb = 0
        case (.short, .baseline): mb = 32
        case (.long, .baseline): mb = 64
        case (.short, .high): mb = 48
        case (.long, .high): mb = 128
        }
        return mb << 20
    }

    /// Hard ceiling when a core's state is large (the budget grows to hold several states, never past this).
    static func budgetCap(tier: CoreDefaults.Tier) -> Int { (tier == .high ? 192 : 128) << 20 }

    /// nil = rewind is off for this game: the player turned it off, or the core's state is too big to keep several of (PSP).
    /// `stateBytes` is `retro_serialize_size` after the game loaded.
    static func plan(system: String?, level: RewindLevel, fps: Double, stateBytes: Int, tier: CoreDefaults.Tier) -> Plan? {
        guard level != .off, stateBytes > 0, fps > 1 else { return nil }
        let p = profile(system: system)
        let w = windows(level)
        var bytes = budget(level, tier: tier)
        // Several whole states must fit: the fine tier's newest, the coarse tier's newest, the working copy, and room for deltas.
        bytes = max(bytes, stateBytes * (p.fineEvery > 0 ? 8 : 4))
        guard bytes <= budgetCap(tier: tier) else { return nil }
        func frames(_ seconds: Double) -> UInt64 { UInt64((seconds * fps).rounded()) }
        return Plan(fineInterval: p.fineEvery,
                    coarseInterval: UInt32(max(1, (p.coarseSeconds * fps).rounded())),
                    budgetBytes: bytes,
                    finePercent: p.finePercent,
                    fineMaxFrames: p.fineEvery > 0 ? frames(w.hold) : 0,
                    coarseMaxFrames: frames(w.jump))
    }

    /// Frames for a jump of `seconds` at the core's frame rate.
    static func jumpFrames(seconds: Int, fps: Double) -> UInt64 { UInt64((Double(seconds) * max(1, fps)).rounded()) }

    /// How many captured states one tick of hold-to-rewind steps through, so the rewind runs about twice as fast as play.
    static func stepsPerTick(fineEvery: UInt32) -> UInt32 { fineEvery <= 1 ? 2 : 1 }

    // MARK: guards

    struct Context: Equatable, Sendable {
        var netplay = false
        /// A browser guest is (or can be) seated on this session.
        var remoteSeatHost = false
        /// Hardcore achievements are on, or about to be.
        var hardcore = false
        /// A save state is being loaded right now.
        var loadingState = false
        var level: RewindLevel = .short
    }

    enum Blocked: Equatable, Sendable {
        case netplay, remoteSeat, hardcore, loadingState, off
        /// What the player sees when they try.
        var message: String {
            switch self {
            case .netplay: "Rewind is off during remote play"
            case .remoteSeat: "Rewind is off while friends are playing in a browser"
            case .hardcore: "Hardcore mode: rewind is off"
            case .loadingState: "Rewind is off while a state loads"
            case .off: "Rewind is off for this system (Settings > Systems and cores)"
            }
        }
    }

    /// nil = allowed. Netplay first, so the reason shown is the one the player cannot change from the pause menu.
    static func blocked(_ c: Context) -> Blocked? {
        if c.netplay { return .netplay }
        if c.remoteSeatHost { return .remoteSeat }
        if c.hardcore { return .hardcore }
        if c.loadingState { return .loadingState }
        if c.level == .off { return .off }
        return nil
    }

    // MARK: wording

    /// "Back 30 s" for the toast and the menu row.
    static func jumpTitle(seconds: Int) -> String { "Back \(seconds) s" }

    /// What the host says it reached: "Back 30 s", or "Back 12 s (start of history)" when it ran out.
    static func jumpedMessage(requestedSeconds: Int, jumpedFrames: UInt64, fps: Double) -> String {
        let got = Int((Double(jumpedFrames) / max(1, fps)).rounded())
        if jumpedFrames == 0 { return "Nothing earlier to go back to" }
        if got + 1 >= requestedSeconds { return jumpTitle(seconds: requestedSeconds) }
        return "\(jumpTitle(seconds: max(1, got))) (start of history)"
    }

    /// One line under the picker: what a level reaches on this system.
    static func summary(system: String?, level: RewindLevel) -> String {
        guard level != .off else { return "Off: no history is kept." }
        let p = profile(system: system)
        let w = windows(level)
        func span(_ s: Double) -> String { s >= 120 ? "\(Int(s / 60)) min" : "\(Int(s)) s" }
        let hold = p.fineEvery > 0 ? "Hold to rewind reaches back \(span(w.hold))" : "Hold to rewind isn't available here"
        return "\(hold); Back reaches \(span(w.jump)). Less if the device is short of memory."
    }
}
