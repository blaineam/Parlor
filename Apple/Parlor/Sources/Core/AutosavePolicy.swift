// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Pure decisions about automatic saving ("Resume where I left off"). Foundation-only so the logic tests compile it
// without the app. PlayerSession asks this file; it never decides anything itself.
//
// Two kinds of automatic save exist:
//   * Resume state (`auto.state` + `lastframe.jpg`): a whole libretro save state, written every 30 s, at pause,
//     when the app leaves the foreground and when the game stops. Needs a core that can serialize AND restore into
//     a fresh process (`CoreEntry.autoResume`). Never written in netplay (the Rust netcode owns the core) or in
//     Hardcore RetroAchievements (loading states is forbidden, so a state would be dead weight).
//   * Battery saves (`.srm`: cartridge SRAM, memory cards): every 20 s and on the same events. Every core that exposes
//     RETRO_MEMORY_SAVE_RAM uses this, including cores that cannot resume (they lose only the exact moment, never progress).
import Foundation

enum AutosavePolicy {
    /// Settings toggle, on by default. Off = the game always starts fresh and no resume state is written
    /// (battery saves continue: that is the game's own save, not a snapshot).
    static let resumeKey = "play.resumeWhereILeftOff"
    static var resumeEnabled: Bool {
        get { UserDefaults.standard.object(forKey: resumeKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: resumeKey) }
    }

    static let stateInterval: TimeInterval = 30
    static let sramInterval: TimeInterval = 20

    /// A resume state outside this range is a failed serialize, not a save (PSP states run to ~100 MB; nothing legitimate is near 1 GB).
    static let minStateBytes = 64
    static let maxStateBytes = 1_000_000_000

    /// What is going on right now, as far as saving is concerned.
    struct Context: Equatable {
        var netplay = false
        /// Hardcore achievements are on (or about to be): states may not be loaded, so none are written either.
        var hardcore = false
        var resumeEnabled = true
        /// `CoreEntry.autoResume` of the core that is running.
        var coreCanResume = true
    }

    enum Skip: Equatable { case netplay, hardcore, userOff, coreCannotResume }

    /// nil = allowed.
    static func stateWriteBlocked(_ c: Context) -> Skip? {
        if c.netplay { return .netplay }
        if c.hardcore { return .hardcore }
        if !c.resumeEnabled { return .userOff }
        if !c.coreCanResume { return .coreCannotResume }
        return nil
    }

    /// Restoring at launch: same rules (a state that may not be written is never read either).
    static func resumeBlocked(_ c: Context) -> Skip? { stateWriteBlocked(c) }

    /// The battery save is the game's own save file, so only netplay (which has no saves at all) stops it.
    static func sramWriteAllowed(netplay: Bool) -> Bool { !netplay }

    /// Accepts a serialized blob only if its size is plausible. `expected` is the core's own `retro_serialize_size` when known.
    static func isPlausibleState(bytes: Int, expected: Int? = nil) -> Bool {
        guard bytes >= minStateBytes, bytes <= maxStateBytes else { return false }
        if let e = expected, e > 0, bytes != e { return false }
        return true
    }

    /// A state read back from disk: size sanity only (cores with variable-size states cannot be checked against a constant).
    static func isPlausibleStoredState(bytes: Int) -> Bool { isPlausibleState(bytes: bytes) }

    /// Seconds until the next periodic state write. Normally 30 s; a core whose save takes long (PSP serializes ~100 MB)
    /// is given 60x the time its last save took, so autosave never costs more than about 1.6 % of the emulation thread.
    static func nextStateDelay(lastSaveSeconds: TimeInterval) -> TimeInterval {
        max(stateInterval, min(300, lastSaveSeconds * 60))
    }

    static func stateDue(lastSave: Date, now: Date = Date(), lastSaveSeconds: TimeInterval = 0) -> Bool {
        now.timeIntervalSince(lastSave) >= nextStateDelay(lastSaveSeconds: lastSaveSeconds)
    }
    static func sramDue(lastSave: Date, now: Date = Date()) -> Bool { now.timeIntervalSince(lastSave) >= sramInterval }

    // MARK: state versioning

    /// Bump a core's number when a core update changes its save-state layout (old states then load as "different core version"
    /// and the game starts fresh instead of being fed a foreign blob). Cores not listed are at format 1.
    static let stateFormats: [String: Int] = ["ppsspp": 2]   // 2: the build that never generates code (older states crash the interpreter on load)

    static func stateFormat(core: String) -> Int { stateFormats[core] ?? 1 }

    /// The tag stored beside every state (and synced with it): the core that wrote it. Format 1 is the bare core id, which is
    /// what every earlier build stored and what other devices still compare against; later formats read `core#N`.
    static func stateTag(core: String) -> String {
        let f = stateFormat(core: core)
        return f == 1 ? core : "\(core)#\(f)"
    }

    /// Whether a state stored with `stored` may be loaded by `core`. An empty tag (written before tags existed) loads.
    static func canLoad(storedTag stored: String, core: String) -> Bool {
        stored.isEmpty || stored == stateTag(core: core)
    }
}

/// Guards the resume state. A marker is down while a restore is unproven: if the app dies then, that state is not tried
/// again. It is never thrown away: anything that cannot be used is kept as the "earlier spot", which the pause menu can
/// bring back.
enum ResumeGuard {
    static func marker(_ state: URL) -> URL { state.appendingPathExtension("loading") }
    static func earlier(_ state: URL) -> URL { state.appendingPathExtension("earlier") }

    /// At launch: a marker left behind means the last restore may have crashed the app, so set that state aside.
    static func setAsideIfCrashed(_ state: URL, fm: FileManager = .default) {
        guard fm.fileExists(atPath: marker(state).path) else { return }
        keep(state, fm: fm)
        try? fm.removeItem(at: state)
        try? fm.removeItem(at: marker(state))
    }

    static func restoring(_ state: URL, fm: FileManager = .default) { fm.createFile(atPath: marker(state).path, contents: nil) }

    /// The app lived through the restore (it ran a while, or was paused, backgrounded or quit normally).
    static func survived(_ state: URL, fm: FileManager = .default) { try? fm.removeItem(at: marker(state)) }

    /// Copy a state that is about to be written over without ever having been restored.
    static func keep(_ state: URL, fm: FileManager = .default) {
        guard fm.fileExists(atPath: state.path) else { return }
        try? fm.removeItem(at: earlier(state))
        try? fm.copyItem(at: state, to: earlier(state))
    }
}
