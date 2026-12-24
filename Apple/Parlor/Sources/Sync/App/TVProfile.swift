// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import SwiftUI

/// The system profile provider: the active Apple TV profile is identified by its iCloud account.
/// With `com.apple.developer.user-management` the OS runs the app as that profile (own UserDefaults, Keychain, files,
/// CloudKit) and relaunches it on a switch; the fingerprint below is the belt-and-braces check that no data is ever shared.
struct SystemProfileProvider: ProfileProvider {
    func current() -> ProfileIdentity {
        if let token = FileManager.default.ubiquityIdentityToken,
           let data = try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true) { return .account(fingerprint: ProfileIdentity.fingerprint(of: data)) }
        #if os(tvOS)
        // tvOS has no iCloud Drive, and `ubiquityIdentityToken` is tied to it: an Apple TV that is signed in to iCloud (and so has CloudKit)
        // can still report no token. Ask CloudKit who the account is instead, or the profile would look signed out and never sync.
        if let data = CloudAccount.userRecordData(containerID: SyncConfig.containerID) { return .account(fingerprint: ProfileIdentity.fingerprint(of: data)) }
        #endif
        return .signedOut
    }
    func changes() -> AsyncStream<ProfileIdentity> {
        AsyncStream { cont in
            var tokens: [NSObjectProtocol] = []
            tokens.append(NotificationCenter.default.addObserver(forName: NSNotification.Name.NSUbiquityIdentityDidChange, object: nil, queue: nil) { _ in cont.yield(Self().current()) })
            #if os(tvOS)
            tokens.append(NotificationCenter.default.addObserver(forName: .CKAccountChanged, object: nil, queue: nil) { _ in cont.yield(Self().current()) })
            #endif
            let obs = tokens
            cont.onTermination = { _ in obs.forEach(NotificationCenter.default.removeObserver) }
        }
    }
}

#if os(tvOS)
import CloudKit
/// The signed-in iCloud account as CloudKit sees it (tvOS). Blocks the caller for at most `timeout` seconds, once, at launch.
enum CloudAccount {
    nonisolated(unsafe) private static var cached: Data??
    private static let lock = NSLock()

    static func userRecordData(containerID: String, timeout: TimeInterval = 4) -> Data? {
        // Scratch runs (PARLOR_DATA_ROOT: check and capture rigs) are unsigned simulator builds with no iCloud entitlement, where
        // CKContainer(identifier:) traps. They never talk to CloudKit.
        if ProcessInfo.processInfo.environment["PARLOR_DATA_ROOT"] != nil { return nil }
        lock.lock(); defer { lock.unlock() }
        if let c = cached { return c }
        let sem = DispatchSemaphore(value: 0)
        let box = Box()
        CKContainer(identifier: containerID).fetchUserRecordID { id, _ in box.name = id?.recordName; sem.signal() }
        let ok = sem.wait(timeout: .now() + timeout) == .success
        let data = box.name.map { Data($0.utf8) }
        if ok { cached = .some(data) }   // a timeout is not cached: the next call may succeed
        return data
    }
    private final class Box: @unchecked Sendable { var name: String? }
}
#endif

/// Process-wide profile state. Paths are resolved synchronously at first use (LibraryPaths is static), which is safe
/// because the profile cannot change inside a process: tvOS relaunches the app, and an iCloud change mid-session
/// freezes the UI (see ProfileGuardOverlay) rather than switching data under the player.
enum ProfileRuntime {
    static let provider: ProfileProvider = SystemProfileProvider()
    static let identity: ProfileIdentity = provider.current()

    /// tvOS gives apps little persistent storage; use Application Support when the system lets us write there, else Caches.
    /// Everything is re-downloadable from the profile's iCloud, so a purged cache only costs a re-download.
    static let storageBase: URL = {
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Parlor", isDirectory: true)
        #if os(tvOS)
        let probe = support.appendingPathComponent(".probe")
        if (try? fm.createDirectory(at: support, withIntermediateDirectories: true)) != nil, (try? Data().write(to: probe)) != nil {
            try? fm.removeItem(at: probe); return support
        }
        return fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Parlor", isDirectory: true)
        #else
        return support
        #endif
    }()

    /// Root for the active profile. A guest (no iCloud) gets a temporary folder that is wiped at launch.
    static let root: URL = {
        let fm = FileManager.default
        if identity.isAccount { return ProfileLayout.root(base: storageBase, identity: identity) }
        let tmp = fm.temporaryDirectory.appendingPathComponent("ParlorGuest", isDirectory: true)
        try? fm.removeItem(at: tmp)
        return tmp
    }()

    @MainActor static let model: ProfileModel = ProfileModel(provider: provider) {
        // A different profile left settings in this container: drop them (files are already namespaced by folder).
        if let d = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: d) }
    }

    /// Keychain items are suffixed on tvOS so even a non-isolated container never reads another profile's token.
    static var keychainSuffix: String {
        #if os(tvOS)
        return "." + identity.namespace
        #else
        return ""
        #endif
    }
}

#if os(tvOS)
/// Full-screen state for "Loading <name>'s games" and the profile-changed freeze.
struct ProfileOverlay: View {
    @State private var model = ProfileRuntime.model
    @AppStorage(ProfileName.key) private var name: String?   // can arrive from iCloud while the card is up
    @State private var sync = SyncService.shared

    var body: some View {
        Group {
            if case .changed(let id) = model.phase {
                ProfileCard(title: ProfileModel.switchingMessage(to: id), message: "This Apple TV profile changed. Press the TV button to go Home, then open Parlor again to load their games.", progress: false, dim: 0.85)
            } else if !model.firstLoadDone && model.launch.isAccount && (sync.status == .idle || sync.status == .syncing) && sync.lastSync == nil {
                ProfileCard(title: model.loadingMessage(name: name), message: "Fetching this profile’s library from iCloud. You can wait or keep browsing.", progress: true)
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.firstLoadDone)
        .onChange(of: sync.lastSync) { _, new in if new != nil { model.markFirstLoadDone() } }
        .onChange(of: sync.status) { _, s in if s == .offline || s == .notSignedIn || s == .off { model.markFirstLoadDone() } }
        .task { try? await Task.sleep(for: .seconds(20)); model.markFirstLoadDone() }   // never trap the user behind a slow network
    }
}

struct ProfileCard: View {
    let title: String
    let message: String
    let progress: Bool
    var dim = 0.55

    var body: some View {
        VStack(spacing: 18) {
            if progress { ProgressView() }
            Text(title).font(PFont.headline).foregroundStyle(Palette.text)
            Text(message).font(PFont.caption).foregroundStyle(Palette.textMuted).multilineTextAlignment(.center).frame(maxWidth: 700)
        }
        .padding(40)
        .background(RoundedRectangle(cornerRadius: 24).fill(Palette.navy).overlay(RoundedRectangle(cornerRadius: 24).fill(Palette.violet.opacity(0.18))))   // opaque: it sits over cover art
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(dim))
    }
}

/// Settings > Apple TV profiles.
struct ProfileSettingsSection: View {
    private let model: ProfileModel
    @AppStorage(ProfileName.key) private var name: String?
    @State private var sync = SyncService.shared
    @State private var bytes: Int64 = 0
    @State private var others: [(namespace: String, bytes: Int64)] = []
    @State private var confirm = false
    @State private var cleared: Int64?

    init(model: ProfileModel = ProfileRuntime.model) { self.model = model }

    var body: some View {
        ParlorSection("Apple TV profiles", tint: Palette.cyan) {
            ParlorRow(title: model.title(name: name), subtitle: model.launch.isAccount ? "Active profile · its own iCloud" : "Not signed in to iCloud", symbol: "person.crop.circle", tint: Palette.cyan)
            if model.launch.isAccount {
                TextField("Your name", text: Binding(get: { ProfileName.readable(name) == nil ? "" : name ?? "" }, set: { name = ProfileName.storable($0) }))
                    .font(PFont.body).autocorrectionDisabled().textContentType(.name)
                Text("Apple TV doesn’t tell apps the name of a profile, so type the one Parlor should use. Friends see it when you play together, and it follows you to your other devices.").font(PFont.caption).foregroundStyle(Palette.textMuted)
            }
            ParlorRow(title: "This profile’s games, saves and settings", subtitle: "Library, save states, skins, achievements sign-in and Continue playing all come from this profile’s iCloud and stay separate from everyone else on this Apple TV.", symbol: "lock.shield", tint: Palette.mint)
            ParlorRow(title: "Stored on this Apple TV", symbol: "internaldrive", tint: Palette.sky, value: ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
            if !others.isEmpty {
                ParlorRow(title: "Other profiles’ caches", subtitle: "Kept on this device only until the system reclaims space.", symbol: "person.2", tint: Palette.violetText, value: ByteCountFormatter.string(fromByteCount: others.reduce(0) { $0 + $1.bytes }, countStyle: .file))
            }
            Button { confirm = true } label: { ParlorRow(title: cleared == nil ? "Clear this profile’s local cache" : "Cleared \(ByteCountFormatter.string(fromByteCount: cleared ?? 0, countStyle: .file))", symbol: "trash", tint: Palette.red) }
        } footer: {
            Text(model.launch.isAccount ? "Switch profiles from Settings > Users and Accounts or by holding the TV button. Parlor reopens with that profile’s own library. Clearing the cache removes downloaded games and covers only, except games you keep downloaded; saves and states stay, and other games download again from iCloud when you play them." : "Sign this profile in to iCloud in Settings > Users and Accounts to load its games. Until then Parlor is a temporary guest session that is erased when you leave.")
        }
        .confirmationDialog("Clear this profile’s local cache?", isPresented: $confirm) {
            Button("Clear cache", role: .destructive) { cleared = ProfileLayout.clearCache(root: ProfileRuntime.root, keeping: KeepService.shared.protectedForCleanup()); refresh(); sync.syncSoon(delay: 0.5) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Downloaded games and covers will be fetched from iCloud again when needed.") }
        .onAppear(perform: refresh)
    }

    private func refresh() {
        bytes = ProfileLayout.size(of: ProfileRuntime.root)
        others = ProfileLayout.usage(base: ProfileRuntime.storageBase).filter { $0.namespace != ProfileRuntime.identity.namespace }
    }
}
#endif
