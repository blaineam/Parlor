// SPDX-License-Identifier: AGPL-3.0-or-later
import CryptoKit
import Foundation
import Observation

// Pure profile logic for tvOS multi-user support (docs/TVOS-USERS.md). No UIKit, CloudKit or SwiftData here,
// so the whole thing runs under `swift test` with a fake provider.

/// Who is using the app right now: the iCloud account of the active Apple TV profile.
public struct ProfileIdentity: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case account, signedOut }
    public var kind: Kind
    /// Stable, non-reversible fingerprint of the iCloud identity ("" when signed out).
    /// Never shown to people: what the screen calls this person is `ProfileName`.
    public var fingerprint: String

    public init(kind: Kind, fingerprint: String) {
        self.kind = kind; self.fingerprint = fingerprint
    }
    public static func account(fingerprint: String) -> ProfileIdentity { ProfileIdentity(kind: .account, fingerprint: fingerprint) }
    public static let signedOut = ProfileIdentity(kind: .signedOut, fingerprint: "")

    /// Directory / key namespace for this profile (files and settings only, never on screen).
    public var namespace: String { kind == .account ? "u-" + fingerprint.prefix(16) : "guest" }
    public var isAccount: Bool { kind == .account }

    public static func fingerprint(of tokenData: Data) -> String {
        SHA256.hash(data: tokenData).map { String(format: "%02x", $0) }.joined()
    }
}

/// What to call the person using this profile. tvOS never tells an app the name of the Apple TV profile (or of its iCloud account),
/// so the only readable name is the one the person typed in Parlor: "Your name", which friends see in a room and which follows
/// them between their own devices (`SettingsSyncPolicy`). Without one the wording leaves the name out; it never falls back to an identifier.
public enum ProfileName {
    public static let key = "netplay.playerName"
    public static let limit = 20
    /// Stand-ins the room screens save when nobody typed a name.
    static let placeholders: Set<String> = ["player", "host"]

    /// The name to show, or nil when the person has not given one.
    public static func readable(_ stored: String?) -> String? {
        let t = (stored ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty || placeholders.contains(t.lowercased()) ? nil : String(t.prefix(limit))
    }
    /// What to store for typed text: nil (forget the name) when it is blank. Inner and trailing spaces stay, so a second name can be typed.
    public static func storable(_ typed: String) -> String? {
        typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : String(typed.prefix(limit))
    }
}

/// Where the active profile comes from. The system implementation reads the iCloud identity; tests use a fake.
public protocol ProfileProvider: Sendable {
    func current() -> ProfileIdentity
    /// Emits whenever the active identity may have changed (the app compares it to the one it launched with).
    func changes() -> AsyncStream<ProfileIdentity>
}

/// What to do with data already on disk when a profile claims it.
public enum ProfileDecision: Equatable, Sendable {
    case adopt            // first claim of this install
    case keep             // same profile as last time
    case resetThenAdopt   // a different profile owns the leftover settings: wipe them first
    case ephemeral        // signed out / guest: nothing is kept
}

public enum ProfileGate {
    public static let ownerKey = "profile.owner"
    public static func decide(storedOwner: String?, current: ProfileIdentity) -> ProfileDecision {
        guard current.isAccount else { return .ephemeral }
        guard let storedOwner else { return .adopt }
        return storedOwner == current.namespace ? .keep : .resetThenAdopt
    }
}

/// On-disk layout: `<base>/Profiles/<namespace>/…`. Every path the app uses hangs off `root(for:)`.
public enum ProfileLayout {
    public static func root(base: URL, identity: ProfileIdentity) -> URL {
        base.appendingPathComponent("Profiles", isDirectory: true).appendingPathComponent(identity.namespace, isDirectory: true)
    }
    /// Re-downloadable content only; saves, states and settings are never touched by "clear cache".
    public static let cacheFolders = ["ROMs", "Covers"]

    public static func size(of url: URL) -> Int64 {
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue {
            return Int64((try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
        }
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey]) else { return 0 }
        var n: Int64 = 0
        for case let f as URL in e {
            let v = try? f.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey])
            if v?.isRegularFile == true { n += Int64(v?.totalFileAllocatedSize ?? 0) }
        }
        return n
    }
    /// Every profile cached on this Apple TV and how much it uses (names stay anonymous: only the namespace is known).
    public static func usage(base: URL) -> [(namespace: String, bytes: Int64)] {
        let dir = base.appendingPathComponent("Profiles", isDirectory: true)
        let kids = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return kids.map { ($0.lastPathComponent, size(of: $0)) }.sorted { $0.namespace < $1.namespace }
    }
    /// Clears re-downloadable content. `keeping` names top-level entries per folder (ROMs, Covers) that must survive:
    /// games the user keeps downloaded for offline play are never evicted by clean-up.
    @discardableResult
    public static func clearCache(root: URL, keeping: [String: Set<String>] = [:]) -> Int64 {
        var freed: Int64 = 0
        let fm = FileManager.default
        for f in cacheFolders {
            let u = root.appendingPathComponent(f, isDirectory: true)
            let keep = keeping[f] ?? []
            if keep.isEmpty {
                freed += size(of: u)
                try? fm.removeItem(at: u)
            } else {
                for name in (try? fm.contentsOfDirectory(atPath: u.path)) ?? [] where !keep.contains(name) {
                    let item = u.appendingPathComponent(name)
                    freed += size(of: item)
                    try? fm.removeItem(at: item)
                }
            }
            try? fm.createDirectory(at: u, withIntermediateDirectories: true)
        }
        return freed
    }
}

/// Runtime view of the profile for the UI and the sync service. One per app launch: tvOS relaunches the app
/// itself when the user switches profiles (Runs as Current User), so the launch identity is the running identity.
@MainActor @Observable
public final class ProfileModel {
    public enum Phase: Equatable, Sendable {
        case ready
        case signedOut                // no iCloud on this profile: ephemeral, local-only
        case changed(ProfileIdentity) // identity changed mid-session: stop touching data until the app is relaunched
    }

    public let launch: ProfileIdentity
    public private(set) var phase: Phase
    public private(set) var decision: ProfileDecision = .adopt
    /// True once the first sync pass for this profile finished (or it is offline / signed out), so empty means empty.
    public private(set) var firstLoadDone = false

    private let provider: ProfileProvider
    private let defaults: UserDefaults
    private let purge: () -> Void
    private var watcher: Task<Void, Never>?

    public init(provider: ProfileProvider, defaults: UserDefaults = .standard, purge: @escaping () -> Void) {
        self.provider = provider; self.defaults = defaults; self.purge = purge
        launch = provider.current()
        phase = launch.isAccount ? .ready : .signedOut
    }

    /// Claim the on-disk settings for this profile and begin watching for identity changes.
    public func start() {
        decision = ProfileGate.decide(storedOwner: defaults.string(forKey: ProfileGate.ownerKey), current: launch)
        switch decision {
        case .resetThenAdopt: purge(); defaults.set(launch.namespace, forKey: ProfileGate.ownerKey)
        case .adopt: defaults.set(launch.namespace, forKey: ProfileGate.ownerKey)
        case .keep, .ephemeral: break
        }
        if !launch.isAccount { firstLoadDone = true }
        watcher?.cancel()
        let stream = provider.changes()
        watcher = Task { [weak self] in
            for await id in stream { self?.observe(id) }
        }
    }

    func observe(_ id: ProfileIdentity) {
        phase = id == launch ? (launch.isAccount ? .ready : .signedOut) : .changed(id)
    }
    public var isDataSafe: Bool { if case .changed = phase { return false } else { return true } }
    public func markFirstLoadDone() { firstLoadDone = true }

    /// `name` is the stored "Your name" (see `ProfileName`).
    public func title(name: String?) -> String { launch.isAccount ? ProfileName.readable(name) ?? "This profile" : "Guest" }
    public func loadingMessage(name: String?) -> String {
        guard launch.isAccount else { return "Loading" }
        return ProfileName.readable(name).map { "Loading \($0)’s games" } ?? "Loading your games"
    }
    /// The profile that took over has its own settings, so its name is not known here.
    public static func switchingMessage(to id: ProfileIdentity) -> String { id.isAccount ? "Switching profiles" : "Switching to a guest" }
}
