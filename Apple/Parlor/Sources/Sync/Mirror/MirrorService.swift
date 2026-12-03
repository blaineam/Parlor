// SPDX-License-Identifier: AGPL-3.0-or-later
import CryptoKit
import Foundation
import Observation
import Security

/// Where the mirror folder is and the secret that protects it. The passphrase lives only in this device's Keychain
/// (never synchronizable, never written into the folder).
enum MirrorConfig {
    static let enabledKey = "mirror.enabled"
    static let bookmarkKey = "mirror.bookmark"
    static let nameKey = "mirror.folderName"
    static let policyKey = "mirror.policy"
    static var enabled: Bool { get { UserDefaults.standard.bool(forKey: enabledKey) } set { UserDefaults.standard.set(newValue, forKey: enabledKey) } }
    static var folderName: String? { UserDefaults.standard.string(forKey: nameKey) }

    /// Folder picking exists on iOS, iPadOS and macOS. tvOS has no document picker: there the Apple TV is mirrored by
    /// another Apple device through CloudKit, or via the `--mirror-folder` launch argument for development.
    static var canPickFolder: Bool {
        #if os(tvOS)
        return false
        #else
        return true
        #endif
    }

    static var policy: MirrorPolicy {
        get { (UserDefaults.standard.data(forKey: policyKey)).flatMap { try? JSONDecoder().decode(MirrorPolicy.self, from: $0) } ?? MirrorPolicy() }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: policyKey) }
    }

    /// Development / tvOS override.
    static var folderOverride: URL? {
        let a = ProcessInfo.processInfo.arguments
        if let i = a.firstIndex(of: "--mirror-folder"), i + 1 < a.count { return URL(fileURLWithPath: a[i + 1]) }
        return ProcessInfo.processInfo.environment["PARLOR_MIRROR_FOLDER"].map { URL(fileURLWithPath: $0) }
    }

    static func saveBookmark(for url: URL) throws {
        #if os(macOS)
        let d = try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        #else
        let d = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        #endif
        UserDefaults.standard.set(d, forKey: bookmarkKey)
        UserDefaults.standard.set(url.lastPathComponent, forKey: nameKey)
    }
    static func resolveBookmark() -> URL? {
        if let o = folderOverride { return o }
        guard let d = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        #if os(macOS)
        let u = try? URL(resolvingBookmarkData: d, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale)
        #else
        let u = try? URL(resolvingBookmarkData: d, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        #endif
        if let u, stale { try? saveBookmark(for: u) }
        return u
    }
    static func clearFolder() { UserDefaults.standard.removeObject(forKey: bookmarkKey); UserDefaults.standard.removeObject(forKey: nameKey) }

    // Keychain: this device only.
    private static func query() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.blainemiller.parlor.mirror", kSecAttrAccount as String: "passphrase",
         kSecAttrSynchronizable as String: false]
    }
    static var passphrase: String? {
        get {
            var q = query(); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
            var out: CFTypeRef?
            guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
            return String(data: d, encoding: .utf8)
        }
        set {
            SecItemDelete(query() as CFDictionary)
            guard let v = newValue, !v.isEmpty else { return }
            var q = query(); q[kSecValueData as String] = Data(v.utf8); q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(q as CFDictionary, nil)
        }
    }

    /// A short, filesystem-safe id for this device inside the folder (derived, so it is stable without storing more state).
    static var mirrorDeviceID: String {
        SHA256.hash(data: Data(SyncConfig.deviceID.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
    static var platform: String {
        #if os(iOS)
        return UIDeviceIdiom.isPad ? "ipados" : "ios"
        #elseif os(macOS)
        return "macos"
        #else
        return "tvos"
        #endif
    }
}
#if os(iOS)
import UIKit
enum UIDeviceIdiom { static var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad } }
#endif

/// Saves, states, settings and library rows as seen by the mirror: `FileLocalStore` plus virtual `library.<id>` items.
final class MirrorLocalStore: LocalStore, @unchecked Sendable {
    private let base: LocalStore
    private let libraryRows: @Sendable () -> [String: Data]
    private let cacheURL: URL
    init(base: LocalStore, libraryRows: @escaping @Sendable () -> [String: Data], cacheURL: URL) { self.base = base; self.libraryRows = libraryRows; self.cacheURL = cacheURL }

    func ids() throws -> [ItemID] { try base.ids() + libraryRows().keys.map { ItemID(raw: "library.\($0)") } }
    func read(_ id: ItemID) throws -> (data: Data, modifiedAt: Date, meta: SyncEntry?)? {
        if id.raw.hasPrefix("library.") {
            guard let d = libraryRows()[String(id.raw.dropFirst(8))] else { return nil }
            return (d, Date(timeIntervalSince1970: 1), nil)   // fixed stamp: a remote edit wins ties, local rows only publish when they differ
        }
        return try base.read(id)
    }
    func write(_ id: ItemID, data: Data, entry: SyncEntry) throws {
        if id.raw.hasPrefix("library.") {   // rows for games that exist on other platforms: cached for "known on other devices"
            var all = (try? JSONDecoder().decode([String: Data].self, from: Data(contentsOf: cacheURL))) ?? [:]
            all[id.raw] = data
            try JSONEncoder().encode(all).write(to: cacheURL, options: .atomic); return
        }
        try base.write(id, data: data, entry: entry)
    }
    func remove(_ id: ItemID) throws { if !id.raw.hasPrefix("library.") { try base.remove(id) } }
    func backup(_ id: ItemID, data: Data, entry: SyncEntry?, reason: String) throws { if !id.raw.hasPrefix("library.") { try base.backup(id, data: data, entry: entry, reason: reason) } }
    func isActive(_ id: ItemID) -> Bool { id.raw.hasPrefix("library.") ? false : base.isActive(id) }
}

/// The second sync backend: mirrors this device's synced data into a plain folder (for example inside Enter Space
/// storage) so other platforms can share it. With CloudKit also on, this device is the bridge: both engines read and
/// write the same local store, and each engine's base-hash ledger plus the folder's content-hash idempotence stop echoes.
@MainActor @Observable
final class MirrorService {
    static let shared = MirrorService()

    enum Status: Equatable { case off, needsFolder, idle, syncing, waitingForDownload(Int), offline, problem(String) }
    struct DeviceRow: Identifiable, Equatable { var id: String; var name: String; var platform: String; var lastWritten: Date }

    private(set) var status: Status = .off
    private(set) var lastSync: Date?
    private(set) var pending = 0
    private(set) var lastError: String?
    private(set) var encrypted = false
    private(set) var itemCount = 0
    private(set) var devices: [DeviceRow] = []
    private(set) var conflictedCopies = 0
    private(set) var knownElsewhere = 0
    private(set) var verifyText: String?

    private var engine: SyncEngine?
    private var folder: MirrorFolder?
    private var scopedURL: URL?
    private var library: (@MainActor () -> [GameInfo])?
    private var running = false
    private var debounce: Task<Void, Never>?
    private var started = false

    var isEnabled: Bool { MirrorConfig.enabled }
    var folderName: String? { MirrorConfig.folderOverride?.lastPathComponent ?? MirrorConfig.folderName }

    func configure(library: @escaping @MainActor () -> [GameInfo]) { self.library = library }

    func start() {
        guard !started else { return }
        started = true
        Task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(300)); self.syncSoon(delay: 0) } }
        Task { await rebuild(); syncSoon(delay: 1) }
    }

    func setEnabled(_ on: Bool) { MirrorConfig.enabled = on; Task { await rebuild(); syncSoon(delay: 0.2) } }
    func setFolder(_ url: URL) {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        do { try MirrorConfig.saveBookmark(for: url) } catch { status = .problem("Could not remember that folder: \(error.localizedDescription)"); return }
        Task { await rebuild(); syncSoon(delay: 0.2) }
    }
    func setPassphrase(_ p: String) { MirrorConfig.passphrase = p; Task { await rebuild(); syncSoon(delay: 0.2) } }
    func setPolicy(_ p: MirrorPolicy) { MirrorConfig.policy = p; Task { await rebuild(); syncSoon(delay: 0.5) } }
    func forgetFolder() { MirrorConfig.clearFolder(); MirrorConfig.enabled = false; Task { await rebuild() } }

    private func teardown() { scopedURL?.stopAccessingSecurityScopedResource(); scopedURL = nil; engine = nil; folder = nil }

    private func rebuild() async {
        teardown()
        guard MirrorConfig.enabled else { status = .off; return }
        guard let url = MirrorConfig.resolveBookmark() else { status = .needsFolder; return }
        if MirrorConfig.folderOverride == nil, url.startAccessingSecurityScopedResource() { scopedURL = url }
        do {
            let f = try await MirrorFolder.open(root: url, deviceID: MirrorConfig.mirrorDeviceID, deviceName: SyncConfig.deviceName, platform: MirrorConfig.platform,
                                                passphrase: MirrorConfig.passphrase, policy: MirrorConfig.policy)
            folder = f
            let store = MirrorStore(folder: f, root: url, onWaiting: { n in Task { @MainActor in if n > 0 { self.status = .waitingForDownload(n) } } })
            let box = rowBox
            let rows: @Sendable () -> [String: Data] = { box.get() }
            let local = MirrorLocalStore(base: FileLocalStore.shared, libraryRows: rows, cacheURL: LibraryPaths.dir("Sync").appendingPathComponent("mirror-remote-library.json"))
            engine = SyncEngine(cloud: store, local: local, deviceID: SyncConfig.deviceID, deviceName: SyncConfig.deviceName,
                                ledgerURL: LibraryPaths.dir("Sync").appendingPathComponent("mirror-ledger.json"), eagerStateLimit: 12)
            encrypted = MirrorConfig.passphrase?.isEmpty == false
            status = .idle; lastError = nil
        } catch let e as MirrorFolderError {
            switch e {
            case .wrongPassphrase: status = .problem("That passphrase does not match this folder.")
            case .passphraseRequired: status = .problem("This folder is encrypted. Enter its passphrase.")
            case .notDownloaded: status = .waitingForDownload(1); MirrorMaterializer.request([url.appendingPathComponent("parlor-mirror.json")])
            case .failed(let m): status = .problem(m)
            case .conflict: status = .problem("Folder is busy; will retry.")
            }
        } catch { status = .problem("\(error)") }
    }

    /// Library rows exported for other platforms (title/system/file name). Built on the main actor, read from the engine queue.
    private let rowBox = RowBox()
    final class RowBox: @unchecked Sendable {
        private let lock = NSLock(); private var v: [String: Data] = [:]
        func get() -> [String: Data] { lock.lock(); defer { lock.unlock() }; return v }
        func set(_ x: [String: Data]) { lock.lock(); v = x; lock.unlock() }
    }
    private func refreshLibraryRows() {
        let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]
        var m: [String: Data] = [:]
        for g in library?() ?? [] where g.hasContent { m[g.id] = try? enc.encode(LibraryRow(id: g.id, title: g.title, systemID: g.systemID, fileName: g.fileName)) }
        rowBox.set(m)
    }
    struct LibraryRow: Codable { var id: String; var title: String; var systemID: String; var fileName: String }

    func localChanged(_ id: ItemID) {
        guard let engine else { return }
        Task { await engine.markDirty(id) }
        syncSoon(delay: 10)
    }

    func syncSoon(delay: Double = 8) {
        guard engine != nil else { return }
        debounce?.cancel()
        debounce = Task { try? await Task.sleep(for: .seconds(delay)); if !Task.isCancelled { await syncNow() } }
    }

    func syncNow() async {
        guard let engine, let folder, !running else { return }
        running = true; status = .syncing
        refreshLibraryRows()
        let report = await engine.syncWithRetry(policy: RetryPolicy(base: 2, cap: 30, maxAttempts: 3), sleep: { try? await Task.sleep(for: .seconds($0)) })
        running = false
        if report.offline { status = .offline }
        else if let e = report.failed.values.first { status = .problem("\(e)"); lastError = "\(e)" }
        else if let p = report.pullError { status = .problem("\(p)"); lastError = "\(p)" }
        else if case .waitingForDownload = status { /* keep: files still arriving; the 5-minute timer retries */ syncSoon(delay: 20) }
        else { status = .idle; lastSync = Date(); lastError = nil }
        pending = await engine.pendingCount()
        if let v = try? await folder.verify() {
            itemCount = v.items; conflictedCopies = v.conflictedCopies.count
            devices = v.devices.map { DeviceRow(id: $0.key, name: $0.value.name, platform: $0.value.platform, lastWritten: Date(timeIntervalSince1970: Double($0.value.lastWrittenMs) / 1000)) }.sorted { $0.lastWritten > $1.lastWritten }
        }
        knownElsewhere = ((try? JSONDecoder().decode([String: Data].self, from: Data(contentsOf: LibraryPaths.dir("Sync").appendingPathComponent("mirror-remote-library.json")))) ?? [:]).count
        // Bridge: bytes that arrived from another platform must reach CloudKit too (CloudKit then only pushes what is new).
        if !report.downloaded.isEmpty { SyncService.shared.syncSoon(delay: 2) }
        // Housekeeping: only our own files are rewritten; stale blobs are collected after a week.
        if status == .idle { try? await folder.compact(); try? await folder.gc() }
    }

    /// Settings > "Check folder": integrity report in plain words.
    func verifyNow() async {
        guard let folder else { return }
        do {
            let v = try await folder.verify()
            verifyText = v.healthy ? "Folder is healthy: \(v.items) items from \(v.devices.count) device(s)." : "Some files are incomplete or unreadable; they usually finish downloading on their own."
        } catch { verifyText = "\(error)" }
    }
}
