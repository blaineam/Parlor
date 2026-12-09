// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Carries the person's app preferences between their own devices (iPhone, iPad, Mac, Apple TV) through iCloud key-value storage.
/// What syncs is the allowlist in `SettingsSyncPolicy`; per-device settings (remote-seat host toggles, window sizes, output choice,
/// controller ports, sync switches) never leave the device. Follows the "Sync with iCloud" switch and needs a signed-in iCloud account.
@MainActor
final class SettingsSync {
    static let shared = SettingsSync()
    private var engine: SettingsSyncEngine?
    private var observers: [NSObjectProtocol] = []
    private var debounce: Task<Void, Never>?

    func start() {
        guard engine == nil, SyncConfig.enabled, SyncConfig.cloudKitAvailable, SyncConfig.folderOverride == nil else { return }
        #if DEBUG
        if ProcessInfo.processInfo.environment["PARLOR_DATA_ROOT"] != nil { return }   // scratch runs never touch the real iCloud settings
        #endif
        let kv = NSUbiquitousKeyValueStore.default
        let e = SettingsSyncEngine(local: DefaultsBacking(.standard), cloud: UbiquitousBacking(kv))
        engine = e
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: kv, queue: .main) { [weak self] n in
            let keys = n.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String]
            MainActor.assumeIsolated { self?.engine?.cloudChanged(keys: keys) }   // via self (a MainActor class): Xcode 26 rejects capturing the non-Sendable engine
        })
        observers.append(nc.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleLocalPush() }
        })
        kv.synchronize()
        e.start()
    }

    private func scheduleLocalPush() {
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { self?.engine?.localChanged() }
        }
    }
}

final class DefaultsBacking: KeyValueBacking, @unchecked Sendable {
    private let defaults: UserDefaults
    init(_ d: UserDefaults) { defaults = d }
    func value(forKey key: String) -> Any? { defaults.object(forKey: key) }
    func set(_ value: Any?, forKey key: String) { if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) } }
    func allKeys() -> [String] { Array(defaults.dictionaryRepresentation().keys) }
}

final class UbiquitousBacking: KeyValueBacking, @unchecked Sendable {
    private let store: NSUbiquitousKeyValueStore
    init(_ s: NSUbiquitousKeyValueStore) { store = s }
    func value(forKey key: String) -> Any? { store.object(forKey: key) }
    func set(_ value: Any?, forKey key: String) { if let value { store.set(value, forKey: key) } else { store.removeObject(forKey: key) } }
    func allKeys() -> [String] { Array(store.dictionaryRepresentation.keys) }
}
