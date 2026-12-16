// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Security

/// The owner's RomM server: address and user name in this device's settings, the password in this device's Keychain.
/// Nothing here is synced: not through iCloud settings (`romm.*` is not on the sync allow-list), not through iCloud Keychain
/// (the item is `ThisDeviceOnly` and not synchronizable), and nothing is sent to any server of ours. See docs/ROMM.md.
enum RommConfig {
    static let addressKey = "romm.address"
    static let userKey = "romm.username"
    private static let service = "parlor.romm.password"

    nonisolated(unsafe) static var defaults: UserDefaults = .standard

    static var address: String { defaults.string(forKey: addressKey) ?? "" }
    static var username: String { defaults.string(forKey: userKey) ?? "" }
    static var isConfigured: Bool { !address.isEmpty && !username.isEmpty && password != nil }

    /// The parsed address. Apple's App Transport Security only allows plain http:// to local-network hosts, so tailnet names are refused here.
    static var parsedAddress: RommAddress? { if case .success(let a) = RommAddress.parse(address, tailnetNames: false) { return a }; return nil }

    static func save(address: String, username: String, password: String) {
        defaults.set(address, forKey: addressKey); defaults.set(username, forKey: userKey)
        setPassword(password)
    }

    static func clear() {
        defaults.removeObject(forKey: addressKey); defaults.removeObject(forKey: userKey)
        SecItemDelete(base() as CFDictionary)
    }

    // MARK: Keychain

    private static func base() -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: "server", kSecAttrSynchronizable as String: false]
        #if os(macOS)
        q[kSecUseDataProtectionKeychain as String] = true
        #endif
        return q
    }

    static func setPassword(_ p: String) {
        SecItemDelete(base() as CFDictionary)
        var q = base()
        q[kSecValueData as String] = Data(p.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }

    static var password: String? {
        var q = base(); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
}
