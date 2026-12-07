// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

// App preferences that follow the person across their own devices (iPhone, iPad, Mac, Apple TV) through iCloud key-value storage.
// Pure logic: both sides are `KeyValueBacking`, so the whole thing runs under `swift test` with dictionaries.
// Everything stays in the person's own iCloud account; nothing goes to us (the App Privacy answer is unchanged).

/// What the settings sync carries. An allowlist: a new preference stays on its device until someone adds it here on purpose.
public enum SettingsSyncPolicy {
    /// Exact UserDefaults keys that sync.
    public static let keys: Set<String> = [
        "ui.haptics", "ui.sounds",                  // Settings > Look and feel
        "play.resumeWhereILeftOff",                 // Settings > Saving
        "library.coverShows",                       // Settings > Game cards
        "library.layout", "library.sort",           // how the library is laid out
        "capture.settings",                         // recording / streaming choices (no stream key: that is `StreamTarget`, not synced)
        "controllers.hotkeys",                      // the hotkey chords
        "controllers.keyboard",                     // keyboard keys per player
        "controllers.tuning",                       // dead zones and trigger points per controller model
        "controllers.padKind",                      // which pad a PlayStation game is given
        "systems.chime",                            // boot chime
        "netplay.playerName",                       // the name friends see
    ]
    /// Prefixes that sync: per-controller-model, per-system and per-game button mappings.
    public static let prefixes: [String] = ["bind."]

    /// Never synced, whatever the allowlist says: per device by nature (remote-seat host toggles and quality, window and output
    /// choices, which controller sits on which port), device-local bookkeeping, or secrets.
    public static let neverPrefixes: [String] = [
        "remoteSeat.", "mirror.", "sync.", "profile.", "window.", "output.", "controllers.assigner", "stream.", "debug.", "NSWindow Frame", "settingsync.",
    ]

    public static func isSynced(_ key: String) -> Bool {
        if neverPrefixes.contains(where: { key.hasPrefix($0) }) { return false }
        return keys.contains(key) || prefixes.contains(where: { key.hasPrefix($0) })
    }
}

public protocol KeyValueBacking: AnyObject {
    func value(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
    func allKeys() -> [String]
}

/// Keeps a local preference store and the iCloud key-value store in step, newest edit wins per key.
/// Timestamps live beside the values: in the cloud as `ts.<key>`, locally as `settingsync.ts.<key>` (never synced themselves).
public final class SettingsSyncEngine {
    public static let maxValueBytes = 64 * 1024
    private let local: KeyValueBacking
    private let cloud: KeyValueBacking
    private let now: () -> Date
    private let isSynced: (String) -> Bool
    /// What each synced key held when we last looked, so a change is told apart from "still the same".
    private var seen: [String: NSObject] = [:]

    public init(local: KeyValueBacking, cloud: KeyValueBacking, now: @escaping () -> Date = Date.init, isSynced: @escaping (String) -> Bool = SettingsSyncPolicy.isSynced) {
        self.local = local; self.cloud = cloud; self.now = now; self.isSynced = isSynced
    }

    static func cloudTS(_ key: String) -> String { "ts." + key }
    static func localTS(_ key: String) -> String { "settingsync.ts." + key }

    private func localStamp(_ key: String) -> Double { (local.value(forKey: Self.localTS(key)) as? Double) ?? 0 }
    private func cloudStamp(_ key: String) -> Double { (cloud.value(forKey: Self.cloudTS(key)) as? Double) ?? 0 }

    private func sameValue(_ a: Any?, _ b: Any?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (x as NSObject, y as NSObject): return x.isEqual(y)
        default: return false
        }
    }
    private func small(_ v: Any) -> Bool {
        if let d = v as? Data { return d.count <= Self.maxValueBytes }
        if let s = v as? String { return s.utf8.count <= Self.maxValueBytes }
        return true
    }

    /// First run: take what iCloud has when it is newer, publish what only this device has.
    public func start() {
        pullAll()
        pushChanges(initial: true)
    }

    /// The local store changed (UserDefaults notification): publish what is new.
    public func localChanged() { pushChanges(initial: false) }

    /// iCloud delivered changes (all keys when nil).
    public func cloudChanged(keys: [String]? = nil) { pullAll(only: keys) }

    private func pullAll(only: [String]? = nil) {
        let candidates: Set<String>
        if let only {
            candidates = Set(only.map { $0.hasPrefix("ts.") ? String($0.dropFirst(3)) : $0 })
        } else {
            candidates = Set(cloud.allKeys().filter { $0.hasPrefix("ts.") }.map { String($0.dropFirst(3)) })
        }
        for key in candidates where isSynced(key) {
            let ts = cloudStamp(key)
            guard ts > localStamp(key) else { continue }
            let v = cloud.value(forKey: key)
            if let v, !small(v) { continue }
            local.set(v, forKey: key)
            local.set(ts, forKey: Self.localTS(key))
            seen[key] = v as? NSObject
            if v == nil { seen[key] = nil }
        }
    }

    private func pushChanges(initial: Bool) {
        var current: [String: NSObject] = [:]
        for k in local.allKeys() where isSynced(k) {
            if let v = local.value(forKey: k) as? NSObject { current[k] = v }
        }
        let stamp = now().timeIntervalSince1970
        for (k, v) in current {
            if seen[k]?.isEqual(v) == true { continue }
            seen[k] = v
            guard small(v) else { continue }
            // Already the same in iCloud (the usual case on a second device): nothing to publish.
            if sameValue(cloud.value(forKey: k), v) { if localStamp(k) == 0 { local.set(cloudStamp(k), forKey: Self.localTS(k)) }; continue }
            // First run with a newer cloud copy: pull wins over this device's untouched local value.
            if initial, cloudStamp(k) > localStamp(k) { continue }
            cloud.set(v, forKey: k); cloud.set(stamp, forKey: Self.cloudTS(k)); local.set(stamp, forKey: Self.localTS(k))
        }
        // Removed on this device (a reset): publish the removal so the other devices drop it too.
        for k in seen.keys where current[k] == nil && isSynced(k) {
            seen[k] = nil
            cloud.set(nil, forKey: k); cloud.set(stamp, forKey: Self.cloudTS(k)); local.set(stamp, forKey: Self.localTS(k))
        }
    }
}
