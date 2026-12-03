// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Security

/// The RetroAchievements *token* lives in the Keychain. The password is only ever passed once to
/// rcheevos' login call and is never stored, logged or kept in a variable beyond that call.
enum RAKeychain {
    private static var service: String { "parlor.retroachievements.token" + ProfileRuntime.keychainSuffix }

    private static func query(_ user: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: user]
    }

    static func save(token: String, user: String) {
        var q = query(user)
        SecItemDelete(q as CFDictionary)
        q[kSecValueData as String] = Data(token.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(q as CFDictionary, nil)
    }

    static func token(user: String) -> String? {
        var q = query(user)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func delete(user: String) { SecItemDelete(query(user) as CFDictionary) }
}
